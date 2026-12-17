import AudioToolbox
import CoreAudio
import Foundation

@MainActor
enum PipelineState: Equatable {
    case idle
    case waitingForAudio(OutputDeviceInfo)
    case standby(OutputDeviceInfo)
    case paused(OutputDeviceInfo)
    case running(OutputDeviceInfo)
    case error(OutputDeviceInfo?, String)
}

enum PipelineStartMode: Sendable, Equatable {
    case running(TapTarget)
    case runningAtmos714(physicalOutput: OutputDeviceInfo, virtualDevice: VirtualReceiverDevice)
    case paused
    case standby
    case waitingForAudio
}

@MainActor
final class AudioPipelineCoordinator {
    nonisolated static let appleMusicBundleID = AudioSourceCatalog.appleMusicBundleID

    let renderEngine = RealtimeRenderEngine()

    private let tapManager = ProcessTapManager()
    private let aggregateManager = AggregateDeviceManager()
    private var ioProcID: AudioDeviceIOProcID?
    private var activeAggregateID: AudioDeviceID = kAudioObjectUnknown
    private var surroundEngine: SurroundHRTFEngine?
    private var surroundSampleRate: Double = 0
    private var discrete71Engine: Discrete71HRTFEngine?
    private var discrete71SampleRate: Double = 0
    private var musicBRIREngine: MIMOConvolverEngine?
    private var atmosBRIREngine: MIMOConvolverEngine?
    private var pendingMusicBRIREngine: MIMOConvolverEngine?
    private var pendingAtmosBRIREngine: MIMOConvolverEngine?
    private var deferredSurroundDisposeTask: Task<Void, Never>?
    private var activeSampleRate: Double = 48_000.0
    private var operationQueueTail: Task<Void, Never>?

    private(set) var requestedSpatialMode: SpatialMode = .off
    private(set) var isSpatialSuppressedForAtmos: Bool = false
    private(set) var isAtmos714Active: Bool = false

    private(set) var state: PipelineState = .idle
    private(set) var currentOutputDevice: OutputDeviceInfo?

    var isBypassed: Bool {
        get { renderEngine.isBypassed }
        set { renderEngine.isBypassed = newValue }
    }

    var isWideEnvelopmentEnabled: Bool {
        get { renderEngine.isWideEnvelopmentEnabled }
        set { renderEngine.isWideEnvelopmentEnabled = newValue }
    }

    var isCenterFocusEnabled: Bool {
        get { renderEngine.isCenterFocusEnabled }
        set { renderEngine.isCenterFocusEnabled = newValue }
    }

    var isAtmosTrackHintActive: Bool {
        get { renderEngine.isAtmosTrackHintActive }
        set { renderEngine.isAtmosTrackHintActive = newValue }
    }

    func setAtmosGainLinear(_ gain: Float) {
        renderEngine.setAtmosGainLinear(gain)
    }

    func setOutputGainLinear(_ gain: Float) {
        renderEngine.setOutputGainLinear(gain)
    }

    var isTelemetryEnabled: Bool {
        get { renderEngine.isTelemetryEnabled }
        set { renderEngine.isTelemetryEnabled = newValue }
    }

    var clipCount: UInt64 {
        renderEngine.clipCount
    }

    func resetClipCount() {
        renderEngine.resetClipCount()
    }

    func readTelemetrySnapshot() -> RenderTelemetrySnapshot {
        renderEngine.readTelemetrySnapshot()
    }

    func beginLoudnessMatchMeasurement() {
        renderEngine.beginLoudnessMatchMeasurement()
    }

    func finishLoudnessMatchMeasurement() -> LoudnessMatchMeasurement? {
        renderEngine.finishLoudnessMatchMeasurement()
    }

    func cancelLoudnessMatchMeasurement() {
        renderEngine.cancelLoudnessMatchMeasurement()
    }

    var isAutoClipGuardEnabled: Bool {
        get { renderEngine.isAutoClipGuardEnabled }
        set { renderEngine.isAutoClipGuardEnabled = newValue }
    }

    func consumePendingAutoClipTrimDB() -> Float {
        renderEngine.consumePendingAutoClipTrimDB()
    }

    func setOnLiveMultichannelChanged(_ handler: @escaping @Sendable () -> Void) {
        renderEngine.setOnLiveMultichannelChanged(handler)
    }

    func setOnAutoClipGuardTriggered(_ handler: @escaping @Sendable () -> Void) {
        renderEngine.setOnAutoClipGuardTriggered(handler)
    }

    /// Live indicator from the IOProc: `true` when Atmos 7.1.4 mode is currently receiving multichannel audio
    /// (`Ch 2..11` active or Apple Music Atmos track), `false` when auto-routed to the Stereo Music chain.
    var isLiveMultichannelActive: Bool {
        isAtmos714Active && renderEngine.isLiveMultichannelDetected
    }

    var effectiveSpatialMode: SpatialMode {
        isSpatialSuppressedForAtmos ? .off : requestedSpatialMode
    }

    var activeMusicBRIRPreset: BRIRPreset? {
        musicBRIREngine?.preset
    }

    var activeAtmosBRIRPreset: BRIRPreset? {
        atmosBRIREngine?.preset
    }

    func matchesMusicBRIR(filename: String?, sampleRate: Double, roomTail: BRIRRoomTail, autoLevel: Bool) -> Bool {
        guard let filename else {
            return musicBRIREngine == nil
        }
        guard let engine = musicBRIREngine else { return false }
        return engine.preset.filename == filename
            && abs(engine.sampleRate - sampleRate) < 0.5
            && engine.roomTail == roomTail
            && engine.autoLevelApplied == autoLevel
    }

    func matchesAtmosBRIR(filename: String?, sampleRate: Double, roomTail: BRIRRoomTail, autoLevel: Bool) -> Bool {
        guard let filename else {
            return atmosBRIREngine == nil
        }
        guard let engine = atmosBRIREngine else { return false }
        return engine.preset.filename == filename
            && abs(engine.sampleRate - sampleRate) < 0.5
            && engine.roomTail == roomTail
            && engine.autoLevelApplied == autoLevel
    }

    var currentTapTarget: TapTarget? {
        tapManager.currentTarget
    }

    var isIOProcRunning: Bool {
        activeAggregateID != kAudioObjectUnknown && ioProcID != nil
    }

    /// Updates user-requested spatial mode completely lock-free with ZERO `AudioDeviceStop` interruptions
    /// (works in BOTH Stereo Capture mode and Atmos 7.1.4 mixed-playlist Stereo tracks!).
    func setSpatialMode(_ newMode: SpatialMode) {
        requestedSpatialMode = newMode
        applyEffectiveSpatialMode()
    }

    /// Suppresses or restores spatial upmix lock-free (e.g. Stereo Atmos `EQ Only` mode) with ZERO `AudioDeviceStop`!
    func setSpatialSuppressedForAtmos(_ suppressed: Bool) {
        guard suppressed != isSpatialSuppressedForAtmos else { return }
        isSpatialSuppressedForAtmos = suppressed
        applyEffectiveSpatialMode()
    }

    /// Smoothly fades out master output (35 ms S-curve), swaps the AU renderBlock while render-suspended
    /// (ZERO AudioDeviceStop!), and fades back in (45 ms S-curve).
    func setAURenderBlockSmooth(_ renderBlock: AURenderBlock?) async {
        await runSerialized {
            guard self.isIOProcRunning else {
                self.renderEngine.setAURenderBlock(renderBlock)
                return
            }

            await self.withRenderSuspendedSmooth {
                self.renderEngine.setAURenderBlock(renderBlock)
            }
        }
    }

    /// Synchronous AU renderBlock update (for shutdown or when IOProc is already stopped).
    func setAURenderBlock(_ renderBlock: AURenderBlock?) {
        withIOProcPaused {
            renderEngine.setAURenderBlock(renderBlock)
            renderEngine.prepareForFadeIn(waitForSignal: false)
        }
    }

    /// Smoothly swaps the Music/Stereo BRIR convolver with ZERO `AudioDeviceStop`:
    /// - BRIR -> BRIR: 45 ms true zero-stop S-curve crossfade (zero silence dip!)
    /// - Built-in <-> BRIR (or simultaneous spatialMode switch): zero-stop mute-swap
    func setMusicBRIREngineSmooth(
        _ engine: MIMOConvolverEngine?,
        updatedSpatialMode: SpatialMode? = nil
    ) async {
        await runSerialized {
            guard self.isIOProcRunning else {
                if let updatedSpatialMode {
                    self.requestedSpatialMode = updatedSpatialMode
                    self.renderEngine.spatialMode = self.effectiveSpatialMode
                }
                self.setMusicBRIREngineWhileStopped(engine)
                return
            }

            if let newEngine = engine, self.musicBRIREngine != nil, updatedSpatialMode == nil {
                await self.performMusicBRIRTrueCrossfade(to: newEngine)
                return
            }

            let sr = self.currentOutputDevice?.sampleRate ?? 48_000.0
            await self.withRenderSuspendedSmooth {
                if let updatedSpatialMode {
                    self.requestedSpatialMode = updatedSpatialMode
                    self.renderEngine.spatialMode = self.effectiveSpatialMode
                }
                self.musicBRIREngine = engine
                self.pendingMusicBRIREngine = nil
                self.renderEngine.setMusicBRIREngine(engine)
                if engine != nil {
                    self.disposeSurroundEngineImmediately()
                } else if self.effectiveSpatialMode.usesSurroundHRTF {
                    self.ensureSurroundEngineStopped(sampleRate: sr)
                } else {
                    self.disposeSurroundEngineImmediately()
                }
            }
        }
    }

    /// Smoothly swaps the Atmos 7.1.4 BRIR convolver with ZERO `AudioDeviceStop`:
    /// - BRIR -> BRIR: 45 ms true zero-stop S-curve crossfade (zero silence dip!)
    /// - Built-in 12ch <-> Atmos BRIR: zero-stop mute-swap
    func setAtmosBRIREngineSmooth(_ engine: MIMOConvolverEngine?) async {
        await runSerialized {
            guard self.isIOProcRunning else {
                self.setAtmosBRIREngineWhileStopped(engine)
                return
            }

            if let newEngine = engine, self.atmosBRIREngine != nil {
                await self.performAtmosBRIRTrueCrossfade(to: newEngine)
                return
            }

            let sr = self.currentOutputDevice?.sampleRate ?? 48_000.0
            await self.withRenderSuspendedSmooth {
                self.atmosBRIREngine = engine
                self.pendingAtmosBRIREngine = nil
                self.renderEngine.setAtmosBRIREngine(engine)
                if self.isAtmos714Active {
                    if engine == nil {
                        self.ensureDiscrete71EngineStopped(sampleRate: sr)
                    } else {
                        self.disposeDiscrete71EngineImmediately(keepDiscreteModeFlag: true)
                    }
                }
            }
        }
    }

    /// Atomically updates one or both BRIR engines (e.g. toggling `BRIR Auto Level`) without racing transitions.
    func setBRIREnginesBatchSmooth(
        music: MIMOConvolverEngine?,
        updateMusic: Bool,
        atmos: MIMOConvolverEngine?,
        updateAtmos: Bool
    ) async {
        guard updateMusic || updateAtmos else { return }

        await runSerialized {
            if !self.isIOProcRunning {
                if updateMusic { self.setMusicBRIREngineWhileStopped(music) }
                if updateAtmos { self.setAtmosBRIREngineWhileStopped(atmos) }
                return
            }

            let canCrossfadeMusic = !updateMusic || (music != nil && self.musicBRIREngine != nil)
            let canCrossfadeAtmos = !updateAtmos || (atmos != nil && self.atmosBRIREngine != nil)

            if canCrossfadeMusic && canCrossfadeAtmos {
                let retainedOldMusic = (updateMusic ? self.musicBRIREngine : nil).map { Unmanaged.passRetained($0) }
                let retainedOldAtmos = (updateAtmos ? self.atmosBRIREngine : nil).map { Unmanaged.passRetained($0) }

                let musicNeedsCrossfade = updateMusic && self.isMusicBRIRChainCurrentlyActive
                let atmosNeedsCrossfade = updateAtmos && self.isAtmosBRIRChainCurrentlyActive

                if musicNeedsCrossfade, let newMusic = music {
                    self.pendingMusicBRIREngine = newMusic
                    self.renderEngine.beginMusicBRIRCrossfade(to: newMusic)
                }
                if atmosNeedsCrossfade, let newAtmos = atmos {
                    self.pendingAtmosBRIREngine = newAtmos
                    self.renderEngine.beginAtmosBRIRCrossfade(to: newAtmos)
                }

                if musicNeedsCrossfade || atmosNeedsCrossfade {
                    for _ in 0..<18 {
                        let mDone = !musicNeedsCrossfade || self.renderEngine.isMusicBRIRCrossfadeDone
                        let aDone = !atmosNeedsCrossfade || self.renderEngine.isAtmosBRIRCrossfadeDone
                        if (mDone && aDone) || !self.isIOProcRunning {
                            break
                        }
                        try? await Task.sleep(for: .milliseconds(5))
                    }
                }

                if updateMusic, let newMusic = music {
                    self.musicBRIREngine = newMusic
                    self.renderEngine.commitMusicBRIRCrossfade(to: newMusic)
                    self.pendingMusicBRIREngine = nil
                }
                if updateAtmos, let newAtmos = atmos {
                    self.atmosBRIREngine = newAtmos
                    self.renderEngine.commitAtmosBRIRCrossfade(to: newAtmos)
                    self.pendingAtmosBRIREngine = nil
                }

                await self.waitForOneIOCallback()
                retainedOldMusic?.release()
                retainedOldAtmos?.release()
                return
            }

            let sr = self.currentOutputDevice?.sampleRate ?? 48_000.0
            await self.withRenderSuspendedSmooth {
                if updateMusic {
                    self.musicBRIREngine = music
                    self.pendingMusicBRIREngine = nil
                    self.renderEngine.setMusicBRIREngine(music)
                    if music != nil {
                        self.disposeSurroundEngineImmediately()
                    } else if self.effectiveSpatialMode.usesSurroundHRTF {
                        self.ensureSurroundEngineStopped(sampleRate: sr)
                    } else {
                        self.disposeSurroundEngineImmediately()
                    }
                }
                if updateAtmos {
                    self.atmosBRIREngine = atmos
                    self.pendingAtmosBRIREngine = nil
                    self.renderEngine.setAtmosBRIREngine(atmos)
                    if self.isAtmos714Active {
                        if atmos == nil {
                            self.ensureDiscrete71EngineStopped(sampleRate: sr)
                        } else {
                            self.disposeDiscrete71EngineImmediately(keepDiscreteModeFlag: true)
                        }
                    }
                }
            }
        }
    }

    func setMusicBRIREngineWhileStopped(_ engine: MIMOConvolverEngine?) {
        musicBRIREngine = engine
        renderEngine.setMusicBRIREngine(engine)
        if engine != nil {
            disposeSurroundEngineImmediately()
        }
    }

    func setAtmosBRIREngineWhileStopped(_ engine: MIMOConvolverEngine?) {
        atmosBRIREngine = engine
        renderEngine.setAtmosBRIREngine(engine)
    }

    /// Smoothly fades master output down to silence over 35 ms S-curve, stops IOProc and destroys
    /// ONLY the Aggregate Device — intentionally keeping the `.muted` Process Tap AND built-in spatial engines
    /// alive so audio sources never leak raw audio while the DAC re-clocks.
    func suspendForSampleRateSwitch() async {
        await runSerialized {
            self.deferredSurroundDisposeTask?.cancel()
            self.deferredSurroundDisposeTask = nil

            if self.isIOProcRunning {
                await self.waitForMasterFadeOut()
            }

            self.stopIOAndAggregateKeepingTapAndSurround()
        }
    }

    /// Updates built-in spatial engines in-place while IOProc is stopped (overlapping with DAC re-clocking).
    func updateSurroundSampleRateInPlace(_ sampleRate: Double) {
        guard !isIOProcRunning else { return }

        if isAtmos714Active {
            if atmosBRIREngine == nil {
                ensureDiscrete71EngineStopped(sampleRate: sampleRate)
            } else {
                disposeDiscrete71EngineImmediately(keepDiscreteModeFlag: true)
            }
        }

        if musicBRIREngine != nil {
            disposeSurroundEngineImmediately()
        } else if effectiveSpatialMode.usesSurroundHRTF {
            ensureSurroundEngineStopped(sampleRate: sampleRate)
        } else {
            disposeSurroundEngineImmediately()
        }
    }

    /// Updates the AU render block directly while the IOProc is already stopped (e.g., during sample-rate switch).
    func setAURenderBlockWhileStopped(_ renderBlock: AURenderBlock?) {
        guard !isIOProcRunning else {
            setAURenderBlock(renderBlock)
            return
        }
        renderEngine.setAURenderBlock(renderBlock)
    }

    /// Smoothly fades master output down to silence over 35 ms S-curve before stopping the audio pipeline.
    func fadeOutAndStop() async {
        await runSerialized {
            if self.isIOProcRunning {
                await self.waitForMasterFadeOut()
            }
            self.stop()
        }
    }

    @discardableResult
    func start(
        mode: PipelineStartMode,
        explicitOutputDevice: OutputDeviceInfo? = nil,
        preserveTapIfPossible: Bool = false,
        waitForSignalOnFadeIn: Bool = false
    ) -> PipelineState {
        let shouldPreserve: Bool
        if case .running = mode, preserveTapIfPossible {
            shouldPreserve = true
        } else if case .runningAtmos714 = mode, preserveTapIfPossible {
            shouldPreserve = true
        } else {
            shouldPreserve = false
        }

        if shouldPreserve {
            stopIOAndAggregateKeepingTapAndSurround()
        } else {
            stop(keepCustomBRIRs: true)
        }

        let outputDevice: OutputDeviceInfo
        if let explicitOutputDevice {
            outputDevice = explicitOutputDevice
            currentOutputDevice = outputDevice
        } else {
            do {
                outputDevice = try CoreAudioHelpers.getDefaultOutputDeviceInfo()
                currentOutputDevice = outputDevice
            } catch {
                stop()
                state = .error(nil, error.localizedDescription)
                return state
            }
        }

        switch mode {
        case .paused:
            stop()
            state = .paused(outputDevice)
            return state

        case .standby:
            stop()
            state = .standby(outputDevice)
            return state

        case .waitingForAudio:
            stop()
            state = .waitingForAudio(outputDevice)
            return state

        case .running(let target):
            do {
                disposeDiscrete71EngineImmediately(keepDiscreteModeFlag: false)
                setAtmosBRIREngineWhileStopped(nil)
                isAtmos714Active = false

                let tapUID: String
                if preserveTapIfPossible, let reused = tapManager.reusableTap(for: target) {
                    tapUID = reused.tapUID
                } else {
                    tapUID = try tapManager.createTap(for: target).tapUID
                }

                let aggregateID = try aggregateManager.createAggregateDevice(
                    outputDeviceUID: outputDevice.uid,
                    tapUID: tapUID
                )
                activeAggregateID = aggregateID

                let validIOProcID = try renderEngine.registerIOProc(on: aggregateID)
                ioProcID = validIOProcID

                let effective = effectiveSpatialMode
                activeSampleRate = outputDevice.sampleRate
                renderEngine.spatialMode = effective
                renderEngine.setSampleRate(outputDevice.sampleRate)

                if let brir = musicBRIREngine, abs(brir.sampleRate - outputDevice.sampleRate) >= 0.5 {
                    setMusicBRIREngineWhileStopped(nil)
                }

                if musicBRIREngine != nil {
                    musicBRIREngine?.resetState()
                    disposeSurroundEngineImmediately()
                } else if effective.usesSurroundHRTF {
                    ensureSurroundEngineStopped(sampleRate: outputDevice.sampleRate)
                } else {
                    disposeSurroundEngineImmediately()
                }

                renderEngine.prepareForFadeIn(waitForSignal: waitForSignalOnFadeIn)
                renderEngine.isActive = true
                let startStatus = AudioDeviceStart(aggregateID, validIOProcID)
                guard startStatus == noErr else {
                    throw CoreAudioError.osStatus(startStatus, "AudioDeviceStart")
                }

                state = .running(outputDevice)
                return state
            } catch {
                stop()
                state = .error(outputDevice, error.localizedDescription)
                return state
            }

        case .runningAtmos714(let physicalOutput, let virtualDevice):
            do {
                currentOutputDevice = physicalOutput

                let atmosTarget = TapTarget.multichannelDevice(
                    deviceUID: virtualDevice.uid,
                    sampleRate: physicalOutput.sampleRate
                )
                let tapUID: String
                if preserveTapIfPossible, let reused = tapManager.reusableTap(for: atmosTarget) {
                    tapUID = reused.tapUID
                } else {
                    tapUID = try tapManager.createTap(for: atmosTarget).tapUID
                }

                let aggregateID = try aggregateManager.createAggregateDevice(
                    outputDeviceUID: physicalOutput.uid,
                    tapUID: tapUID
                )
                activeAggregateID = aggregateID

                let validIOProcID = try renderEngine.registerIOProc(on: aggregateID)
                ioProcID = validIOProcID

                let effective = effectiveSpatialMode
                renderEngine.spatialMode = effective

                if let brir = musicBRIREngine, abs(brir.sampleRate - physicalOutput.sampleRate) >= 0.5 {
                    setMusicBRIREngineWhileStopped(nil)
                }
                if let brir = atmosBRIREngine, abs(brir.sampleRate - physicalOutput.sampleRate) >= 0.5 {
                    setAtmosBRIREngineWhileStopped(nil)
                }

                // Prepare Multichannel 12ch engine (Custom Atmos BRIR or Built-in 12ch Hybrid HRTF)
                if atmosBRIREngine != nil {
                    atmosBRIREngine?.resetState()
                    disposeDiscrete71EngineImmediately(keepDiscreteModeFlag: true)
                } else {
                    ensureDiscrete71EngineStopped(sampleRate: physicalOutput.sampleRate)
                }

                // Prepare Stereo Music fallback engine for mixed Atmos + Stereo playlists!
                if musicBRIREngine != nil {
                    musicBRIREngine?.resetState()
                    disposeSurroundEngineImmediately()
                } else if effective.usesSurroundHRTF {
                    ensureSurroundEngineStopped(sampleRate: physicalOutput.sampleRate)
                } else {
                    disposeSurroundEngineImmediately()
                }

                isAtmos714Active = true
                activeSampleRate = physicalOutput.sampleRate
                renderEngine.setSampleRate(physicalOutput.sampleRate)
                renderEngine.prepareForFadeIn(waitForSignal: waitForSignalOnFadeIn)
                renderEngine.isActive = true
                let startStatus = AudioDeviceStart(aggregateID, validIOProcID)
                guard startStatus == noErr else {
                    throw CoreAudioError.osStatus(startStatus, "AudioDeviceStart (Atmos 7.1.4)")
                }

                state = .running(physicalOutput)
                return state
            } catch {
                stop()
                state = .error(physicalOutput, error.localizedDescription)
                return state
            }
        }
    }

    /// Strict ordered synchronous teardown:
    /// AudioDeviceStop -> AudioDeviceDestroyIOProcID -> AudioHardwareDestroyAggregateDevice -> AudioHardwareDestroyProcessTap
    func stop(keepCustomBRIRs: Bool = false) {
        deferredSurroundDisposeTask?.cancel()
        deferredSurroundDisposeTask = nil

        renderEngine.setRenderSuspended(false)
        renderEngine.isActive = false

        if activeAggregateID != kAudioObjectUnknown, let validIOProcID = ioProcID {
            _ = AudioDeviceStop(activeAggregateID, validIOProcID)
            _ = AudioDeviceDestroyIOProcID(activeAggregateID, validIOProcID)
            ioProcID = nil
        }

        disposeSurroundEngineImmediately()
        disposeDiscrete71EngineImmediately(keepDiscreteModeFlag: false)
        isAtmos714Active = false
        pendingMusicBRIREngine = nil
        pendingAtmosBRIREngine = nil

        if !keepCustomBRIRs {
            setMusicBRIREngineWhileStopped(nil)
            setAtmosBRIREngineWhileStopped(nil)
        }

        aggregateManager.destroyAggregateDevice()
        activeAggregateID = kAudioObjectUnknown

        tapManager.destroyTap()

        if let outputDevice = currentOutputDevice {
            state = .paused(outputDevice)
        } else {
            state = .idle
        }
    }

    // MARK: - Private

    private func applyEffectiveSpatialMode() {
        deferredSurroundDisposeTask?.cancel()
        deferredSurroundDisposeTask = nil

        let targetMode = effectiveSpatialMode

        // When a Custom Music BRIR is active, MIMOConvolverEngine handles Nearfield / Surround 4.0 / Surround 6.0 natively!
        if musicBRIREngine != nil {
            renderEngine.spatialMode = targetMode
            disposeSurroundEngineImmediately()
            return
        }

        let newNeedsSurround = targetMode.usesSurroundHRTF

        if !isIOProcRunning {
            renderEngine.spatialMode = targetMode
            if !newNeedsSurround {
                disposeSurroundEngineImmediately()
            }
            return
        }

        if newNeedsSurround {
            let sr = currentOutputDevice?.sampleRate ?? 48_000.0
            if surroundEngine == nil || abs(surroundSampleRate - sr) >= 0.5 {
                if let created = try? SurroundHRTFEngine(sampleRate: sr) {
                    surroundEngine = created
                    surroundSampleRate = sr
                    renderEngine.setLiveSurroundEngine(created)
                }
            } else if let existing = surroundEngine {
                renderEngine.setLiveSurroundEngine(existing)
            }
            renderEngine.spatialMode = targetMode
        } else {
            renderEngine.spatialMode = targetMode
            if surroundEngine != nil {
                scheduleDeferredSurroundDisposal()
            }
        }
    }

    private func stopIOAndAggregateKeepingTapAndSurround() {
        deferredSurroundDisposeTask?.cancel()
        deferredSurroundDisposeTask = nil

        renderEngine.setRenderSuspended(false)
        renderEngine.isActive = false
        if activeAggregateID != kAudioObjectUnknown, let validIOProcID = ioProcID {
            _ = AudioDeviceStop(activeAggregateID, validIOProcID)
            _ = AudioDeviceDestroyIOProcID(activeAggregateID, validIOProcID)
            ioProcID = nil
        }

        aggregateManager.destroyAggregateDevice()
        activeAggregateID = kAudioObjectUnknown
    }

    /// Waits for 35 ms S-curve fade-out + 30 ms hardware DMA pure-zero drain before `AudioDeviceStop`.
    private func waitForMasterFadeOut() async {
        renderEngine.requestMasterFadeOut()
        for _ in 0..<28 {
            if renderEngine.isMasterFadedOut || !isIOProcRunning {
                break
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Zero-stop mute-swap helper: fades master to 0.0 (35 ms S-curve), suspends RT render body while
    /// keeping the Core Audio IOProc alive streaming pure digital zeros, executes `body`, and fades back in (45 ms).
    private func withRenderSuspendedSmooth(_ body: () -> Void) async {
        renderEngine.requestMasterFadeOut()
        for _ in 0..<18 {
            if renderEngine.isMasterMutedZero || !isIOProcRunning {
                break
            }
            try? await Task.sleep(for: .milliseconds(5))
        }

        guard isIOProcRunning else {
            body()
            return
        }

        renderEngine.setRenderSuspended(true)
        for _ in 0..<25 {
            if !renderEngine.isInRenderBody || !isIOProcRunning {
                break
            }
            try? await Task.sleep(for: .milliseconds(1))
        }

        body()

        if isIOProcRunning {
            renderEngine.prepareForFadeIn(waitForSignal: false)
        }
        renderEngine.setRenderSuspended(false)
    }

    /// Serializes async pipeline mutations so concurrent tasks never interleave `withRenderSuspendedSmooth`,
    /// `waitForMasterFadeOut`, or BRIR crossfade state transitions.
    private func runSerialized(_ operation: @escaping @MainActor () async -> Void) async {
        let previous = operationQueueTail
        let task = Task { @MainActor in
            await previous?.value
            await operation()
        }
        operationQueueTail = task
        await task.value
    }

    private var isMusicBRIRChainCurrentlyActive: Bool {
        !renderEngine.isBypassed && effectiveSpatialMode != .off && (!isAtmos714Active || !isLiveMultichannelActive)
    }

    private var isAtmosBRIRChainCurrentlyActive: Bool {
        !renderEngine.isBypassed && isAtmos714Active && isLiveMultichannelActive
    }

    private func performMusicBRIRTrueCrossfade(to newEngine: MIMOConvolverEngine) async {
        let retainedOld = musicBRIREngine.map { Unmanaged.passRetained($0) }
        if isMusicBRIRChainCurrentlyActive {
            pendingMusicBRIREngine = newEngine
            renderEngine.beginMusicBRIRCrossfade(to: newEngine)

            for _ in 0..<18 {
                if renderEngine.isMusicBRIRCrossfadeDone || !isIOProcRunning {
                    break
                }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }

        musicBRIREngine = newEngine
        renderEngine.commitMusicBRIRCrossfade(to: newEngine)
        pendingMusicBRIREngine = nil

        await waitForOneIOCallback()
        retainedOld?.release()
    }

    private func performAtmosBRIRTrueCrossfade(to newEngine: MIMOConvolverEngine) async {
        let retainedOld = atmosBRIREngine.map { Unmanaged.passRetained($0) }
        if isAtmosBRIRChainCurrentlyActive {
            pendingAtmosBRIREngine = newEngine
            renderEngine.beginAtmosBRIRCrossfade(to: newEngine)

            for _ in 0..<18 {
                if renderEngine.isAtmosBRIRCrossfadeDone || !isIOProcRunning {
                    break
                }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }

        atmosBRIREngine = newEngine
        renderEngine.commitAtmosBRIRCrossfade(to: newEngine)
        pendingAtmosBRIREngine = nil

        await waitForOneIOCallback()
        retainedOld?.release()
    }

    /// Waits for at least one full IOProc cycle (or render-body exit) so previously unretained engines
    /// are guaranteed unreachable from the RT thread before explicit release on MainActor.
    private func waitForOneIOCallback() async {
        guard isIOProcRunning else { return }
        let startCount = renderEngine.currentIOCallbackCount
        let sr = max(8_000.0, activeSampleRate)
        // Cover at least two 2048-frame callbacks plus scheduling margin across all sample rates.
        let maxWaitMs = max(60, Int(ceil((2048.0 / sr) * 2000.0)) + 20)
        let iterations = max(15, (maxWaitMs + 3) / 4)
        for _ in 0..<iterations {
            if !isIOProcRunning || renderEngine.currentIOCallbackCount != startCount {
                break
            }
            try? await Task.sleep(for: .milliseconds(4))
        }
    }

    private func scheduleDeferredSurroundDisposal() {
        deferredSurroundDisposeTask?.cancel()
        deferredSurroundDisposeTask = Task { @MainActor [weak self] in
            guard let self else { return }

            for _ in 0..<12 {
                guard !Task.isCancelled else { return }
                if self.renderEngine.isSurroundFadedOut || !self.isIOProcRunning {
                    break
                }
                try? await Task.sleep(for: .milliseconds(10))
            }

            guard !Task.isCancelled, !self.effectiveSpatialMode.usesSurroundHRTF else { return }

            self.renderEngine.setLiveSurroundEngine(nil)

            for _ in 0..<10 {
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: .milliseconds(10))
                if !self.renderEngine.isSurroundInFlight {
                    break
                }
            }

            guard !Task.isCancelled, !self.effectiveSpatialMode.usesSurroundHRTF else { return }
            self.surroundEngine = nil
            self.surroundSampleRate = 0
        }
    }

    private func withIOProcPaused(_ body: () -> Void) {
        let wasRunning = isIOProcRunning
        if wasRunning, let validIOProcID = ioProcID {
            renderEngine.isActive = false
            _ = AudioDeviceStop(activeAggregateID, validIOProcID)
        }

        body()

        if wasRunning, let validIOProcID = ioProcID {
            renderEngine.isActive = true
            let startStatus = AudioDeviceStart(activeAggregateID, validIOProcID)
            if startStatus != noErr, let device = currentOutputDevice {
                stop()
                state = .error(device, "AudioDeviceStart failed · OSStatus \(startStatus)")
            }
        }
    }

    private func ensureSurroundEngineStopped(sampleRate: Double) {
        if let existing = surroundEngine {
            if abs(surroundSampleRate - sampleRate) >= 0.5 {
                do {
                    try existing.updateSampleRate(sampleRate)
                    surroundSampleRate = sampleRate
                } catch {
                    disposeSurroundEngineImmediately()
                    return
                }
            } else {
                existing.resetState()
            }
            renderEngine.setLiveSurroundEngine(existing)
            return
        }

        do {
            let engine = try SurroundHRTFEngine(sampleRate: sampleRate)
            surroundEngine = engine
            surroundSampleRate = sampleRate
            renderEngine.setLiveSurroundEngine(engine)
        } catch {
            disposeSurroundEngineImmediately()
        }
    }

    private func disposeSurroundEngineImmediately() {
        renderEngine.setLiveSurroundEngine(nil)
        surroundEngine = nil
        surroundSampleRate = 0
    }

    private func ensureDiscrete71EngineStopped(sampleRate: Double) {
        if let existing = discrete71Engine {
            if abs(discrete71SampleRate - sampleRate) >= 0.5 {
                do {
                    try existing.updateSampleRate(sampleRate)
                    discrete71SampleRate = sampleRate
                } catch {
                    disposeDiscrete71EngineImmediately(keepDiscreteModeFlag: false)
                    return
                }
            } else {
                existing.resetState()
            }
            renderEngine.setDiscreteAtmosMode(active: true, builtInEngine: existing)
            return
        }

        do {
            let engine = try Discrete71HRTFEngine(sampleRate: sampleRate)
            discrete71Engine = engine
            discrete71SampleRate = sampleRate
            renderEngine.setDiscreteAtmosMode(active: true, builtInEngine: engine)
        } catch {
            disposeDiscrete71EngineImmediately(keepDiscreteModeFlag: false)
        }
    }

    private func disposeDiscrete71EngineImmediately(keepDiscreteModeFlag: Bool) {
        renderEngine.setDiscreteAtmosMode(active: keepDiscreteModeFlag, builtInEngine: nil)
        discrete71Engine = nil
        discrete71SampleRate = 0
    }
}
