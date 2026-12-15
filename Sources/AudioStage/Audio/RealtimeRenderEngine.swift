import AudioToolbox
import CoreAudio
import Foundation
import Synchronization

/// Real-time safe stereo audio processor executed directly inside the Core Audio IOProc.
/// All buffers, AudioBufferLists, and pull-input blocks are pre-allocated outside the RT path;
/// the IOProc performs zero heap allocations, zero locks, zero Objective-C dispatch, and zero logging.
///
/// Smooth transitions across ALL sample rates (44.1 kHz .. 384 kHz):
/// - Bypass: 25 ms Raised-Cosine S-curve crossfade
/// - BS2B Nearfield: 30 ms Raised-Cosine S-curve crossfade
/// - Surround 4.0 / 6.0 & Wide Envelopment: lock-free hot-attach + ~40 ms exponential smoother (zero IOProc stop)
/// - Master Output (Enable, Plugin switch, Atmos passthrough, DAC sample-rate switch):
///   25 ms S-curve fade-out before stop, 30 ms S-curve fade-in on start
final class RealtimeRenderEngine: @unchecked Sendable {
    static let maxFrames: Int = 8192

    private static let bypassFadeSeconds: Double = 0.025
    private static let nearfieldFadeSeconds: Double = 0.030
    private static let masterFadeOutSeconds: Double = 0.025
    private static let masterFadeInSeconds: Double = 0.045
    private static let maxSignalWaitSeconds: Double = 0.80
    private static let signalDetectThreshold: Float = 1e-5

    /// Canonical BS2B (Chu Moy tuning: 700 Hz acoustic head-shadow cutoff, 6.0 dB low-frequency feed).
    private static let crossfeedCutoffHz: Double = 700.0
    private static let crossfeedLowGain: Float = 0.3339

    /// Transparent soft-clipping knee at -0.3 dBFS; samples below this threshold pass 100% untouched.
    private static let safetyThreshold: Float = 0.966

    private let activeFlag = Atomic<Bool>(false)
    private let bypassedFlag = Atomic<Bool>(false)
    private let spatialModeRaw = Atomic<UInt8>(SpatialMode.off.rawIndex)
    private let wideEnvelopmentFlag = Atomic<Bool>(false)

    /// Lock-free master fade-out control for clickless plugin switch / DAC sample-rate switch / pause.
    private let masterMuteFlag = Atomic<Bool>(false)
    private let masterFadedOutFlag = Atomic<Bool>(false)

    /// Lock-free hot-attach/detach atomic pointer to `SurroundHRTFEngine` (strongly owned by coordinator).
    private let surroundEnginePtr = Atomic<UInt>(0)
    private let surroundInFlightFlag = Atomic<Bool>(false)
    private let surroundFadedOutFlag = Atomic<Bool>(true)

    private let inLeft: UnsafeMutablePointer<Float>
    private let inRight: UnsafeMutablePointer<Float>
    private let spatialLeft: UnsafeMutablePointer<Float>
    private let spatialRight: UnsafeMutablePointer<Float>
    private let outLeft: UnsafeMutablePointer<Float>
    private let outRight: UnsafeMutablePointer<Float>

    /// Pre-allocated 2-buffer AudioBufferList for non-interleaved stereo AU rendering.
    private let auOutputBufferList: UnsafeMutableAudioBufferListPointer

    /// Pre-captured AU renderBlock. Only mutated while the Core Audio IOProc is stopped.
    private var auRenderBlock: AURenderBlock?

    /// Pre-created pull-input closure so invoking AURenderBlock allocates nothing on the RT thread.
    private var pullInputBlock: AURenderPullInputBlock?

    /// Per-callback state written and read strictly on the single Core Audio IO thread.
    private var currentCallbackFrames: Int = 0
    private var sampleTimeCounter: Double = 0

    /// Sample-rate-adaptive normalized progress values `[0, 1]` mapped through Raised-Cosine S-curve.
    private var bypassStep: Float = Float(1.0 / (48_000.0 * 0.025))
    private var nearfieldStep: Float = Float(1.0 / (48_000.0 * 0.030))
    private var masterFadeOutStep: Float = Float(1.0 / (48_000.0 * 0.025))
    private var masterFadeInStep: Float = Float(1.0 / (48_000.0 * 0.045))
    private var maxSignalWaitFrames: Int = Int(48_000.0 * 0.80)

    private var wetProgress: Float = 1.0
    private var nearfieldProgress: Float = 0.0
    private var masterProgress: Float = 0.0
    private var waitingForSignalOnFadeIn: Bool = false
    private var signalWaitFramesRemaining: Int = 0

    /// Single-pole IIR low-pass state for side-channel BS2B crossfeed.
    private var crossfeedLPState: Float = 0.0
    private var crossfeedAlpha: Float = Float(exp(-2.0 * .pi * 700.0 / 48_000.0))

    init() {
        let count = Self.maxFrames
        inLeft = .allocate(capacity: count)
        inRight = .allocate(capacity: count)
        spatialLeft = .allocate(capacity: count)
        spatialRight = .allocate(capacity: count)
        outLeft = .allocate(capacity: count)
        outRight = .allocate(capacity: count)
        inLeft.initialize(repeating: 0, count: count)
        inRight.initialize(repeating: 0, count: count)
        spatialLeft.initialize(repeating: 0, count: count)
        spatialRight.initialize(repeating: 0, count: count)
        outLeft.initialize(repeating: 0, count: count)
        outRight.initialize(repeating: 0, count: count)

        auOutputBufferList = AudioBufferList.allocate(maximumBuffers: 2)
        auOutputBufferList[0] = AudioBuffer(
            mNumberChannels: 1,
            mDataByteSize: UInt32(count * MemoryLayout<Float>.size),
            mData: UnsafeMutableRawPointer(outLeft)
        )
        auOutputBufferList[1] = AudioBuffer(
            mNumberChannels: 1,
            mDataByteSize: UInt32(count * MemoryLayout<Float>.size),
            mData: UnsafeMutableRawPointer(outRight)
        )

        setupPullInputBlock()
    }

    deinit {
        pullInputBlock = nil
        auRenderBlock = nil
        surroundEnginePtr.store(0, ordering: .releasing)
        auOutputBufferList.unsafeMutablePointer.deallocate()

        let count = Self.maxFrames
        inLeft.deinitialize(count: count)
        inRight.deinitialize(count: count)
        spatialLeft.deinitialize(count: count)
        spatialRight.deinitialize(count: count)
        outLeft.deinitialize(count: count)
        outRight.deinitialize(count: count)
        inLeft.deallocate()
        inRight.deallocate()
        spatialLeft.deallocate()
        spatialRight.deallocate()
        outLeft.deallocate()
        outRight.deallocate()
    }

    var isBypassed: Bool {
        get { bypassedFlag.load(ordering: .relaxed) }
        set { bypassedFlag.store(newValue, ordering: .relaxed) }
    }

    var spatialMode: SpatialMode {
        get {
            switch spatialModeRaw.load(ordering: .relaxed) {
            case 1: return .nearfield
            case 2: return .surround4
            case 3: return .surround6
            default: return .off
            }
        }
        set {
            if newValue.usesSurroundHRTF {
                surroundFadedOutFlag.store(false, ordering: .releasing)
            }
            spatialModeRaw.store(newValue.rawIndex, ordering: .releasing)
        }
    }

    var isWideEnvelopmentEnabled: Bool {
        get { wideEnvelopmentFlag.load(ordering: .relaxed) }
        set { wideEnvelopmentFlag.store(newValue, ordering: .relaxed) }
    }

    var isActive: Bool {
        get { activeFlag.load(ordering: .acquiring) }
        set { activeFlag.store(newValue, ordering: .releasing) }
    }

    // MARK: - Master Fade Control (Lock-Free)

    func requestMasterFadeOut() {
        masterFadedOutFlag.store(false, ordering: .releasing)
        masterMuteFlag.store(true, ordering: .releasing)
    }

    var isMasterFadedOut: Bool {
        masterFadedOutFlag.load(ordering: .acquiring)
    }

    /// Resets master output envelope to 0.0 so the next `AudioDeviceStart` performs a silky 45 ms S-curve fade-in.
    /// When `waitForSignal` is true (e.g., after DAC sample-rate switch where `Music.app` pauses its AudioQueue
    /// for `PauseAfterConfigChange`), the fade-in stays armed at 0.0 until the exact first non-zero audio sample
    /// emerges (or up to 0.8 s timeout), preventing the fade-in from expiring on silence and popping back in.
    /// Must only be called while the Core Audio IOProc is stopped.
    func prepareForFadeIn(waitForSignal: Bool = false) {
        masterProgress = 0.0
        waitingForSignalOnFadeIn = waitForSignal
        signalWaitFramesRemaining = waitForSignal ? maxSignalWaitFrames : 0
        masterFadedOutFlag.store(false, ordering: .releasing)
        masterMuteFlag.store(false, ordering: .releasing)
    }

    // MARK: - Lock-Free Surround Engine Pointer Management

    func setLiveSurroundEngine(_ engine: SurroundHRTFEngine?) {
        if let engine {
            surroundFadedOutFlag.store(false, ordering: .releasing)
            let bits = UInt(bitPattern: Unmanaged.passUnretained(engine).toOpaque())
            surroundEnginePtr.store(bits, ordering: .sequentiallyConsistent)
        } else {
            surroundEnginePtr.store(0, ordering: .sequentiallyConsistent)
            surroundFadedOutFlag.store(true, ordering: .releasing)
        }
    }

    var isSurroundFadedOut: Bool {
        surroundFadedOutFlag.load(ordering: .acquiring)
    }

    var isSurroundInFlight: Bool {
        surroundInFlightFlag.load(ordering: .sequentiallyConsistent)
    }

    // MARK: - Stopped-IOProc Configuration

    /// Must only be called while the Core Audio IOProc is stopped.
    func setSampleRate(_ sampleRate: Double) {
        let sr = max(8_000.0, sampleRate)
        crossfeedAlpha = Float(exp(-2.0 * .pi * Self.crossfeedCutoffHz / sr))
        bypassStep = Float(1.0 / max(1.0, sr * Self.bypassFadeSeconds))
        nearfieldStep = Float(1.0 / max(1.0, sr * Self.nearfieldFadeSeconds))
        masterFadeOutStep = Float(1.0 / max(1.0, sr * Self.masterFadeOutSeconds))
        masterFadeInStep = Float(1.0 / max(1.0, sr * Self.masterFadeInSeconds))
        maxSignalWaitFrames = max(1, Int(sr * Self.maxSignalWaitSeconds))

        crossfeedLPState = 0.0
        nearfieldProgress = spatialMode.usesNearfieldFront ? 1.0 : 0.0
        wetProgress = bypassedFlag.load(ordering: .relaxed) ? 0.0 : 1.0
        prepareForFadeIn(waitForSignal: false)
    }

    /// Must only be called while the Core Audio IOProc is stopped.
    func setAURenderBlock(_ renderBlock: AURenderBlock?) {
        auRenderBlock = renderBlock
        sampleTimeCounter = 0
        wetProgress = bypassedFlag.load(ordering: .relaxed) ? 0.0 : 1.0
        crossfeedLPState = 0.0
    }

    /// Creates the Core Audio IOProc block outside any actor isolation so Swift 6
    /// does not emit MainActor runtime queue assertions on the real-time audio thread.
    func registerIOProc(on deviceID: AudioDeviceID) throws -> AudioDeviceIOProcID {
        var createdIOProcID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&createdIOProcID, deviceID, nil) {
            inNow, inInputData, _, outOutputData, _ in
            _ = self.processIO(
                inNow: inNow,
                inInputData: inInputData,
                outOutputData: outOutputData
            )
        }
        guard status == noErr, let validIOProcID = createdIOProcID else {
            throw CoreAudioError.osStatus(status, "AudioDeviceCreateIOProcIDWithBlock")
        }
        return validIOProcID
    }

    /// Real-time Core Audio IOProc entry point.
    func processIO(
        inNow: UnsafePointer<AudioTimeStamp>,
        inInputData: UnsafePointer<AudioBufferList>,
        outOutputData: UnsafeMutablePointer<AudioBufferList>
    ) -> OSStatus {
        let outBuffers = UnsafeMutableAudioBufferListPointer(outOutputData)
        guard outBuffers.count > 0 else { return noErr }

        let outFrames = frameCount(of: outBuffers)
        guard outFrames > 0 else { return noErr }

        guard activeFlag.load(ordering: .acquiring) else {
            zeroOutputBuffers(outBuffers)
            return noErr
        }

        let inBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
        let inFrames = frameCount(of: inBuffers)
        let frames = min(inFrames, outFrames, Self.maxFrames)

        guard frames > 0 else {
            zeroOutputBuffers(outBuffers)
            return noErr
        }

        // Fast silence exit if master fade-out already finished.
        let masterMuted = masterMuteFlag.load(ordering: .acquiring)
        if masterMuted && masterProgress <= 0.0 {
            masterFadedOutFlag.store(true, ordering: .releasing)
            zeroOutputBuffers(outBuffers)
            return noErr
        }

        readStereoInput(from: inBuffers, frameCount: frames)

        let targetWet: Float = bypassedFlag.load(ordering: .relaxed) ? 0.0 : 1.0
        let modeRaw = spatialModeRaw.load(ordering: .acquiring)
        let targetNearfield: Float = (modeRaw != 0) ? 1.0 : 0.0
        let needsProcessedChain = (targetWet > 0.0 || wetProgress > 0.0)

        var renderedLeft: UnsafePointer<Float> = UnsafePointer(inLeft)
        var renderedRight: UnsafePointer<Float> = UnsafePointer(inRight)

        if needsProcessedChain {
            // Stage 1A: Front BS2B Nearfield (0.000 dB flat mono/bass, 30 ms Raised-Cosine S-curve).
            if targetNearfield > 0.0 || nearfieldProgress > 0.0 {
                let alpha = crossfeedAlpha
                let oneMinusAlpha = 1.0 - alpha
                let feedGain = Self.crossfeedLowGain
                let nfStep = nearfieldStep
                var lpState = crossfeedLPState
                var nfProg = nearfieldProgress

                for frame in 0..<frames {
                    let nfGain: Float
                    if nfProg == targetNearfield {
                        nfGain = targetNearfield
                    } else {
                        if nfProg < targetNearfield {
                            nfProg = min(1.0, nfProg + nfStep)
                        } else {
                            nfProg = max(0.0, nfProg - nfStep)
                        }
                        nfGain = Self.raisedCosine(nfProg)
                    }

                    let l = inLeft[frame]
                    let r = inRight[frame]
                    lpState = oneMinusAlpha * (l - r) + alpha * lpState
                    let delta = lpState * feedGain * nfGain
                    spatialLeft[frame] = l - delta
                    spatialRight[frame] = r + delta
                }
                crossfeedLPState = abs(lpState) < 1e-20 ? 0.0 : lpState
                nearfieldProgress = nfProg
            } else {
                crossfeedLPState = 0.0
                spatialLeft.update(from: inLeft, count: frames)
                spatialRight.update(from: inRight, count: frames)
            }

            // Stage 1B: Lock-Free Hot-Attached Apple AUSpatialMixer (HRTFHQ) Side/Rear Surround.
            // Continues rendering smoothly during fade-out after leaving Surround until completely silent.
            surroundInFlightFlag.store(true, ordering: .sequentiallyConsistent)
            let rawPtr = surroundEnginePtr.load(ordering: .sequentiallyConsistent)
            if rawPtr != 0, let opaque = UnsafeRawPointer(bitPattern: rawPtr) {
                let surround = Unmanaged<SurroundHRTFEngine>.fromOpaque(opaque).takeUnretainedValue()
                let surroundActive = (modeRaw == 2 || modeRaw == 3)
                let isSilent = surround.renderAndAdd(
                    inLeft: UnsafePointer(inLeft),
                    inRight: UnsafePointer(inRight),
                    frames: frames,
                    targetActive: surroundActive,
                    enableSide: (modeRaw == 3),
                    wideEnvelopment: wideEnvelopmentFlag.load(ordering: .relaxed),
                    destLeft: spatialLeft,
                    destRight: spatialRight
                )
                if isSilent {
                    surroundFadedOutFlag.store(true, ordering: .releasing)
                }
            }
            surroundInFlightFlag.store(false, ordering: .releasing)

            // Stage 2: Headphone Calibration AU (e.g. AIAIAI TMA-2 EQ Machine).
            var postAULeft: UnsafePointer<Float> = UnsafePointer(spatialLeft)
            var postAURight: UnsafePointer<Float> = UnsafePointer(spatialRight)

            if let renderBlock = auRenderBlock, let pullBlock = pullInputBlock {
                currentCallbackFrames = frames

                let byteSize = UInt32(frames * MemoryLayout<Float>.size)
                auOutputBufferList[0] = AudioBuffer(
                    mNumberChannels: 1,
                    mDataByteSize: byteSize,
                    mData: UnsafeMutableRawPointer(outLeft)
                )
                auOutputBufferList[1] = AudioBuffer(
                    mNumberChannels: 1,
                    mDataByteSize: byteSize,
                    mData: UnsafeMutableRawPointer(outRight)
                )

                var actionFlags = AudioUnitRenderActionFlags()
                var timestamp = AudioTimeStamp()
                timestamp.mSampleTime = sampleTimeCounter
                timestamp.mHostTime = inNow.pointee.mHostTime
                timestamp.mFlags = [.sampleTimeValid, .hostTimeValid]

                let status = renderBlock(
                    &actionFlags,
                    &timestamp,
                    AUAudioFrameCount(frames),
                    0,
                    auOutputBufferList.unsafeMutablePointer,
                    pullBlock
                )

                if status == noErr,
                   let outLData = auOutputBufferList[0].mData,
                   let outRData = auOutputBufferList[1].mData
                {
                    postAULeft = UnsafePointer(outLData.assumingMemoryBound(to: Float.self))
                    postAURight = UnsafePointer(outRData.assumingMemoryBound(to: Float.self))
                }
            }

            sampleTimeCounter += Double(frames)

            // Stage 3: Transparent Soft-Clip Safety (-0.3 dBFS) + 25 ms S-Curve Bypass Crossfade.
            if wetProgress == targetWet && targetWet >= 1.0 {
                for frame in 0..<frames {
                    outLeft[frame] = softClipSample(postAULeft[frame])
                    outRight[frame] = softClipSample(postAURight[frame])
                }
            } else {
                let bStep = bypassStep
                var wProg = wetProgress
                for frame in 0..<frames {
                    let gWet: Float
                    if wProg == targetWet {
                        gWet = targetWet
                    } else {
                        if wProg < targetWet {
                            wProg = min(1.0, wProg + bStep)
                        } else {
                            wProg = max(0.0, wProg - bStep)
                        }
                        gWet = Self.raisedCosine(wProg)
                    }
                    let gDry = 1.0 - gWet
                    let wetL = softClipSample(postAULeft[frame])
                    let wetR = softClipSample(postAURight[frame])
                    outLeft[frame] = inLeft[frame] * gDry + wetL * gWet
                    outRight[frame] = inRight[frame] * gDry + wetR * gWet
                }
                wetProgress = wProg
            }

            renderedLeft = UnsafePointer(outLeft)
            renderedRight = UnsafePointer(outRight)
        } else {
            wetProgress = 0.0
            crossfeedLPState = 0.0
            nearfieldProgress = targetNearfield
            if modeRaw != 2 && modeRaw != 3 {
                surroundFadedOutFlag.store(true, ordering: .releasing)
            }
            sampleTimeCounter += Double(frames)
        }

        // Stage 4: Master Output Raised-Cosine S-Curve Envelope (25 ms fade-out / 45 ms signal-triggered fade-in).
        let targetMaster: Float = masterMuted ? 0.0 : 1.0
        if masterMuted {
            waitingForSignalOnFadeIn = false
            signalWaitFramesRemaining = 0
        }

        if waitingForSignalOnFadeIn || masterProgress != targetMaster {
            let mStep = masterMuted ? masterFadeOutStep : masterFadeInStep
            let threshold = Self.signalDetectThreshold
            var mProg = masterProgress
            var waiting = waitingForSignalOnFadeIn
            var waitRemaining = signalWaitFramesRemaining

            for frame in 0..<frames {
                let sampleL = renderedLeft[frame]
                let sampleR = renderedRight[frame]

                if waiting {
                    if abs(sampleL) > threshold || abs(sampleR) > threshold || waitRemaining <= 0 {
                        waiting = false
                    } else {
                        waitRemaining -= 1
                        outLeft[frame] = 0.0
                        outRight[frame] = 0.0
                        continue
                    }
                }

                if mProg < targetMaster {
                    mProg = min(1.0, mProg + mStep)
                } else if mProg > targetMaster {
                    mProg = max(0.0, mProg - mStep)
                }
                let env = Self.raisedCosine(mProg)
                outLeft[frame] = sampleL * env
                outRight[frame] = sampleR * env
            }

            masterProgress = mProg
            waitingForSignalOnFadeIn = waiting
            signalWaitFramesRemaining = waitRemaining
            if masterMuted && mProg <= 0.0 {
                masterFadedOutFlag.store(true, ordering: .releasing)
            }
            renderedLeft = UnsafePointer(outLeft)
            renderedRight = UnsafePointer(outRight)
        }

        writeStereoOutput(
            left: renderedLeft,
            right: renderedRight,
            to: outBuffers,
            processedFrames: frames,
            totalOutputFrames: outFrames
        )
        return noErr
    }

    @inline(__always)
    private static func raisedCosine(_ t: Float) -> Float {
        0.5 * (1.0 - cosf(.pi * t))
    }

    /// 100% transparent for all samples within [-0.966, +0.966] (-0.3 dBFS).
    /// Smoothly saturates peaks above threshold to prevent harsh digital hard clipping.
    @inline(__always)
    private func softClipSample(_ x: Float) -> Float {
        let t = Self.safetyThreshold
        let ax = abs(x)
        if ax <= t {
            return x
        }
        let headroom = 1.0 - t
        let shaped = t + headroom * tanhf((ax - t) / headroom)
        return x >= 0.0 ? shaped : -shaped
    }

    private func setupPullInputBlock() {
        let srcLeft = spatialLeft
        let srcRight = spatialRight
        let maxCap = Self.maxFrames

        pullInputBlock = { [unowned self] _, _, frameCount, _, inputDataList in
            let requested = min(Int(frameCount), maxCap)
            let available = min(requested, self.currentCallbackFrames)
            let byteSize = UInt32(requested * MemoryLayout<Float>.size)

            let buffers = UnsafeMutableAudioBufferListPointer(inputDataList)
            if buffers.count >= 2 {
                for ch in 0..<2 {
                    let source = (ch == 0) ? srcLeft : srcRight
                    buffers[ch].mNumberChannels = 1
                    buffers[ch].mDataByteSize = byteSize
                    if let dstRaw = buffers[ch].mData {
                        let dst = dstRaw.assumingMemoryBound(to: Float.self)
                        if available > 0 {
                            dst.update(from: source, count: available)
                        }
                        if requested > available {
                            dst.advanced(by: available).update(repeating: 0, count: requested - available)
                        }
                    } else {
                        buffers[ch].mData = UnsafeMutableRawPointer(source)
                    }
                }
            } else if buffers.count == 1 {
                let channels = Int(buffers[0].mNumberChannels)
                if channels == 1 {
                    buffers[0].mDataByteSize = byteSize
                    if let dstRaw = buffers[0].mData {
                        let dst = dstRaw.assumingMemoryBound(to: Float.self)
                        if available > 0 {
                            dst.update(from: srcLeft, count: available)
                        }
                        if requested > available {
                            dst.advanced(by: available).update(repeating: 0, count: requested - available)
                        }
                    } else {
                        buffers[0].mData = UnsafeMutableRawPointer(srcLeft)
                    }
                } else if channels >= 2, let dstRaw = buffers[0].mData {
                    buffers[0].mDataByteSize = UInt32(requested * channels * MemoryLayout<Float>.size)
                    let dst = dstRaw.assumingMemoryBound(to: Float.self)
                    var idx = 0
                    for frame in 0..<available {
                        dst[idx] = srcLeft[frame]
                        dst[idx + 1] = srcRight[frame]
                        if channels > 2 {
                            for ch in 2..<channels {
                                dst[idx + ch] = 0
                            }
                        }
                        idx += channels
                    }
                    if requested > available {
                        dst.advanced(by: available * channels).update(
                            repeating: 0,
                            count: (requested - available) * channels
                        )
                    }
                }
            }

            return noErr
        }
    }

    @inline(__always)
    private func frameCount(of buffers: UnsafeMutableAudioBufferListPointer) -> Int {
        guard let first = buffers.first, first.mData != nil, first.mNumberChannels > 0 else {
            return 0
        }
        let bytesPerFrame = Int(first.mNumberChannels) * MemoryLayout<Float>.size
        guard bytesPerFrame > 0 else { return 0 }
        return Int(first.mDataByteSize) / bytesPerFrame
    }

    @inline(__always)
    private func readStereoInput(from buffers: UnsafeMutableAudioBufferListPointer, frameCount: Int) {
        if buffers.count >= 2,
           let lData = buffers[0].mData,
           let rData = buffers[1].mData,
           buffers[0].mNumberChannels == 1,
           buffers[1].mNumberChannels == 1
        {
            let srcL = lData.assumingMemoryBound(to: Float.self)
            let srcR = rData.assumingMemoryBound(to: Float.self)
            inLeft.update(from: srcL, count: frameCount)
            inRight.update(from: srcR, count: frameCount)
            return
        }

        if let first = buffers.first, let data = first.mData {
            let channels = Int(first.mNumberChannels)
            let src = data.assumingMemoryBound(to: Float.self)
            if channels >= 2 {
                var idx = 0
                for frame in 0..<frameCount {
                    inLeft[frame] = src[idx]
                    inRight[frame] = src[idx + 1]
                    idx += channels
                }
                return
            } else if channels == 1 {
                inLeft.update(from: src, count: frameCount)
                inRight.update(from: src, count: frameCount)
                return
            }
        }

        inLeft.update(repeating: 0, count: frameCount)
        inRight.update(repeating: 0, count: frameCount)
    }

    @inline(__always)
    private func writeStereoOutput(
        left: UnsafePointer<Float>,
        right: UnsafePointer<Float>,
        to buffers: UnsafeMutableAudioBufferListPointer,
        processedFrames: Int,
        totalOutputFrames: Int
    ) {
        if buffers.count >= 2,
           buffers[0].mNumberChannels == 1,
           buffers[1].mNumberChannels == 1,
           let lData = buffers[0].mData,
           let rData = buffers[1].mData
        {
            let dstL = lData.assumingMemoryBound(to: Float.self)
            let dstR = rData.assumingMemoryBound(to: Float.self)
            dstL.update(from: left, count: processedFrames)
            dstR.update(from: right, count: processedFrames)

            if totalOutputFrames > processedFrames {
                let tail = totalOutputFrames - processedFrames
                dstL.advanced(by: processedFrames).update(repeating: 0, count: tail)
                dstR.advanced(by: processedFrames).update(repeating: 0, count: tail)
            }

            if buffers.count > 2 {
                for index in 2..<buffers.count {
                    if let extraData = buffers[index].mData {
                        memset(extraData, 0, Int(buffers[index].mDataByteSize))
                    }
                }
            }
            return
        }

        if let first = buffers.first, let data = first.mData {
            let channels = Int(first.mNumberChannels)
            let dst = data.assumingMemoryBound(to: Float.self)
            if channels >= 2 {
                var idx = 0
                for frame in 0..<processedFrames {
                    dst[idx] = left[frame]
                    dst[idx + 1] = right[frame]
                    if channels > 2 {
                        for ch in 2..<channels {
                            dst[idx + ch] = 0
                        }
                    }
                    idx += channels
                }
                if totalOutputFrames > processedFrames {
                    let tailSamples = (totalOutputFrames - processedFrames) * channels
                    dst.advanced(by: processedFrames * channels).update(repeating: 0, count: tailSamples)
                }
            } else if channels == 1 {
                for frame in 0..<processedFrames {
                    dst[frame] = 0.5 * (left[frame] + right[frame])
                }
                if totalOutputFrames > processedFrames {
                    dst.advanced(by: processedFrames).update(repeating: 0, count: totalOutputFrames - processedFrames)
                }
            }
        }

        if buffers.count > 1 {
            for index in 1..<buffers.count {
                if let extraData = buffers[index].mData {
                    memset(extraData, 0, Int(buffers[index].mDataByteSize))
                }
            }
        }
    }

    @inline(__always)
    private func zeroOutputBuffers(_ buffers: UnsafeMutableAudioBufferListPointer) {
        for index in 0..<buffers.count {
            if let data = buffers[index].mData {
                memset(data, 0, Int(buffers[index].mDataByteSize))
            }
        }
    }
}
