import AppKit
import AudioToolbox
import CoreAudio

@MainActor
final class AppController {
    private static let generalTargetSampleRate: Double = 96_000.0
    private static let standbyTimeoutSeconds: Int = 30

    private let preferences = PreferencesStore()
    private let stateStore = AUStateStore()
    private lazy var pluginManager = AUPluginManager(stateStore: stateStore)
    private let pipeline = AudioPipelineCoordinator()
    private lazy var pluginWindowController = PluginWindowController(
        initialPinned: preferences.isPluginWindowPinned
    )
    private let streamObserver = AppleMusicStreamObserver()
    private let sampleRateController = SampleRateController()

    private var statusBarController: StatusBarController?
    private var systemMonitor: AudioSystemMonitor?
    private var pluginLoadError: String?
    private var activeLoadTask: Task<Void, Never>?
    private var sampleRateSwitchTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var standbyTimerTask: Task<Void, Never>?
    private var isSwitchingSampleRate = false
    private var isSystemSleeping = false
    private var isStandbyActive = false

    private var currentTrackFormat: AppleMusicTrackFormat?
    private var isAtmosFullPassthroughActive = false
    private var isAtmosEQOnlyActive = false

    func start() {
        pluginWindowController.onWillHideOrResign = { [weak self] in
            self?.pluginManager.saveCurrentStateNow()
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

        streamObserver.onTrackFormatDetected = { [weak self] format in
            self?.handleDetectedTrackFormat(format)
        }

        statusBarController = StatusBarController(
            actions: .init(
                onMenuWillOpen: { [weak self] in
                    self?.handleMenuWillOpen()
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
                onSelectAllSystemAudio: { [weak self] in
                    self?.selectAllSystemAudio()
                },
                onToggleExcludeCalls: { [weak self] in
                    self?.toggleExcludeCalls()
                },
                onToggleAppBundleID: { [weak self] bundleID in
                    self?.toggleSelectedApp(bundleID)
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
                onDefaultOutputDeviceChanged: { [weak self] in
                    self?.handleDefaultOutputDeviceChanged()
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
        pipeline.setSpatialMode(preferences.spatialMode)
        pipeline.isWideEnvelopmentEnabled = preferences.isWideEnvelopmentEnabled

        let processes = CoreAudioHelpers.getAllAudioProcesses()
        let activity = currentActivity(from: processes)
        if preferences.isAutoStandbyEnabled && !activity.anyTargetOutputting {
            isStandbyActive = true
        }

        reconnectPipeline()
        updateStreamObserverState()
        arbitrateSampleRateIfNeeded(activity: activity)
    }

    func shutdown() {
        cancelAllBackgroundTasks()

        streamObserver.stop()
        systemMonitor?.stop()
        systemMonitor = nil

        pluginManager.saveCurrentStateNow()
        pipeline.stop()
        pipeline.setAURenderBlock(nil)
        pluginWindowController.hide()
        pluginManager.unloadCurrentPlugin()
    }

    // MARK: - User Actions

    private func handleMenuWillOpen() {
        pluginManager.refreshAvailablePlugins()
        if pluginManager.selectedDescriptor == nil, !pluginManager.isExplicitlyNoneSelected {
            pluginManager.selectDescriptorWithoutLoading(pluginManager.preferredInitialPlugin())
        }
        refreshUI()
    }

    private func handleManualReconnect() {
        pluginManager.refreshAvailablePlugins()
        if pluginManager.selectedDescriptor == nil, !pluginManager.isExplicitlyNoneSelected {
            pluginManager.selectDescriptorWithoutLoading(pluginManager.preferredInitialPlugin())
        }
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

    private func toggleBypass() {
        guard case .running = pipeline.state else { return }
        pipeline.isBypassed.toggle()
        refreshUI()
    }

    private func selectSpatialMode(_ mode: SpatialMode) {
        preferences.spatialMode = mode
        pipeline.setSpatialMode(mode)
        refreshUI()
    }

    private func toggleWideEnvelopment() {
        guard preferences.spatialMode.usesSurroundHRTF else { return }
        preferences.isWideEnvelopmentEnabled.toggle()
        pipeline.isWideEnvelopmentEnabled = preferences.isWideEnvelopmentEnabled
        refreshUI()
    }

    private func selectAllSystemAudio() {
        guard preferences.sourceMode != .allSystemAudio else { return }
        preferences.sourceMode = .allSystemAudio
        cancelStandbyTimer()
        isStandbyActive = false
        updateStreamObserverState()
        applyAtmosPolicy(allowSmoothReconnect: false)
        let activity = currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
        if !arbitrateSampleRateIfNeeded(activity: activity, forceReconnectIfSameRate: true) {
            scheduleSmoothReconnect(preserveTapIfPossible: false, waitForSignalOnFadeIn: false)
        }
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
        if preferences.sourceMode == .allSystemAudio {
            // Switching from Global into Selected Apps starts cleanly with the clicked app checked.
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
        let activity = currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
        if !arbitrateSampleRateIfNeeded(activity: activity, forceReconnectIfSameRate: true) {
            scheduleSmoothReconnect(preserveTapIfPossible: false, waitForSignalOnFadeIn: false)
        }
    }

    private func toggleDeviceTakeover() {
        guard let device = currentOutputDeviceOrFetch() else { return }
        let nowEnabled = !preferences.isDeviceEnabled(device.uid)
        preferences.setDeviceEnabled(nowEnabled, for: device.uid)
        if !nowEnabled {
            pipeline.isBypassed = false
            cancelStandbyTimer()
            isStandbyActive = false
        } else {
            // Keep awake immediately on manual Enable so the user sees Active feedback right away.
            cancelStandbyTimer()
            isStandbyActive = false
        }
        scheduleSmoothReconnect(preserveTapIfPossible: false, waitForSignalOnFadeIn: false)
    }

    private func toggleAutoSampleRate() {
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
        guard let descriptor = pluginManager.selectedDescriptor else { return }
        if let unit = pluginManager.audioUnit {
            pluginWindowController.show(for: unit, title: descriptor.name)
            return
        }
        loadPlugin(descriptor, openWindowOnReady: true)
    }

    private func selectNonePlugin() {
        activeLoadTask?.cancel()
        activeLoadTask = nil
        pluginLoadError = nil
        pluginWindowController.hide()
        pluginWindowController.invalidateLoadedUnit()

        activeLoadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.pipeline.setAURenderBlockSmooth(nil)
            guard !Task.isCancelled else { return }
            self.pluginManager.selectNonePlugin()
            self.refreshUI()
        }
    }

    private func selectPlugin(at index: Int) {
        guard pluginManager.availablePlugins.indices.contains(index) else { return }
        let descriptor = pluginManager.availablePlugins[index]
        if descriptor == pluginManager.selectedDescriptor, pluginManager.audioUnit != nil {
            return
        }

        if shouldKeepPluginLoaded() {
            loadPlugin(descriptor, openWindowOnReady: false)
        } else {
            pluginManager.saveCurrentStateNow()
            pipeline.setAURenderBlock(nil)
            pluginWindowController.invalidateLoadedUnit()
            pluginManager.unloadInstanceKeepingSelection()
            pluginManager.selectDescriptorWithoutLoading(descriptor)
            refreshUI()
        }
    }

    // MARK: - Apple Music Format, Atmos & Smart Sample Rate Arbitration

    private func handleDetectedTrackFormat(_ track: AppleMusicTrackFormat, forceReconnect: Bool = false) {
        guard !isSystemSleeping else { return }
        currentTrackFormat = track

        let processes = CoreAudioHelpers.getAllAudioProcesses()
        let activity = currentActivity(from: processes)

        // Wake from standby immediately when Apple Music begins rendering a new track.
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
    /// Returns `true` if a sample-rate switch / reconnect task was scheduled.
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
            if let track = currentTrackFormat {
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
        sampleRateSwitchTask?.cancel()
        sampleRateSwitchTask = Task { @MainActor [weak self] in
            guard let self, !self.isSystemSleeping else { return }

            let device = try? CoreAudioHelpers.getDefaultOutputDeviceInfo()
            let isDeviceEnabled = device.map { self.preferences.isDeviceEnabled($0.uid) } ?? false
            let shouldBeRunning = isDeviceEnabled && !self.isAtmosFullPassthroughActive && !self.isStandbyActive

            if let device,
               let targetHardwareRate = SampleRateController.selectBestSupportedSampleRate(
                   target: targetRate,
                   supported: device.availableSampleRates
               ),
               abs(device.sampleRate - targetHardwareRate) >= 1.0
            {
                self.isSwitchingSampleRate = true
                defer { self.isSwitchingSampleRate = false }

                if shouldBeRunning {
                    await self.pipeline.suspendForSampleRateSwitch()
                    guard !Task.isCancelled, !self.isSystemSleeping else { return }

                    let confirmedRate: Double
                    do {
                        confirmedRate = try await self.sampleRateController.switchSampleRate(
                            device: device,
                            to: targetHardwareRate,
                            whileSwitching: { [weak self] in
                                guard let self else { return }
                                if self.pluginManager.audioUnit != nil {
                                    do {
                                        let updatedBlock = try self.pluginManager.updateSampleRate(targetHardwareRate)
                                        self.pipeline.setAURenderBlockWhileStopped(updatedBlock)
                                    } catch {
                                        self.pipeline.setAURenderBlockWhileStopped(nil)
                                        self.pluginLoadError = error.localizedDescription
                                    }
                                }
                                self.pipeline.updateSurroundSampleRateInPlace(targetHardwareRate)
                            }
                        )
                    } catch {
                        confirmedRate = (try? CoreAudioHelpers.getNominalSampleRate(device.id)) ?? device.sampleRate
                    }

                    guard !Task.isCancelled, !self.isSystemSleeping else { return }

                    if abs(confirmedRate - targetHardwareRate) >= 1.0 {
                        if self.pluginManager.audioUnit != nil {
                            let updatedBlock = try? self.pluginManager.updateSampleRate(confirmedRate)
                            self.pipeline.setAURenderBlockWhileStopped(updatedBlock)
                        }
                        self.pipeline.updateSurroundSampleRateInPlace(confirmedRate)
                    }

                    self.reconnectPipeline(preserveTapIfPossible: true, waitForSignalOnFadeIn: true)
                    return
                } else {
                    await self.pipeline.fadeOutAndStop()
                    guard !Task.isCancelled, !self.isSystemSleeping else { return }

                    _ = try? await self.sampleRateController.switchSampleRate(
                        device: device,
                        to: targetHardwareRate
                    )
                    guard !Task.isCancelled, !self.isSystemSleeping else { return }
                    self.reconnectPipeline()
                    return
                }
            }

            let isCurrentlyRunning = self.pipeline.isIOProcRunning
            if forceReconnectIfSameRate || (shouldBeRunning && !isCurrentlyRunning) || (!shouldBeRunning && isCurrentlyRunning) {
                if shouldBeRunning {
                    await self.pipeline.suspendForSampleRateSwitch()
                    guard !Task.isCancelled, !self.isSystemSleeping else { return }
                    self.reconnectPipeline(preserveTapIfPossible: true, waitForSignalOnFadeIn: true)
                } else {
                    await self.pipeline.fadeOutAndStop()
                    guard !Task.isCancelled, !self.isSystemSleeping else { return }
                    self.reconnectPipeline()
                }
            } else {
                self.refreshUI()
            }
        }
    }

    @discardableResult
    private func updateAtmosStateFlags(
        activity: (anyTargetOutputting: Bool, musicOutputting: Bool, otherMediaOutputting: Bool)
    ) -> Bool {
        let musicInScope = AudioSourceCatalog.includesAppleMusic(
            sourceMode: preferences.sourceMode,
            selectedBundleIDs: preferences.selectedAppBundleIDs
        )
        let isTrackAtmos = musicInScope && (currentTrackFormat?.isAtmos == true)
        // If Music is paused after an Atmos song and another media app (e.g. Infuse) is playing,
        // do not let stale Music Atmos metadata suppress Spatial for the active movie/video.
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
        let needsAtmosDetection = (preferences.atmosMode != .fullProcessing)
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

    private func updateStandbySchedule(
        for activity: (anyTargetOutputting: Bool, musicOutputting: Bool, otherMediaOutputting: Bool)
    ) {
        guard preferences.isAutoStandbyEnabled, !isSystemSleeping else {
            cancelStandbyTimer()
            return
        }

        if activity.anyTargetOutputting {
            cancelStandbyTimer()
            return
        }

        guard case .running = pipeline.state else { return }
        guard standbyTimerTask == nil else { return }

        standbyTimerTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(Self.standbyTimeoutSeconds))
            } catch {
                return
            }
            guard let self, !Task.isCancelled, !self.isSystemSleeping, self.preferences.isAutoStandbyEnabled else {
                return
            }
            self.standbyTimerTask = nil

            let latestActivity = self.currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
            guard !latestActivity.anyTargetOutputting else { return }

            self.isStandbyActive = true
            await self.pipeline.fadeOutAndStop()
            guard !Task.isCancelled, !self.isSystemSleeping, self.isStandbyActive else { return }
            _ = self.pipeline.start(mode: .standby)
            self.syncPluginLifecycleForCurrentState()
        }
    }

    private func cancelStandbyTimer() {
        standbyTimerTask?.cancel()
        standbyTimerTask = nil
    }

    // MARK: - System Event Handlers

    private func handleDefaultOutputDeviceChanged() {
        guard !isSwitchingSampleRate, !isSystemSleeping else { return }
        guard let newDevice = try? CoreAudioHelpers.getDefaultOutputDeviceInfo() else {
            reconnectPipeline()
            return
        }

        systemMonitor?.updateMonitoredOutputDevice(newDevice.id)

        if let current = pipeline.currentOutputDevice,
           current.uid == newDevice.uid,
           abs(current.sampleRate - newDevice.sampleRate) < 0.5
        {
            return
        }

        if !preferences.isDeviceEnabled(newDevice.uid) {
            pipeline.isBypassed = false
        }

        let activity = currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
        if preferences.isAutoSampleRateEnabled {
            if activity.musicOutputting,
               AudioSourceCatalog.includesAppleMusic(
                   sourceMode: preferences.sourceMode,
                   selectedBundleIDs: preferences.selectedAppBundleIDs
               ),
               let track = currentTrackFormat,
               let targetRate = SampleRateController.selectBestSupportedSampleRate(
                   target: track.sampleRate,
                   supported: newDevice.availableSampleRates
               ),
               abs(newDevice.sampleRate - targetRate) >= 1.0
            {
                scheduleSampleRateSwitch(targetRate: track.sampleRate, forceReconnectIfSameRate: true)
                return
            } else if !activity.musicOutputting,
                      activity.otherMediaOutputting,
                      let targetRate = SampleRateController.selectBestSupportedSampleRate(
                          target: Self.generalTargetSampleRate,
                          supported: newDevice.availableSampleRates
                      ),
                      abs(newDevice.sampleRate - targetRate) >= 1.0
            {
                scheduleSampleRateSwitch(targetRate: Self.generalTargetSampleRate, forceReconnectIfSameRate: true)
                return
            }
        }

        reconnectPipeline()
    }

    private func handleOutputSampleRateChanged() {
        guard !isSwitchingSampleRate, !isSystemSleeping else { return }
        guard let latestDevice = try? CoreAudioHelpers.getDefaultOutputDeviceInfo() else { return }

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
            if isStandbyActive {
                cancelStandbyTimer()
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

        let desiredMode = resolveDesiredStartMode(processes: processes)
        switch (pipeline.state, desiredMode) {
        case (.running, .running(let desiredTarget)):
            // Only smoothly retarget if the actual TapTarget changed (e.g., a call app launched
            // while Exclude Calls is enabled, or a selected app launched/exited).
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
        cancelAllBackgroundTasks()

        streamObserver.stop()
        pluginManager.saveCurrentStateNow()
        pipeline.stop()
        syncPluginLifecycleForCurrentState()
    }

    private func handleSystemDidWake() {
        isSystemSleeping = false
        systemMonitor?.start()
        let activity = currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
        isStandbyActive = preferences.isAutoStandbyEnabled && !activity.anyTargetOutputting
        reconnectPipeline()
        updateStreamObserverState()
        if activity.anyTargetOutputting {
            arbitrateSampleRateIfNeeded(activity: activity)
        }
    }

    private func handleAudioServiceRestarted() {
        guard !isSystemSleeping else { return }
        cancelAllBackgroundTasks()
        pipeline.stop()
        systemMonitor?.start()
        reconnectPipeline()
        updateStreamObserverState()
    }

    private func handleMonitoredDeviceDisconnected() {
        guard !isSwitchingSampleRate, !isSystemSleeping else { return }
        sampleRateSwitchTask?.cancel()
        sampleRateSwitchTask = nil
        cancelStandbyTimer()
        pipeline.stop()
        syncPluginLifecycleForCurrentState()
    }

    // MARK: - Pipeline & Plugin Coordination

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
        processes: [AudioProcessInfo]
    ) -> PipelineStartMode {
        let device = try? CoreAudioHelpers.getDefaultOutputDeviceInfo()
        let isEnabledForDevice = device.map { preferences.isDeviceEnabled($0.uid) } ?? false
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
        }
    }

    private func shouldWakeIntoRunning() -> Bool {
        guard !pipeline.isIOProcRunning else { return false }
        let processes = CoreAudioHelpers.getAllAudioProcesses()
        if case .running = resolveDesiredStartMode(processes: processes) {
            return true
        }
        return false
    }

    private func shouldKeepPluginLoaded() -> Bool {
        guard !isSystemSleeping else { return false }
        guard pluginManager.selectedDescriptor != nil else { return false }
        if pluginWindowController.isVisible {
            return true
        }
        if case .running = pipeline.state {
            return true
        }
        return false
    }

    private func syncPluginLifecycleForCurrentState() {
        if shouldKeepPluginLoaded() {
            if pluginManager.audioUnit == nil, let descriptor = pluginManager.selectedDescriptor {
                loadPlugin(descriptor, openWindowOnReady: false)
            }
        } else {
            activeLoadTask?.cancel()
            activeLoadTask = nil
            if pluginManager.audioUnit != nil {
                pluginManager.saveCurrentStateNow()
                pipeline.setAURenderBlock(nil)
                pluginWindowController.invalidateLoadedUnit()
                pluginManager.unloadInstanceKeepingSelection()
            }
        }
        refreshUI()
    }

    private func loadPlugin(_ descriptor: AUPluginDescriptor, openWindowOnReady: Bool) {
        activeLoadTask?.cancel()
        pluginLoadError = nil

        let targetSampleRate = currentOutputDeviceOrFetch()?.sampleRate ?? 48_000

        activeLoadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                await self.pipeline.setAURenderBlockSmooth(nil)
                guard !Task.isCancelled else { return }
                let unit = try await self.pluginManager.loadPlugin(descriptor, sampleRate: targetSampleRate)
                guard !Task.isCancelled else { return }
                await self.pipeline.setAURenderBlockSmooth(unit.renderBlock)
                if openWindowOnReady {
                    self.pluginWindowController.show(for: unit, title: descriptor.name)
                } else {
                    self.pluginWindowController.refreshIfVisible(for: unit, title: descriptor.name)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await self.pipeline.setAURenderBlockSmooth(nil)
                self.pluginWindowController.invalidateLoadedUnit()
                self.pluginLoadError = error.localizedDescription
            }
            self.refreshUI()
        }
    }

    private func scheduleSmoothReconnect(
        preserveTapIfPossible: Bool = false,
        waitForSignalOnFadeIn: Bool = false
    ) {
        reconnectTask?.cancel()
        reconnectTask = Task { @MainActor [weak self] in
            guard let self, !self.isSystemSleeping else { return }
            if preserveTapIfPossible {
                await self.pipeline.suspendForSampleRateSwitch()
            } else {
                await self.pipeline.fadeOutAndStop()
            }
            guard !Task.isCancelled, !self.isSystemSleeping else { return }
            self.reconnectPipeline(
                preserveTapIfPossible: preserveTapIfPossible,
                waitForSignalOnFadeIn: waitForSignalOnFadeIn
            )
        }
    }

    private func reconnectPipeline(
        preserveTapIfPossible: Bool = false,
        waitForSignalOnFadeIn: Bool = false
    ) {
        guard !isSystemSleeping else { return }
        pluginLoadError = nil

        let device = try? CoreAudioHelpers.getDefaultOutputDeviceInfo()
        if let device {
            systemMonitor?.updateMonitoredOutputDevice(device.id)
        }

        let processes = CoreAudioHelpers.getAllAudioProcesses()
        let activity = currentActivity(from: processes)
        _ = updateAtmosStateFlags(activity: activity)

        let startMode = resolveDesiredStartMode(processes: processes)
        let isRunningTarget: Bool
        if case .running = startMode {
            isRunningTarget = true
        } else {
            isRunningTarget = false
            pipeline.isBypassed = false
        }

        if !preserveTapIfPossible || !isRunningTarget {
            pipeline.stop()
        }

        if let device, isRunningTarget, pluginManager.audioUnit != nil {
            do {
                let updatedBlock = try pluginManager.updateSampleRate(device.sampleRate)
                pipeline.setAURenderBlockWhileStopped(updatedBlock)
            } catch {
                pipeline.setAURenderBlockWhileStopped(nil)
                pluginLoadError = error.localizedDescription
            }
        }

        _ = pipeline.start(
            mode: startMode,
            preserveTapIfPossible: preserveTapIfPossible && isRunningTarget,
            waitForSignalOnFadeIn: waitForSignalOnFadeIn
        )
        updateStandbySchedule(for: activity)
        syncPluginLifecycleForCurrentState()
    }

    private func cancelAllBackgroundTasks() {
        activeLoadTask?.cancel()
        activeLoadTask = nil
        sampleRateSwitchTask?.cancel()
        sampleRateSwitchTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        cancelStandbyTimer()
    }

    private func currentOutputDeviceOrFetch() -> OutputDeviceInfo? {
        if let cached = pipeline.currentOutputDevice {
            return cached
        }
        return try? CoreAudioHelpers.getDefaultOutputDeviceInfo()
    }

    // MARK: - Menu Bar ViewModel

    private func refreshUI() {
        var model = MenuBarViewModel()
        let activeDevice = pipeline.currentOutputDevice
        let isEnabledForDevice = activeDevice.map { preferences.isDeviceEnabled($0.uid) } ?? false
        let processes = CoreAudioHelpers.getAllAudioProcesses()

        model.isBypassed = pipeline.isBypassed
        model.spatialMode = preferences.spatialMode
        model.isWideEnvelopmentEnabled = preferences.isWideEnvelopmentEnabled
        model.sourceMode = preferences.sourceMode
        model.isExcludeCallsEnabled = preferences.isExcludeCallsEnabled
        model.selectableApps = AudioSourceCatalog.selectableApps(
            selectedBundleIDs: preferences.selectedAppBundleIDs,
            processes: processes
        )
        model.isEnabledForDevice = isEnabledForDevice
        model.isAutoSampleRateEnabled = preferences.isAutoSampleRateEnabled
        model.atmosMode = preferences.atmosMode
        model.isAutoStandbyEnabled = preferences.isAutoStandbyEnabled

        model.canToggleDeviceTakeover = (activeDevice != nil)
        model.canToggleSampleRate = true
        model.canReconnect = true
        model.availablePluginNames = pluginManager.availablePlugins.map(\.menuTitle)
        model.selectedPluginName = pluginManager.selectedDescriptor?.menuTitle
        model.canOpenPluginWindow = (pluginManager.selectedDescriptor != nil)
        model.showPrivacySettingsAction = false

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
            model.statusSummary = "Standby"
            model.canToggleBypass = false

        case .paused(let device):
            model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
            model.canToggleBypass = false
            if isEnabledForDevice && isAtmosFullPassthroughActive {
                model.visualState = .atmosPassthrough
                model.statusSummary = "Atmos Passthrough"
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
            } else if pipeline.isBypassed {
                model.visualState = .bypassed
                model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
                model.statusSummary = "Bypassed"
                model.canToggleBypass = true
            } else {
                model.visualState = isAtmosEQOnlyActive ? .atmosEQOnly : .active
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

        statusBarController?.apply(model)
    }

    private func activeStatusSummary() -> String {
        let pluginName = pluginManager.selectedDescriptor?.name
        if isAtmosEQOnlyActive {
            if let pluginName {
                return "Atmos EQ Only · \(pluginName)"
            }
            return "Atmos EQ Only"
        }

        var parts: [String] = []
        if pipeline.effectiveSpatialMode != .off {
            parts.append(pipeline.effectiveSpatialMode.menuTitle)
        }
        if let pluginName {
            parts.append(pluginName)
        }
        if parts.isEmpty {
            return "Active · Direct"
        }
        return "Active · " + parts.joined(separator: " · ")
    }
}
