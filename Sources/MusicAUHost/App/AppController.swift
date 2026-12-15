import AppKit
import AudioToolbox
import CoreAudio

@MainActor
final class AppController {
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
    private var isSwitchingSampleRate = false
    private var isSystemSleeping = false

    private var currentTrackFormat: AppleMusicTrackFormat?
    private var isAtmosAutoPassthroughActive = false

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
                onToggleDeviceTakeover: { [weak self] in
                    self?.toggleDeviceTakeover()
                },
                onToggleAutoSampleRate: { [weak self] in
                    self?.toggleAutoSampleRate()
                },
                onToggleAutoAtmosPassthrough: { [weak self] in
                    self?.toggleAutoAtmosPassthrough()
                },
                onOpenPluginWindow: { [weak self] in
                    self?.openPluginWindow()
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

        reconnectPipeline()
        updateStreamObserverState()
    }

    func shutdown() {
        activeLoadTask?.cancel()
        activeLoadTask = nil
        sampleRateSwitchTask?.cancel()
        sampleRateSwitchTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil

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
        if pluginManager.selectedDescriptor == nil {
            pluginManager.selectDescriptorWithoutLoading(pluginManager.preferredInitialPlugin())
        }
        refreshUI()
    }

    private func handleManualReconnect() {
        pluginManager.refreshAvailablePlugins()
        if pluginManager.selectedDescriptor == nil {
            pluginManager.selectDescriptorWithoutLoading(pluginManager.preferredInitialPlugin())
        }
        streamObserver.stop()
        reconnectPipeline()
        updateStreamObserverState()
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

    private func toggleDeviceTakeover() {
        guard let device = currentOutputDeviceOrFetch() else { return }
        let nowEnabled = !preferences.isDeviceEnabled(device.uid)
        preferences.setDeviceEnabled(nowEnabled, for: device.uid)
        if !nowEnabled {
            pipeline.isBypassed = false
        }
        scheduleSmoothReconnect()
    }

    private func toggleAutoSampleRate() {
        preferences.isAutoSampleRateEnabled.toggle()
        updateStreamObserverState()
        if preferences.isAutoSampleRateEnabled, let track = currentTrackFormat {
            handleDetectedTrackFormat(track)
        } else {
            refreshUI()
        }
    }

    private func toggleAutoAtmosPassthrough() {
        preferences.isAutoAtmosPassthroughEnabled.toggle()
        updateStreamObserverState()

        let shouldPassthroughAtmos = preferences.isAutoAtmosPassthroughEnabled && (currentTrackFormat?.isAtmos == true)
        if shouldPassthroughAtmos != isAtmosAutoPassthroughActive {
            isAtmosAutoPassthroughActive = shouldPassthroughAtmos
            if shouldPassthroughAtmos {
                pipeline.isBypassed = false
            }
            scheduleSmoothReconnect()
        } else {
            refreshUI()
        }
    }

    private func openPluginWindow() {
        guard let descriptor = pluginManager.selectedDescriptor else { return }
        if let unit = pluginManager.audioUnit {
            pluginWindowController.show(for: unit, title: descriptor.name)
            return
        }
        loadPlugin(descriptor, openWindowOnReady: true)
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

    // MARK: - Apple Music Track Format & Auto Sample Rate / Atmos

    private func handleDetectedTrackFormat(_ track: AppleMusicTrackFormat, forceReconnect: Bool = false) {
        guard !isSystemSleeping else { return }
        currentTrackFormat = track

        let shouldAtmosPassthrough = preferences.isAutoAtmosPassthroughEnabled && track.isAtmos
        let atmosStateChanged = (shouldAtmosPassthrough != isAtmosAutoPassthroughActive)
        isAtmosAutoPassthroughActive = shouldAtmosPassthrough
        if shouldAtmosPassthrough {
            pipeline.isBypassed = false
        }

        sampleRateSwitchTask?.cancel()
        sampleRateSwitchTask = Task { @MainActor [weak self] in
            guard let self, !self.isSystemSleeping else { return }

            let device = try? CoreAudioHelpers.getDefaultOutputDeviceInfo()
            let isDeviceEnabled = device.map { self.preferences.isDeviceEnabled($0.uid) } ?? false
            let shouldBeRunning = isDeviceEnabled && !self.isAtmosAutoPassthroughActive

            if self.preferences.isAutoSampleRateEnabled,
               let device,
               let targetHardwareRate = SampleRateController.selectBestSupportedSampleRate(
                   target: track.sampleRate,
                   supported: device.availableSampleRates
               ),
               abs(device.sampleRate - targetHardwareRate) >= 1.0
            {
                self.isSwitchingSampleRate = true
                defer { self.isSwitchingSampleRate = false }

                if shouldBeRunning {
                    // 1. Fade out over 25 ms S-curve, stop IOProc & Aggregate, while KEEPING the `.muted`
                    //    Process Tap alive so Music.app NEVER leaks raw audio during DAC re-clocking.
                    await self.pipeline.suspendForSampleRateSwitch()
                    guard !Task.isCancelled, !self.isSystemSleeping else { return }

                    // 2. Kick off hardware/DAC re-clocking and overlap AU + AUSpatialMixer sample-rate
                    //    updates in parallel while the hardware switches.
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

                    // 3. If the DAC fell back to a different rate than requested, re-sync AU & Surround.
                    if abs(confirmedRate - targetHardwareRate) >= 1.0 {
                        if self.pluginManager.audioUnit != nil {
                            let updatedBlock = try? self.pluginManager.updateSampleRate(confirmedRate)
                            self.pipeline.setAURenderBlockWhileStopped(updatedBlock)
                        }
                        self.pipeline.updateSurroundSampleRateInPlace(confirmedRate)
                    }

                    // 4. Recreate Aggregate reusing the already-live Process Tap, with signal-triggered
                    //    45 ms S-curve fade-in synced to the exact first sample after Music.app resumes.
                    self.pluginLoadError = nil
                    self.systemMonitor?.updateMonitoredOutputDevice(device.id)
                    _ = self.pipeline.start(
                        paused: false,
                        preserveTapIfPossible: true,
                        waitForSignalOnFadeIn: true
                    )
                    self.syncPluginLifecycleForCurrentState()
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

            if forceReconnect || atmosStateChanged || (shouldBeRunning && !isCurrentlyRunning) {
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

    private func updateStreamObserverState() {
        guard !isSystemSleeping else {
            streamObserver.stop()
            return
        }
        let shouldObserve = isMusicAppRunning()
            && (preferences.isAutoSampleRateEnabled || preferences.isAutoAtmosPassthroughEnabled)
        if shouldObserve {
            streamObserver.start()
        } else {
            streamObserver.stop()
        }
    }

    private func isMusicAppRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == AudioPipelineCoordinator.appleMusicBundleID
        }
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

        // Avoid double-reconnecting when switching to a device whose sample rate needs to match the track.
        if preferences.isAutoSampleRateEnabled,
           let track = currentTrackFormat,
           let targetRate = SampleRateController.selectBestSupportedSampleRate(
               target: track.sampleRate,
               supported: newDevice.availableSampleRates
           ),
           abs(newDevice.sampleRate - targetRate) >= 1.0
        {
            handleDetectedTrackFormat(track, forceReconnect: true)
            return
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

        let latestMusicPID = (try? CoreAudioHelpers.findProcessObjectID(
            bundleID: AudioPipelineCoordinator.appleMusicBundleID
        )) ?? nil

        let isEnabled = currentOutputDeviceOrFetch().map { preferences.isDeviceEnabled($0.uid) } ?? false
        guard isEnabled, !isAtmosAutoPassthroughActive else {
            return
        }

        switch pipeline.state {
        case .running:
            if latestMusicPID == nil {
                pipeline.isBypassed = false
                reconnectPipeline()
            } else if latestMusicPID != pipeline.connectedMusicProcessID {
                reconnectPipeline()
            }
        case .waitingForMusic, .idle, .error:
            if latestMusicPID != nil {
                reconnectPipeline()
            }
        case .paused:
            break
        }
    }

    private func handleMusicAppTerminated() {
        sampleRateSwitchTask?.cancel()
        sampleRateSwitchTask = nil
        streamObserver.stop()
        currentTrackFormat = nil
        isAtmosAutoPassthroughActive = false
        pipeline.isBypassed = false
        reconnectPipeline()
    }

    private func handleSystemWillSleep() {
        isSystemSleeping = true
        sampleRateSwitchTask?.cancel()
        sampleRateSwitchTask = nil
        activeLoadTask?.cancel()
        activeLoadTask = nil

        streamObserver.stop()
        pluginManager.saveCurrentStateNow()
        pipeline.stop()
        syncPluginLifecycleForCurrentState()
    }

    private func handleSystemDidWake() {
        isSystemSleeping = false
        systemMonitor?.start()
        reconnectPipeline()
        updateStreamObserverState()
    }

    private func handleAudioServiceRestarted() {
        guard !isSystemSleeping else { return }
        sampleRateSwitchTask?.cancel()
        sampleRateSwitchTask = nil
        pipeline.stop()
        systemMonitor?.start()
        reconnectPipeline()
        updateStreamObserverState()
    }

    private func handleMonitoredDeviceDisconnected() {
        guard !isSwitchingSampleRate, !isSystemSleeping else { return }
        sampleRateSwitchTask?.cancel()
        sampleRateSwitchTask = nil
        pipeline.stop()
        syncPluginLifecycleForCurrentState()
    }

    // MARK: - Pipeline & Plugin Coordination

    private func shouldKeepPluginLoaded() -> Bool {
        guard !isSystemSleeping else { return false }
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

    private func scheduleSmoothReconnect() {
        reconnectTask?.cancel()
        reconnectTask = Task { @MainActor [weak self] in
            guard let self, !self.isSystemSleeping else { return }
            await self.pipeline.fadeOutAndStop()
            guard !Task.isCancelled, !self.isSystemSleeping else { return }
            self.reconnectPipeline()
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

        let isEnabledForDevice = device.map { preferences.isDeviceEnabled($0.uid) } ?? false
        let shouldPause = !isEnabledForDevice || isAtmosAutoPassthroughActive
        if shouldPause {
            pipeline.isBypassed = false
        }

        if !preserveTapIfPossible || shouldPause {
            pipeline.stop()
        }

        if let device, pluginManager.audioUnit != nil {
            do {
                let updatedBlock = try pluginManager.updateSampleRate(device.sampleRate)
                pipeline.setAURenderBlockWhileStopped(updatedBlock)
            } catch {
                pipeline.setAURenderBlockWhileStopped(nil)
                pluginLoadError = error.localizedDescription
            }
        }

        _ = pipeline.start(
            paused: shouldPause,
            preserveTapIfPossible: preserveTapIfPossible && !shouldPause,
            waitForSignalOnFadeIn: waitForSignalOnFadeIn
        )
        syncPluginLifecycleForCurrentState()
    }

    private func currentOutputDeviceOrFetch() -> OutputDeviceInfo? {
        if let cached = pipeline.currentOutputDevice {
            return cached
        }
        return try? CoreAudioHelpers.getDefaultOutputDeviceInfo()
    }

    private func refreshUI() {
        var model = MenuBarViewModel()
        let activeDevice = pipeline.currentOutputDevice
        let isEnabledForDevice = activeDevice.map { preferences.isDeviceEnabled($0.uid) } ?? false

        model.isBypassed = pipeline.isBypassed
        model.spatialMode = preferences.spatialMode
        model.isWideEnvelopmentEnabled = preferences.isWideEnvelopmentEnabled
        model.isEnabledForDevice = isEnabledForDevice
        model.isAutoSampleRateEnabled = preferences.isAutoSampleRateEnabled
        model.isAutoAtmosPassthroughEnabled = preferences.isAutoAtmosPassthroughEnabled

        model.canToggleDeviceTakeover = (activeDevice != nil)
        model.canToggleSampleRate = true
        model.canToggleAtmos = true
        model.canReconnect = true
        model.availablePluginNames = pluginManager.availablePlugins.map(\.menuTitle)
        model.selectedPluginName = pluginManager.selectedDescriptor?.menuTitle
        model.canOpenPluginWindow = (pluginManager.selectedDescriptor != nil)
        model.showPrivacySettingsAction = false

        switch pipeline.state {
        case .idle:
            model.visualState = .waitingForMusic
            model.outputDeviceSummary = "Not Connected"
            model.musicMountSummary = "Idle"
            model.canToggleBypass = false

        case .waitingForMusic(let device):
            model.visualState = .waitingForMusic
            model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
            model.musicMountSummary = "Waiting for Music"
            model.canToggleBypass = false

        case .paused(let device):
            model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
            model.canToggleBypass = false
            if isEnabledForDevice && isAtmosAutoPassthroughActive {
                model.visualState = .atmosPassthrough
                model.musicMountSummary = "Atmos Passthrough"
            } else {
                model.visualState = .paused
                model.musicMountSummary = "Passthrough"
            }

        case .running(let device):
            if let pluginLoadError {
                model.visualState = .error
                model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
                model.musicMountSummary = "Plugin Error: \(pluginLoadError)"
                model.canToggleBypass = false
            } else if pipeline.isBypassed {
                model.visualState = .bypassed
                model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
                model.musicMountSummary = "Bypassed"
                model.canToggleBypass = true
            } else {
                model.visualState = .active
                model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
                if let pluginName = pluginManager.selectedDescriptor?.name {
                    model.musicMountSummary = "Active · \(pluginName)"
                } else {
                    model.musicMountSummary = "Connected to Music"
                }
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
                model.musicMountSummary = "Audio Capture Permission Required"
                model.showPrivacySettingsAction = true
            } else {
                model.musicMountSummary = message
            }
            model.canToggleBypass = false
        }

        statusBarController?.apply(model)
    }
}
