import AppKit
import AudioToolbox
import AVFoundation
import CoreAudio
import UniformTypeIdentifiers

@MainActor
final class AppController {
    private static let generalTargetSampleRate: Double = 96_000.0
    private static let standbyTimeoutSeconds: Int = 30

    private let preferences = PreferencesStore()
    private let stateStore = AUStateStore()
    private lazy var pluginManager = AUPluginManager(stateStore: stateStore)
    private let pipeline = AudioPipelineCoordinator()
    private let virtualReceiver = VirtualReceiverManager()
    private let brirLibrary = BRIRLibrary()
    private lazy var pluginWindowController = PluginWindowController(
        initialPinned: preferences.isPluginWindowPinned
    )
    private let streamObserver = AppleMusicStreamObserver()
    private let sampleRateController = SampleRateController()

    private var statusBarController: StatusBarController?
    private var systemMonitor: AudioSystemMonitor?
    private var availableBRIRPresets: [BRIRPreset] = []
    private var pluginLoadError: String?
    private var brirLoadError: String?
    private var activeLoadTask: Task<Void, Never>?
    private var musicBRIRSwapTask: Task<Void, Never>?
    private var atmosBRIRSwapTask: Task<Void, Never>?
    private var brirBatchSwapTask: Task<Void, Never>?
    private var microphonePermissionTask: Task<Void, Never>?
    private var sampleRateSwitchTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var standbyTimerTask: Task<Void, Never>?
    private var isSwitchingSampleRate = false
    private var isSystemSleeping = false
    private var isStandbyActive = false
    private var isMicrophonePermissionDenied = false
    private var virtualRoutingCooldownUntil: Date = .distantPast

    private var currentTrackFormat: AppleMusicTrackFormat?
    private var isAtmosFullPassthroughActive = false
    private var isAtmosEQOnlyActive = false

    func start() {
        // Recover cleanly if macOS default output was left on BlackHole 16ch from an unexpected reboot/crash.
        virtualReceiver.recoverIfStuckOnVirtualDeviceAtLaunch(preferredUIDs: preferences.enabledDeviceUIDs)

        virtualReceiver.onVirtualGainCompensationChanged = { [weak self] gain in
            self?.pipeline.renderEngine.setVirtualInputGain(gain)
        }

        brirLibrary.ensureDirectoryExists()
        availableBRIRPresets = brirLibrary.scanPresets()

        if preferences.sourceMode == .atmos714, !virtualReceiver.isVirtualReceiverAvailable {
            preferences.sourceMode = .allSystemAudio
        }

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
                onOpenMicrophoneSettings: { [weak self] in
                    self?.openMicrophonePrivacySettings()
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
        pipeline.setSpatialMode(preferences.spatialMode)
        pipeline.isWideEnvelopmentEnabled = preferences.isWideEnvelopmentEnabled
        pipeline.isCenterFocusEnabled = preferences.isCenterFocusEnabled
        pipeline.setAtmosGainLinear(preferences.atmosGain.linearGain)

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

        streamObserver.stop()
        systemMonitor?.stop()
        systemMonitor = nil

        pluginManager.saveCurrentStateNow()
        releaseVirtualReceiverIfEngaged()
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
        availableBRIRPresets = brirLibrary.scanPresets()
        refreshUI()
    }

    private func handleManualReconnect() {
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

    private func openMicrophonePrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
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

    private func toggleCenterFocus() {
        guard let preset = availableBRIRPresets.first(where: { $0.filename == preferences.musicBRIRFilename }),
              preset.format.hasCenterChannel,
              preferences.spatialMode != .off
        else {
            return
        }
        preferences.isCenterFocusEnabled.toggle()
        pipeline.isCenterFocusEnabled = preferences.isCenterFocusEnabled
        refreshUI()
    }

    // MARK: - BRIR Actions (Independent Music & Atmos 7.1.4 Engines)

    private func selectMusicBRIR(filename: String?) {
        preferences.musicBRIRFilename = filename
        brirLoadError = nil

        // When picking a custom Music BRIR while Spatial is Off (or 4ch BRIR under Surround),
        // fold the layout switch into the exact same atomic BRIR swap to prevent double transitions.
        var deferredSpatialMode: SpatialMode?
        if let filename, !filename.isEmpty, let preset = brirLibrary.preset(forFilename: filename) {
            if preferences.spatialMode == .off {
                preferences.spatialMode = .nearfield
                deferredSpatialMode = .nearfield
            } else if !preset.format.hasSurroundChannels && preferences.spatialMode.usesSurroundHRTF {
                preferences.spatialMode = .nearfield
                deferredSpatialMode = .nearfield
            }
        }

        swapMusicBRIRSmooth(updatedSpatialMode: deferredSpatialMode)
    }

    private func selectAtmosBRIR(filename: String?) {
        preferences.atmosBRIRFilename = filename
        brirLoadError = nil
        swapAtmosBRIRSmooth()
    }

    private func selectMusicBRIRRoomTail(_ tail: BRIRRoomTail) {
        guard preferences.musicBRIRRoomTail != tail else { return }
        preferences.musicBRIRRoomTail = tail
        if preferences.musicBRIRFilename != nil {
            swapMusicBRIRSmooth()
        } else {
            refreshUI()
        }
    }

    private func selectAtmosBRIRRoomTail(_ tail: BRIRRoomTail) {
        guard preferences.atmosBRIRRoomTail != tail else { return }
        preferences.atmosBRIRRoomTail = tail
        if preferences.sourceMode == .atmos714 && preferences.atmosBRIRFilename != nil {
            swapAtmosBRIRSmooth()
        } else {
            refreshUI()
        }
    }

    private func toggleBRIRAutoLevel() {
        preferences.isBRIRAutoLevelEnabled.toggle()
        reloadActiveBRIRsBatchSmooth()
    }

    private func reloadActiveBRIRsBatchSmooth() {
        brirBatchSwapTask?.cancel()
        musicBRIRSwapTask?.cancel()
        atmosBRIRSwapTask?.cancel()
        brirLoadError = nil

        let updateMusic = (preferences.musicBRIRFilename != nil)
        let updateAtmos = (preferences.sourceMode == .atmos714 && preferences.atmosBRIRFilename != nil)

        guard pipeline.isIOProcRunning, (updateMusic || updateAtmos) else {
            refreshUI()
            return
        }

        let musicPreset = updateMusic ? brirLibrary.preset(forFilename: preferences.musicBRIRFilename) : nil
        let atmosPreset = updateAtmos ? brirLibrary.preset(forFilename: preferences.atmosBRIRFilename) : nil
        let musicTail = preferences.musicBRIRRoomTail
        let atmosTail = preferences.atmosBRIRRoomTail
        let autoLevel = preferences.isBRIRAutoLevelEnabled
        let sampleRate = currentRealOutputDeviceOrFetch()?.sampleRate ?? 48_000.0
        let library = brirLibrary

        brirBatchSwapTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let (musicEngine, atmosEngine): (MIMOConvolverEngine?, MIMOConvolverEngine?) = try await Task.detached(priority: .userInitiated) {
                    var builtMusic: MIMOConvolverEngine?
                    var builtAtmos: MIMOConvolverEngine?
                    if let mp = musicPreset {
                        let prepared = try library.loadAndPrepare(
                            preset: mp,
                            targetSampleRate: sampleRate,
                            roomTail: musicTail,
                            autoLevel: autoLevel
                        )
                        builtMusic = MIMOConvolverEngine(prepared: prepared)
                    }
                    if let ap = atmosPreset {
                        let prepared = try library.loadAndPrepare(
                            preset: ap,
                            targetSampleRate: sampleRate,
                            roomTail: atmosTail,
                            autoLevel: autoLevel
                        )
                        builtAtmos = MIMOConvolverEngine(prepared: prepared)
                    }
                    return (builtMusic, builtAtmos)
                }.value
                guard !Task.isCancelled else { return }
                await self.pipeline.setBRIREnginesBatchSmooth(
                    music: musicEngine,
                    updateMusic: updateMusic,
                    atmos: atmosEngine,
                    updateAtmos: updateAtmos
                )
            } catch {
                guard !Task.isCancelled else { return }
                self.brirLoadError = error.localizedDescription
            }
            self.refreshUI()
        }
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

    private func swapMusicBRIRSmooth(updatedSpatialMode: SpatialMode? = nil) {
        brirBatchSwapTask?.cancel()
        musicBRIRSwapTask?.cancel()
        brirLoadError = nil

        guard pipeline.isIOProcRunning else {
            if let updatedSpatialMode {
                pipeline.setSpatialMode(updatedSpatialMode)
            }
            refreshUI()
            return
        }

        let filename = preferences.musicBRIRFilename
        let roomTail = preferences.musicBRIRRoomTail
        let autoLevel = preferences.isBRIRAutoLevelEnabled
        let sampleRate = currentRealOutputDeviceOrFetch()?.sampleRate ?? 48_000.0

        if updatedSpatialMode == nil,
           pipeline.matchesMusicBRIR(filename: filename, sampleRate: sampleRate, roomTail: roomTail, autoLevel: autoLevel)
        {
            refreshUI()
            return
        }

        guard let filename else {
            musicBRIRSwapTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.pipeline.setMusicBRIREngineSmooth(nil, updatedSpatialMode: updatedSpatialMode)
                self.refreshUI()
            }
            return
        }

        guard let preset = brirLibrary.preset(forFilename: filename) else {
            preferences.musicBRIRFilename = nil
            musicBRIRSwapTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.pipeline.setMusicBRIREngineSmooth(nil, updatedSpatialMode: updatedSpatialMode)
                self.refreshUI()
            }
            return
        }

        let library = brirLibrary
        musicBRIRSwapTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let engine: MIMOConvolverEngine? = try await Task.detached(priority: .userInitiated) {
                    let prepared = try library.loadAndPrepare(
                        preset: preset,
                        targetSampleRate: sampleRate,
                        roomTail: roomTail,
                        autoLevel: autoLevel
                    )
                    return MIMOConvolverEngine(prepared: prepared)
                }.value
                guard !Task.isCancelled else { return }
                if let engine {
                    await self.pipeline.setMusicBRIREngineSmooth(engine, updatedSpatialMode: updatedSpatialMode)
                } else {
                    self.brirLoadError = "Failed to initialize BRIR convolver"
                    await self.pipeline.setMusicBRIREngineSmooth(nil, updatedSpatialMode: updatedSpatialMode)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.brirLoadError = error.localizedDescription
                await self.pipeline.setMusicBRIREngineSmooth(nil, updatedSpatialMode: updatedSpatialMode)
            }
            self.refreshUI()
        }
    }

    private func swapAtmosBRIRSmooth() {
        brirBatchSwapTask?.cancel()
        atmosBRIRSwapTask?.cancel()
        brirLoadError = nil

        guard pipeline.isIOProcRunning, preferences.sourceMode == .atmos714 else {
            refreshUI()
            return
        }

        let filename = preferences.atmosBRIRFilename
        let roomTail = preferences.atmosBRIRRoomTail
        let autoLevel = preferences.isBRIRAutoLevelEnabled
        let sampleRate = currentRealOutputDeviceOrFetch()?.sampleRate ?? 48_000.0

        if pipeline.matchesAtmosBRIR(filename: filename, sampleRate: sampleRate, roomTail: roomTail, autoLevel: autoLevel) {
            refreshUI()
            return
        }

        guard let filename else {
            atmosBRIRSwapTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.pipeline.setAtmosBRIREngineSmooth(nil)
                self.refreshUI()
            }
            return
        }

        guard let preset = brirLibrary.preset(forFilename: filename) else {
            preferences.atmosBRIRFilename = nil
            atmosBRIRSwapTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.pipeline.setAtmosBRIREngineSmooth(nil)
                self.refreshUI()
            }
            return
        }

        let library = brirLibrary
        atmosBRIRSwapTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let engine: MIMOConvolverEngine? = try await Task.detached(priority: .userInitiated) {
                    let prepared = try library.loadAndPrepare(
                        preset: preset,
                        targetSampleRate: sampleRate,
                        roomTail: roomTail,
                        autoLevel: autoLevel
                    )
                    return MIMOConvolverEngine(prepared: prepared)
                }.value
                guard !Task.isCancelled else { return }
                if let engine {
                    await self.pipeline.setAtmosBRIREngineSmooth(engine)
                } else {
                    self.brirLoadError = "Failed to initialize BRIR convolver"
                    await self.pipeline.setAtmosBRIREngineSmooth(nil)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.brirLoadError = error.localizedDescription
                await self.pipeline.setAtmosBRIREngineSmooth(nil)
            }
            self.refreshUI()
        }
    }

    /// Synchronously builds and installs active Music (and Atmos when in 7.1.4 mode) BRIR engines
    /// while the IOProc is stopped (~3–6 ms, overlapping cleanly with DAC sample-rate re-clocking).
    /// Note: Even when Music and Atmos share the same BRIR file, they receive distinct `MIMOConvolverEngine`
    /// instances so mixed-playlist Stereo <-> Atmos crossfades never double-advance FDL state.
    private func prepareActiveBRIRsWhileStopped(sampleRate: Double) {
        brirLoadError = nil
        let musicRoomTail = preferences.musicBRIRRoomTail
        let atmosRoomTail = preferences.atmosBRIRRoomTail
        let autoLevel = preferences.isBRIRAutoLevelEnabled
        let needsAtmos = (preferences.sourceMode == .atmos714)

        let musicFilename = preferences.musicBRIRFilename
        let atmosFilename = needsAtmos ? preferences.atmosBRIRFilename : nil

        let musicNeedsLoad = !pipeline.matchesMusicBRIR(filename: musicFilename, sampleRate: sampleRate, roomTail: musicRoomTail, autoLevel: autoLevel)
        let atmosNeedsLoad = !pipeline.matchesAtmosBRIR(filename: atmosFilename, sampleRate: sampleRate, roomTail: atmosRoomTail, autoLevel: autoLevel)

        var cachedPrepared: (filename: String, roomTail: BRIRRoomTail, prepared: PreparedBRIR)?

        if musicNeedsLoad {
            if let musicFilename, let preset = brirLibrary.preset(forFilename: musicFilename) {
                do {
                    let prepared = try brirLibrary.loadAndPrepare(
                        preset: preset,
                        targetSampleRate: sampleRate,
                        roomTail: musicRoomTail,
                        autoLevel: autoLevel
                    )
                    cachedPrepared = (musicFilename, musicRoomTail, prepared)
                    if let engine = MIMOConvolverEngine(prepared: prepared) {
                        pipeline.setMusicBRIREngineWhileStopped(engine)
                    } else {
                        brirLoadError = "Failed to initialize BRIR convolver"
                        pipeline.setMusicBRIREngineWhileStopped(nil)
                    }
                } catch {
                    brirLoadError = error.localizedDescription
                    pipeline.setMusicBRIREngineWhileStopped(nil)
                }
            } else {
                if musicFilename != nil {
                    preferences.musicBRIRFilename = nil
                }
                pipeline.setMusicBRIREngineWhileStopped(nil)
            }
        }

        if atmosNeedsLoad {
            if let atmosFilename, let preset = brirLibrary.preset(forFilename: atmosFilename) {
                do {
                    let prepared: PreparedBRIR
                    if let cached = cachedPrepared, cached.filename == atmosFilename, cached.roomTail == atmosRoomTail {
                        prepared = cached.prepared
                    } else {
                        prepared = try brirLibrary.loadAndPrepare(
                            preset: preset,
                            targetSampleRate: sampleRate,
                            roomTail: atmosRoomTail,
                            autoLevel: autoLevel
                        )
                    }
                    if let engine = MIMOConvolverEngine(prepared: prepared) {
                        pipeline.setAtmosBRIREngineWhileStopped(engine)
                    } else {
                        brirLoadError = "Failed to initialize BRIR convolver"
                        pipeline.setAtmosBRIREngineWhileStopped(nil)
                    }
                } catch {
                    brirLoadError = error.localizedDescription
                    pipeline.setAtmosBRIREngineWhileStopped(nil)
                }
            } else {
                if atmosFilename != nil {
                    preferences.atmosBRIRFilename = nil
                }
                pipeline.setAtmosBRIREngineWhileStopped(nil)
            }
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
            && !isMicrophonePermissionDenied
        guard !alreadyRunningAtmos else { return }
        preferences.sourceMode = .atmos714
        cancelStandbyTimer()
        isStandbyActive = false
        updateStreamObserverState()
        applyAtmosPolicy(allowSmoothReconnect: false)

        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        switch micStatus {
        case .authorized:
            isMicrophonePermissionDenied = false
            scheduleSmoothSourceTransition(restoreVirtualFirst: false)

        case .notDetermined:
            isMicrophonePermissionDenied = false
            requestMicrophonePermissionAndActivateAtmos714()

        case .denied, .restricted:
            isMicrophonePermissionDenied = true
            scheduleSmoothSourceTransition(restoreVirtualFirst: true)

        @unknown default:
            isMicrophonePermissionDenied = false
            scheduleSmoothSourceTransition(restoreVirtualFirst: false)
        }
    }

    private func requestMicrophonePermissionAndActivateAtmos714() {
        microphonePermissionTask?.cancel()
        microphonePermissionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            NSApp.activate(ignoringOtherApps: true)
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            guard !Task.isCancelled, self.preferences.sourceMode == .atmos714 else { return }
            self.isMicrophonePermissionDenied = !granted
            if granted {
                self.scheduleSmoothSourceTransition(restoreVirtualFirst: false)
            } else {
                self.refreshUI()
            }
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
        let nowEnabled = !preferences.isDeviceEnabled(device.uid)
        preferences.setDeviceEnabled(nowEnabled, for: device.uid)
        if !nowEnabled {
            pipeline.isBypassed = false
            cancelStandbyTimer()
            isStandbyActive = false
        } else {
            cancelStandbyTimer()
            isStandbyActive = false
        }
        scheduleSmoothReconnect(
            preserveTapIfPossible: false,
            waitForSignalOnFadeIn: false,
            restoreVirtualOnStop: !nowEnabled
        )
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

    private func selectAtmosGain(_ preset: AtmosGainPreset) {
        guard preferences.atmosGain != preset else { return }
        preferences.atmosGain = preset
        pipeline.setAtmosGainLinear(preset.linearGain)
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
            if let track = currentTrackFormat {
                scheduleSampleRateSwitch(
                    targetRate: track.sampleRate,
                    forceReconnectIfSameRate: forceReconnectIfSameRate
                )
                return true
            }
            if preferences.sourceMode == .atmos714 {
                scheduleSampleRateSwitch(
                    targetRate: Self.generalTargetSampleRate,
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

        if preferences.sourceMode == .atmos714 && !activity.anyTargetOutputting {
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

            let device = self.virtualReceiver.resolveRealPhysicalOutputDevice(
                preferredUIDs: self.preferences.enabledDeviceUIDs
            )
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
                                if self.preferences.sourceMode == .atmos714 {
                                    self.virtualReceiver.syncVirtualSampleRate(targetHardwareRate)
                                }
                                if self.pluginManager.audioUnit != nil {
                                    do {
                                        let updatedBlock = try self.pluginManager.updateSampleRate(targetHardwareRate)
                                        self.pipeline.setAURenderBlockWhileStopped(updatedBlock)
                                    } catch {
                                        self.pipeline.setAURenderBlockWhileStopped(nil)
                                        self.pluginLoadError = error.localizedDescription
                                    }
                                }
                                self.prepareActiveBRIRsWhileStopped(sampleRate: targetHardwareRate)
                                self.pipeline.updateSurroundSampleRateInPlace(targetHardwareRate)
                            }
                        )
                    } catch {
                        confirmedRate = (try? CoreAudioHelpers.getNominalSampleRate(device.id)) ?? device.sampleRate
                    }

                    guard !Task.isCancelled, !self.isSystemSleeping else { return }

                    if abs(confirmedRate - targetHardwareRate) >= 1.0 {
                        if self.preferences.sourceMode == .atmos714 {
                            self.virtualReceiver.syncVirtualSampleRate(confirmedRate)
                        }
                        if self.pluginManager.audioUnit != nil {
                            let updatedBlock = try? self.pluginManager.updateSampleRate(confirmedRate)
                            self.pipeline.setAURenderBlockWhileStopped(updatedBlock)
                        }
                        self.prepareActiveBRIRsWhileStopped(sampleRate: confirmedRate)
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
        // Always observe Apple Music in Atmos 7.1.4 mode for lossless rate + Atmos intro hint!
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
            let realDevice = self.virtualReceiver.resolveRealPhysicalOutputDevice(
                preferredUIDs: self.preferences.enabledDeviceUIDs
            )
            _ = self.pipeline.start(mode: .standby, explicitOutputDevice: realDevice)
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

        guard let sysDefault = try? CoreAudioHelpers.getDefaultOutputDeviceInfo() else {
            reconnectPipeline()
            return
        }

        // Handle macOS Default Output pointing at `BlackHole 16ch`:
        if virtualReceiver.isVirtualReceiverUID(sysDefault.uid) {
            // 1) Echo of our own programmatic handoff while engaged or inside cooldown:
            //    keep HAL monitor anchored on the real physical DAC and ignore.
            if virtualReceiver.isEngaged || Date() < virtualRoutingCooldownUntil {
                if let realDevice = virtualReceiver.resolveRealPhysicalOutputDevice(
                    preferredUIDs: preferences.enabledDeviceUIDs
                ) {
                    systemMonitor?.updateMonitoredOutputDevice(realDevice.id)
                }
                return
            }

            // 2) User manually clicked `BlackHole 16ch` in Control Center while unengaged
            //    (e.g. switching back to Atmos after using Speakers/D3V).
            cancelStandbyTimer()
            isStandbyActive = false

            let targetPhysical = virtualReceiver.resolveRealPhysicalOutputDevice(
                preferredUIDs: preferences.enabledDeviceUIDs
            )
            if preferences.sourceMode == .atmos714,
               let targetPhysical,
               preferences.isDeviceEnabled(targetPhysical.uid)
            {
                systemMonitor?.updateMonitoredOutputDevice(targetPhysical.id)
                reconnectPipeline()
                return
            }

            // Never leave macOS stranded on silent unengaged `BlackHole 16ch`.
            virtualRoutingCooldownUntil = Date().addingTimeInterval(0.75)
            if let restored = virtualReceiver.restorePhysicalOutputFromUnengagedVirtual(
                preferredUIDs: preferences.enabledDeviceUIDs
            ) {
                systemMonitor?.updateMonitoredOutputDevice(restored.id)
            }
            reconnectPipeline()
            return
        }

        // Ignore echo notifications right after we programmatically restored the physical output.
        if Date() < virtualRoutingCooldownUntil && !virtualReceiver.isEngaged {
            if let current = pipeline.currentOutputDevice,
               current.uid == sysDefault.uid,
               abs(current.sampleRate - sysDefault.sampleRate) < 0.5
            {
                return
            }
        }

        // User switched macOS Default Output to a real physical device in Control Center:
        // Scheme A — NEVER silently downgrade `preferences.sourceMode` out of `.atmos714`!
        // Switching to a non-enabled device (e.g. Speakers/D3V) cleanly disengages & pauses;
        // switching back to an enabled headphone immediately re-engages Atmos 7.1.4.
        cancelStandbyTimer()
        isStandbyActive = false

        if virtualReceiver.isEngaged {
            virtualReceiver.disengageWithoutRestoringDefault()
        }

        systemMonitor?.updateMonitoredOutputDevice(sysDefault.id)

        if let current = pipeline.currentOutputDevice,
           current.uid == sysDefault.uid,
           abs(current.sampleRate - sysDefault.sampleRate) < 0.5,
           preferences.sourceMode != .atmos714
        {
            return
        }

        if !preferences.isDeviceEnabled(sysDefault.uid) {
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
                   supported: sysDefault.availableSampleRates
               ),
               abs(sysDefault.sampleRate - targetRate) >= 1.0
            {
                scheduleSampleRateSwitch(targetRate: track.sampleRate, forceReconnectIfSameRate: true)
                return
            } else if (preferences.sourceMode == .atmos714 && preferences.isDeviceEnabled(sysDefault.uid))
                || (!activity.musicOutputting && activity.otherMediaOutputting),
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
        guard !isSwitchingSampleRate, !isSystemSleeping else { return }

        // 1) Physical headphone/DAC unplugged while Atmos 7.1.4 kept macOS default on `BlackHole 16ch`:
        if virtualReceiver.isEngaged && !virtualReceiver.isEngagedPhysicalOutputStillPresent() {
            handleMonitoredDeviceDisconnected()
            return
        }

        // 2) System left on unengaged `BlackHole 16ch` when a physical device appeared/disappeared:
        if !virtualReceiver.isEngaged,
           let sysDefault = try? CoreAudioHelpers.getDefaultOutputDeviceInfo(),
           virtualReceiver.isVirtualReceiverUID(sysDefault.uid)
        {
            handleDefaultOutputDeviceChanged()
            return
        }

        // 3) Re-plugged enabled headphone while in Atmos 7.1.4 mode (macOS auto-switched default to it):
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
        guard !isSwitchingSampleRate, !isSystemSleeping else { return }
        guard let latestDevice = virtualReceiver.resolveRealPhysicalOutputDevice(
            preferredUIDs: preferences.enabledDeviceUIDs
        ) else { return }

        if let current = pipeline.currentOutputDevice,
           current.uid == latestDevice.uid,
           abs(current.sampleRate - latestDevice.sampleRate) < 0.5
        {
            return
        }

        if preferences.sourceMode == .atmos714 {
            virtualReceiver.syncVirtualSampleRate(latestDevice.sampleRate)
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
        cancelAllBackgroundTasks()

        streamObserver.stop()
        pluginManager.saveCurrentStateNow()
        releaseVirtualReceiverIfEngaged()
        pipeline.stop()
        syncPluginLifecycleForCurrentState()
    }

    private func handleSystemDidWake() {
        isSystemSleeping = false
        systemMonitor?.start()
        virtualReceiver.recoverIfStuckOnVirtualDeviceAtLaunch(preferredUIDs: preferences.enabledDeviceUIDs)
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
        cancelAllBackgroundTasks()
        releaseVirtualReceiverIfEngaged()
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
        isStandbyActive = false
        releaseVirtualReceiverIfEngaged()
        pipeline.stop()
        reconnectPipeline()
    }

    // MARK: - Pipeline & Plugin Coordination

    private func releaseVirtualReceiverIfEngaged() {
        guard virtualReceiver.isEngaged else { return }
        virtualRoutingCooldownUntil = Date().addingTimeInterval(0.75)
        virtualReceiver.restoreRealOutputIfEngaged(preferredUIDs: preferences.enabledDeviceUIDs)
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
            let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
            if micStatus == .denied || micStatus == .restricted {
                isMicrophonePermissionDenied = true
                return .paused
            }
            if micStatus == .notDetermined {
                isMicrophonePermissionDenied = false
                requestMicrophonePermissionAndActivateAtmos714()
                return .paused
            }
            isMicrophonePermissionDenied = false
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

        let targetSampleRate = currentRealOutputDeviceOrFetch()?.sampleRate ?? 48_000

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

    private func scheduleSmoothSourceTransition(restoreVirtualFirst: Bool) {
        reconnectTask?.cancel()
        reconnectTask = Task { @MainActor [weak self] in
            guard let self, !self.isSystemSleeping else { return }
            await self.pipeline.fadeOutAndStop()
            guard !Task.isCancelled, !self.isSystemSleeping else { return }
            if restoreVirtualFirst {
                self.releaseVirtualReceiverIfEngaged()
            }
            let activity = self.currentActivity(from: CoreAudioHelpers.getAllAudioProcesses())
            if !self.arbitrateSampleRateIfNeeded(activity: activity, forceReconnectIfSameRate: true) {
                self.reconnectPipeline(preserveTapIfPossible: false, waitForSignalOnFadeIn: false)
            }
        }
    }

    private func scheduleSmoothReconnect(
        preserveTapIfPossible: Bool = false,
        waitForSignalOnFadeIn: Bool = false,
        restoreVirtualOnStop: Bool = false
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
            if restoreVirtualOnStop {
                self.releaseVirtualReceiverIfEngaged()
            }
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
        brirLoadError = nil

        let realDevice = virtualReceiver.resolveRealPhysicalOutputDevice(preferredUIDs: preferences.enabledDeviceUIDs)
        if let realDevice {
            systemMonitor?.updateMonitoredOutputDevice(realDevice.id)
        }

        let processes = CoreAudioHelpers.getAllAudioProcesses()
        let activity = currentActivity(from: processes)
        _ = updateAtmosStateFlags(activity: activity)

        let startMode = resolveDesiredStartMode(processes: processes, realDevice: realDevice)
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
            // Keep BlackHole 16ch active as default output while in Atmos 7.1.4 Standby
            // so players keep seeing 7.1.4 and wake AudioStage immediately on Play.
            wantsVirtualEngaged = (preferences.sourceMode == .atmos714 && virtualReceiver.isEngaged)
            pipeline.isBypassed = false
        case .paused, .waitingForAudio:
            isRunningTarget = false
            wantsVirtualEngaged = false
            pipeline.isBypassed = false
        }

        if !wantsVirtualEngaged {
            releaseVirtualReceiverIfEngaged()
        }

        if !preserveTapIfPossible || !isRunningTarget {
            pipeline.stop(keepCustomBRIRs: isRunningTarget)
        }

        if let realDevice, isRunningTarget {
            prepareActiveBRIRsWhileStopped(sampleRate: realDevice.sampleRate)

            if pluginManager.audioUnit != nil {
                do {
                    let updatedBlock = try pluginManager.updateSampleRate(realDevice.sampleRate)
                    pipeline.setAURenderBlockWhileStopped(updatedBlock)
                } catch {
                    pipeline.setAURenderBlockWhileStopped(nil)
                    pluginLoadError = error.localizedDescription
                }
            }
        }

        // Phase 1 (Atmos 7.1.4): Configure BlackHole 16ch layout, sample rate, and 0 dB unity input volume
        // BEFORE creating and starting the Aggregate Device so Core Audio locks cleanly at the exact rate & 12ch layout!
        if case .runningAtmos714(let physicalOutput, let virtualDevice) = startMode {
            do {
                try virtualReceiver.prepareVirtualDeviceBeforeAggregate(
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

        // Start Atmos 7.1.4 Aggregate Device BEFORE switching Default Output -> BlackHole 16ch
        // so audio flows seamlessly from the very first frame.
        let resultingState = pipeline.start(
            mode: startMode,
            explicitOutputDevice: realDevice,
            preserveTapIfPossible: preserveTapIfPossible && isRunningTarget,
            waitForSignalOnFadeIn: waitForSignalOnFadeIn
        )

        // Phase 2 (Atmos 7.1.4): Switch macOS Default Output -> BlackHole 16ch now that IOProc is running.
        if case .runningAtmos714(let physicalOutput, let virtualDevice) = startMode,
           case .running = resultingState
        {
            do {
                virtualRoutingCooldownUntil = Date().addingTimeInterval(0.75)
                try virtualReceiver.activateDefaultOutput(
                    virtualDevice: virtualDevice,
                    physicalOutput: physicalOutput
                )
            } catch {
                releaseVirtualReceiverIfEngaged()
                pipeline.stop()
                pluginLoadError = error.localizedDescription
            }
        }

        updateStandbySchedule(for: activity)
        syncPluginLifecycleForCurrentState()
    }

    private func cancelAllBackgroundTasks() {
        activeLoadTask?.cancel()
        activeLoadTask = nil
        musicBRIRSwapTask?.cancel()
        musicBRIRSwapTask = nil
        atmosBRIRSwapTask?.cancel()
        atmosBRIRSwapTask = nil
        brirBatchSwapTask?.cancel()
        brirBatchSwapTask = nil
        microphonePermissionTask?.cancel()
        microphonePermissionTask = nil
        sampleRateSwitchTask?.cancel()
        sampleRateSwitchTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        cancelStandbyTimer()
    }

    private func currentRealOutputDeviceOrFetch() -> OutputDeviceInfo? {
        if let resolved = virtualReceiver.resolveRealPhysicalOutputDevice(preferredUIDs: preferences.enabledDeviceUIDs) {
            return resolved
        }
        return pipeline.currentOutputDevice
    }

    // MARK: - Menu Bar ViewModel

    private func refreshUI() {
        var model = MenuBarViewModel()
        let activeDevice = pipeline.currentOutputDevice ?? virtualReceiver.resolveRealPhysicalOutputDevice(
            preferredUIDs: preferences.enabledDeviceUIDs
        )
        let isEnabledForDevice = activeDevice.map { preferences.isDeviceEnabled($0.uid) } ?? false
        let processes = CoreAudioHelpers.getAllAudioProcesses()
        let musicPreset = availableBRIRPresets.first { $0.filename == preferences.musicBRIRFilename }
        let atmosPreset = availableBRIRPresets.first { $0.filename == preferences.atmosBRIRFilename }

        model.isBypassed = pipeline.isBypassed
        model.spatialMode = preferences.spatialMode
        model.isWideEnvelopmentEnabled = preferences.isWideEnvelopmentEnabled
        model.isCenterFocusEnabled = preferences.isCenterFocusEnabled
        model.isAtmos714Active = (preferences.sourceMode == .atmos714)
        model.isLiveMultichannelActive = pipeline.isLiveMultichannelActive
        model.isAtmos714Available = virtualReceiver.isVirtualReceiverAvailable
        model.musicBRIRFilename = musicPreset?.filename
        model.musicBRIRDisplayName = musicPreset?.displayName
        model.atmosBRIRFilename = atmosPreset?.filename
        model.atmosBRIRDisplayName = atmosPreset?.displayName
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
        model.isAutoStandbyEnabled = preferences.isAutoStandbyEnabled

        model.canToggleDeviceTakeover = (activeDevice != nil)
        model.canToggleSampleRate = true
        model.canReconnect = true
        model.availablePluginNames = pluginManager.availablePlugins.map(\.menuTitle)
        model.selectedPluginName = pluginManager.selectedDescriptor?.menuTitle
        model.canOpenPluginWindow = (pluginManager.selectedDescriptor != nil)
        model.showPrivacySettingsAction = false
        model.showMicrophoneSettingsAction = false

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
            model.statusSummary = (preferences.sourceMode == .atmos714) ? "Atmos 7.1.4 Standby" : "Standby"
            model.canToggleBypass = false

        case .paused(let device):
            model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
            model.canToggleBypass = false
            if isEnabledForDevice && preferences.sourceMode == .atmos714 && isMicrophonePermissionDenied {
                model.visualState = .error
                model.statusSummary = "Microphone Permission Required"
                model.showMicrophoneSettingsAction = true
            } else if isEnabledForDevice && isAtmosFullPassthroughActive {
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
            } else if let brirLoadError {
                model.visualState = .error
                model.outputDeviceSummary = "\(device.name) · \(device.formattedSampleRate)"
                model.statusSummary = "BRIR Error · \(brirLoadError)"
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

        statusBarController?.apply(model)
    }

    private func activeStatusSummary() -> String {
        let pluginName = pluginManager.selectedDescriptor?.name

        if pipeline.isAtmos714Active {
            if pipeline.isLiveMultichannelActive {
                var parts = ["Atmos 7.1.4"]
                if let brirName = pipeline.activeAtmosBRIRPreset?.displayName {
                    parts.append(brirName)
                }
                if let pluginName {
                    parts.append(pluginName)
                }
                return parts.joined(separator: " · ")
            } else {
                var parts = ["Stereo"]
                if pipeline.effectiveSpatialMode != .off {
                    parts.append(pipeline.effectiveSpatialMode.menuTitle)
                    if let brirName = pipeline.activeMusicBRIRPreset?.displayName {
                        parts.append(brirName)
                    }
                } else {
                    parts.append("Direct")
                }
                if let pluginName {
                    parts.append(pluginName)
                }
                return parts.joined(separator: " · ")
            }
        }

        if isAtmosEQOnlyActive {
            if let pluginName {
                return "Atmos EQ Only · \(pluginName)"
            }
            return "Atmos EQ Only"
        }

        var parts: [String] = []
        if pipeline.effectiveSpatialMode != .off {
            parts.append(pipeline.effectiveSpatialMode.menuTitle)
            if let brirName = pipeline.activeMusicBRIRPreset?.displayName {
                parts.append(brirName)
            }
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
