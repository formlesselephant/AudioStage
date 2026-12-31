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
    enum Cause: Equatable { case write, release, read, switching }
    private(set) var cause: Cause?
    var error: String? {
        switch cause {
        case .write: "Could not save the output profile. Reconnect to retry."
        case .release: "Could not release Audio Unit settings. Reconnect to retry."
        case .read: "Could not read the output profile. Reconnect to retry."
        case .switching: "Could not switch output profiles. Reconnect to retry."
        case nil: nil
        }
    }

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
            cause = .write
            return false
        }
        self.pending = nil
        cause = nil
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
            if !readBlocked { cause = released ? nil : .release }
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
            cause = .read
            return false
        }
        cause = .switching
        guard bind(uid) else { return false }
        if case .apply(let profile) = decision, !apply(profile) { return false }
        activeUID = uid
        cause = nil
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
    func soundSettingsSaved(_ settings: PresetSettings, previous: PresetSettings?, uid: String)
}

extension AURequestHost {
    func soundSettingsSaved(_ settings: PresetSettings, previous: PresetSettings?, uid: String) {}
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
    private lazy var pluginPin = WindowPin(isOn: preferences.isPluginWindowPinned)
    private lazy var monitorPin = WindowPin(isOn: preferences.isSignalMonitorPinned)
    private lazy var pluginWindowController = PluginWindowController(
        pin: pluginPin
    )
    private lazy var signalMonitorController = SignalMonitorWindowController(
        pin: monitorPin,
        showsSoundField: preferences.showsSoundField,
        showsTopView: preferences.showsMonitorTopView
    )
    private let streamObserver = AppleMusicStreamObserver()
    private lazy var earPause = EarPauseObserver(
        output: { [weak self] in self?.earPauseOutput() },
        isPlaying: { [weak self] in self?.pipeline.hasRecentInputSignal == true })
    private let sampleRateController = SampleRateController()

    private var statusBarController: StatusBarController?
    private var settingsController: SettingsWindowController?
    /// The output a drag began on. A device that appears halfway must not inherit the gain.
    private var gainDragUID: String?
    private var systemMonitor: AudioSystemMonitor?
    private var availableBRIRPresets: [BRIRPreset] = []
    var pluginLoadError: String? { didSet { loadCause = .plugin } }
    private var loadCause = LoadCause.plugin
    private var brirLoadError: String?
    private var roomBlockedStart = false
    var activeLoadTask: Task<Void, Never>? {
        didSet {
            // A load reports before it clears itself. Look again once it has.
            if oldValue != nil && activeLoadTask == nil { Task { @MainActor [weak self] in self?.refreshUI() } }
        }
    }
    private var autoRetry = AutoRetry()
    private var restartLimit = RestartLimit()
    private var retryTask: Task<Void, Never>?
    private var routeRequests: UInt64 = 0
    private var routeCompleted: UInt64 = 0
    private var busySince: ContinuousClock.Instant?
    private var busyRefreshTask: Task<Void, Never>?
    private var presentedUnit: (id: ObjectIdentifier, name: String, title: String)?
    private var installedRoomUID: String?
    private let routes = RouteTransactions()
    private var pendingDeviceCheck = false
    private var volumeCheckTask: Task<Void, Never>?
    private var volumeRetryTask: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var volumeNotice: String?
    private var volumeNoticeGiven = false
    private let hold = OutputHold()
    private var returnTask: Task<Void, Never>?
    private var unmuteTask: Task<Void, Never>?
    private let presets = PresetLibrary()
    private var pendingPreset: (id: UUID, uid: String)?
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
        virtualReceiver.onVolumeFailure = { [weak self] in self?.retryVolumeReduction() }
        virtualReceiver.onMuteFailure = { [weak self] in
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
        pluginPin.onChange = { [weak self] pinned in
            self?.preferences.isPluginWindowPinned = pinned
        }
        pluginWindowController.onShortcutToggleBypass = { [weak self] in
            self?.toggleBypass()
        }
        pluginWindowController.onShortcutToggleSignalMonitor = { [weak self] in
            self?.toggleSignalMonitor()
        }
        pluginWindowController.themedNode = { [weak self] in
            self?.pluginManager.node(for: $0)
        }

        signalMonitorController.stateProvider = { [weak self] in
            self?.buildSignalMonitorState() ?? SignalMonitorState()
        }
        signalMonitorController.onVisibilityChanged = { [weak self] visible in
            self?.pipeline.isTelemetryEnabled = visible
            self?.refreshUI()
        }
        signalMonitorController.onSoundFieldChanged = { [weak self] shown in
            self?.preferences.showsSoundField = shown
        }
        signalMonitorController.onTopViewChanged = { [weak self] shown in
            self?.preferences.showsMonitorTopView = shown
        }
        monitorPin.onChange = { [weak self] pinned in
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

        pluginManager.onStateError = { [weak self] _ in self?.refreshUI() }
        pluginManager.onEdited = { [weak self] uid in
            guard let self, var link = self.preferences.presetLink(for: uid) else { return }
            link.pluginEdited = true
            self.preferences.setPresetLink(link, for: uid)
        }
        pluginManager.onPluginInvalidated = { [weak self] pluginName in
            self?.handlePluginInvalidated(name: pluginName)
        }

        pipeline.onInvalidLayout { [weak self] in
            if let self { self.restartLimit.failed(on: self.pipeline.currentOutputDevice?.uid, at: .now) }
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

        settingsController = SettingsWindowController(actions: .init(
            onToggleDevice: { [weak self] in self?.toggleDeviceTakeover() },
            onToggleAutoSampleRate: { [weak self] in self?.toggleAutoSampleRate() },
            onToggleAutoStandby: { [weak self] in self?.toggleAutoStandby() },
            onToggleAutoClipGuard: { [weak self] in self?.toggleAutoClipGuard() },
            onSelectAtmosMode: { [weak self] in self?.selectAtmosMode($0) },
            onToggleLaunchAtLogin: { [weak self] in self?.toggleLaunchAtLogin() },
            onToggleRoomLevel: { [weak self] in self?.toggleBRIRAutoLevel() },
            onImportRoom: { [weak self] in self?.importBRIRFile() },
            onOpenRoomsFolder: { [weak self] in self?.openBRIRFolder() },
            onReconnect: { [weak self] in self?.handleManualReconnect() }
        ))
        statusBarController = StatusBarController(
            actions: .init(
                onWillOpen: { [weak self] in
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
                onSelectSound: { [weak self] sound in
                    self?.selectSound(sound)
                },
                onToggleCenterFocus: { [weak self] in
                    self?.toggleCenterFocus()
                },
                onToggleMoving: { [weak self] in
                    guard let self else { return }
                    preferences.movingSpeakers.toggle()
                    pipeline.movingSpeakers = preferences.movingSpeakers
                    persistCurrentDeviceProfile()
                    refreshUI()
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
                onExpandStage: { [weak self] in self?.preferences.showsStageOptions = $0; self?.refreshUI() },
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
                onAction: { [weak self] in self?.perform($0) },
                onDidClose: { [weak self] in self?.volumeNotice = nil },
                onSelectPreset: { [weak self] id in self?.selectPreset(id) },
                onSavePreset: { [weak self] in self?.savePreset() },
                onSavePresetAs: { [weak self] in self?.savePresetAs() },
                onRenamePreset: { [weak self] in self?.renamePreset() },
                onDeletePreset: { [weak self] in self?.deletePreset() },
                onExportPresets: { [weak self] in self?.exportPresets() },
                onImportPresets: { [weak self] in self?.importPresets() },
                onOpenSettings: { [weak self] in self?.settingsController?.show(); self?.refreshUI() },
                onAtmosGain: { [weak self] db, finished in
                    self?.moveAtmosGain(db, finished: finished)
                },
                onOutputGain: { [weak self] db, finished in
                    self?.moveOutputGain(db, finished: finished)
                },
                onMatchDryLevel: { [weak self] in
                    self?.matchDryLevel()
                },
                onToggleSignalMonitor: { [weak self] in
                    self?.toggleSignalMonitor()
                },
                onOpenPluginWindow: { [weak self] in
                    self?.openPluginWindow()
                },
                onSelectNonePlugin: { [weak self] in
                    self?.userActed()
                    self?.selectNonePlugin()
                },
                onSelectPluginIndex: { [weak self] index in
                    self?.userActed()
                    self?.selectPlugin(at: index)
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
                    guard !self.holdRoute() else { return }
                    self.observeExternalOutput(device)
                    if !self.routeBlocked, self.virtualReceiver.canReleaseToSelectedOutput(device) {
                        self.prepareVolumeSession(device)
                    }
                },
                onPhysicalRemovalObserved: { [weak self] in
                    guard let self, !self.isSystemSleeping, !self.holdRoute() else { return }
                    self.invalidateVolumeSession()
                },
                onJackRemoved: { [weak self] in
                    guard let self, !self.isSystemSleeping else { return }
                    if !self.holdRoute(jackRemoved: true) { self.invalidateVolumeSession() }
                },
                onJackReconnected: { [weak self] device in
                    guard let self, !self.isSystemSleeping, !self.holdRoute(),
                          self.preferences.isDeviceEnabled(device.uid) else { return }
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
        roomSelection.onIdle = { [weak self] in self?.refreshUI() }

        pluginManager.refreshAvailablePlugins()
        pluginManager.selectDescriptorWithoutLoading(pluginManager.preferredInitialPlugin())

        if let initialDevice = virtualReceiver.resolveRealPhysicalOutputDevice(preferredUIDs: preferences.enabledDeviceUIDs) {
            prepareVolumeSession(initialDevice)
        }

        pipeline.movingAtmosAllowed = preferences.atmosMode == .fullProcessing
        pipeline.movingSpeakers = preferences.movingSpeakers
        pipeline.setSpatialMode(preferences.spatialMode)
        pipeline.surroundSound = preferences.surroundSound
        pipeline.isCenterFocusEnabled = preferences.isCenterFocusEnabled
        pipeline.setAtmosGainLinear(PreferencesStore.linearGain(fromDB: preferences.atmosGainDB))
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
        cancelAllBackgroundTasks()
        returnTask?.cancel()
        unmuteTask?.cancel()

        streamObserver.stop()
        systemMonitor?.stop()
        systemMonitor = nil

        signalMonitorController.hide()
        _ = profiles.flush(preferences.saveDeviceProfile)
        let saved = saveOwnedUnit()
        releaseVirtualReceiverIfEngaged()
        recoveryTask?.cancel()
        // Last chance to leave the virtual receiver. At most 0.2 s.
        for attempt in 1...10 where virtualReceiver.recoveryOutcome == .retryable {
            usleep(20_000)
            if attempt == 10 { virtualReceiver.abandonPendingReduction() }
            virtualReceiver.recheckRecovery()
        }
        let stopped = pipeline.stop()
        pluginWindowController.hide()
        if stopped && pipeline.detachAU() && saved { pluginManager.unloadCurrentPlugin() }
        hold.end()
        hold.unmute()
        earPause.stop() // Last: a refresh on the way out would start it again.
    }

    // MARK: - User Actions

    private func handleMenuWillOpen() {
        if hold.isActive { holdRoute() }
        if pluginManager.audioUnit != nil { pluginManager.saveCurrentStateNow() }
        pluginManager.refreshAvailablePlugins()
        if pluginManager.stateError == nil, pluginManager.selectedDescriptor == nil, !pluginManager.isExplicitlyNoneSelected {
            pluginManager.selectDescriptorWithoutLoading(pluginManager.preferredInitialPlugin())
        }
        availableBRIRPresets = brirLibrary.scanPresets()
        refreshUI(rebuildSubmenus: true)
    }

    private func perform(_ action: PanelAction) {
        userActed()
        switch action {
        case .enableDevice: toggleDeviceTakeover()
        case .playOn(let output): playOnCurrentOutput(output)
        case .openPrivacySettings: openAudioCapturePrivacySettings()
        case .useNoPlugin: selectNonePlugin()
        case .useStereo: selectAllSystemAudio()
        case .reloadPlugin: reloadPlugin()
        case .retrySave: retrySave()
        case .reconnect: reconnectEverything()
        case .chooseRoom: break
        }
    }

    private func handleManualReconnect() {
        userActed()
        reconnectEverything()
    }

    /// Just the plugin when the sound is running, otherwise the whole route.
    private func reloadPlugin() {
        if case .running = pipeline.state, confirmedProfileUID() != nil,
           let descriptor = pluginManager.requestedDescriptor {
            loadPlugin(descriptor, openWindowOnReady: false)
        } else {
            reconnectEverything()
        }
    }

    private func retrySave() {
        let flushed = profiles.flush(preferences.saveDeviceProfile)
        guard saveOwnedUnit(), flushed else { refreshUI(); return }
        // A failed save can have stopped a device switch. Only then is the route rebuilt.
        if let device = pipeline.currentOutputDevice, preferences.isDeviceEnabled(device.uid),
           editableProfileUID != device.uid {
            reconnectEverything()
        } else {
            syncPluginLifecycleForCurrentState()
        }
    }

    private func userActed() {
        cancelAutoRetry()
        autoRetry.rearm()
        restartLimit.rearm()
    }

    private func cancelAutoRetry() {
        retryTask?.cancel()
        retryTask = nil
    }

    private func startAutoRetry(_ kind: AutoRetryKind) {
        retryTask = Task { @MainActor [weak self] in
            // Read here: a reconnect that reported the fault has finished rebuilding by now.
            let revision = self?.pipeline.routeRevision
            let uid = self?.pipeline.currentOutputDevice?.uid
            try? await Task.sleep(for: .milliseconds(kind == .start ? 1500 : 400))
            guard let self, !Task.isCancelled else { return }
            if !self.isSystemSleeping, !self.routeBlocked, self.pipeline.routeRevision == revision,
               self.pipeline.currentOutputDevice?.uid == uid,
               Fault.detect(self.faultFacts())?.retry == kind {
                switch kind {
                case .plugin:
                    self.reloadPlugin()
                    await self.activeLoadTask?.value
                case .room where self.pipeline.isIOProcRunning && self.brirLoadError != nil:
                    self.reloadActiveBRIRsBatchSmooth()
                    await self.roomSelection.wait()
                case .save:
                    self.retrySave()
                case .room, .start:
                    self.reconnectEverything()
                    await self.routes.drain()
                }
            }
            guard !Task.isCancelled else { return }
            self.retryTask = nil
            self.refreshUI()
        }
    }

    private func reconnectEverything() {
        guard !holdRoute() else { refreshUI(); return }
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
        guard canBypass else { return }
        pipeline.isBypassed.toggle()
        refreshUI()
    }

    /// Independent of plugin, preset and save errors: dry sound is the way out of all of them.
    private var canBypass: Bool {
        guard !routeBlocked, let device = pipeline.currentOutputDevice, preferences.isDeviceEnabled(device.uid) else { return false }
        switch pipeline.state {
        case .running, .standby, .waitingForAudio: return true
        case .idle, .paused, .error: return false
        }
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
        guard !preferences.needsFirstSignalCheck,
              pluginLoadError == nil, let uid = activeGainUID() else { return nil }
        return pipeline.gainTarget(profileUID: uid, session: preferences.volumeSession, gainDB: preferences.outputGainDB)
    }

    /// Heard while dragging, stored once at the end.
    private func ownsGainDrag(finished: Bool) -> Bool {
        let uid = editableProfileUID
        let start = gainDragUID ?? uid
        gainDragUID = finished ? nil : start
        guard uid != nil, start == uid else {
            if finished { refreshUI() }
            return false
        }
        return true
    }

    private func moveOutputGain(_ db: Float, finished: Bool) {
        guard ownsGainDrag(finished: finished) else { return }
        guard finished else { pipeline.setOutputGainLinear(PreferencesStore.linearGain(fromDB: db)); return }
        commitOutputGainDB(db)
    }

    private func moveAtmosGain(_ db: Float, finished: Bool) {
        guard ownsGainDrag(finished: finished) else { return }
        pipeline.setAtmosGainLinear(PreferencesStore.linearGain(fromDB: db))
        guard finished else { return }
        preferences.atmosGainDB = db
        persistCurrentDeviceProfile()
        refreshUI()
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
        guard editableProfileUID != nil else { return }
        preferences.spatialMode = mode
        pipeline.setSpatialMode(mode)
        reloadActiveBRIRsBatchSmooth()
        persistCurrentDeviceProfile()
        refreshUI()
    }

    private func selectSound(_ sound: SurroundSound) {
        guard editableProfileUID != nil, preferences.spatialMode.isSurround else { return }
        preferences.surroundSound = sound
        pipeline.surroundSound = sound
        persistCurrentDeviceProfile()
        refreshUI()
    }

    /// The loaded room knows which speakers it really has. Otherwise only the file's layout is known.
    private func supportsSurround(_ preset: BRIRPreset?) -> Bool {
        preset?.filename == pipeline.activeMusicBRIRPreset?.filename
            ? pipeline.activeRoomSupportsSurround : preset?.format.hasSurroundChannels == true
    }

    private func toggleCenterFocus() {
        guard editableProfileUID != nil, let preset = availableBRIRPresets.first(where: { $0.filename == preferences.musicBRIRFilename }),
              preset.format.hasCenterChannel,
              RoomSelection.mode(preferences.spatialMode, hasSurround: supportsSurround(preset)) == .nearfield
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
        volumeRetryTask?.cancel()
        volumeRetryTask = nil
        volumeNotice = nil
        volumeNoticeGiven = false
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
        if newSession || (preferences.needsFirstSignalCheck && !pipeline.isIOProcRunning) {
            pipeline.armVolumeCheck(preferences.volumeSession)
        }
    }

    private func confirmFirstSignal(_ ticket: UInt64) {
        guard ticket == preferences.volumeSession, preferences.needsFirstSignalCheck else { return }
        volumeCheckTask?.cancel()
        volumeCheckTask = Task { @MainActor [weak self] in
            // Each attempt also tries the 66% cap again, so a late HAL reset is caught here.
            for attempt in 0... {
                if attempt != 0 { try? await Task.sleep(for: .milliseconds(attempt < 20 ? 40 : 250)) }
                guard let self, !Task.isCancelled, !self.isSystemSleeping,
                      ticket == self.preferences.volumeSession, self.pipeline.isIOProcRunning,
                      let device = self.pipeline.currentOutputDevice else { return }
                let controls = OutputControls(id: device.id, uid: device.uid)
                guard self.preferences.ownsVolumeSession(controls) else { return }
                if self.virtualReceiver.matchesRoute(controls),
                   self.preferences.verifyVolume(controls, session: ticket),
                   self.virtualReceiver.finishPhysicalCheck(controls),
                   self.preferences.verifyVolume(controls, session: ticket),
                   self.virtualReceiver.matchesRoute(controls) {
                    if self.pipeline.authorizeVolume(ticket) {
                        self.virtualReceiver.enableVerifiedMirror()
                        self.preferences.finishVolumeSessionCheck(ticket)
                        self.scheduleStandbyAfterVolumeCheck()
                    }
                    return
                }
                // A fixed-level DAC has nothing to verify. Otherwise give the device about a second.
                guard attempt >= (controls.hasVolume ? 20 : 2),
                      self.virtualReceiver.acceptUnverifiedOutput(controls) else { continue }
                if self.pipeline.authorizeVolume(ticket) {
                    self.preferences.finishVolumeSessionCheck(ticket, explicitlyAllowed: true)
                    self.scheduleStandbyAfterVolumeCheck()
                }
                return
            }
        }
    }

    /// Keep playing. A fixed-level DAC reaches this on every key press, so say it only once.
    private func retryVolumeReduction() {
        volumeRetryTask?.cancel()
        let session = preferences.volumeSession
        volumeRetryTask = Task { @MainActor [weak self] in
            for attempt in 1...5 {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled, session == self.preferences.volumeSession else { return }
                if self.virtualReceiver.retryReduction(giveUp: attempt == 5) { return }
            }
            guard let self, !self.volumeNoticeGiven else { return }
            self.volumeNoticeGiven = true
            self.volumeNotice = "Volume Unchanged · Use the DAC's Own Control"
            self.refreshUI()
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
                loadCause = .route
                return false
            }
        }
        let ready = activateStoppedProfile(target)
        guard let target, editableProfileUID == target.uid, let preset = presetToInstall(for: target.uid) else { return ready }
        guard installPreset(preset) else {
            if pluginLoadError == nil { pluginLoadError = "Could not switch presets. Select it again." }
            loadCause = .preset
            return false
        }
        return true
    }

    /// The one just picked, or a newer save of the preset this DAC already uses untouched.
    private func presetToInstall(for uid: String) -> HeadphonePreset? {
        if let pending = pendingPreset {
            pendingPreset = nil
            if pending.uid == uid { return presets.preset(pending.id) }
        }
        guard let link = preferences.presetLink(for: uid), !link.isEdited,
              let preset = presets.preset(link.presetID), preset.revision != link.revision else { return nil }
        return preset
    }

    func applyActiveSettings() {
        pipeline.movingAtmosAllowed = preferences.atmosMode == .fullProcessing
        pipeline.movingSpeakers = preferences.movingSpeakers
        pipeline.setSpatialMode(preferences.spatialMode)
        pipeline.surroundSound = preferences.surroundSound
        pipeline.isCenterFocusEnabled = preferences.isCenterFocusEnabled
        pipeline.setAtmosGainLinear(PreferencesStore.linearGain(fromDB: preferences.atmosGainDB))
        pipeline.setOutputGainLinear(PreferencesStore.linearGain(fromDB: preferences.outputGainDB))
    }

    func invalidateWindow(hide: Bool) {
        if hide { pluginWindowController.hide() }
        pluginWindowController.invalidateLoadedUnit()
    }

    func presentUnit(_ unit: any AUHostUnit, name: String, open: Bool) {
        guard let native = unit as? AUAudioUnit else { return }
        let title = pluginWindowTitle(name)
        presentedUnit = (ObjectIdentifier(native), name, title)
        if open { pluginWindowController.show(for: native, title: title) }
        else { pluginWindowController.refreshIfVisible(for: native, title: title) }
    }

    private func pluginWindowTitle(_ name: String) -> String {
        guard let uid = editableProfileUID,
              let preset = presets.preset(preferences.presetLink(for: uid)?.presetID) else { return name }
        return "\(name) · \(preset.name)"
    }

    /// Follows a preset change, rename or delete while the window is open.
    private func retitlePluginWindow() {
        guard pluginWindowController.isVisible, let presented = presentedUnit,
              let unit = pluginManager.audioUnit as? AUAudioUnit, ObjectIdentifier(unit) == presented.id else { return }
        let title = pluginWindowTitle(presented.name)
        guard title != presented.title else { return }
        presentedUnit = (presented.id, presented.name, title)
        pluginWindowController.refreshIfVisible(for: unit, title: title)
    }

    func refreshAUUI() { refreshUI() }

    func soundSettingsSaved(_ settings: PresetSettings, previous: PresetSettings?, uid: String) {
        guard var link = preferences.presetLink(for: uid) else { return }
        if let preset = presets.preset(link.presetID), preset.revision == link.revision {
            link.settingsEdited = preset.settings != settings
        } else if settings != previous {
            link.settingsEdited = true
        }
        preferences.setPresetLink(link, for: uid)
    }
}

extension AppController {
    // MARK: - Headphone Presets

    /// Nil when nothing would be lost by replacing the current settings.
    private func unsavedPreset(for uid: String) -> (name: String?, id: UUID?)? {
        if pluginManager.audioUnit != nil { pluginManager.saveCurrentStateNow() }
        let link = preferences.presetLink(for: uid)
        if let link, let preset = presets.preset(link.presetID) {
            return link.isEdited ? (preset.name, preset.id) : nil
        }
        // Never prompted for a newly added DAC, but settings from before presets existed count.
        if let link, link.presetID == nil, !link.isEdited { return nil }
        let settings = PresetSettings(preferences.currentSettingsProfile(selectedPluginID: pluginManager.requestedPluginID))
        let isPlain = settings.pluginID == nil && preferences.spatialMode == .off
            && settings.musicBRIRFilename == nil && settings.atmosBRIRFilename == nil
        return isPlain ? nil : (nil, nil)
    }

    private func selectPreset(_ id: UUID) {
        PresetPrompts.focus { switchPreset(to: id) }
    }

    private func switchPreset(to id: UUID) {
        guard let uid = editableProfileUID, !routeBlocked, let preset = presets.preset(id) else { return }
        let unsaved = unsavedPreset(for: uid)
        if unsaved == nil, pendingPreset == nil, let link = preferences.presetLink(for: uid),
           link.presetID == id, link.revision == preset.revision { return }
        if pendingPreset == nil, let unsaved {
            switch PresetPrompts.leaving(unsaved.name) {
            case .cancel: return
            case .discard: break
            case .save:
                guard unsaved.id == nil ? savePresetAs() : savePreset() else { return }
            }
        }
        // The device can change while a prompt is open.
        guard editableProfileUID == uid, !routeBlocked, presets.preset(id) != nil else { return }
        userActed()
        if let link = preferences.presetLink(for: uid), !link.isEdited, link.presetID == id,
           link.revision == presets.preset(id)?.revision { refreshUI(); return }
        pendingPreset = (id, uid)
        pluginLoadError = nil
        scheduleSmoothReconnect(preserveTapIfPossible: true)
        refreshUI()
    }

    private func currentSound() throws -> (settings: PresetSettings, state: [String: Any]?) {
        let settings = PresetSettings(preferences.currentSettingsProfile(selectedPluginID: pluginManager.requestedPluginID))
        guard settings.pluginID != nil else { return (settings, nil) }
        guard pluginManager.stateError == nil || pluginManager.hasUnsavedState,
              let state = pluginManager.currentState() else { throw PresetLibrary.Failure.pluginStateUnavailable }
        return (settings, state)
    }

    private func store(for uid: String, _ body: () throws -> HeadphonePreset) -> Bool {
        do {
            preferences.setPresetLink(PresetLink(try body()), for: uid)
            pluginManager.markAsReference()
            refreshUI()
            return true
        } catch {
            PresetPrompts.show(error)
            return false
        }
    }

    @discardableResult private func savePreset() -> Bool {
        guard pendingPreset == nil, let uid = editableProfileUID,
              let id = presets.preset(preferences.presetLink(for: uid)?.presetID)?.id else { return false }
        return store(for: uid) {
            let sound = try currentSound()
            return try presets.update(id, settings: sound.settings, pluginState: sound.state)
        }
    }

    @discardableResult private func savePresetAs() -> Bool {
        PresetPrompts.focus { saveAsNewPreset() }
    }

    private func saveAsNewPreset() -> Bool {
        guard pendingPreset == nil, let uid = editableProfileUID,
              let name = PresetPrompts.name(title: "Save as New Preset", initial: "", action: "Save"),
              pendingPreset == nil, editableProfileUID == uid else { return false }
        return store(for: uid) {
            let sound = try currentSound()
            return try presets.create(name: name, settings: sound.settings, pluginState: sound.state)
        }
    }

    private func renamePreset() {
        PresetPrompts.focus { askNewName() }
    }

    private func askNewName() {
        guard let uid = editableProfileUID, let preset = presets.preset(preferences.presetLink(for: uid)?.presetID),
              let name = PresetPrompts.name(title: "Rename Preset", initial: preset.name, action: "Rename") else { return }
        do { try presets.rename(preset.id, to: name) } catch { PresetPrompts.show(error) }
        refreshUI()
    }

    private func deletePreset() {
        PresetPrompts.focus { confirmAndDeletePreset() }
    }

    private func confirmAndDeletePreset() {
        guard let uid = editableProfileUID, let preset = presets.preset(preferences.presetLink(for: uid)?.presetID),
              PresetPrompts.confirmDelete(preset.name) else { return }
        do { try presets.delete(preset.id) } catch { PresetPrompts.show(error); return }
        var link = PresetLink()
        link.settingsEdited = true
        preferences.setPresetLink(link, for: uid)
        refreshUI()
    }

    private func exportPresets() {
        PresetPrompts.focus { writePresetArchive() }
    }

    private func writePresetArchive() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "AudioStage Presets"
        panel.allowedContentTypes = [.propertyList]
        guard PresetPrompts.focus.modal(panel.runModal) == .OK, let url = panel.url else { return }
        do { try presets.archive().write(to: url, options: .atomic) }
        catch { PresetPrompts.show(error, title: "Presets Not Exported") }
    }

    private func importPresets() {
        PresetPrompts.focus { readPresetArchive() }
    }

    private func readPresetArchive() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        guard PresetPrompts.focus.modal(panel.runModal) == .OK, let url = panel.url else { return }
        do {
            let result = try presets.restore(Data(contentsOf: url))
            let rooms = Set(availableBRIRPresets.map(\.filename))
            let plugins = Set(pluginManager.availablePlugins.map(\.id))
            let missing = result.added.flatMap { preset in
                [preset.settings.musicBRIRFilename, preset.settings.atmosBRIRFilename].compactMap { $0 }.filter { !rooms.contains($0) }
                    + (preset.settings.pluginID.map { plugins.contains($0) ? [] : ["the plugin for \(preset.name)"] } ?? [])
            }
            refreshUI()
            PresetPrompts.imported(result.added.count, unreadable: result.unreadable, missing: Set(missing).sorted())
        } catch { PresetPrompts.show(error, title: "Presets Not Imported") }
    }

    // MARK: - Lost Output

    /// True while the Mac is held silent. Call on every device event before anything else.
    @discardableResult private func holdRoute(jackRemoved: Bool = false) -> Bool {
        if hold.isActive { return !resumeIfOutputReturned() }
        guard let output = pipeline.currentOutputDevice, preferences.isDeviceEnabled(output.uid),
              jackRemoved || OutputHold.isLost(output) else { return false }
        // Silence everything first. Only then may the pipeline drop its own muting Tap.
        guard hold.hold(.init(uid: output.uid, name: output.name, viaJack: jackRemoved && !OutputHold.isLost(output)))
        else { return false }
        unmuteTask?.cancel()
        cancelAllBackgroundTasks()
        invalidateVolumeSession()
        isStandbyActive = false
        if virtualReceiver.isEngaged || virtualReceiver.hasUnresolvedRecovery {
            virtualReceiver.requireOutputChoice()
            virtualReceiver.disengageWithoutRestoringDefault()
        }
        pipeline.stop()
        earPause.stop()
        OutputHold.leaveReceiver()
        syncPluginLifecycleForCurrentState()
        return true
    }

    /// macOS normally selects a returning DAC by itself. Give it a second, then select it.
    @discardableResult private func resumeIfOutputReturned() -> Bool {
        guard !isSystemSleeping, let held = hold.held else { return false }
        guard hold.hasReturned else {
            returnTask?.cancel()
            returnTask = nil
            refreshUI()
            return false
        }
        if (try? SystemDefaultOutput().current()) == held.uid { endHold(); return true }
        guard returnTask == nil else { return false }
        returnTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled, self.hold.held == held, self.hold.hasReturned else { return }
            let output = SystemDefaultOutput()
            if let current = try? output.current(), current != held.uid { try? output.change(from: current, to: held.uid) }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self.returnTask = nil
            if (try? output.current()) == held.uid { self.endHold() }
        }
        return false
    }

    private func playOnCurrentOutput(_ shown: OutputDeviceInfo) {
        guard hold.isActive, !isSystemSleeping, heldChoice() == shown else { return }
        endHold()
    }

    private func heldChoice() -> OutputDeviceInfo? {
        guard hold.isActive, let device = try? CoreAudioHelpers.getDefaultOutputDeviceInfo(),
              !virtualReceiver.isVirtualReceiverUID(device.uid) else { return nil }
        return device
    }

    private func endHold() {
        returnTask?.cancel()
        returnTask = nil
        hold.end()
        pipeline.forgetOutput()
        virtualRoutingCooldownUntil = .distantPast
        reconnectPipeline()
        updateStreamObserverState()
        unmuteAfterReconnect()
    }

    /// Atmos comes up asynchronously. Do not let raw audio through before its own Tap exists.
    private func unmuteAfterReconnect() {
        unmuteTask?.cancel()
        unmuteTask = Task { @MainActor [weak self] in
            for _ in 0..<60 {
                guard let self, !Task.isCancelled else { return }
                if self.pipeline.gainTransition == nil { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard let self, !Task.isCancelled else { return }
            self.hold.unmute()
        }
    }
}

extension AURequestHost {
    func persistCurrentDeviceProfile() {
        guard let uid = editableProfileUID else { return }
        let previous = preferences.deviceProfile(for: uid).map(PresetSettings.init)
        let profile = preferences.currentSettingsProfile(selectedPluginID: pluginManager.requestedPluginID)
        if !profiles.save(profile, for: uid, write: preferences.saveDeviceProfile) { refreshAUUI() }
        soundSettingsSaved(PresetSettings(profile), previous: previous, uid: uid)
    }

    /// The loaded settings belong to this device even while its route is being rebuilt.
    var editableProfileUID: String? {
        guard let uid = profiles.activeUID, pluginManager.activeDeviceUID == uid else { return nil }
        return uid
    }

    /// Only while stopped, with this device's own working copy active. Replaces that copy as
    /// a whole, so the outgoing EQ can never be written under the incoming preset.
    func installPreset(_ preset: HeadphonePreset) -> Bool {
        guard let uid = editableProfileUID, pipeline.canConfigureWhileStopped, pipeline.isAUDetached,
              profiles.flush(preferences.saveDeviceProfile), saveOwnedUnit() else { return false }
        pluginLoadError = nil // It described the settings being replaced.
        // The outgoing plugin may be saved once more while unloading. Its edits are settled now.
        pluginManager.markAsReference()
        if let id = preset.settings.pluginID {
            guard let state = preset.pluginState, pluginManager.replaceState(state, forPluginID: id) else { return false }
        }
        let current = preferences.currentSettingsProfile(selectedPluginID: pluginManager.requestedPluginID)
        let profile = preset.settings.applied(to: current)
        guard applyDeviceProfileWhileStopped(profile) else { return false }
        _ = profiles.save(profile, for: uid, write: preferences.saveDeviceProfile)
        preferences.setPresetLink(PresetLink(preset), for: uid)
        guard pluginManager.alignStoppedSelection() else { return false }
        if pluginManager.requiresPlugin && pluginManager.requestedDescriptor == nil {
            pluginLoadError = "Selected Audio Unit unavailable. Reconnect or choose None."
            return false
        }
        return pluginManager.applyPendingDeviceStateIfNeeded()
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
            initial: {
                if let uid = target?.uid { self.preferences.setPresetLink(PresetLink(), for: uid) }
                return self.preferences.currentSettingsProfile(selectedPluginID: self.pluginManager.requestedPluginID)
            })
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
        guard editableProfileUID != nil else { return }
        userActed()
        preferences.musicBRIRFilename = filename
        brirLoadError = nil
        // Picking a room by hand is asking to hear it.
        if preferences.spatialMode == .off { preferences.spatialMode = .nearfield }

        // An uncommitted candidate must not change the saved layout.
        persistCurrentDeviceProfile()
        reloadActiveBRIRsBatchSmooth()
    }

    private func selectAtmosBRIR(filename: String?) {
        guard editableProfileUID != nil else { return }
        userActed()
        preferences.atmosBRIRFilename = filename
        brirLoadError = nil
        persistCurrentDeviceProfile()
        reloadActiveBRIRsBatchSmooth()
    }

    private func selectMusicBRIRRoomTail(_ tail: BRIRRoomTail) {
        guard editableProfileUID != nil, preferences.musicBRIRRoomTail != tail else { return }
        preferences.musicBRIRRoomTail = tail
        persistCurrentDeviceProfile()
        if preferences.musicBRIRFilename != nil {
            reloadActiveBRIRsBatchSmooth()
        } else {
            refreshUI()
        }
    }

    private func selectAtmosBRIRRoomTail(_ tail: BRIRRoomTail) {
        guard editableProfileUID != nil, preferences.atmosBRIRRoomTail != tail else { return }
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
                let supported = request.updateMusic ? pair.music?.supportsSurround == true : self.pipeline.activeRoomSupportsSurround
                let mode = RoomSelection.mode(self.preferences.spatialMode, hasSurround: supported)
                await self.pipeline.setBRIREnginesBatchSmooth(
                    music: pair.music, updateMusic: request.updateMusic,
                    atmos: pair.atmos, updateAtmos: request.updateAtmos,
                    updatedSpatialMode: mode == self.pipeline.requestedSpatialMode ? nil : mode)
                guard !Task.isCancelled, self.pipeline.routeRevision == revision else { return }
                let remaining = self.roomRequest(rate: rate)
                if remaining.updateMusic || remaining.updateAtmos || self.pipeline.requestedSpatialMode != mode {
                    self.brirLoadError = "Room switch incomplete · Retry"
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
        PresetPrompts.focus { chooseBRIRFile() }
    }

    private func chooseBRIRFile() {
        let panel = NSOpenPanel()
        panel.title = "Import BRIR"
        panel.message = "Select a 4ch, 7ch, 14ch HeSuVi, or 22ch Atmos 7.1.4 WAV, AIFF, or CAF impulse response."
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.wav, .aiff, UTType(filenameExtension: "caf") ?? .audio]

        guard PresetPrompts.focus.modal(panel.runModal) == .OK, let url = panel.url else { return }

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
            _ = PresetPrompts.focus.modal(alert.runModal)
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
                hasSurround: pipeline.activeRoomSupportsSurround)
            if mode != pipeline.requestedSpatialMode { pipeline.setSpatialMode(mode) }
            return true
        } catch {
            brirLoadError = error.localizedDescription
            return installedRoomUID != nil && installedRoomUID == activeProfileDeviceUID &&
                pipeline.canKeepRooms(for: request, mode: RoomSelection.mode(preferences.spatialMode,
                    hasSurround: pipeline.activeRoomSupportsSurround))
        }
    }

    // MARK: - Source Actions

    private func selectAllSystemAudio() {
        guard preferences.sourceMode != .allSystemAudio else { return }
        userActed()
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
        userActed()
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
        userActed()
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

    private func toggleDeviceTakeover() {
        guard let device = currentRealOutputDeviceOrFetch() else { return }
        userActed()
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
        pipeline.movingAtmosAllowed = mode == .fullProcessing
        updateStreamObserverState()
        applyAtmosPolicy(allowSmoothReconnect: true)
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

    /// The route is being rebuilt. Keep the choice; the next connection loads it.
    private func deferPluginChange(_ id: String) {
        guard editableProfileUID != nil else { return }
        pluginManager.rememberRequest(id)
        persistCurrentDeviceProfile()
        refreshAUUI()
    }

    func selectNonePlugin() {
        guard let uid = confirmedProfileUID(sameInstance: true) else { return deferPluginChange(AUStateStore.nonePluginSentinel) }
        guard beginPluginChange(selection: AUStateStore.nonePluginSentinel) else { return }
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
        guard pluginManager.availablePlugins.indices.contains(index) else { return }
        let descriptor = pluginManager.availablePlugins[index]
        guard confirmedProfileUID(sameInstance: true) != nil else { return deferPluginChange(descriptor.id) }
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
        routeRequests &+= 1
        routes.submit(request) { [weak self] next in
            guard let ticket = self?.routeRequests else { return }
            await self?.applyRoute(next)
            guard let self, self.routeCompleted < ticket else { return }
            self.routeCompleted = ticket
            self.refreshUI()
        }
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
        guard !Task.isCancelled else { return }
        guard !isSystemSleeping, !routeBlocked else { pipeline.gainTransition = nil; return }
        let device = virtualReceiver.resolveRealPhysicalOutputDevice(preferredUIDs: preferences.enabledDeviceUIDs)
        guard !restartLimit.blocks(device?.uid) else { pipeline.gainTransition = nil; refreshUI(); return }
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

    /// macOS pauses for a removed AirPod only while the headphones are its default output.
    private func earPauseOutput() -> String? {
        guard preferences.sourceMode == .atmos714, !isSystemSleeping, !hold.isActive else { return nil }
        return virtualReceiver.engagedBluetoothOutput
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
              let device = pipeline.currentOutputDevice else { return false }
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
        if activity.anyTargetOutputting || preferences.needsFirstSignalCheck {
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

    private var routeBlocked: Bool { hold.isActive || virtualReceiver.requiresOutputChoice || virtualReceiver.hasUnresolvedRecovery }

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
        invalidateRoutes()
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
        retryRecovery()
    }

    /// Some DACs report a new level a moment late, which rejects the first attempt. No device
    /// event follows, so without this the Mac would stay silent on the virtual receiver.
    private func retryRecovery() {
        guard recoveryTask == nil, virtualReceiver.hasUnresolvedRecovery else { return }
        recoveryTask = Task { @MainActor [weak self] in
            defer { self?.recoveryTask = nil }
            for attempt in 1... {
                try? await Task.sleep(for: .milliseconds(attempt <= 10 ? 100 : 2000))
                guard let self, !Task.isCancelled, !self.isSystemSleeping, !self.hold.isActive,
                      self.virtualReceiver.hasUnresolvedRecovery else { return }
                if attempt == 10 { self.virtualReceiver.abandonPendingReduction() }
                if self.virtualReceiver.recheckRecovery() == .resolved {
                    self.virtualRoutingCooldownUntil = .distantPast
                    self.reconnectPipeline()
                    self.updateStreamObserverState()
                    return
                }
                // Unknown ownership needs the user.
                if attempt >= 10, self.virtualReceiver.recoveryOutcome == .needsAttention { return }
            }
        }
    }

    private func handleDefaultOutputDeviceChanged() {
        guard !isSystemSleeping, !holdRoute() else { return }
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
        guard !isSystemSleeping, !holdRoute() else { return }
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
        // The output can be unplugged before the Mac wakes. Decide then, not after a burst of sound.
        if let device = pipeline.currentOutputDevice, preferences.isDeviceEnabled(device.uid) { hold.muteSystem() }
        isSystemSleeping = true
        returnTask?.cancel()
        returnTask = nil
        unmuteTask?.cancel()
        // Counts awake time only. A cancelled sleep may never report a wake; do not stay silent.
        unmuteTask = Task { @MainActor [weak self] in
            repeat {
                try? await Task.sleep(for: .seconds(30), clock: .suspending)
            } while !Task.isCancelled && CGDisplayIsAsleep(CGMainDisplayID()) != 0 // Dark wakes count as awake time.
            guard let self, !Task.isCancelled, self.isSystemSleeping else { return }
            self.hold.unmute()
        }
        invalidateVolumeSession()
        cancelAllBackgroundTasks()

        streamObserver.stop()
        earPause.stop()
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
        guard !holdRoute() else { return }
        defer { unmuteAfterReconnect() }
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
        hold.renew()
        guard !isSystemSleeping else { return }
        systemMonitor?.start()
        if hold.isActive { holdRoute(); return }
        guard !holdRoute() else { return }
        invalidateVolumeSession()
        cancelAllBackgroundTasks()
        releaseVirtualReceiverIfEngaged()
        pipeline.stop()
        reconnectPipeline()
        updateStreamObserverState()
    }

    private func handleMonitoredDeviceDisconnected() {
        guard !isSystemSleeping, !holdRoute() else { return }
        invalidateVolumeSession()
        invalidateRoutes()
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
        retryRecovery()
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
            // Before any clock, layout or default-output write: the Mac keeps playing as it is.
            if let realDevice, virtualReceiver.refusesAtmos(realDevice.id) { return .paused }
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
            defer { if !Task.isCancelled { self.activeLoadTask = nil } }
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
        afterClockTransaction: Bool = false
    ) {
        guard !isSystemSleeping, !hold.isActive else { refreshUI(); return }
        cancelStandbyTimer()
        let realDevice: OutputDeviceInfo?
        if routeBlocked {
            invalidateVolumeSession()
            guard let selected = virtualReceiver.followCurrentOutput() else {
                refreshUI()
                return
            }
            isStandbyActive = false
            virtualRoutingCooldownUntil = .distantPast
            realDevice = selected
        } else {
            realDevice = virtualReceiver.resolveRealPhysicalOutputDevice(preferredUIDs: preferences.enabledDeviceUIDs)
        }
        guard !restartLimit.blocks(realDevice?.uid) else { refreshUI(); return }
        guard virtualReceiver.validateHandoff(realDevice) else { invalidateVolumeSession(); refreshUI(); return }
        pluginLoadError = nil
        brirLoadError = nil
        roomBlockedStart = false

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
                if pendingPreset != nil {
                    pendingPreset = nil
                    pluginLoadError = "Could not switch presets. Select it again."
                    loadCause = .preset
                }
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
        case .waitingForAudio:
            isRunningTarget = false
            wantsVirtualEngaged = false
        case .paused:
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
                roomBlockedStart = true
                pipeline.rejectRoomConfiguration(realDevice, reason: brirLoadError ?? "Room unavailable")
                releaseVirtualReceiverIfEngaged()
                refreshUI()
                return
            }

            syncStoppedAU(ready: ready, rate: realDevice.sampleRate)
        }

        // A retiring callback can consume the incoming ticket before the new route exists.
        // Re-arm only while stopped; ordinary rate changes never reset an authorized session.
        if isRunningTarget && preferences.needsFirstSignalCheck {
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
                loadCause = .route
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
                loadCause = .route
            }
        } else if virtualReceiver.validateHandoff(realDevice) {
            virtualReceiver.finishHandoff()
        } else {
            invalidateVolumeSession()
            pipeline.stop()
            refreshUI()
            return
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
        cancelAutoRetry()
        invalidateRoutes()
        switchingTicket = nil
        pendingDeviceCheck = false
        pipeline.gainTransition = nil
        cancelStandbyTimer()
    }

    private func invalidateRoutes() {
        routes.invalidate()
        routeCompleted = routeRequests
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
        // The monitor keeps the room's speakers through silence; only Stage Off and Bypass remove them.
        // Standby unloads the room, so fall back to the chosen one.
        let monitored = pipeline.activeMusicBRIRPreset ?? availableBRIRPresets.first { $0.filename == preferences.musicBRIRFilename }
        let layout = pipeline.effectiveSpatialMode == .off ? .off
            : RoomSelection.mode(preferences.spatialMode, hasSurround: supportsSurround(monitored))
        let roomMask = pipeline.isBypassed ? nil : SignalMonitorWindowController.roomMask(
            for: layout,
            hasCenter: pipeline.isCenterFocusEnabled && pipeline.activeMusicBRIRPreset?.format.hasCenterChannel == true,
            hasHeights: monitored?.format == .atmos714_22ch,
            engine: telemetry.isStereoSpatialized ? telemetry.stereoSpeakerMask :
                (pipeline.effectiveSpatialMode.isSurround ? pipeline.activeSurroundMask : nil))
        let status = panelStatus()
        var isRunning = false
        if case .running = pipeline.state { isRunning = true }
        guard isRunning, !status.abnormal else {
            return SignalMonitorState(isRunning: isRunning && !status.muted, title: status.summary,
                                      chainSummary: status.summary, roomMask: roomMask, telemetry: telemetry)
        }

        // Only what the sound really passes through is named.
        let atmos = pipeline.isAtmos714Active && pipeline.isLiveMultichannelActive
        var room: String?
        if atmos {
            if !pipeline.isUsingAtmosFold && !isAtmosEQOnlyActive {
                room = pipeline.activeAtmosBRIRPreset.map { Self.cleanHeaderBRIRName($0.displayName) } ?? "Built-in"
            }
        } else if pipeline.effectiveSpatialMode != .off {
            let name = pipeline.activeMusicBRIRPreset.map { Self.cleanHeaderBRIRName($0.displayName) }
            if preferences.spatialMode.isSurround && pipeline.effectiveSpatialMode == .nearfield {
                room = [SpatialMode.nearfield.menuTitle, name].compactMap { $0 }.joined(separator: " · ")
            } else { room = name ?? pipeline.effectiveSpatialMode.menuTitle }
        }

        let source: String
        if atmos {
            source = "7.1.4"
        } else {
            switch preferences.sourceMode {
            case .allSystemAudio: source = "System Audio"
            case .selectedApps: source = "Selected Apps"
            case .atmos714: source = "Stereo"
            }
        }
        var nodes = [source]
        if pipeline.isBypassed {
            nodes.append("Bypassed")
        } else {
            if let room { nodes.append(room) }
            if !pipeline.isAUDetached, let name = pluginManager.selectedDescriptor?.name, !name.isEmpty {
                nodes.append(name)
            }
            if atmos && abs(preferences.atmosGainDB) >= 0.05 {
                nodes.append("Atmos " + PreferencesStore.formattedOutputGainDB(preferences.atmosGainDB))
            }
            if abs(preferences.outputGainDB) >= 0.05 {
                nodes.append(PreferencesStore.formattedOutputGainDB(preferences.outputGainDB))
            }
        }
        if let device = pipeline.currentOutputDevice?.name { nodes.append(device) }

        let title = pipeline.isBypassed ? "Bypassed"
            : [atmos ? "7.1.4" : "Stereo", room].compactMap { $0 }.joined(separator: " · ")
        return SignalMonitorState(isRunning: true, title: title, chainSummary: nodes.joined(separator: " → "),
                                  roomMask: roomMask, telemetry: telemetry)
    }

    // MARK: - Menu Bar ViewModel

    // MARK: - Status

    private struct PanelStatus {
        var visualState = MenuBarVisualState.waitingForAudio
        var summary = "Idle"
        var detail: String? = nil
        var action: PanelAction? = nil
        /// A fault, a change under way or a held output: not the ordinary running description.
        var abnormal = false
        var muted = false
    }

    private var isChanging: Bool {
        routeCompleted != routeRequests || roomSelection.isBusy
            || (activeLoadTask.map { !$0.isCancelled } ?? false)
    }

    private func faultFacts() -> FaultFacts {
        var facts = FaultFacts()
        if case .running = pipeline.state { facts.running = true }
        if case .error(_, let message) = pipeline.state {
            // The only report of a refused capture is the name of the call that failed.
            facts.start = message.contains("AudioHardwareCreateProcessTap") ? .captureDenied
                : roomBlockedStart ? .room : .other
        }
        facts.bypassed = pipeline.isBypassed
        facts.awaitingPlugin = pipeline.isAwaitingAU
        facts.outputFault = pipeline.hasAUOutputFault
        facts.pluginName = pluginManager.requestedDescriptor?.name
            ?? pluginManager.requestedPluginID.flatMap(preferences.pluginName) ?? "The plugin"
        facts.missingPlugin = pluginManager.requiresPlugin && pluginManager.requestedDescriptor == nil
        facts.issue = pluginManager.stateIssue
        facts.profile = profiles.cause
        facts.load = pluginLoadError == nil ? nil : loadCause
        facts.roomFailed = brirLoadError != nil
        facts.atmosFold = pipeline.isUsingAtmosFold && pipeline.isLiveMultichannelActive
        facts.clockFailed = failedClock != nil && preferences.sourceMode == .atmos714
        if preferences.sourceMode == .atmos714, case .paused(let device) = pipeline.state {
            facts.airPlayAtmos = preferences.isDeviceEnabled(device.uid) && virtualReceiver.refusesAtmos(device.id)
        }
        return facts
    }

    /// One text for the panel and the monitor. Reads only.
    private func panelStatus() -> PanelStatus {
        var status = PanelStatus()
        switch pipeline.state {
        case .idle:
            break
        case .waitingForAudio:
            status.summary = "Waiting for Audio"
        case .standby:
            status.visualState = .standby
            status.summary = (preferences.sourceMode == .atmos714) ? "Atmos 7.1.4 · Standby" : "Standby"
        case .paused(let device):
            if preferences.isDeviceEnabled(device.uid) && isAtmosFullPassthroughActive {
                status.visualState = .atmosPassthrough
                status.summary = "Atmos · Passthrough"
            } else {
                status.visualState = .paused
                status.summary = "Passthrough"
            }
        case .running:
            if pipeline.isBypassed {
                status.visualState = .bypassed
                status.summary = "Bypassed"
            } else {
                if pipeline.isAtmos714Active && pipeline.isLiveMultichannelActive {
                    status.visualState = .atmosActive
                } else if isAtmosEQOnlyActive {
                    status.visualState = .atmosEQOnly
                } else {
                    status.visualState = .active
                }
                status.summary = activeStatusSummary()
            }
            if let volumeNotice { status.summary = volumeNotice }
        case .error(_, let message):
            status.visualState = .error
            status.summary = "Audio did not start"
            status.detail = message
        }

        let facts = faultFacts()
        status.muted = facts.muted
        if let fault = Fault.detect(facts) {
            status.visualState = .error
            status.summary = fault.summary(muted: facts.muted)
            status.action = fault.action
            status.detail = pluginLoadError ?? brirLoadError ?? profiles.error ?? pluginManager.stateError ?? status.detail
            status.abnormal = true
        }

        if retryTask != nil || busySince.map({ ContinuousClock.now - $0 >= .milliseconds(500) }) == true {
            status.visualState = .waitingForAudio
            status.summary = "Switching…"
            status.action = nil
            status.detail = nil
            status.abnormal = true
        }

        if routeBlocked {
            status.visualState = .error
            status.action = nil
            status.detail = nil
            status.abnormal = true
            status.muted = hold.held != nil
            if let held = hold.held {
                status.summary = "Muted · \(held.name) disconnected"
                status.action = heldChoice().map(PanelAction.playOn)
            } else if virtualReceiver.recoveryOutcome == .pending {
                status.summary = "Waiting for Output Change"
            } else {
                status.summary = "Audio did not start"
                status.detail = "Choose an output in macOS, then reconnect."
            }
        }
        return status
    }

    /// Times the "Switching…" text and makes the one automatic attempt.
    private func followUp() {
        let changing = isChanging
        if !changing {
            busySince = nil
            busyRefreshTask?.cancel()
            busyRefreshTask = nil
        } else if busySince == nil {
            busySince = .now
            busyRefreshTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                self?.refreshUI()
            }
        }
        guard !changing, retryTask == nil, !isSystemSleeping, !routeBlocked else { return }
        if let fault = Fault.detect(faultFacts()) {
            if autoRetry.take(fault.retry, at: .now), let kind = fault.retry { startAutoRetry(kind) }
        } else if case .running = pipeline.state {
            autoRetry.healthy(at: .now)
        }
    }

    // MARK: - Menu Bar ViewModel

    private func refreshUI(rebuildSubmenus: Bool? = nil) {
        let shouldRebuild = rebuildSubmenus ?? (statusBarController?.isOpen == true || settingsController?.isVisible == true)

        followUp()
        earPause.update()
        if let descriptor = pluginManager.requestedDescriptor { preferences.rememberPluginName(descriptor.name, for: descriptor.id) }
        retitlePluginWindow()

        var model = MenuBarViewModel()
        let activeDevice = pipeline.currentOutputDevice ?? virtualReceiver.resolveRealPhysicalOutputDevice(
            preferredUIDs: preferences.enabledDeviceUIDs
        )
        let isEnabledForDevice = activeDevice.map { preferences.isDeviceEnabled($0.uid) } ?? false

        model.isBypassed = pipeline.isBypassed
        model.clipCount = pipeline.clipCount

        switch pipeline.state {
        case .idle:
            model.outputDeviceSummary = "Not Connected"
        case .waitingForAudio(let device), .standby(let device), .paused(let device), .running(let device):
            model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
        case .error(let device, _):
            model.outputDeviceSummary = device.map { "\($0.name) · \($0.formattedSampleRate)" } ?? "Output Unavailable"
        }

        let status = panelStatus()
        model.visualState = status.visualState
        model.statusSummary = status.summary
        model.statusDetail = status.detail
        model.action = status.action

        if shouldRebuild {
            let processes = CoreAudioHelpers.getAllAudioProcesses()
            var musicPreset = availableBRIRPresets.first { $0.filename == preferences.musicBRIRFilename }
            var atmosPreset = availableBRIRPresets.first { $0.filename == preferences.atmosBRIRFilename }
            // After a failed room, show the one that is still playing.
            if brirLoadError != nil && pipeline.isIOProcRunning {
                musicPreset = pipeline.activeMusicBRIRPreset
                if preferences.sourceMode == .atmos714 { atmosPreset = pipeline.activeAtmosBRIRPreset }
            }

            let supported = supportsSurround(musicPreset)
            model.spatialMode = RoomSelection.mode(preferences.spatialMode, hasSurround: supported)
            model.surroundSound = preferences.surroundSound
            model.isCenterFocusEnabled = preferences.isCenterFocusEnabled
            model.movingSpeakers = preferences.movingSpeakers
            model.musicIdeal = pipeline.musicIdeal
            model.atmosIdeal = pipeline.atmosIdeal && preferences.atmosMode == .fullProcessing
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
            model.musicBRIRSupportsSurround = supported
            model.musicBRIRSupportsCenter = musicPreset?.format.hasCenterChannel ?? false
            model.sourceMode = preferences.sourceMode
            model.isStageExpanded = preferences.showsStageOptions
            model.isExcludeCallsEnabled = preferences.isExcludeCallsEnabled
            model.selectableApps = AudioSourceCatalog.selectableApps(
                selectedBundleIDs: preferences.selectedAppBundleIDs,
                processes: processes
            )
            model.isEnabledForDevice = isEnabledForDevice
            model.activeDeviceName = activeDevice?.name
            model.presets = presets.presets.map { .init(id: $0.id, name: $0.name) }
            if let uid = editableProfileUID {
                let link = preferences.presetLink(for: uid)
                let pending = routeCompleted != routeRequests ? pendingPreset : nil
                model.selectedPresetID = pending?.id ?? presets.preset(link?.presetID)?.id
                model.isPresetEdited = pending == nil && model.selectedPresetID != nil && link?.isEdited == true
            }
            model.isAutoSampleRateEnabled = preferences.isAutoSampleRateEnabled
            model.atmosMode = preferences.atmosMode
            model.atmosGainDB = preferences.atmosGainDB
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
            if hold.held != nil {
                let choice = heldChoice()
                model.canReconnect = choice == nil
                model.outputDeviceSummary = choice?.name ?? "No Output"
            }
            model.canToggleDeviceTakeover = false
        }
        if model.action == nil {
            if !isEnabledForDevice, activeDevice != nil, !routeBlocked { model.action = .enableDevice }
            else if model.visualState == .error, model.canReconnect { model.action = .reconnect }
        }
        model.canToggleBypass = canBypass
        model.canEditSound = editableProfileUID != nil && !hold.isActive
        statusBarController?.apply(model, rebuildSubmenus: shouldRebuild)
        if shouldRebuild { settingsController?.apply(model) }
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
