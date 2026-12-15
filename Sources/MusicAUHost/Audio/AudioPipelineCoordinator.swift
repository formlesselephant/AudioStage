import AudioToolbox
import CoreAudio
import Foundation

@MainActor
enum PipelineState: Equatable {
    case idle
    case waitingForMusic(OutputDeviceInfo)
    case paused(OutputDeviceInfo)
    case running(OutputDeviceInfo)
    case error(OutputDeviceInfo?, String)
}

@MainActor
final class AudioPipelineCoordinator {
    nonisolated static let appleMusicBundleID = "com.apple.Music"

    let renderEngine = RealtimeRenderEngine()

    private let tapManager = ProcessTapManager()
    private let aggregateManager = AggregateDeviceManager()
    private var ioProcID: AudioDeviceIOProcID?
    private var activeAggregateID: AudioDeviceID = kAudioObjectUnknown
    private var surroundEngine: SurroundHRTFEngine?
    private var surroundSampleRate: Double = 0
    private var deferredSurroundDisposeTask: Task<Void, Never>?

    private(set) var state: PipelineState = .idle
    private(set) var currentOutputDevice: OutputDeviceInfo?
    private(set) var connectedMusicProcessID: AudioObjectID?

    var isBypassed: Bool {
        get { renderEngine.isBypassed }
        set { renderEngine.isBypassed = newValue }
    }

    var isWideEnvelopmentEnabled: Bool {
        get { renderEngine.isWideEnvelopmentEnabled }
        set { renderEngine.isWideEnvelopmentEnabled = newValue }
    }

    var spatialMode: SpatialMode {
        renderEngine.spatialMode
    }

    var isIOProcRunning: Bool {
        activeAggregateID != kAudioObjectUnknown && ioProcID != nil
    }

    /// Updates spatial mode completely lock-free with ZERO `AudioDeviceStop` interruptions!
    /// - Entering Surround: instantiates `AUSpatialMixer` on main thread, then hot-attaches via atomic pointer
    ///   for a silky ~40 ms exponential fade-in.
    /// - Leaving Surround: signals RT thread to smoothly fade surround wet down to 0 over ~45 ms, then safely
    ///   detaches and disposes `AUSpatialMixer` in the background.
    func setSpatialMode(_ newMode: SpatialMode) {
        deferredSurroundDisposeTask?.cancel()
        deferredSurroundDisposeTask = nil

        let newNeedsSurround = newMode.usesSurroundHRTF

        if !isIOProcRunning {
            renderEngine.spatialMode = newMode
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
            renderEngine.spatialMode = newMode
        } else {
            // Trigger smooth ~45 ms fade-out of surround wet tail before detaching & freeing memory.
            renderEngine.spatialMode = newMode
            if surroundEngine != nil {
                scheduleDeferredSurroundDisposal()
            }
        }
    }

    /// Smoothly fades out master output (~25 ms S-curve), swaps the AU renderBlock, and fades back in (~30 ms).
    func setAURenderBlockSmooth(_ renderBlock: AURenderBlock?) async {
        guard isIOProcRunning else {
            renderEngine.setAURenderBlock(renderBlock)
            return
        }

        await waitForMasterFadeOut()
        guard isIOProcRunning else {
            renderEngine.setAURenderBlock(renderBlock)
            return
        }

        withIOProcPaused {
            renderEngine.setAURenderBlock(renderBlock)
            renderEngine.prepareForFadeIn()
        }
    }

    /// Synchronous AU renderBlock update (for shutdown or when IOProc is already stopped).
    func setAURenderBlock(_ renderBlock: AURenderBlock?) {
        withIOProcPaused {
            renderEngine.setAURenderBlock(renderBlock)
            renderEngine.prepareForFadeIn()
        }
    }

    /// Smoothly fades master output down to silence over ~25 ms S-curve, stops IOProc and destroys
    /// ONLY the Aggregate Device — intentionally keeping the `.muted` Process Tap AND `SurroundHRTFEngine`
    /// alive so `Music.app` never leaks raw audio to the hardware while the DAC re-clocks, and so we
    /// can update `AUSpatialMixer` in-place while the DAC is switching.
    func suspendForSampleRateSwitch() async {
        deferredSurroundDisposeTask?.cancel()
        deferredSurroundDisposeTask = nil

        if isIOProcRunning {
            await waitForMasterFadeOut()
        }

        renderEngine.isActive = false
        if activeAggregateID != kAudioObjectUnknown, let validIOProcID = ioProcID {
            _ = AudioDeviceStop(activeAggregateID, validIOProcID)
            _ = AudioDeviceDestroyIOProcID(activeAggregateID, validIOProcID)
            ioProcID = nil
        }

        aggregateManager.destroyAggregateDevice()
        activeAggregateID = kAudioObjectUnknown
    }

    /// Updates `SurroundHRTFEngine` in-place while IOProc is stopped (overlapping with DAC re-clocking).
    func updateSurroundSampleRateInPlace(_ sampleRate: Double) {
        guard !isIOProcRunning else { return }
        if renderEngine.spatialMode.usesSurroundHRTF {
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

    /// Smoothly fades master output down to silence over ~25 ms S-curve before stopping the audio pipeline.
    /// Eliminates waveform-chop clicks on Enable toggle and Atmos passthrough.
    func fadeOutAndStop() async {
        if isIOProcRunning {
            await waitForMasterFadeOut()
        }
        stop()
    }

    @discardableResult
    func start(
        paused: Bool = false,
        preserveTapIfPossible: Bool = false,
        waitForSignalOnFadeIn: Bool = false
    ) -> PipelineState {
        if preserveTapIfPossible && !paused {
            stopIOAndAggregateKeepingTapAndSurround()
        } else {
            stop()
        }

        let outputDevice: OutputDeviceInfo
        do {
            outputDevice = try CoreAudioHelpers.getDefaultOutputDeviceInfo()
            currentOutputDevice = outputDevice
        } catch {
            stop()
            state = .error(nil, error.localizedDescription)
            return state
        }

        if paused {
            stop()
            state = .paused(outputDevice)
            return state
        }

        do {
            guard let musicProcessID = try CoreAudioHelpers.findProcessObjectID(bundleID: Self.appleMusicBundleID) else {
                stop()
                state = .waitingForMusic(outputDevice)
                return state
            }

            let tapUID: String
            if preserveTapIfPossible, let reused = tapManager.reusableTap(for: musicProcessID) {
                tapUID = reused.tapUID
            } else {
                tapUID = try tapManager.createTap(for: musicProcessID).tapUID
            }

            let aggregateID = try aggregateManager.createAggregateDevice(
                outputDeviceUID: outputDevice.uid,
                tapUID: tapUID
            )
            activeAggregateID = aggregateID

            let validIOProcID = try renderEngine.registerIOProc(on: aggregateID)
            ioProcID = validIOProcID

            renderEngine.setSampleRate(outputDevice.sampleRate)
            if renderEngine.spatialMode.usesSurroundHRTF {
                ensureSurroundEngineStopped(sampleRate: outputDevice.sampleRate)
            } else {
                disposeSurroundEngineImmediately()
            }

            // Start from 0.0 master envelope so audio smoothly fades in over 45 ms S-curve.
            // On DAC sample-rate switches, arm signal-triggered fade-in so we wait out Music.app's
            // `PauseAfterConfigChange` gap and begin fading in on the exact first audible sample.
            renderEngine.prepareForFadeIn(waitForSignal: waitForSignalOnFadeIn)
            renderEngine.isActive = true
            let startStatus = AudioDeviceStart(aggregateID, validIOProcID)
            guard startStatus == noErr else {
                throw CoreAudioError.osStatus(startStatus, "AudioDeviceStart")
            }

            connectedMusicProcessID = musicProcessID
            state = .running(outputDevice)
            return state
        } catch {
            stop()
            state = .error(outputDevice, error.localizedDescription)
            return state
        }
    }

    /// Strict ordered synchronous teardown:
    /// AudioDeviceStop -> AudioDeviceDestroyIOProcID -> AudioHardwareDestroyAggregateDevice -> AudioHardwareDestroyProcessTap
    func stop() {
        deferredSurroundDisposeTask?.cancel()
        deferredSurroundDisposeTask = nil

        renderEngine.isActive = false

        if activeAggregateID != kAudioObjectUnknown, let validIOProcID = ioProcID {
            _ = AudioDeviceStop(activeAggregateID, validIOProcID)
            _ = AudioDeviceDestroyIOProcID(activeAggregateID, validIOProcID)
            ioProcID = nil
        }

        disposeSurroundEngineImmediately()

        aggregateManager.destroyAggregateDevice()
        activeAggregateID = kAudioObjectUnknown

        tapManager.destroyTap()
        connectedMusicProcessID = nil

        if let outputDevice = currentOutputDevice {
            state = .paused(outputDevice)
        } else {
            state = .idle
        }
    }

    // MARK: - Private

    private func stopIOAndAggregateKeepingTapAndSurround() {
        deferredSurroundDisposeTask?.cancel()
        deferredSurroundDisposeTask = nil

        renderEngine.isActive = false
        if activeAggregateID != kAudioObjectUnknown, let validIOProcID = ioProcID {
            _ = AudioDeviceStop(activeAggregateID, validIOProcID)
            _ = AudioDeviceDestroyIOProcID(activeAggregateID, validIOProcID)
            ioProcID = nil
        }

        aggregateManager.destroyAggregateDevice()
        activeAggregateID = kAudioObjectUnknown
    }

    private func waitForMasterFadeOut() async {
        renderEngine.requestMasterFadeOut()
        // Poll up to 60 ms (25 ms fade-out typically finishes within 30-35 ms including one IO buffer).
        for _ in 0..<12 {
            if renderEngine.isMasterFadedOut || !isIOProcRunning {
                break
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func scheduleDeferredSurroundDisposal() {
        deferredSurroundDisposeTask?.cancel()
        deferredSurroundDisposeTask = Task { @MainActor [weak self] in
            guard let self else { return }

            // Phase A: wait up to 120 ms for SurroundHRTFEngine to finish its ~45 ms smooth fade-out.
            for _ in 0..<12 {
                guard !Task.isCancelled else { return }
                if self.renderEngine.isSurroundFadedOut || !self.isIOProcRunning {
                    break
                }
                try? await Task.sleep(for: .milliseconds(10))
            }

            guard !Task.isCancelled, !self.renderEngine.spatialMode.usesSurroundHRTF else { return }

            // Phase B: clear the atomic pointer so no future IOProc callback can dereference it.
            self.renderEngine.setLiveSurroundEngine(nil)

            // Phase C: wait for any in-flight IOProc callback to exit before deallocating memory.
            for _ in 0..<10 {
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: .milliseconds(10))
                if !self.renderEngine.isSurroundInFlight {
                    break
                }
            }

            guard !Task.isCancelled, !self.renderEngine.spatialMode.usesSurroundHRTF else { return }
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
                state = .error(device, "AudioDeviceStart failed (OSStatus \(startStatus))")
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
}
