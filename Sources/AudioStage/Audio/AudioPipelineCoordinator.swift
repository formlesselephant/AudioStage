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
    private var deferredSurroundDisposeTask: Task<Void, Never>?

    private(set) var requestedSpatialMode: SpatialMode = .off
    private(set) var isSpatialSuppressedForAtmos: Bool = false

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

    var effectiveSpatialMode: SpatialMode {
        isSpatialSuppressedForAtmos ? .off : requestedSpatialMode
    }

    var currentTapTarget: TapTarget? {
        tapManager.currentTarget
    }

    var isIOProcRunning: Bool {
        activeAggregateID != kAudioObjectUnknown && ioProcID != nil
    }

    /// Updates user-requested spatial mode completely lock-free with ZERO `AudioDeviceStop` interruptions.
    func setSpatialMode(_ newMode: SpatialMode) {
        requestedSpatialMode = newMode
        applyEffectiveSpatialMode()
    }

    /// Suppresses or restores spatial upmix lock-free (e.g. Atmos `EQ Only` mode) with ZERO `AudioDeviceStop`!
    func setSpatialSuppressedForAtmos(_ suppressed: Bool) {
        guard suppressed != isSpatialSuppressedForAtmos else { return }
        isSpatialSuppressedForAtmos = suppressed
        applyEffectiveSpatialMode()
    }

    /// Smoothly fades out master output (~25 ms S-curve), swaps the AU renderBlock, and fades back in (~45 ms).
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
            renderEngine.prepareForFadeIn(waitForSignal: false)
        }
    }

    /// Synchronous AU renderBlock update (for shutdown or when IOProc is already stopped).
    func setAURenderBlock(_ renderBlock: AURenderBlock?) {
        withIOProcPaused {
            renderEngine.setAURenderBlock(renderBlock)
            renderEngine.prepareForFadeIn(waitForSignal: false)
        }
    }

    /// Smoothly fades master output down to silence over ~25 ms S-curve, stops IOProc and destroys
    /// ONLY the Aggregate Device — intentionally keeping the `.muted` Process Tap AND `SurroundHRTFEngine`
    /// alive so audio sources never leak raw audio to the hardware while the DAC re-clocks, and so we
    /// can update `AUSpatialMixer` in-place while the DAC is switching.
    func suspendForSampleRateSwitch() async {
        deferredSurroundDisposeTask?.cancel()
        deferredSurroundDisposeTask = nil

        if isIOProcRunning {
            await waitForMasterFadeOut()
        }

        stopIOAndAggregateKeepingTapAndSurround()
    }

    /// Updates `SurroundHRTFEngine` in-place while IOProc is stopped (overlapping with DAC re-clocking).
    func updateSurroundSampleRateInPlace(_ sampleRate: Double) {
        guard !isIOProcRunning else { return }
        if effectiveSpatialMode.usesSurroundHRTF {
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
    /// Eliminates waveform-chop clicks on Enable toggle, Atmos Full Passthrough, Source switch, and Standby.
    func fadeOutAndStop() async {
        if isIOProcRunning {
            await waitForMasterFadeOut()
        }
        stop()
    }

    @discardableResult
    func start(
        mode: PipelineStartMode,
        preserveTapIfPossible: Bool = false,
        waitForSignalOnFadeIn: Bool = false
    ) -> PipelineState {
        let shouldPreserve: Bool
        if case .running = mode, preserveTapIfPossible {
            shouldPreserve = true
        } else {
            shouldPreserve = false
        }

        if shouldPreserve {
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
                renderEngine.spatialMode = effective
                renderEngine.setSampleRate(outputDevice.sampleRate)
                if effective.usesSurroundHRTF {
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
