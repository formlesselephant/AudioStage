import AppKit
import AudioToolbox
import CoreAudio
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
final class ProfileHandoff {
    enum Decision: Equatable {
        case apply(DeviceAudioProfile), initialize, block
    }

    static func decision(_ read: StoreRead<DeviceAudioProfile>) -> Decision {
        switch read {
        case .value(let profile): .apply(profile)
        case .missing: .initialize
        case .invalid, .failed, .unresolved: .block
        }
    }

    typealias Write = (DeviceAudioProfile, String) -> Bool
    private(set) var activeUID: String?
    private var pending: (profile: DeviceAudioProfile, uid: String)?
    private var readBlocked = false
    private var retryRequested = false
    private(set) var error: String?

    func requestReadRetry() { retryRequested = readBlocked }

    func save(_ profile: DeviceAudioProfile, for uid: String, write: Write) -> Bool {
        guard uid == activeUID, !readBlocked, pending == nil || pending?.uid == uid else { return false }
        pending = (profile, uid)
        return flush(write)
    }

    // Never rebuild an outgoing retry from the incoming device's live preferences.
    func flush(_ write: Write) -> Bool {
        guard let pending else { return true }
        guard write(pending.profile, pending.uid) else {
            error = "Could not save the output profile. Reconnect to retry."
            return false
        }
        self.pending = nil
        error = nil
        return true
    }

    /// A failed switch revokes publication, but neither drops a dirty snapshot nor rebinds its AU.
    func activate(_ uid: String?, stopped: Bool, read: (String) -> StoreRead<DeviceAudioProfile>,
                  write: Write, bind: (String?) -> Bool, apply: (DeviceAudioProfile) -> Bool,
                  initial: () -> DeviceAudioProfile) -> Bool {
        guard stopped else { return false }
        let previous = activeUID
        activeUID = nil
        guard flush(write) else { return false }
        guard let uid else {
            let released = bind(nil)
            if !readBlocked { error = released ? nil : "Could not release Audio Unit settings. Reconnect to retry." }
            return false
        }
        guard !uid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if previous == uid {
            activeUID = uid
            return true
        }
        guard !readBlocked || retryRequested else { return false }
        retryRequested = false
        let decision = Self.decision(read(uid))
        readBlocked = decision == .block
        guard !readBlocked else {
            error = "Could not read the output profile. Reconnect to retry."
            return false
        }
        error = "Could not switch output profiles. Reconnect to retry."
        guard bind(uid) else { return false }
        if case .apply(let profile) = decision, !apply(profile) { return false }
        activeUID = uid
        error = nil
        if decision == .initialize { return save(initial(), for: uid, write: write) }
        return true
    }

    func accepts(uid: String, managerUID: String?, outputUID: String?, sameInstance: Bool) -> Bool {
        uid == activeUID && uid == managerUID && uid == outputUID && sameInstance
    }

    static func saveOwnedUnit(uid: String?, stateError: String?, dirty: Bool, save: () -> Bool) -> Bool {
        if !dirty, uid == nil || stateError != nil { return true } // No successful restore to save.
        return uid != nil && save()
    }

    static func canReuseUnit(allocated: Bool, currentRate: Double, targetRate: Double) -> Bool {
        allocated && abs(currentRate - targetRate) < 0.5
    }

    static func requiresAU(ready: Bool, selected: Bool, stateError: String?) -> Bool {
        !ready || selected || stateError != nil
    }
}

/// Only the endpoints vary. Both hosts execute the same selection, handoff and load tasks.
@MainActor
protocol AURequestPipeline: AnyObject {
    var currentOutputDevice: OutputDeviceInfo? { get }
    var canConfigureWhileStopped: Bool { get }
    var isAUDetached: Bool { get }
    func requireAU(_ required: Bool)
    func detachAU() -> Bool
    func swapAU(_ unit: (any AUHostUnit)?, ifCurrent: @escaping @MainActor () -> Bool) async -> Bool
    func stoppedAU(_ block: AURenderBlock?, owner: (any AUHostUnit)?)
}

extension AudioPipelineCoordinator: AURequestPipeline {
    func swapAU(_ unit: (any AUHostUnit)?, ifCurrent: @escaping @MainActor () -> Bool) async -> Bool {
        guard unit == nil || unit is AUAudioUnit else { return false }
        return await setAURenderBlockSmooth(unit as? AUAudioUnit, ifCurrent: ifCurrent)
    }

    func stoppedAU(_ block: AURenderBlock?, owner: (any AUHostUnit)?) {
        precondition(owner == nil || owner is AUAudioUnit)
        setAURenderBlockWhileStopped(block, owner: owner as? AUAudioUnit)
    }
}

@MainActor
protocol AURequestHost: AnyObject {
    associatedtype Pipeline: AURequestPipeline
    var pipeline: Pipeline { get }
    var preferences: PreferencesStore { get }
    var profiles: ProfileHandoff { get }
    var pluginManager: AUPluginManager { get }
    var pluginLoadError: String? { get set }
    var activeLoadTask: Task<Void, Never>? { get set }
    var canHostPluginNow: Bool { get }
    func confirmedProfileUID(sameInstance: Bool) -> String?
    func applyActiveSettings()
    func invalidateWindow(hide: Bool)
    func presentUnit(_ unit: any AUHostUnit, name: String, open: Bool)
    func refreshAUUI()
}

@MainActor
final class AppController: AURequestHost {
    private static let generalTargetSampleRate: Double = 96_000.0
    private static let standbyTimeoutSeconds: Int = 30

    private let roomSelection = RoomSelection()

    let preferences = PreferencesStore()
    private let stateStore = AUStateStore()
    private(set) lazy var pluginManager = AUPluginManager(stateStore: stateStore)
    let pipeline = AudioPipelineCoordinator()
    private let virtualReceiver = VirtualReceiverManager()
    private let brirLibrary = BRIRLibrary()
    private lazy var pluginWindowController = PluginWindowController(
        initialPinned: preferences.isPluginWindowPinned
    )
    private lazy var signalMonitorController = SignalMonitorWindowController(
        initialPinned: preferences.isSignalMonitorPinned
    )
    private let streamObserver = AppleMusicStreamObserver()
    private let sampleRateController = SampleRateController()

    private var statusBarController: StatusBarController?
    private var systemMonitor: AudioSystemMonitor?
    private var availableBRIRPresets: [BRIRPreset] = []
    var pluginLoadError: String?
    private var brirLoadError: String?
    var activeLoadTask: Task<Void, Never>?
    private var installedRoomUID: String?
    private let routes = RouteTransactions()
    private var pendingDeviceCheck = false
    private var volumeCheckTask: Task<Void, Never>?
    private var blockedVolumeTicket: UInt64?
    private var volumeWarning: VolumeWarningPanel?
    private var standbyTimerTask: Task<Void, Never>?
    private var switchingTicket: UUID?
    private var atmosClock: AtmosClock?
    private var failedClock: AtmosClock?
    private var sourceRevision: UInt64 = 0
    private var isSwitchingSampleRate: Bool { switchingTicket != nil }
    private var isSystemSleeping = false
    private var isStandbyActive = false
    let profiles = ProfileHandoff()
    private var activeProfileDeviceUID: String? { profiles.activeUID }
    private var virtualRoutingCooldownUntil: Date = .distantPast

    private var currentTrackFormat: AppleMusicTrackFormat?
    private var trackRateRevision: UInt64?
    private var isAtmosFullPassthroughActive = false
    private var isAtmosEQOnlyActive = false

    func start() {
        // Only recover a route we own. An unclaimed virtual device belongs to the user.
        virtualReceiver.onReductionFailure = { [weak self] in
            guard let self, !self.preferences.needsFirstSignalCheck else { return }
            // Close the RT gate synchronously, keeping the muting Tap and listener alive.
            self.cancelStandbyTimer()
            self.preferences.endVolumeSession()
            self.pipeline.armVolumeCheck(self.preferences.volumeSession)
            guard let device = self.pipeline.currentOutputDevice else { return }
            let controls = OutputControls(id: device.id, uid: device.uid)
            guard self.virtualReceiver.matchesRoute(controls) else { return }
            self.preferences.checkFirstTakeover(controls)
            self.pipeline.armVolumeCheck(self.preferences.volumeSession)
            self.refreshUI()
        }
        virtualReceiver.recoverIfStuckOnVirtualDeviceAtLaunch()

        brirLibrary.ensureDirectoryExists()
        availableBRIRPresets = brirLibrary.scanPresets()

        if preferences.sourceMode == .atmos714, !virtualReceiver.isVirtualReceiverAvailable {
            preferences.sourceMode = .allSystemAudio
        }

        pluginWindowController.onWillHideOrResign = { [weak self] in
            _ = self?.saveOwnedUnit()
        }
        pluginWindowController.onDidHide = { [weak self] in
            self?.syncPluginLifecycleForCurrentState()
        }
        pluginWindowController.onPinStateChanged = { [weak self] pinned in
            self?.preferences.isPluginWindowPinned = pinned
        }
        pluginWindowController.onShortcutToggleBypass = { [weak self] in
            self?.toggleBypass()
        }
        pluginWindowController.onShortcutToggleSignalMonitor = { [weak self] in
            self?.toggleSignalMonitor()
        }

        signalMonitorController.stateProvider = { [weak self] in
            self?.buildSignalMonitorState() ?? SignalMonitorState()
        }
        signalMonitorController.onVisibilityChanged = { [weak self] visible in
            self?.pipeline.isTelemetryEnabled = visible
            self?.refreshUI()
        }
        signalMonitorController.onPinStateChanged = { [weak self] pinned in
            self?.preferences.isSignalMonitorPinned = pinned
        }
        signalMonitorController.onResetClipCount = { [weak self] in
            self?.resetClipCount()
        }
        signalMonitorController.onShortcutToggleBypass = { [weak self] in
            self?.toggleBypass()
        }
        signalMonitorController.onShortcutOpenPluginWindow = { [weak self] in
            self?.openPluginWindow()
        }

        pluginManager.onStateError = { [weak self] _ in self?.refreshUI(rebuildSubmenus: false) }
        pluginManager.onPluginInvalidated = { [weak self] pluginName in
            self?.handlePluginInvalidated(name: pluginName)
        }

        pipeline.onInvalidLayout { [weak self] in
            self?.releaseVirtualReceiverIfEngaged()
            self?.syncPluginLifecycleForCurrentState()
            self?.refreshUI()
        }

        pipeline.onFirstSignal { [weak self] ticket in self?.confirmFirstSignal(ticket) }
        pipeline.onRenderStatus { [weak self] in
            // Fault and recovery can coalesce before the next Guard delivery.
            self?.pipeline.invalidateGainIntent()
            self?.refreshUI()
        }
        pipeline.setOnLiveMultichannelChanged { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshUI()
            }
        }

        pipeline.setOnAutoClipGuardRequested { [weak self] ticket in
            self?.handleAutoClipGuardRequested(ticket)
        }

        streamObserver.onTrackFormatDetected = { [weak self] format in
            self?.handleDetectedTrackFormat(format)
        }

        statusBarController = StatusBarController(
            actions: .init(
                onMenuWillOpen: { [weak self] in
                    self?.handleMenuWillOpen()
                },
                onResetClipCount: { [weak self] in
                    self?.resetClipCount()
                },
                onToggleBypass: { [weak self] in
                    self?.toggleBypass()
                },
                onSelectSpatialMode: { [weak self] mode in
                    self?.selectSpatialMode(mode)
                },
                onToggleWideEnvelopment: { [weak self] in
                    self?.toggleWideEnvelopment()
                },
                onToggleCenterFocus: { [weak self] in
                    self?.toggleCenterFocus()
                },
                onSelectMusicBRIR: { [weak self] filename in
                    self?.selectMusicBRIR(filename: filename)
                },
                onSelectAtmosBRIR: { [weak self] filename in
                    self?.selectAtmosBRIR(filename: filename)
                },
                onSelectMusicBRIRRoomTail: { [weak self] tail in
                    self?.selectMusicBRIRRoomTail(tail)
                },
                onSelectAtmosBRIRRoomTail: { [weak self] tail in
                    self?.selectAtmosBRIRRoomTail(tail)
                },
                onToggleBRIRAutoLevel: { [weak self] in
                    self?.toggleBRIRAutoLevel()
                },
                onImportBRIR: { [weak self] in
                    self?.importBRIRFile()
                },
                onOpenBRIRFolder: { [weak self] in
                    self?.openBRIRFolder()
                },
                onSelectAllSystemAudio: { [weak self] in
                    self?.selectAllSystemAudio()
                },
                onToggleExcludeCalls: { [weak self] in
                    self?.toggleExcludeCalls()
                },
                onSelectAtmos714: { [weak self] in
                    self?.selectAtmos714()
                },
                onToggleAppBundleID: { [weak self] bundleID in
                    self?.toggleSelectedApp(bundleID)
                },
                onAllowOutputOnce: { [weak self] in self?.showVolumeWarning() },
                onConfirmOutput: { [weak self] shown in
                    guard let self, !self.isSystemSleeping, !self.isSwitchingSampleRate,
                          self.routeBlocked else { return }
                    self.reconnectPipeline(confirmedChoice: shown)
                },
                onToggleDeviceTakeover: { [weak self] in
                    self?.toggleDeviceTakeover()
                },
                onToggleAutoSampleRate: { [weak self] in
                    self?.toggleAutoSampleRate()
                },
                onSelectAtmosMode: { [weak self] mode in
                    self?.selectAtmosMode(mode)
                },
                onSelectAtmosGain: { [weak self] preset in
                    self?.selectAtmosGain(preset)
                },
                onSelectOutputGainDB: { [weak self] db in
                    self?.selectOutputGainDB(db)
                },
                onMatchDryLevel: { [weak self] in
                    self?.matchDryLevel()
                },
                onToggleAutoClipGuard: { [weak self] in
                    self?.toggleAutoClipGuard()
                },
                onToggleSignalMonitor: { [weak self] in
                    self?.toggleSignalMonitor()
                },
                onToggleLaunchAtLogin: { [weak self] in
                    self?.toggleLaunchAtLogin()
                },
                onToggleAutoStandby: { [weak self] in
                    self?.toggleAutoStandby()
                },
                onOpenPluginWindow: { [weak self] in
                    self?.openPluginWindow()
                },
                onSelectNonePlugin: { [weak self] in
                    self?.selectNonePlugin()
                },
                onSelectPluginIndex: { [weak self] index in
                    self?.selectPlugin(at: index)
                },
                onOpenPrivacySettings: { [weak self] in
                    self?.openAudioCapturePrivacySettings()
                },
                onReconnect: { [weak self] in
                    self?.handleManualReconnect()
                },
                onQuit: {
                    NSApplication.shared.terminate(nil)
                }
            )
        )

        systemMonitor = AudioSystemMonitor(
            callbacks: .init(
                onPhysicalDefaultObserved: { [weak self] device in
                    guard let self, !self.isSystemSleeping, !self.virtualReceiver.isVirtualReceiverUID(device.uid) else { return }
                    self.observeExternalOutput(device)
                    if !self.routeBlocked, self.virtualReceiver.canReleaseToSelectedOutput(device) {
                        self.prepareVolumeSession(device)
                    }
                },
                onPhysicalRemovalObserved: { [weak self] in self?.invalidateVolumeSession() },
                onJackReconnected: { [weak self] device in
                    guard let self, !self.isSystemSleeping, self.preferences.isDeviceEnabled(device.uid) else { return }
                    self.invalidateVolumeSession()
                    self.prepareVolumeSession(device)
                },
                onDefaultOutputDeviceChanged: { [weak self] in
                    self?.handleDefaultOutputDeviceChanged()
                },
                onDeviceListChanged: { [weak self] in
                    self?.handleDeviceListChanged()
                },
                onOutputSampleRateChanged: { [weak self] in
                    self?.handleOutputSampleRateChanged()
                },
                onProcessListChanged: { [weak self] in
                    self?.handleProcessListChanged()
                },
                onAudioActivityChanged: { [weak self] becameActive in
                    self?.handleAudioActivityChanged(becameActive: becameActive)
                },
                onMusicAppLaunched: { [weak self] in
                    self?.updateStreamObserverState()
                },
                onMusicAppTerminated: { [weak self] in
                    self?.handleMusicAppTerminated()
                },
                onSystemWillSleep: { [weak self] in
                    self?.handleSystemWillSleep()
                },
                onSystemDidWake: { [weak self] in
                    self?.handleSystemDidWake()
                },
                onAudioServiceRestarted: { [weak self] in
                    self?.handleAudioServiceRestarted()
                },
                onMonitoredDeviceDisconnected: { [weak self] in
                    self?.handleMonitoredDeviceDisconnected()
                }
            )
        )
        systemMonitor?.start()

        pluginManager.refreshAvailablePlugins()
        pluginManager.selectDescriptorWithoutLoading(pluginManager.preferredInitialPlugin())

        if let initialDevice = virtualReceiver.resolveRealPhysicalOutputDevice(preferredUIDs: preferences.enabledDeviceUIDs) {
            prepareVolumeSession(initialDevice)
        }

        pipeline.setSpatialMode(preferences.spatialMode)
        pipeline.isWideEnvelopmentEnabled = preferences.isWideEnvelopmentEnabled
        pipeline.isCenterFocusEnabled = preferences.isCenterFocusEnabled
        pipeline.setAtmosGainLinear(preferences.atmosGain.linearGain)
        pipeline.setOutputGainLinear(PreferencesStore.linearGain(fromDB: preferences.outputGainDB))
        pipeline.isAutoClipGuardEnabled = preferences.isAutoClipGuardEnabled

        let processes = CoreAudioHelpers.getAllAudioProcesses()
        let activity = currentActivity(from: processes)
        if preferences.isAutoStandbyEnabled && !activity.anyTargetOutputting && preferences.sourceMode != .atmos714 {
            isStandbyActive = true
        }

        reconnectPipeline()
        updateStreamObserverState()
        arbitrateSampleRateIfNeeded(activity: activity)
    }

    func shutdown() {
        blockedVolumeTicket = nil
        volumeWarning?.close()
        cancelAllBackgroundTasks()

        streamObserver.stop()
        systemMonitor?.stop()
        systemMonitor = nil

        signalMonitorController.hide()
        _ = profiles.flush(preferences.saveDeviceProfile)
        let saved = saveOwnedUnit()
        releaseVirtualReceiverIfEngaged()
        let stopped = pipeline.stop()
        pluginWindowController.hide()
        if stopped && pipeline.detachAU() && saved { pluginManager.unloadCurrentPlugin() }
    }

    // MARK: - User Actions

    private func handleMenuWillOpen() {
        pluginManager.refreshAvailablePlugins()
        if pluginManager.stateError == nil, pluginManager.selectedDescriptor == nil, !pluginManager.isExplicitlyNoneSelected {
            pluginManager.selectDescriptorWithoutLoading(pluginManager.preferredInitialPlugin())
        }
        availableBRIRPresets = brirLibrary.scanPresets()
        refreshUI(rebuildSubmenus: true)
    }

    private func handleManualReconnect() {
        if routeBlocked {
            if virtualReceiver.hasUnresolvedRecovery,
               let selected = try? CoreAudioHelpers.getDefaultOutputDeviceInfo(),
               virtualReceiver.canReleaseToSelectedOutput(selected) {
                virtualReceiver.requireOutputChoice()
                virtualReceiver.disengageWithoutRestoringDefault()
            } else if virtualReceiver.hasUnresolvedRecovery {
                recheckPendingRoute()
            }
            if routeBlocked { reconnectPipeline(); return }
        }
        profiles.requestReadRetry()
        failedClock = nil
        pluginManager.refreshAvailablePlugins()
        if pluginManager.selectedDescriptor == nil, !pluginManager.isExplicitlyNoneSelected {
            pluginManager.selectDescriptorWithoutLoading(pluginManager.preferredInitialPlugin())
        }
        availableBRIRPresets = brirLibrary.scanPresets()
        cancelStandbyTimer()
        isStandbyActive = false
        streamObserver.stop()
        reconnectPipeline()
        updateStreamObserverState()
        let activity = currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
        updateStandbySchedule(for: activity)
        arbitrateSampleRateIfNeeded(activity: activity)
    }

    private func openAudioCapturePrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func resetClipCount() {
        pipeline.resetClipCount()
        refreshUI()
    }

    private func toggleBypass() {
        guard case .running = pipeline.state else { return }
        pipeline.isBypassed.toggle()
        refreshUI()
    }

    private func toggleSignalMonitor() {
        signalMonitorController.toggle()
    }

    private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "Launch at Login Unavailable"
            alert.informativeText = "Install AudioStage in /Applications to enable Launch at Login."
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
        refreshUI()
    }

    // Never use a fallback device for a gain write. A profile can lead or trail
    // the live graph while a device switch is being processed.
    private func activeGainUID() -> String? {
        guard !isSystemSleeping, pipeline.gainTransition == nil,
              let uid = activeProfileDeviceUID, !uid.isEmpty,
              let device = pipeline.currentOutputDevice, device.uid == uid else { return nil }
        let controls = OutputControls(id: device.id, uid: uid)
        guard preferences.ownsVolumeSession(controls), virtualReceiver.matchesRoute(controls) else { return nil }
        return uid
    }

    private func liveGainTarget() -> AudioPipelineCoordinator.GainTarget? {
        guard !preferences.needsFirstSignalCheck, blockedVolumeTicket == nil,
              pluginLoadError == nil, let uid = activeGainUID() else { return nil }
        return pipeline.gainTarget(profileUID: uid, session: preferences.volumeSession, gainDB: preferences.outputGainDB)
    }

    private func selectOutputGainDB(_ db: Float) {
        guard activeGainUID() != nil else { return }
        commitOutputGainDB(db)
    }

    private func commitOutputGainDB(_ db: Float) {
        let clamped = PreferencesStore.clampOutputGainDB(db)
        preferences.outputGainDB = clamped
        pipeline.setOutputGainLinear(PreferencesStore.linearGain(fromDB: clamped))
        persistCurrentDeviceProfile()
        refreshUI()
    }

    private func toggleAutoClipGuard() {
        preferences.isAutoClipGuardEnabled.toggle()
        pipeline.isAutoClipGuardEnabled = preferences.isAutoClipGuardEnabled
        refreshUI()
    }

    private func handleAutoClipGuardRequested(_ ticket: UInt64) {
        let current = preferences.isAutoClipGuardEnabled ? liveGainTarget() : nil
        if let db = pipeline.guardedGainDB(for: ticket, current: current) { commitOutputGainDB(db) }
    }

    private func matchDryLevel() {
        guard let target = liveGainTarget() else { return }
        let window = pipeline.beginMatch(for: target)
        window.timer = Task { @MainActor [weak self, weak window] in
            do { try await Task.sleep(for: .milliseconds(3500)) }
            catch { return } // Only the owner closes the window, never a cancelled timer.
            guard let self, let window, !Task.isCancelled, self.pipeline.matchWindow === window else { return }
            if let db = self.pipeline.finishMatch(window, current: self.liveGainTarget()) {
                self.commitOutputGainDB(db)
            } else {
                self.refreshUI()
            }
        }
        refreshUI()
    }

    private func selectSpatialMode(_ mode: SpatialMode) {
        guard confirmedProfileUID() != nil else { return }
        preferences.spatialMode = mode
        pipeline.setSpatialMode(mode)
        reloadActiveBRIRsBatchSmooth()
        persistCurrentDeviceProfile()
        refreshUI()
    }

    private func toggleWideEnvelopment() {
        guard confirmedProfileUID() != nil, preferences.spatialMode.usesSurroundHRTF else { return }
        preferences.isWideEnvelopmentEnabled.toggle()
        pipeline.isWideEnvelopmentEnabled = preferences.isWideEnvelopmentEnabled
        persistCurrentDeviceProfile()
        refreshUI()
    }

    private func toggleCenterFocus() {
        guard confirmedProfileUID() != nil, let preset = availableBRIRPresets.first(where: { $0.filename == preferences.musicBRIRFilename }),
              preset.format.hasCenterChannel,
              preferences.spatialMode != .off
        else {
            return
        }
        preferences.isCenterFocusEnabled.toggle()
        pipeline.isCenterFocusEnabled = preferences.isCenterFocusEnabled
        persistCurrentDeviceProfile()
        refreshUI()
    }

    // MARK: - Per-Device Profile Persistence

    private func invalidateVolumeSession() {
        cancelStandbyTimer()
        atmosClock = nil
        failedClock = nil
        volumeCheckTask?.cancel()
        volumeCheckTask = nil
        blockedVolumeTicket = nil
        volumeWarning?.close()
        preferences.endVolumeSession()
        pipeline.armVolumeCheck(preferences.volumeSession)
        virtualReceiver.beginPhysicalSession()
    }

    private func prepareVolumeSession(_ device: OutputDeviceInfo) {
        guard !routeBlocked, !device.uid.isEmpty, !virtualReceiver.isVirtualReceiverUID(device.uid),
              !device.uid.contains("AudioStage.aggregate") else { return }
        let controls = OutputControls(id: device.id, uid: device.uid)
        guard preferences.isDeviceEnabled(device.uid) else {
            invalidateVolumeSession()
            return
        }
        guard virtualReceiver.matchesRoute(controls) else { return }
        let newSession = !preferences.ownsVolumeSession(controls)
        if newSession { invalidateVolumeSession() }
        preferences.checkFirstTakeover(controls)
        if newSession || (preferences.needsFirstSignalCheck && !pipeline.isIOProcRunning && blockedVolumeTicket == nil) {
            pipeline.armVolumeCheck(preferences.volumeSession)
        }
    }

    private func confirmFirstSignal(_ ticket: UInt64) {
        guard ticket == preferences.volumeSession, preferences.needsFirstSignalCheck else { return }
        volumeCheckTask?.cancel()
        volumeCheckTask = Task { @MainActor [weak self] in
            // Bounded retries for asynchronous device readback; no timeout authorizes output.
            for attempt in 0..<3 {
                if attempt != 0 { try? await Task.sleep(for: .milliseconds(20)) }
                guard let self, !Task.isCancelled, !self.isSystemSleeping,
                      ticket == self.preferences.volumeSession, self.pipeline.isIOProcRunning,
                      let device = self.pipeline.currentOutputDevice else { return }
                let controls = OutputControls(id: device.id, uid: device.uid)
                guard self.preferences.ownsVolumeSession(controls) else { return }
                guard self.virtualReceiver.matchesRoute(controls),
                      self.preferences.verifyVolume(controls, session: ticket),
                      self.virtualReceiver.finishPhysicalCheck(controls),
                      self.preferences.verifyVolume(controls, session: ticket),
                      self.virtualReceiver.matchesRoute(controls) else { continue }
                if self.pipeline.authorizeVolume(ticket) {
                    self.virtualReceiver.enableVerifiedMirror()
                    self.preferences.finishVolumeSessionCheck(ticket)
                    self.scheduleStandbyAfterVolumeCheck()
                }
                return
            }
            guard let self, !Task.isCancelled, ticket == self.preferences.volumeSession else { return }
            // Keep the muting Tap alive. Tearing it down can expose native playback.
            self.blockedVolumeTicket = ticket
            self.showVolumeWarning()
            self.refreshUI(rebuildSubmenus: false)
        }
    }

    func confirmedProfileUID(sameInstance: Bool = true) -> String? {
        guard !isSystemSleeping, let uid = activeProfileDeviceUID,
              let device = pipeline.currentOutputDevice,
              profiles.accepts(uid: uid, managerUID: pluginManager.activeDeviceUID,
                               outputUID: device.uid, sameInstance: sameInstance) else { return nil }
        let controls = OutputControls(id: device.id, uid: uid)
        guard preferences.ownsVolumeSession(controls), virtualReceiver.matchesRoute(controls) else { return nil }
        return uid
    }

    private func prepareProfileWhileStopped(_ device: OutputDeviceInfo?) -> Bool {
        guard pipeline.canConfigureWhileStopped else { return false }
        beginStoppedAUChange()
        let target = device.flatMap { preferences.isDeviceEnabled($0.uid) ? $0 : nil }
        if target?.uid != activeProfileDeviceUID {
            roomSelection.cancel()
            pluginWindowController.hide()
            pluginWindowController.invalidateLoadedUnit()
        }
        if let target {
            let controls = OutputControls(id: target.id, uid: target.uid)
            guard preferences.ownsVolumeSession(controls), virtualReceiver.matchesRoute(controls) else {
                pluginLoadError = "Output changed. Reconnect to retry."
                return false
            }
        }
        return activateStoppedProfile(target)
    }

    func applyActiveSettings() {
        pipeline.setSpatialMode(preferences.spatialMode)
        pipeline.isWideEnvelopmentEnabled = preferences.isWideEnvelopmentEnabled
        pipeline.isCenterFocusEnabled = preferences.isCenterFocusEnabled
        pipeline.setAtmosGainLinear(preferences.atmosGain.linearGain)
        pipeline.setOutputGainLinear(PreferencesStore.linearGain(fromDB: preferences.outputGainDB))
    }

    func invalidateWindow(hide: Bool) {
        if hide { pluginWindowController.hide() }
        pluginWindowController.invalidateLoadedUnit()
    }

    func presentUnit(_ unit: any AUHostUnit, name: String, open: Bool) {
        guard let native = unit as? AUAudioUnit else { return }
        if open { pluginWindowController.show(for: native, title: name) }
        else { pluginWindowController.refreshIfVisible(for: native, title: name) }
    }

    func refreshAUUI() { refreshUI() }
}

extension AURequestHost {
    func persistCurrentDeviceProfile() {
        guard let uid = confirmedProfileUID(sameInstance: true) else { return }
        let profile = preferences.currentSettingsProfile(selectedPluginID: pluginManager.requestedPluginID)
        if !profiles.save(profile, for: uid, write: preferences.saveDeviceProfile) { refreshAUUI() }
    }

    /// An unreadable pending restore has no owner to save. It may be abandoned for None,
    /// unlike a failed write, which must keep the original instance and UID alive.
    func saveOwnedUnit() -> Bool {
        ProfileHandoff.saveOwnedUnit(uid: pluginManager.activeDeviceUID, stateError: pluginManager.stateError,
                                     dirty: pluginManager.hasUnsavedState) {
            pluginManager.saveCurrentStateNow() && !pluginManager.hasUnsavedState
        }
    }

    private func canReplacePlugin() -> Bool {
        guard profiles.flush(preferences.saveDeviceProfile), saveOwnedUnit() else {
            refreshAUUI()
            return false
        }
        return true
    }

    func beginStoppedAUChange() {
        activeLoadTask?.cancel()
        activeLoadTask = nil
        pipeline.requireAU(true)
        pipeline.stoppedAU(nil, owner: nil)
    }

    func activateStoppedProfile(_ target: OutputDeviceInfo?) -> Bool {
        let ready = profiles.activate(target?.uid, stopped: pipeline.canConfigureWhileStopped,
            read: preferences.readDeviceProfile, write: preferences.saveDeviceProfile,
            bind: { uid in
                guard self.saveOwnedUnit() else { return false }
                // Never restore B into A's format and then save it back while reclocking.
                if let target, uid != self.pluginManager.activeDeviceUID,
                   let unit = self.pluginManager.audioUnit,
                   !ProfileHandoff.canReuseUnit(allocated: unit.renderResourcesAllocated,
                       currentRate: self.pluginManager.currentSampleRate, targetRate: target.sampleRate) {
                    guard self.pipeline.isAUDetached, self.pluginManager.unloadInstanceKeepingSelection() else { return false }
                }
                return self.pluginManager.setActiveDeviceUID(uid)
            },
            apply: applyDeviceProfileWhileStopped,
            initial: { self.preferences.currentSettingsProfile(selectedPluginID: self.pluginManager.requestedPluginID) })
        guard let target, profiles.activeUID == target.uid, pluginManager.activeDeviceUID == target.uid,
              !pluginManager.hasUnsavedState || saveOwnedUnit(), pipeline.isAUDetached,
              pluginManager.alignStoppedSelection() else { return false }
        if pluginManager.requiresPlugin && pluginManager.requestedDescriptor == nil {
            pluginLoadError = "Selected Audio Unit unavailable. Reconnect or choose None."
            return false
        }
        // A failed initial profile write still leaves a pending AU restore. Do not expose the old unit.
        return pluginManager.applyPendingDeviceStateIfNeeded() && ready
    }

    private func applyDeviceProfileWhileStopped(_ profile: DeviceAudioProfile) -> Bool {
        guard pipeline.canConfigureWhileStopped, pipeline.isAUDetached else { return false }
        if let id = profile.selectedPluginID { pluginManager.rememberRequest(id) }
        preferences.applyDeviceProfileToActivePreferences(profile)
        applyActiveSettings()
        return true
    }

    func syncStoppedAU(ready: Bool, rate: Double) {
        pipeline.requireAU(ProfileHandoff.requiresAU(ready: ready, selected: pluginManager.requiresPlugin,
                                                     stateError: pluginManager.stateError))
        if ready, pluginManager.audioUnit != nil {
            do {
                let updatedBlock = try pluginManager.updateSampleRate(rate)
                pipeline.stoppedAU(updatedBlock, owner: pluginManager.audioUnit)
            } catch {
                pipeline.stoppedAU(nil, owner: nil)
                pluginLoadError = error.localizedDescription
            }
        }
    }
}

extension AppController {
    // MARK: - BRIR Actions (Independent Music & Atmos 7.1.4 Engines)

    private func selectMusicBRIR(filename: String?) {
        guard confirmedProfileUID() != nil else { return }
        preferences.musicBRIRFilename = filename
        brirLoadError = nil

        // An uncommitted candidate must not change the saved layout.
        persistCurrentDeviceProfile()
        reloadActiveBRIRsBatchSmooth()
    }

    private func selectAtmosBRIR(filename: String?) {
        guard confirmedProfileUID() != nil else { return }
        preferences.atmosBRIRFilename = filename
        brirLoadError = nil
        persistCurrentDeviceProfile()
        reloadActiveBRIRsBatchSmooth()
    }

    private func selectMusicBRIRRoomTail(_ tail: BRIRRoomTail) {
        guard confirmedProfileUID() != nil, preferences.musicBRIRRoomTail != tail else { return }
        preferences.musicBRIRRoomTail = tail
        persistCurrentDeviceProfile()
        if preferences.musicBRIRFilename != nil {
            reloadActiveBRIRsBatchSmooth()
        } else {
            refreshUI()
        }
    }

    private func selectAtmosBRIRRoomTail(_ tail: BRIRRoomTail) {
        guard confirmedProfileUID() != nil, preferences.atmosBRIRRoomTail != tail else { return }
        preferences.atmosBRIRRoomTail = tail
        persistCurrentDeviceProfile()
        if preferences.sourceMode == .atmos714 && preferences.atmosBRIRFilename != nil {
            reloadActiveBRIRsBatchSmooth()
        } else {
            refreshUI()
        }
    }

    private func toggleBRIRAutoLevel() {
        preferences.isBRIRAutoLevelEnabled.toggle()
        reloadActiveBRIRsBatchSmooth()
    }

    private func reloadActiveBRIRsBatchSmooth() {
        pipeline.invalidateGainIntent()
        brirLoadError = nil
        guard pipeline.isIOProcRunning else {
            roomSelection.cancel()
            pipeline.setSpatialMode(preferences.spatialMode)
            refreshUI()
            return
        }
        let revision = pipeline.routeRevision
        roomSelection.submit { [weak self] in
            guard let self, self.pipeline.routeRevision == revision, self.pipeline.isIOProcRunning,
                  let rate = self.pipeline.currentOutputDevice?.sampleRate else { return }
            let request = self.roomRequest(rate: rate)
            let library = self.brirLibrary
            do {
                let pair = try await Task.detached(priority: .userInitiated) {
                    try request.build(library)
                }.value
                guard !Task.isCancelled, self.pipeline.routeRevision == revision else { return }
                let preset = request.updateMusic ? pair.music?.preset : self.pipeline.activeMusicBRIRPreset
                let mode = RoomSelection.mode(self.preferences.spatialMode,
                    hasSurround: preset?.format.hasSurroundChannels ?? true)
                await self.pipeline.setBRIREnginesBatchSmooth(
                    music: pair.music, updateMusic: request.updateMusic,
                    atmos: pair.atmos, updateAtmos: request.updateAtmos,
                    updatedSpatialMode: mode == self.pipeline.requestedSpatialMode ? nil : mode)
                guard !Task.isCancelled, self.pipeline.routeRevision == revision else { return }
                let remaining = self.roomRequest(rate: rate)
                if remaining.updateMusic || remaining.updateAtmos || self.pipeline.requestedSpatialMode != mode {
                    self.brirLoadError = "Room switch incomplete · Retry"
                } else if mode != self.preferences.spatialMode {
                    self.preferences.spatialMode = mode
                    self.persistCurrentDeviceProfile()
                }
            } catch {
                guard !Task.isCancelled, self.pipeline.routeRevision == revision else { return }
                self.brirLoadError = error.localizedDescription
            }
            self.refreshUI()
        }
    }

    private func roomRequest(rate: Double) -> RoomRequest {
        func resolved(_ name: String?) -> String? {
            BRIRLibrary.resolvedName(name) { candidate in
                FileManager.default.fileExists(atPath: brirLibrary.directoryURL.appendingPathComponent(candidate).path)
            }
        }
        let music = resolved(preferences.musicBRIRFilename)
        let atmos = preferences.sourceMode == .atmos714 ? resolved(preferences.atmosBRIRFilename) : nil
        let mTail = preferences.musicBRIRRoomTail, aTail = preferences.atmosBRIRRoomTail
        let auto = preferences.isBRIRAutoLevelEnabled
        return RoomRequest(rate: rate, autoLevel: auto, music: music, atmos: atmos,
            musicTail: mTail, atmosTail: aTail,
            updateMusic: !pipeline.matchesMusicBRIR(filename: music, sampleRate: rate, roomTail: mTail, autoLevel: auto),
            updateAtmos: !pipeline.matchesAtmosBRIR(filename: atmos, sampleRate: rate, roomTail: aTail, autoLevel: auto))
    }

    private func importBRIRFile() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Import BRIR"
        panel.message = "Select a 4ch, 7ch, 14ch HeSuVi, or 22ch Atmos 7.1.4 WAV, AIFF, or CAF impulse response."
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.wav, .aiff, UTType(filenameExtension: "caf") ?? .audio]

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let imported = try brirLibrary.importBRIR(from: url)
            availableBRIRPresets = brirLibrary.scanPresets()
            if preferences.sourceMode == .atmos714 && imported.format.hasSurroundChannels {
                selectAtmosBRIR(filename: imported.filename)
            } else {
                selectMusicBRIR(filename: imported.filename)
            }
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Unable to Import BRIR"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    private func openBRIRFolder() {
        brirLibrary.ensureDirectoryExists()
        NSWorkspace.shared.open(brirLibrary.directoryURL)
    }


    /// Synchronously builds and installs active Music (and Atmos when in 7.1.4 mode) BRIR engines
    /// while the IOProc is stopped (~3–6 ms, overlapping cleanly with DAC sample-rate re-clocking).
    /// Note: Even when Music and Atmos share the same BRIR file, they receive distinct `MIMOConvolverEngine`
    /// instances so mixed-playlist Stereo <-> Atmos crossfades never double-advance FDL state.
    @discardableResult
    private func prepareActiveBRIRsWhileStopped(sampleRate: Double) -> Bool {
        guard pipeline.canConfigureWhileStopped else { return false }
        roomSelection.cancel()
        brirLoadError = nil
        let request = roomRequest(rate: sampleRate)
        do {
            let pair = try request.build(brirLibrary)
            if request.updateMusic { pipeline.setMusicBRIREngineWhileStopped(pair.music) }
            if request.updateAtmos { pipeline.setAtmosBRIREngineWhileStopped(pair.atmos) }
            installedRoomUID = activeProfileDeviceUID
            let mode = RoomSelection.mode(preferences.spatialMode,
                hasSurround: pipeline.activeMusicBRIRPreset?.format.hasSurroundChannels ?? true)
            if mode != pipeline.requestedSpatialMode { pipeline.setSpatialMode(mode) }
            return true
        } catch {
            brirLoadError = error.localizedDescription
            return installedRoomUID != nil && installedRoomUID == activeProfileDeviceUID &&
                pipeline.canKeepRooms(for: request, mode: preferences.spatialMode)
        }
    }

    // MARK: - Source Actions

    private func selectAllSystemAudio() {
        guard preferences.sourceMode != .allSystemAudio else { return }
        preferences.sourceMode = .allSystemAudio
        cancelStandbyTimer()
        isStandbyActive = false
        updateStreamObserverState()
        applyAtmosPolicy(allowSmoothReconnect: false)
        scheduleSmoothSourceTransition(restoreVirtualFirst: true)
    }

    private func selectAtmos714() {
        guard virtualReceiver.isVirtualReceiverAvailable else { return }
        let alreadyRunningAtmos = (preferences.sourceMode == .atmos714)
            && pipeline.isAtmos714Active
            && virtualReceiver.isEngaged
            && !isStandbyActive
        guard !alreadyRunningAtmos else { return }
        preferences.sourceMode = .atmos714
        cancelStandbyTimer()
        isStandbyActive = false
        updateStreamObserverState()
        applyAtmosPolicy(allowSmoothReconnect: false)
        scheduleSmoothSourceTransition(restoreVirtualFirst: false)
    }

    private func toggleExcludeCalls() {
        preferences.isExcludeCallsEnabled.toggle()
        if preferences.sourceMode == .allSystemAudio {
            scheduleSmoothReconnect(preserveTapIfPossible: false, waitForSignalOnFadeIn: false)
        } else {
            refreshUI()
        }
    }

    private func toggleSelectedApp(_ bundleID: String) {
        var updated = preferences.selectedAppBundleIDs
        let wasAtmos714 = (preferences.sourceMode == .atmos714)
        if preferences.sourceMode != .selectedApps {
            preferences.sourceMode = .selectedApps
            updated = [bundleID]
        } else {
            if updated.contains(bundleID) {
                updated.remove(bundleID)
            } else {
                updated.insert(bundleID)
            }
        }
        preferences.selectedAppBundleIDs = updated
        cancelStandbyTimer()
        isStandbyActive = false
        updateStreamObserverState()
        applyAtmosPolicy(allowSmoothReconnect: false)
        scheduleSmoothSourceTransition(restoreVirtualFirst: wasAtmos714)
    }

    private func showVolumeWarning() {
        guard let ticket = blockedVolumeTicket else { return }
        // Let the first-signal task or menu tracking unwind. Never enter a nested run loop.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.blockedVolumeTicket == ticket,
                  ticket == self.preferences.volumeSession, let device = self.pipeline.currentOutputDevice,
                  self.pipeline.isIOProcRunning, !self.isSystemSleeping else { return }
            if let existing = self.volumeWarning { existing.present(); return }
            let controls = OutputControls(id: device.id, uid: device.uid)
            // Use the session snapshot for display. No synchronous HAL query on window creation.
            guard self.preferences.ownsVolumeSession(controls) else { return }
            let panel = VolumeWarningPanel(deviceName: device.name) { [weak self] allow in
                guard let self else { return }
                self.volumeWarning = nil
                if allow { self.allowUnverifiedOutput(ticket: ticket, device: device) }
            }
            self.volumeWarning = panel
            panel.present()
        }
    }

    private func allowUnverifiedOutput(ticket: UInt64, device: OutputDeviceInfo) {
        let controls = OutputControls(id: device.id, uid: device.uid)
        guard blockedVolumeTicket == ticket, preferences.volumeSession == ticket,
              !isSystemSleeping, pipeline.isIOProcRunning,
              pipeline.currentOutputDevice?.id == device.id, pipeline.currentOutputDevice?.uid == device.uid,
              !routeBlocked, preferences.ownsVolumeSession(controls), virtualReceiver.allowsExplicitOutput(controls),
              pipeline.authorizeVolume(ticket) else { return }
        // This is not a verified hardware level. Do not enable upward mirroring or persist consent.
        preferences.finishVolumeSessionCheck(ticket, explicitlyAllowed: true)
        blockedVolumeTicket = nil
        scheduleStandbyAfterVolumeCheck()
        refreshUI()
    }

    private func toggleDeviceTakeover() {
        guard let device = currentRealOutputDeviceOrFetch() else { return }
        let nowEnabled = !preferences.isDeviceEnabled(device.uid)
        preferences.setDeviceEnabled(nowEnabled, for: device.uid)
        if nowEnabled { prepareVolumeSession(device) } else { invalidateVolumeSession() }
        if !nowEnabled {
            activeLoadTask?.cancel()
            pipeline.isBypassed = false
        }
        cancelStandbyTimer()
        isStandbyActive = false
        scheduleSmoothReconnect(
            preserveTapIfPossible: false,
            waitForSignalOnFadeIn: false,
            restoreVirtualOnStop: !nowEnabled
        )
    }

    private func toggleAutoSampleRate() {
        guard preferences.sourceMode != .atmos714 else { return }
        preferences.isAutoSampleRateEnabled.toggle()
        updateStreamObserverState()
        if preferences.isAutoSampleRateEnabled {
            let activity = currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
            arbitrateSampleRateIfNeeded(activity: activity)
        }
        refreshUI()
    }

    private func selectAtmosMode(_ mode: AtmosMode) {
        guard preferences.atmosMode != mode else { return }
        preferences.atmosMode = mode
        updateStreamObserverState()
        applyAtmosPolicy(allowSmoothReconnect: true)
        refreshUI()
    }

    private func selectAtmosGain(_ preset: AtmosGainPreset) {
        guard confirmedProfileUID() != nil, preferences.atmosGain != preset else { return }
        preferences.atmosGain = preset
        pipeline.setAtmosGainLinear(preset.linearGain)
        persistCurrentDeviceProfile()
        refreshUI()
    }

    private func toggleAutoStandby() {
        preferences.isAutoStandbyEnabled.toggle()
        if !preferences.isAutoStandbyEnabled {
            cancelStandbyTimer()
            if isStandbyActive {
                isStandbyActive = false
                scheduleSmoothReconnect(preserveTapIfPossible: false, waitForSignalOnFadeIn: false)
                return
            }
        } else {
            let activity = currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
            updateStandbySchedule(for: activity)
        }
        refreshUI()
    }

    private func openPluginWindow() {
        guard confirmedProfileUID() != nil, let descriptor = pluginManager.requestedDescriptor,
              pluginManager.stateError == nil || pluginManager.hasUnsavedState else { return }
        if descriptor == pluginManager.selectedDescriptor, let unit = pluginManager.audioUnit, !pipeline.isAUDetached {
            presentUnit(unit, name: descriptor.name, open: true)
            return
        }
        loadPlugin(descriptor, openWindowOnReady: true)
    }
}

extension AURequestHost {
    private func isCurrentPlugin(_ uid: String, _ unit: (any AUHostUnit)?) -> Bool {
        !Task.isCancelled && uid == confirmedProfileUID(sameInstance: pluginManager.audioUnit === unit)
    }

    // Record the intent before yielding. A stopped handoff can then cancel the operation
    // without reverting to the outgoing descriptor or silently choosing None.
    private func beginPluginChange(selection: String?) -> Bool {
        guard canReplacePlugin() else { return false }
        pipeline.requireAU(true)
        activeLoadTask?.cancel()
        activeLoadTask = nil
        pluginLoadError = nil
        if let selection {
            pluginManager.rememberRequest(selection)
            persistCurrentDeviceProfile()
        }
        return true
    }

    private func reportSwapFailure() {
        pluginLoadError = "Could not switch Audio Units. Select again or reconnect."
        refreshAUUI()
    }

    func selectNonePlugin() {
        guard let uid = confirmedProfileUID(sameInstance: true),
              beginPluginChange(selection: AUStateStore.nonePluginSentinel) else { return }
        let unit = pluginManager.audioUnit
        invalidateWindow(hide: true)
        activeLoadTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer { if !Task.isCancelled { self.activeLoadTask = nil } }
            guard self.isCurrentPlugin(uid, unit) else { return }
            let detached = await self.pipeline.swapAU(nil, ifCurrent: { self.isCurrentPlugin(uid, unit) })
            guard self.isCurrentPlugin(uid, unit) else { return }
            guard detached, self.pipeline.isAUDetached, self.pluginManager.selectNonePlugin() else {
                self.reportSwapFailure()
                return
            }
            self.pipeline.requireAU(false)
            self.refreshAUUI()
        }
    }

    func selectPlugin(at index: Int) {
        guard confirmedProfileUID(sameInstance: true) != nil, pluginManager.availablePlugins.indices.contains(index) else { return }
        let descriptor = pluginManager.availablePlugins[index]
        if descriptor == pluginManager.selectedDescriptor, pluginManager.audioUnit != nil,
           descriptor.id == pluginManager.requestedPluginID, !pipeline.isAUDetached,
           activeLoadTask == nil, pluginLoadError == nil, pluginManager.stateError == nil { return }
        if canHostPluginNow {
            loadPlugin(descriptor, openWindowOnReady: false, selecting: true)
        } else {
            guard beginPluginChange(selection: descriptor.id) else { return }
            guard pipeline.detachAU(), pluginManager.unloadInstanceKeepingSelection() else {
                reportSwapFailure()
                return
            }
            invalidateWindow(hide: false)
            pluginManager.selectDescriptorWithoutLoading(descriptor)
            refreshAUUI()
        }
    }
}

extension AppController {
    // MARK: - Apple Music Format, Atmos & Smart Sample Rate Arbitration

    private func handleDetectedTrackFormat(_ track: AppleMusicTrackFormat, forceReconnect: Bool = false) {
        guard !isSystemSleeping else { return }
        currentTrackFormat = track
        trackRateRevision = sourceRevision

        let processes = CoreAudioHelpers.getAllAudioProcesses()
        let activity = currentActivity(from: processes)

        if AudioSourceCatalog.includesAppleMusic(
            sourceMode: preferences.sourceMode,
            selectedBundleIDs: preferences.selectedAppBundleIDs
        ) {
            cancelStandbyTimer()
            if isStandbyActive {
                isStandbyActive = false
            }
        }

        let atmosFullChanged = updateAtmosStateFlags(activity: activity)

        if preferences.isAutoSampleRateEnabled,
           AudioSourceCatalog.includesAppleMusic(
               sourceMode: preferences.sourceMode,
               selectedBundleIDs: preferences.selectedAppBundleIDs
           )
        {
            scheduleSampleRateSwitch(
                targetRate: track.sampleRate,
                forceReconnectIfSameRate: forceReconnect || atmosFullChanged
            )
            return
        }

        if forceReconnect || atmosFullChanged || shouldWakeIntoRunning() {
            scheduleSmoothReconnect(preserveTapIfPossible: true, waitForSignalOnFadeIn: true)
        } else {
            refreshUI()
        }
    }

    /// Arbitrates hardware sample rate between Apple Music lossless exact rate and general 96 -> 48 kHz ladder.
    /// Works identically in Stereo Capture modes AND in `Atmos 7.1.4` mode (syncing both DAC and BlackHole 16ch).
    @discardableResult
    private func arbitrateSampleRateIfNeeded(
        activity: (anyTargetOutputting: Bool, musicOutputting: Bool, otherMediaOutputting: Bool),
        forceReconnectIfSameRate: Bool = false
    ) -> Bool {
        guard preferences.isAutoSampleRateEnabled, !isSystemSleeping else { return false }

        if activity.musicOutputting,
           AudioSourceCatalog.includesAppleMusic(
               sourceMode: preferences.sourceMode,
               selectedBundleIDs: preferences.selectedAppBundleIDs
           )
        {
            if trackRateRevision == sourceRevision, let track = currentTrackFormat {
                scheduleSampleRateSwitch(
                    targetRate: track.sampleRate,
                    forceReconnectIfSameRate: forceReconnectIfSameRate
                )
                return true
            }
            return false
        }

        if !activity.musicOutputting && activity.otherMediaOutputting {
            scheduleSampleRateSwitch(
                targetRate: Self.generalTargetSampleRate,
                forceReconnectIfSameRate: forceReconnectIfSameRate
            )
            return true
        }

        return false
    }

    private func scheduleSampleRateSwitch(targetRate: Double, forceReconnectIfSameRate: Bool = false) {
        enqueueRoute(.init(rate: targetRate, force: forceReconnectIfSameRate))
    }

    private func enqueueRoute(_ request: RouteTransactions.Request) {
        if request.force { pipeline.gainTransition = UUID() }
        routes.submit(request) { [weak self] next in await self?.applyRoute(next) }
    }

    private func prepareAtmosClock(_ device: OutputDeviceInfo, _ receiver: VirtualReceiverDevice,
                                   revision: UInt64) async {
        guard preferences.sourceMode == .atmos714, revision == sourceRevision else { return }
        let key = AtmosClock(device, receiver, session: preferences.volumeSession)
        guard failedClock != key else { return }
        let route = pipeline.routeRevision
        func stillCurrent() -> Bool {
            guard !isSystemSleeping, pipeline.canConfigureWhileStopped, pipeline.routeRevision == route,
                  revision == sourceRevision, preferences.sourceMode == .atmos714,
                  !routeBlocked, preferences.volumeSession == key.session, preferences.isDeviceEnabled(device.uid),
                  virtualReceiver.allowsClockChange(OutputControls(id: device.id, uid: device.uid), receiver: receiver),
                  let output = try? CoreAudioHelpers.getDefaultOutputDeviceID(),
                  output == (virtualReceiver.isEngaged ? receiver.id : device.id),
                  let active = virtualReceiver.resolveRealPhysicalOutputDevice(preferredUIDs: preferences.enabledDeviceUIDs),
                  active.id == device.id, active.uid == device.uid else { return false }
            return true
        }
        let actual = await key.negotiate(entry: atmosClock != key, current: stillCurrent,
                                         read: { try CoreAudioHelpers.getOutputDeviceInfo(for: $0) },
                                         write: { output, rate in
            try await self.sampleRateController.switchSampleRate(device: output, to: rate)
        })
        guard !Task.isCancelled, sourceRevision == revision, key.session == preferences.volumeSession,
              route == pipeline.routeRevision else { return }
        if actual != nil && stillCurrent() { atmosClock = key; failedClock = nil }
        else { failedClock = key }
    }

    private func applyRoute(_ request: RouteTransactions.Request) async {
        guard !isSystemSleeping, !Task.isCancelled, !routeBlocked else { return }
        let device = virtualReceiver.resolveRealPhysicalOutputDevice(preferredUIDs: preferences.enabledDeviceUIDs)
        guard virtualReceiver.validateHandoff(device) else { invalidateVolumeSession(); refreshUI(); return }
        let desired = resolveDesiredStartMode(processes: CoreAudioHelpers.getAllAudioProcesses(), realDevice: device)
        let plan = RoutePlan(request: request, device: device,
                             enabled: preferences.isAutoSampleRateEnabled && (device.map { preferences.isDeviceEnabled($0.uid) } ?? false),
                             desired: desired, pipeline: pipeline)
        guard plan.reconnect else { refreshUI(); return }
        cancelStandbyTimer()
        let ticket = UUID()
        pipeline.gainTransition = ticket
        let revision = sourceRevision
        if case .runningAtmos714 = desired { switchingTicket = ticket }
        else if plan.hardwareRate != nil { switchingTicket = ticket }
        defer {
            if pipeline.gainTransition == ticket { pipeline.gainTransition = nil }
            if switchingTicket == ticket { switchingTicket = nil }
            if pendingDeviceCheck && !isSystemSleeping && !isSwitchingSampleRate && !Task.isCancelled {
                pendingDeviceCheck = false
                handleDeviceListChanged()
                handleDefaultOutputDeviceChanged()
                handleOutputSampleRateChanged()
            }
        }
        let finished = await pipeline.transition(preserveTap: plan.reuse, prepare: {
            guard revision == self.sourceRevision else { return }
            if request.restore { self.releaseVirtualReceiverIfEngaged() }
            guard !self.routeBlocked else { return }
            if case .runningAtmos714(let physical, let receiver) = desired {
                await self.prepareAtmosClock(physical, receiver, revision: revision)
                return
            }
            guard let device, let rate = plan.hardwareRate, self.preferences.isAutoSampleRateEnabled,
                  self.preferences.isDeviceEnabled(device.uid),
                  self.virtualReceiver.matchesRoute(OutputControls(id: device.id, uid: device.uid)) else { return }
            // The final reconnect reads HAL again; never publish a guessed format on failure.
            _ = try? await self.sampleRateController.switchSampleRate(device: device, to: rate) {
                guard plan.reuse, self.pipeline.canConfigureWhileStopped else { return }
                self.prepareActiveBRIRsWhileStopped(sampleRate: rate)
                self.pipeline.updateSurroundSampleRateInPlace(rate)
            }
        }, finish: {
            guard !self.isSystemSleeping else { return }
            // A newer source change already queued its own transition and restore policy.
            guard revision == self.sourceRevision else { return }
            self.reconnectPipeline(preserveTapIfPossible: plan.reuse, waitForSignalOnFadeIn: request.waitForSignal,
                                   afterClockTransaction: self.switchingTicket == ticket && self.preferences.sourceMode == .atmos714)
            if request.sourceChange {
                let activity = self.currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
                self.arbitrateSampleRateIfNeeded(activity: activity)
            }
        })
        if !finished, !Task.isCancelled, case .error = pipeline.state { releaseVirtualReceiverIfEngaged(); refreshUI() }
    }

    @discardableResult
    private func updateAtmosStateFlags(
        activity: (anyTargetOutputting: Bool, musicOutputting: Bool, otherMediaOutputting: Bool)
    ) -> Bool {
        // In Atmos 7.1.4 virtual receiver mode: never passthrough/suppress!
        // Instead, feed the live Apple Music Atmos track hint into the RT auto Stereo <-> Multichannel router.
        if preferences.sourceMode == .atmos714 {
            let changed = isAtmosFullPassthroughActive
            isAtmosFullPassthroughActive = false
            isAtmosEQOnlyActive = false
            pipeline.setSpatialSuppressedForAtmos(false)
            let atmosHint = (currentTrackFormat?.isAtmos == true)
                && (activity.musicOutputting || !activity.otherMediaOutputting)
            pipeline.isAtmosTrackHintActive = atmosHint
            return changed
        }

        pipeline.isAtmosTrackHintActive = false

        let musicInScope = AudioSourceCatalog.includesAppleMusic(
            sourceMode: preferences.sourceMode,
            selectedBundleIDs: preferences.selectedAppBundleIDs
        )
        let isTrackAtmos = musicInScope && (currentTrackFormat?.isAtmos == true)
        let atmosAppliesNow = isTrackAtmos && (activity.musicOutputting || !activity.otherMediaOutputting)

        let previousFullPassthrough = isAtmosFullPassthroughActive

        switch preferences.atmosMode {
        case .eqOnly:
            isAtmosFullPassthroughActive = false
            isAtmosEQOnlyActive = atmosAppliesNow
            pipeline.setSpatialSuppressedForAtmos(atmosAppliesNow)

        case .fullPassthrough:
            isAtmosEQOnlyActive = false
            pipeline.setSpatialSuppressedForAtmos(false)
            isAtmosFullPassthroughActive = atmosAppliesNow
            if atmosAppliesNow {
                pipeline.isBypassed = false
            }

        case .fullProcessing:
            isAtmosEQOnlyActive = false
            isAtmosFullPassthroughActive = false
            pipeline.setSpatialSuppressedForAtmos(false)
        }

        return isAtmosFullPassthroughActive != previousFullPassthrough
    }

    private func applyAtmosPolicy(allowSmoothReconnect: Bool) {
        let activity = currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
        let fullPassthroughChanged = updateAtmosStateFlags(activity: activity)
        if allowSmoothReconnect && fullPassthroughChanged {
            scheduleSmoothReconnect(preserveTapIfPossible: false, waitForSignalOnFadeIn: false)
        }
    }

    private func updateStreamObserverState() {
        guard !isSystemSleeping else {
            streamObserver.stop()
            return
        }
        let musicInScope = AudioSourceCatalog.includesAppleMusic(
            sourceMode: preferences.sourceMode,
            selectedBundleIDs: preferences.selectedAppBundleIDs
        )
        // Keep format hints for channel routing even when track-driven clock changes are off.
        let needsAtmosDetection = (preferences.sourceMode == .atmos714) || (preferences.atmosMode != .fullProcessing)
        let shouldObserve = isMusicAppRunning()
            && musicInScope
            && (preferences.isAutoSampleRateEnabled || needsAtmosDetection)

        if shouldObserve {
            streamObserver.start()
        } else {
            streamObserver.stop()
        }
    }

    private func isMusicAppRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == AudioSourceCatalog.appleMusicBundleID
        }
    }

    // MARK: - Audio Activity & Auto Standby

    private func handleAudioActivityChanged(becameActive: Bool) {
        guard !isSystemSleeping else { return }
        let processes = CoreAudioHelpers.getAllAudioProcesses()
        let activity = currentActivity(from: processes)

        let fullPassthroughChanged = updateAtmosStateFlags(activity: activity)
        updateStandbySchedule(for: activity)

        if activity.anyTargetOutputting {
            var wokeFromStandby = false
            if isStandbyActive {
                isStandbyActive = false
                wokeFromStandby = true
            }

            let scheduled = arbitrateSampleRateIfNeeded(
                activity: activity,
                forceReconnectIfSameRate: wokeFromStandby || fullPassthroughChanged
            )
            if !scheduled {
                if wokeFromStandby || fullPassthroughChanged {
                    reconnectPipeline(preserveTapIfPossible: false, waitForSignalOnFadeIn: true)
                } else {
                    refreshUI()
                }
            }
        } else if fullPassthroughChanged {
            scheduleSmoothReconnect(preserveTapIfPossible: false, waitForSignalOnFadeIn: false)
        } else {
            refreshUI()
        }
    }

    private func scheduleStandbyAfterVolumeCheck() {
        guard preferences.isAutoStandbyEnabled, !isSystemSleeping else { return }
        updateStandbySchedule(for: currentActivity(from: CoreAudioHelpers.getAllAudioProcesses()))
    }

    private func canEnterStandby(volumeSession: UInt64) -> Bool {
        guard !isSystemSleeping, preferences.isAutoStandbyEnabled,
              preferences.volumeSession == volumeSession, !preferences.needsFirstSignalCheck,
              blockedVolumeTicket == nil, let device = pipeline.currentOutputDevice else { return false }
        let controls = OutputControls(id: device.id, uid: device.uid)
        return preferences.ownsVolumeSession(controls) && virtualReceiver.matchesRoute(controls)
            && !currentActivity(from: CoreAudioHelpers.getAllAudioProcesses()).anyTargetOutputting
    }

    private func updateStandbySchedule(
        for activity: (anyTargetOutputting: Bool, musicOutputting: Bool, otherMediaOutputting: Bool)
    ) {
        guard preferences.isAutoStandbyEnabled, !isSystemSleeping else {
            cancelStandbyTimer()
            return
        }

        // Until first-signal approval the muting Tap may be the only protection.
        if activity.anyTargetOutputting || preferences.needsFirstSignalCheck || blockedVolumeTicket != nil {
            cancelStandbyTimer()
            return
        }

        guard case .running = pipeline.state else { return }
        guard standbyTimerTask == nil else { return }

        let deadlineRevision = pipeline.routeRevision
        let volumeSession = preferences.volumeSession
        standbyTimerTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(Self.standbyTimeoutSeconds))
            } catch {
                return
            }
            guard let self, !Task.isCancelled, !self.isSystemSleeping, self.preferences.isAutoStandbyEnabled else {
                return
            }
            defer { if !Task.isCancelled { self.standbyTimerTask = nil } }
            guard self.pipeline.isIOProcRunning else { return }
            let finished = await self.pipeline.transitionToStandby(
                expectedRevision: deadlineRevision, volumeSession: volumeSession,
                ifEligible: { self.canEnterStandby(volumeSession: volumeSession) }
            ) {
                guard !self.isSystemSleeping else { return }
                let latest = self.currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
                self.isStandbyActive = !Task.isCancelled && self.preferences.isAutoStandbyEnabled && !latest.anyTargetOutputting
                self.reconnectPipeline()
            }
            if !finished, !Task.isCancelled, case .error = self.pipeline.state {
                self.releaseVirtualReceiverIfEngaged()
                self.refreshUI()
            }
        }
    }

    private func cancelStandbyTimer() {
        standbyTimerTask?.cancel()
        standbyTimerTask = nil
    }

    // MARK: - System Event Handlers

    private var routeBlocked: Bool { virtualReceiver.requiresOutputChoice || virtualReceiver.hasUnresolvedRecovery }

    private func observeExternalOutput(_ device: OutputDeviceInfo) {
        guard !virtualReceiver.isVirtualReceiverUID(device.uid) else { return }
        if virtualReceiver.hasUnresolvedRecovery {
            recheckPendingRoute(observedPhysicalUID: device.uid)
            return
        }
        let lostCurrent = pipeline.currentOutputDevice.map { old in
            old.uid != device.uid && (try? CoreAudioHelpers.getDeviceUID(old.id)) != old.uid
        } ?? false
        guard virtualReceiver.isEngaged || !virtualReceiver.validateHandoff(device) || lostCurrent else { return }
        virtualReceiver.requireOutputChoice()
        virtualReceiver.observeExternalDefault()
        routes.invalidate()
        switchingTicket = nil
        pendingDeviceCheck = false
        pipeline.gainTransition = nil
        invalidateVolumeSession()
        pipeline.stop()
        refreshUI()
    }

    // Only route events and explicit retries may revisit a rejected write. A retired
    // lease alone cannot authorize processing on a new default, e.g. built-in speakers.
    private func recheckPendingRoute(observedPhysicalUID: String? = nil) {
        guard virtualReceiver.hasUnresolvedRecovery else { return }
        if virtualReceiver.recheckRecovery(observedPhysicalUID: observedPhysicalUID) == .resolved {
            virtualRoutingCooldownUntil = .distantPast
        }
    }

    private func handleDefaultOutputDeviceChanged() {
        guard !isSystemSleeping else { return }
        guard !isSwitchingSampleRate else { pendingDeviceCheck = true; return }
        recheckPendingRoute()
        guard !routeBlocked else { reconnectPipeline(); return }

        guard let sysDefault = try? CoreAudioHelpers.getDefaultOutputDeviceInfo() else {
            reconnectPipeline()
            return
        }

        // Handle macOS Default Output pointing at `BlackHole 16ch`:
        if virtualReceiver.isVirtualReceiverUID(sysDefault.uid) {
            if virtualReceiver.isEngaged || Date() < virtualRoutingCooldownUntil {
                if let realDevice = virtualReceiver.resolveRealPhysicalOutputDevice(
                    preferredUIDs: preferences.enabledDeviceUIDs
                ) {
                    systemMonitor?.updateMonitoredOutputDevice(realDevice.id)
                }
                return
            }

            cancelStandbyTimer()
            isStandbyActive = false

            if let restored = virtualReceiver.restorePhysicalOutputFromUnengagedVirtual() {
                virtualRoutingCooldownUntil = Date().addingTimeInterval(0.75)
                systemMonitor?.updateMonitoredOutputDevice(restored.id)
            } else if !virtualReceiver.hasUnresolvedRecovery {
                virtualReceiver.requireOutputChoice()
            }
            reconnectPipeline()
            return
        }

        if Date() < virtualRoutingCooldownUntil && !virtualReceiver.isEngaged {
            if let current = pipeline.currentOutputDevice,
               current.uid == sysDefault.uid,
               abs(current.sampleRate - sysDefault.sampleRate) < 0.5
            {
                return
            }
        }

        cancelStandbyTimer()
        isStandbyActive = false

        observeExternalOutput(sysDefault)
        if routeBlocked { reconnectPipeline(); return }

        prepareVolumeSession(sysDefault)
        systemMonitor?.updateMonitoredOutputDevice(sysDefault.id)

        if !preferences.isDeviceEnabled(sysDefault.uid) {
            pipeline.isBypassed = false
        }

        if let current = pipeline.currentOutputDevice,
           current.id == sysDefault.id, current.uid == sysDefault.uid,
           abs(current.sampleRate - sysDefault.sampleRate) < 0.5,
           preferences.sourceMode != .atmos714
        {
            return
        }

        let activity = currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
        if preferences.isAutoSampleRateEnabled {
            if activity.musicOutputting,
               AudioSourceCatalog.includesAppleMusic(
                   sourceMode: preferences.sourceMode,
                   selectedBundleIDs: preferences.selectedAppBundleIDs
               ),
               trackRateRevision == sourceRevision, let track = currentTrackFormat,
               let targetRate = SampleRateController.selectBestSupportedSampleRate(
                   target: track.sampleRate,
                   supported: sysDefault.availableSampleRates
               ),
               abs(sysDefault.sampleRate - targetRate) >= 1.0
            {
                scheduleSampleRateSwitch(targetRate: track.sampleRate, forceReconnectIfSameRate: true)
                return
            } else if !activity.musicOutputting && activity.otherMediaOutputting,
                let targetRate = SampleRateController.selectBestSupportedSampleRate(
                    target: Self.generalTargetSampleRate,
                    supported: sysDefault.availableSampleRates
                ),
                abs(sysDefault.sampleRate - targetRate) >= 1.0
            {
                scheduleSampleRateSwitch(targetRate: Self.generalTargetSampleRate, forceReconnectIfSameRate: true)
                return
            }
        }

        reconnectPipeline()
    }

    private func handleDeviceListChanged() {
        guard !isSystemSleeping else { return }
        guard !isSwitchingSampleRate else { pendingDeviceCheck = true; return }
        if routeBlocked { handleDefaultOutputDeviceChanged(); return }

        if preferences.needsFirstSignalCheck, let current = pipeline.currentOutputDevice,
           preferences.isDeviceEnabled(current.uid),
           !preferences.ownsVolumeSession(OutputControls(id: current.id, uid: current.uid)),
           (try? CoreAudioHelpers.getDeviceUID(current.id)) == current.uid,
           virtualReceiver.matchesRoute(OutputControls(id: current.id, uid: current.uid)) {
            prepareVolumeSession(current)
        }
        if virtualReceiver.isEngaged && !virtualReceiver.isEngagedPhysicalOutputStillPresent() {
            handleMonitoredDeviceDisconnected()
            return
        }

        if !virtualReceiver.isEngaged,
           let sysDefault = try? CoreAudioHelpers.getDefaultOutputDeviceInfo(),
           virtualReceiver.isVirtualReceiverUID(sysDefault.uid)
        {
            handleDefaultOutputDeviceChanged()
            return
        }

        if preferences.sourceMode == .atmos714,
           !virtualReceiver.isEngaged,
           let sysDefault = try? CoreAudioHelpers.getDefaultOutputDeviceInfo(),
           !virtualReceiver.isVirtualReceiverUID(sysDefault.uid),
           preferences.isDeviceEnabled(sysDefault.uid),
           !pipeline.isIOProcRunning
        {
            cancelStandbyTimer()
            isStandbyActive = false
            systemMonitor?.updateMonitoredOutputDevice(sysDefault.id)
            reconnectPipeline()
        }
    }

    private func handleOutputSampleRateChanged() {
        guard !isSystemSleeping else { return }
        guard !isSwitchingSampleRate else { pendingDeviceCheck = true; return }
        guard let latestDevice = virtualReceiver.resolveRealPhysicalOutputDevice(
            preferredUIDs: preferences.enabledDeviceUIDs
        ) else { return }

        if let current = pipeline.currentOutputDevice,
           current.uid == latestDevice.uid,
           abs(current.sampleRate - latestDevice.sampleRate) < 0.5
        {
            return
        }

        reconnectPipeline(preserveTapIfPossible: true, waitForSignalOnFadeIn: true)
    }

    private func handleProcessListChanged() {
        guard !isSystemSleeping else { return }
        updateStreamObserverState()

        let processes = CoreAudioHelpers.getAllAudioProcesses()
        let activity = currentActivity(from: processes)
        let fullPassthroughChanged = updateAtmosStateFlags(activity: activity)

        if activity.anyTargetOutputting {
            cancelStandbyTimer()
            if isStandbyActive {
                isStandbyActive = false
                if !arbitrateSampleRateIfNeeded(activity: activity, forceReconnectIfSameRate: true) {
                    reconnectPipeline(preserveTapIfPossible: false, waitForSignalOnFadeIn: true)
                }
                return
            }

            if arbitrateSampleRateIfNeeded(activity: activity, forceReconnectIfSameRate: fullPassthroughChanged) {
                return
            }
        }

        updateStandbySchedule(for: activity)

        if fullPassthroughChanged {
            scheduleSmoothReconnect(preserveTapIfPossible: false, waitForSignalOnFadeIn: false)
            return
        }

        guard preferences.sourceMode != .atmos714 else { return }

        let desiredMode = resolveDesiredStartMode(
            processes: processes,
            realDevice: virtualReceiver.resolveRealPhysicalOutputDevice(preferredUIDs: preferences.enabledDeviceUIDs)
        )
        switch (pipeline.state, desiredMode) {
        case (.running, .running(let desiredTarget)):
            if desiredTarget != pipeline.currentTapTarget {
                scheduleSmoothReconnect(preserveTapIfPossible: false, waitForSignalOnFadeIn: false)
            }
        case (.running, .waitingForAudio), (.waitingForAudio, .running):
            scheduleSmoothReconnect(preserveTapIfPossible: false, waitForSignalOnFadeIn: false)
        case (.idle, .running), (.error, .running):
            reconnectPipeline()
        default:
            break
        }
    }

    private func handleMusicAppTerminated() {
        streamObserver.stop()
        currentTrackFormat = nil
        let activity = currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
        let fullPassthroughChanged = updateAtmosStateFlags(activity: activity)
        updateStandbySchedule(for: activity)

        if fullPassthroughChanged {
            scheduleSmoothReconnect(preserveTapIfPossible: false, waitForSignalOnFadeIn: false)
        } else if activity.otherMediaOutputting && preferences.isAutoSampleRateEnabled {
            arbitrateSampleRateIfNeeded(activity: activity)
        } else {
            refreshUI()
        }
    }

    private func handleSystemWillSleep() {
        isSystemSleeping = true
        invalidateVolumeSession()
        cancelAllBackgroundTasks()

        streamObserver.stop()
        _ = profiles.flush(preferences.saveDeviceProfile)
        _ = saveOwnedUnit()
        releaseVirtualReceiverIfEngaged()
        pipeline.stop()
        syncPluginLifecycleForCurrentState()
    }

    private func handleSystemDidWake() {
        invalidateVolumeSession()
        isSystemSleeping = false
        systemMonitor?.start()
        if virtualReceiver.hasUnresolvedRecovery { recheckPendingRoute() }
        else { virtualReceiver.recoverIfStuckOnVirtualDeviceAtLaunch() }
        let activity = currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
        isStandbyActive = preferences.isAutoStandbyEnabled && !activity.anyTargetOutputting && preferences.sourceMode != .atmos714
        reconnectPipeline()
        updateStreamObserverState()
        if activity.anyTargetOutputting {
            arbitrateSampleRateIfNeeded(activity: activity)
        }
    }

    private func handleAudioServiceRestarted() {
        guard !isSystemSleeping else { return }
        invalidateVolumeSession()
        cancelAllBackgroundTasks()
        releaseVirtualReceiverIfEngaged()
        pipeline.stop()
        systemMonitor?.start()
        reconnectPipeline()
        updateStreamObserverState()
    }

    private func handleMonitoredDeviceDisconnected() {
        invalidateVolumeSession()
        guard !isSystemSleeping else { return }
        routes.invalidate()
        pipeline.gainTransition = nil
        switchingTicket = nil
        pendingDeviceCheck = false
        cancelStandbyTimer()
        isStandbyActive = false
        if !virtualReceiver.isEngaged { virtualReceiver.requireOutputChoice() }
        releaseVirtualReceiverIfEngaged()
        pipeline.stop()
        reconnectPipeline()
    }

    // MARK: - Pipeline & Plugin Coordination

    private func releaseVirtualReceiverIfEngaged() {
        guard virtualReceiver.isEngaged else { return }
        virtualRoutingCooldownUntil = Date().addingTimeInterval(0.75)
        virtualReceiver.restoreRealOutputIfEngaged()
        if !virtualReceiver.hasUnresolvedRecovery && virtualReceiver.confirmedRestoredOutput == nil {
            virtualReceiver.requireOutputChoice()
        }
        if routeBlocked { invalidateVolumeSession() }
    }

    private func currentActivity(
        from processes: [AudioProcessInfo]
    ) -> (anyTargetOutputting: Bool, musicOutputting: Bool, otherMediaOutputting: Bool) {
        AudioSourceCatalog.evaluateAudioActivity(
            sourceMode: preferences.sourceMode,
            excludeCalls: preferences.isExcludeCallsEnabled,
            selectedBundleIDs: preferences.selectedAppBundleIDs,
            processes: processes
        )
    }

    private func resolveDesiredStartMode(
        processes: [AudioProcessInfo],
        realDevice: OutputDeviceInfo?
    ) -> PipelineStartMode {
        let isEnabledForDevice = realDevice.map { preferences.isDeviceEnabled($0.uid) } ?? false
        if !isEnabledForDevice || isAtmosFullPassthroughActive {
            return .paused
        }
        if isStandbyActive && preferences.isAutoStandbyEnabled {
            return .standby
        }

        switch preferences.sourceMode {
        case .allSystemAudio:
            let excluded = AudioSourceCatalog.excludedProcessObjectIDs(
                excludeCalls: preferences.isExcludeCallsEnabled,
                processes: processes
            )
            return .running(.allSystem(excludedProcessIDs: excluded))

        case .selectedApps:
            let included = AudioSourceCatalog.includedProcessObjectIDs(
                selectedBundleIDs: preferences.selectedAppBundleIDs,
                processes: processes
            )
            if included.isEmpty {
                return .waitingForAudio
            }
            return .running(.selectedProcesses(includedProcessIDs: included))

        case .atmos714:
            guard let realDevice, let virtualDevice = virtualReceiver.findVirtualReceiverDevice() else {
                return .waitingForAudio
            }
            return .runningAtmos714(physicalOutput: realDevice, virtualDevice: virtualDevice)
        }
    }

    private func shouldWakeIntoRunning() -> Bool {
        guard !pipeline.isIOProcRunning else { return false }
        let processes = CoreAudioHelpers.getAllAudioProcesses()
        let desired = resolveDesiredStartMode(
            processes: processes,
            realDevice: virtualReceiver.resolveRealPhysicalOutputDevice(preferredUIDs: preferences.enabledDeviceUIDs)
        )
        switch desired {
        case .running, .runningAtmos714:
            return true
        default:
            return false
        }
    }

    var canHostPluginNow: Bool {
        Self.canHostPlugin(state: pipeline.state, sleeping: isSystemSleeping, windowVisible: pluginWindowController.isVisible)
    }

    static func canHostPlugin(state: PipelineState, sleeping: Bool, windowVisible: Bool) -> Bool {
        guard !sleeping else { return false }
        if case .running = state { return true }
        return windowVisible
    }
}

extension AURequestHost {
    func syncPluginLifecycleForCurrentState() {
        if canHostPluginNow {
            if let descriptor = pluginManager.requestedDescriptor, activeLoadTask == nil,
               profiles.error == nil, pluginLoadError == nil, confirmedProfileUID(sameInstance: true) != nil,
               pluginManager.audioUnit == nil || (pipeline.isAUDetached && pluginManager.stateError == nil) {
                loadPlugin(descriptor, openWindowOnReady: false)
            }
        } else {
            activeLoadTask?.cancel()
            activeLoadTask = nil
            if pluginManager.audioUnit != nil {
                guard pipeline.detachAU(), pluginManager.stateError == nil, saveOwnedUnit(),
                      pluginManager.unloadInstanceKeepingSelection() else { refreshAUUI(); return }
                invalidateWindow(hide: false)
            }
        }
        refreshAUUI()
    }
}

extension AppController {
    private func handlePluginInvalidated(name: String) {
        pipeline.requireAU(true)
        activeLoadTask?.cancel()
        activeLoadTask = nil
        pluginWindowController.hide()
        pluginWindowController.invalidateLoadedUnit()
        pluginLoadError = "\(name) terminated · Reconnect to reload"
        let uid = pluginManager.activeDeviceUID
        activeLoadTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            await self.pipeline.setAURenderBlockSmooth(nil, ifCurrent: {
                !Task.isCancelled && self.pluginManager.activeDeviceUID == uid && self.pluginManager.audioUnit == nil
            })
            self.refreshUI()
        }
    }
}

extension AURequestHost {
    func loadPlugin(_ descriptor: AUPluginDescriptor, openWindowOnReady: Bool, selecting: Bool = false) {
        guard let uid = confirmedProfileUID(sameInstance: true), let targetSampleRate = pipeline.currentOutputDevice?.sampleRate,
              selecting || descriptor.id == pluginManager.requestedPluginID,
              beginPluginChange(selection: selecting ? descriptor.id : nil) else { return }
        let oldUnit = pluginManager.audioUnit

        activeLoadTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer { if !Task.isCancelled { self.activeLoadTask = nil } }
            do {
                guard self.isCurrentPlugin(uid, oldUnit) else { return }
                let detached = await self.pipeline.swapAU(nil, ifCurrent: { self.isCurrentPlugin(uid, oldUnit) })
                guard self.isCurrentPlugin(uid, oldUnit) else { return }
                guard detached, self.pipeline.isAUDetached else {
                    self.reportSwapFailure()
                    return
                }
                let unit = try await self.pluginManager.loadPlugin(descriptor, sampleRate: targetSampleRate)
                guard self.isCurrentPlugin(uid, unit) else { return }
                let attached = await self.pipeline.swapAU(unit, ifCurrent: {
                    self.isCurrentPlugin(uid, unit) && self.pluginManager.stateError == nil
                })
                guard self.isCurrentPlugin(uid, unit) else { return }
                guard attached, !self.pipeline.isAUDetached else {
                    self.invalidateWindow(hide: false)
                    self.reportSwapFailure()
                    return
                }
                self.presentUnit(unit, name: descriptor.name, open: openWindowOnReady)
            } catch {
                // The old block was detached before load. Never clear a successor's block here.
                guard self.isCurrentPlugin(uid, nil) || self.isCurrentPlugin(uid, oldUnit) else { return }
                self.invalidateWindow(hide: false)
                self.pluginLoadError = error.localizedDescription
            }
            self.refreshAUUI()
        }
    }
}

extension AppController {
    private func scheduleSmoothSourceTransition(restoreVirtualFirst: Bool) {
        sourceRevision &+= 1
        atmosClock = nil
        failedClock = nil
        // Classification remains useful, but a previous source's rate is not a new request.
        enqueueRoute(.init(force: true, reuse: false, waitForSignal: false, restore: restoreVirtualFirst, sourceChange: true))
    }

    private func scheduleSmoothReconnect(
        preserveTapIfPossible: Bool = false,
        waitForSignalOnFadeIn: Bool = false,
        restoreVirtualOnStop: Bool = false
    ) {
        enqueueRoute(.init(force: true, reuse: preserveTapIfPossible, waitForSignal: waitForSignalOnFadeIn, restore: restoreVirtualOnStop))
    }

    private func reconnectPipeline(
        preserveTapIfPossible: Bool = false,
        waitForSignalOnFadeIn: Bool = false,
        afterClockTransaction: Bool = false,
        confirmedChoice: OutputDeviceInfo? = nil
    ) {
        guard !isSystemSleeping else { return }
        cancelStandbyTimer()
        let realDevice: OutputDeviceInfo?
        if routeBlocked {
            invalidateVolumeSession()
            guard let selected = virtualReceiver.acceptFallback(confirmedChoice, enabled: preferences.isDeviceEnabled) else {
                refreshUI()
                return
            }
            isStandbyActive = false
            virtualRoutingCooldownUntil = .distantPast
            pipeline.isBypassed = false
            realDevice = selected
        } else {
            guard confirmedChoice == nil else { return }
            realDevice = virtualReceiver.resolveRealPhysicalOutputDevice(preferredUIDs: preferences.enabledDeviceUIDs)
        }
        guard virtualReceiver.validateHandoff(realDevice) else { invalidateVolumeSession(); refreshUI(); return }
        pluginLoadError = nil
        brirLoadError = nil

        if let realDevice {
            prepareVolumeSession(realDevice)
            systemMonitor?.updateMonitoredOutputDevice(realDevice.id)
        }

        let processes = CoreAudioHelpers.getAllAudioProcesses()
        let activity = currentActivity(from: processes)
        _ = updateAtmosStateFlags(activity: activity)

        let startMode = resolveDesiredStartMode(processes: processes, realDevice: realDevice)
        if case .runningAtmos714(let physical, let receiver) = startMode {
            let key = AtmosClock(physical, receiver, session: preferences.volumeSession)
            let aligned = AtmosClock.matches((try? CoreAudioHelpers.getNominalSampleRate(receiver.id)) ?? 0, physical.sampleRate)
            if afterClockTransaction && atmosClock == key && !aligned { failedClock = key }
            if failedClock == key {
                pipeline.stop()
                releaseVirtualReceiverIfEngaged()
                syncPluginLifecycleForCurrentState()
                refreshUI()
                return
            }
            if atmosClock != key || !aligned {
                // Startup, device changes and wake also go through the serialized worker.
                scheduleSmoothReconnect(waitForSignalOnFadeIn: waitForSignalOnFadeIn)
                return
            }
        }
        let isRunningTarget: Bool
        let wantsVirtualEngaged: Bool
        switch startMode {
        case .running:
            isRunningTarget = true
            wantsVirtualEngaged = false
        case .runningAtmos714:
            isRunningTarget = true
            wantsVirtualEngaged = true
        case .standby:
            isRunningTarget = false
            wantsVirtualEngaged = (preferences.sourceMode == .atmos714 && virtualReceiver.isEngaged)
            pipeline.isBypassed = false
        case .paused, .waitingForAudio:
            isRunningTarget = false
            wantsVirtualEngaged = false
            pipeline.isBypassed = false
        }

        if !wantsVirtualEngaged {
            releaseVirtualReceiverIfEngaged()
            guard !routeBlocked else { refreshUI(); return }
        }

        // Preserve the Tap, never an active reader of the BRIR/AU being reconfigured below.
        guard pipeline.stopForConfiguration(preserveTap: preserveTapIfPossible && isRunningTarget,
                                            keepBRIRs: isRunningTarget) else {
            releaseVirtualReceiverIfEngaged()
            refreshUI()
            return
        }

        let ready = prepareProfileWhileStopped(realDevice)
        if let realDevice, isRunningTarget {
            guard prepareActiveBRIRsWhileStopped(sampleRate: realDevice.sampleRate) else {
                pipeline.rejectRoomConfiguration(realDevice, reason: brirLoadError ?? "Room unavailable")
                releaseVirtualReceiverIfEngaged()
                refreshUI()
                return
            }

            syncStoppedAU(ready: ready, rate: realDevice.sampleRate)
        }

        // A retiring callback can consume the incoming ticket before the new route exists.
        // Re-arm only while stopped; ordinary rate changes never reset an authorized session.
        if isRunningTarget && preferences.needsFirstSignalCheck && blockedVolumeTicket == nil {
            volumeCheckTask?.cancel()
            pipeline.armVolumeCheck(preferences.volumeSession)
        }
        if case .runningAtmos714(let physicalOutput, let virtualDevice) = startMode {
            do {
                try virtualReceiver.prepareVirtualDeviceBeforeAggregate(
                    canSeed: preferences.hasVerifiedLevels,
                    virtualDevice: virtualDevice,
                    physicalOutput: physicalOutput,
                    sampleRate: physicalOutput.sampleRate
                )
            } catch {
                releaseVirtualReceiverIfEngaged()
                pipeline.stop()
                pluginLoadError = error.localizedDescription
                updateStandbySchedule(for: activity)
                syncPluginLifecycleForCurrentState()
                return
            }
        }

        guard virtualReceiver.validateHandoff(realDevice) else { invalidateVolumeSession(); refreshUI(); return }
        let resultingState = pipeline.start(
            mode: startMode,
            explicitOutputDevice: realDevice,
            preserveTapIfPossible: preserveTapIfPossible && isRunningTarget,
            waitForSignalOnFadeIn: waitForSignalOnFadeIn
        )

        if case .error = resultingState {
            releaseVirtualReceiverIfEngaged()
        } else if case .runningAtmos714(let physicalOutput, let virtualDevice) = startMode,
           case .running = resultingState
        {
            do {
                virtualRoutingCooldownUntil = Date().addingTimeInterval(0.75)
                try virtualReceiver.activateDefaultOutput(
                    virtualDevice: virtualDevice,
                    physicalOutput: physicalOutput
                )
                virtualReceiver.finishHandoff()
            } catch {
                releaseVirtualReceiverIfEngaged()
                pipeline.stop()
                pluginLoadError = error.localizedDescription
            }
        } else if virtualReceiver.validateHandoff(realDevice) {
            virtualReceiver.finishHandoff()
        } else {
            invalidateVolumeSession()
            pipeline.stop()
            refreshUI()
            return
        }

        // The previous output can still own the pipeline during stopped preparation.
        // Persist a derived layout only once this exact output is running and verified.
        if case .running(let device) = pipeline.state, installedRoomUID == device.uid,
           confirmedProfileUID() == device.uid, brirLoadError == nil,
           preferences.spatialMode.usesSurroundHRTF, pipeline.requestedSpatialMode == .nearfield,
           pipeline.activeMusicBRIRPreset?.format.hasSurroundChannels == false {
            preferences.spatialMode = .nearfield
            persistCurrentDeviceProfile()
        }
        updateStandbySchedule(for: activity)
        syncPluginLifecycleForCurrentState()
    }

    private func cancelAllBackgroundTasks() {
        volumeCheckTask?.cancel()
        volumeCheckTask = nil
        activeLoadTask?.cancel()
        activeLoadTask = nil
        roomSelection.cancel()
        routes.invalidate()
        switchingTicket = nil
        pendingDeviceCheck = false
        pipeline.gainTransition = nil
        cancelStandbyTimer()
    }

    private func currentRealOutputDeviceOrFetch() -> OutputDeviceInfo? {
        guard !routeBlocked else { return nil }
        if let resolved = virtualReceiver.resolveRealPhysicalOutputDevice(preferredUIDs: preferences.enabledDeviceUIDs) {
            return resolved
        }
        return pipeline.currentOutputDevice
    }

    // MARK: - Signal Monitor State

    private func buildSignalMonitorState() -> SignalMonitorState {
        let telemetry = pipeline.readTelemetrySnapshot()
        let isRunning: Bool
        if case .running = pipeline.state {
            isRunning = true
        } else {
            isRunning = false
        }

        let summary: String
        if !isRunning {
            switch pipeline.state {
            case .standby:
                summary = "Standby"
            case .paused:
                summary = "Passthrough"
            case .waitingForAudio:
                summary = "Waiting for Audio"
            case .error(_, let msg):
                summary = msg
            default:
                summary = "Idle"
            }
        } else if pipeline.isBypassed {
            summary = "Bypassed"
        } else {
            var nodes: [String] = []
            if pipeline.isAtmos714Active && pipeline.isLiveMultichannelActive {
                nodes.append("7.1.4 Receiver")
                if let brir = pipeline.activeAtmosBRIRPreset?.displayName {
                    nodes.append(Self.cleanHeaderBRIRName(brir))
                } else {
                    nodes.append("Built-in 7.1.4")
                }
            } else {
                nodes.append("Stereo")
                if pipeline.effectiveSpatialMode != .off {
                    if let brir = pipeline.activeMusicBRIRPreset?.displayName {
                        nodes.append(Self.cleanHeaderBRIRName(brir))
                    } else {
                        nodes.append(pipeline.effectiveSpatialMode.menuTitle)
                    }
                }
            }

            if let pluginName = pluginManager.selectedDescriptor?.name, !pluginName.isEmpty {
                nodes.append(pluginName)
            }

            if abs(preferences.outputGainDB) >= 0.05 {
                nodes.append(PreferencesStore.formattedOutputGainDB(preferences.outputGainDB))
            }

            nodes.append("DAC")
            summary = nodes.joined(separator: " → ")
        }

        return SignalMonitorState(
            isRunning: isRunning,
            chainSummary: summary,
            telemetry: telemetry
        )
    }

    // MARK: - Menu Bar ViewModel

    private func refreshUI(rebuildSubmenus: Bool? = nil) {
        let shouldRebuild = rebuildSubmenus ?? (statusBarController?.isMenuOpen ?? false)

        var model = MenuBarViewModel()
        let activeDevice = pipeline.currentOutputDevice ?? virtualReceiver.resolveRealPhysicalOutputDevice(
            preferredUIDs: preferences.enabledDeviceUIDs
        )
        let isEnabledForDevice = activeDevice.map { preferences.isDeviceEnabled($0.uid) } ?? false

        model.isBypassed = pipeline.isBypassed
        model.clipCount = pipeline.clipCount

        switch pipeline.state {
        case .idle:
            model.visualState = .waitingForAudio
            model.outputDeviceSummary = "Not Connected"
            model.statusSummary = "Idle"
            model.canToggleBypass = false

        case .waitingForAudio(let device):
            model.visualState = .waitingForAudio
            model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
            model.statusSummary = "Waiting for Audio"
            model.canToggleBypass = false

        case .standby(let device):
            model.visualState = .standby
            model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
            model.statusSummary = (preferences.sourceMode == .atmos714) ? "Atmos 7.1.4 · Standby" : "Standby"
            model.canToggleBypass = false

        case .paused(let device):
            model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
            model.canToggleBypass = false
            if isEnabledForDevice && isAtmosFullPassthroughActive {
                model.visualState = .atmosPassthrough
                model.statusSummary = "Atmos · Passthrough"
            } else {
                model.visualState = .paused
                model.statusSummary = "Passthrough"
            }

        case .running(let device):
            if let pluginLoadError {
                model.visualState = .error
                model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
                model.statusSummary = "Plugin Error · \(pluginLoadError)"
                model.canToggleBypass = false
            } else if pipeline.hasAUOutputFault && !pipeline.isBypassed {
                model.visualState = .error
                model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
                model.statusSummary = "Plugin Output Muted · Reconnect"
                model.canToggleBypass = false
            } else if let brirLoadError {
                model.visualState = .error
                model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
                model.statusSummary = "BRIR Error · \(brirLoadError)"
                model.canToggleBypass = true
            } else if pipeline.isUsingAtmosFold && pipeline.isLiveMultichannelActive && !pipeline.isBypassed {
                model.visualState = .error
                model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
                model.statusSummary = "Spatial Renderer Unavailable · Stereo Downmix"
                model.canToggleBypass = true
            } else if pipeline.isBypassed {
                model.visualState = .bypassed
                model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
                model.statusSummary = "Bypassed"
                model.canToggleBypass = true
            } else {
                if pipeline.isAtmos714Active && pipeline.isLiveMultichannelActive {
                    model.visualState = .atmosActive
                } else if isAtmosEQOnlyActive {
                    model.visualState = .atmosEQOnly
                } else {
                    model.visualState = .active
                }
                model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
                model.statusSummary = activeStatusSummary()
                model.canToggleBypass = true
            }

        case .error(let device, let message):
            model.visualState = .error
            if let device {
                model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
            } else {
                model.outputDeviceSummary = "Output Unavailable"
            }
            if message.contains("AudioHardwareCreateProcessTap") {
                model.statusSummary = "Audio Capture Permission Required"
                model.showPrivacySettingsAction = true
            } else {
                model.statusSummary = message
            }
            model.canToggleBypass = false
        }

        if let issue = pluginManager.hasUnsavedState ? pluginManager.stateError : profiles.error ?? pluginManager.stateError {
            model.visualState = .error
            model.statusSummary = issue
            model.canToggleBypass = false
        }

        if failedClock != nil && preferences.sourceMode == .atmos714 {
            model.visualState = .error
            model.statusSummary = "Atmos Sample Rate Unavailable · Reconnect"
            model.canToggleBypass = false
        }

        if shouldRebuild {
            let processes = CoreAudioHelpers.getAllAudioProcesses()
            let musicPreset = availableBRIRPresets.first { $0.filename == preferences.musicBRIRFilename }
            let atmosPreset = availableBRIRPresets.first { $0.filename == preferences.atmosBRIRFilename }

            model.spatialMode = preferences.spatialMode
            model.isWideEnvelopmentEnabled = preferences.isWideEnvelopmentEnabled
            model.isCenterFocusEnabled = preferences.isCenterFocusEnabled
            model.isAtmos714Active = (preferences.sourceMode == .atmos714)
            model.isLiveMultichannelActive = pipeline.isLiveMultichannelActive
            model.isAtmos714Available = virtualReceiver.isVirtualReceiverAvailable
            model.musicBRIRFilename = musicPreset?.filename
            model.musicBRIRDisplayName = musicPreset.map { Self.cleanHeaderBRIRName($0.displayName) }
            model.atmosBRIRFilename = atmosPreset?.filename
            model.atmosBRIRDisplayName = atmosPreset.map { Self.cleanHeaderBRIRName($0.displayName) }
            model.availableBRIRPresets = availableBRIRPresets
            model.musicBRIRRoomTail = preferences.musicBRIRRoomTail
            model.atmosBRIRRoomTail = preferences.atmosBRIRRoomTail
            model.isBRIRAutoLevelEnabled = preferences.isBRIRAutoLevelEnabled
            model.musicBRIRSupportsSurround = musicPreset?.format.hasSurroundChannels ?? true
            model.musicBRIRSupportsCenter = musicPreset?.format.hasCenterChannel ?? false
            model.sourceMode = preferences.sourceMode
            model.isExcludeCallsEnabled = preferences.isExcludeCallsEnabled
            model.selectableApps = AudioSourceCatalog.selectableApps(
                selectedBundleIDs: preferences.selectedAppBundleIDs,
                processes: processes
            )
            model.isEnabledForDevice = isEnabledForDevice
            model.isAutoSampleRateEnabled = preferences.isAutoSampleRateEnabled
            model.atmosMode = preferences.atmosMode
            model.atmosGain = preferences.atmosGain
            model.outputGainDB = preferences.outputGainDB
            model.isAutoClipGuardEnabled = preferences.isAutoClipGuardEnabled
            model.isMatchingDryLevel = pipeline.matchWindow != nil
            model.canMatchDryLevel = liveGainTarget() != nil
            model.isAutoStandbyEnabled = preferences.isAutoStandbyEnabled
            model.isSignalMonitorVisible = signalMonitorController.isVisible
            model.isLaunchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            model.canToggleDeviceTakeover = (activeDevice != nil)
            model.canToggleSampleRate = preferences.sourceMode != .atmos714
            model.availablePluginNames = pluginManager.availablePlugins.map(\.menuTitle)
            model.selectedPluginName = pluginManager.requestedDescriptor?.menuTitle
                ?? (pluginManager.requiresPlugin ? "Unavailable" : nil)
            model.canOpenPluginWindow = (pluginManager.requestedDescriptor != nil)
        }

        model.canReconnect = true
        if routeBlocked {
            model.visualState = .error
            if let candidate = virtualReceiver.fallbackCandidate(), preferences.isDeviceEnabled(candidate.uid) {
                model.outputChoice = candidate
                model.outputDeviceSummary = "\(candidate.name) · \(candidate.formattedSampleRate)"
                model.statusSummary = "Confirm Output to Resume"
                model.visualState = .waitingForAudio
            } else {
                model.statusSummary = virtualReceiver.recoveryOutcome == .pending
                    ? "Waiting for Output Change" : "Select a Physical Output · Reconnect"
            }
            model.canToggleBypass = false
            model.canToggleDeviceTakeover = false
        }
        model.canAllowOutputOnce = !routeBlocked && blockedVolumeTicket != nil && pipeline.isIOProcRunning
        if model.canAllowOutputOnce {
            model.visualState = .error
            model.statusSummary = "Muted: Output Volume Not Verified"
            model.canToggleBypass = false
        }
        statusBarController?.apply(model, rebuildSubmenus: shouldRebuild)
    }

    private func activeStatusSummary() -> String {
        let hasPlugin = (pluginManager.selectedDescriptor != nil)

        if pipeline.isAtmos714Active && pipeline.isLiveMultichannelActive {
            if let brirName = pipeline.activeAtmosBRIRPreset?.displayName {
                return "Atmos 7.1.4 · \(Self.cleanHeaderBRIRName(brirName))"
            }
            return "Atmos 7.1.4 · Built-in"
        }

        if isAtmosEQOnlyActive {
            return "Atmos · Plugin Only"
        }

        if pipeline.effectiveSpatialMode != .off {
            var parts = ["Stereo", pipeline.effectiveSpatialMode.menuTitle]
            if let brirName = pipeline.activeMusicBRIRPreset?.displayName {
                parts.append(Self.cleanHeaderBRIRName(brirName))
            }
            return parts.joined(separator: " · ")
        }

        return hasPlugin ? "Stereo · Plugin Only" : "Stereo · Active"
    }

    private static func cleanHeaderBRIRName(_ raw: String) -> String {
        let prefixes = ["Music - ", "Atmos - ", "music - ", "atmos - "]
        for prefix in prefixes where raw.hasPrefix(prefix) {
            let trimmed = String(raw.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return raw
    }
}
