import AudioToolbox
import CoreAudio
import Foundation
import Synchronization

/// Real-time safe stereo & 12-channel discrete Atmos 7.1.4 audio processor executed directly inside the Core Audio IOProc.
/// All buffers, AudioBufferLists, and pull-input blocks are pre-allocated outside the RT path;
/// the IOProc performs zero heap allocations, zero locks, zero Objective-C dispatch, and zero logging.
///
/// Smooth transitions across ALL sample rates (44.1 kHz .. 384 kHz):
/// - Bypass: 35 ms Raised-Cosine S-curve crossfade
/// - BS2B Nearfield / Custom BRIR On-Off: 40 ms Raised-Cosine S-curve crossfade
/// - Auto Stereo <-> Multichannel (Atmos 7.1.4 mixed playlists): 40 ms Raised-Cosine S-curve crossfade
///   with 0 ms multichannel attack + 1.5 s tail hold (AutoMix-safe) + Apple Music track metadata hint
/// - BRIR <-> BRIR / Room Tail / BRIR Auto Level: 45 ms lock-free zero-stop Raised-Cosine S-curve true crossfade
/// - Built-in <-> BRIR / AU Plugin: zero-stop render-body suspension mute-swap (never stops hardware DAC!)
/// - Surround 4.0 / 6.0 & Wide Envelopment: lock-free hot-attach + ~40 ms exponential smoother (zero IOProc stop)
/// - Master Output (Enable, Source, DAC sample-rate switch):
///   35 ms S-curve fade-out + 30 ms pure-zero DMA drain hold before stop, 45 ms signal-triggered S-curve fade-in
final class RealtimeRenderEngine: @unchecked Sendable {
    static let maxFrames: Int = 8192

    private static let bypassFadeSeconds: Double = 0.035
    private static let nearfieldFadeSeconds: Double = 0.040
    private static let multichannelFadeSeconds: Double = 0.040
    private static let brirCrossfadeSeconds: Double = 0.045
    private static let multichannelHoldSeconds: Double = 1.50
    private static let multichannelDetectThreshold: Float = 1.5e-5 // ~ -96 dBFS
    private static let masterFadeOutSeconds: Double = 0.035
    private static let masterSilentHoldSeconds: Double = 0.030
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
    private let centerFocusFlag = Atomic<Bool>(true)

    /// Lock-free master fade-out control for clickless switches & DMA-drained hardware teardown.
    private let masterMuteFlag = Atomic<Bool>(false)
    private let masterFadedOutFlag = Atomic<Bool>(false)
    private let masterMutedZeroFlag = Atomic<Bool>(false)

    /// Lock-free render-body suspension guard: lets MainActor swap AU / Built-in / BRIR state
    /// while the Core Audio IOProc continues streaming pure digital zeros (ZERO AudioDeviceStop!).
    private let renderSuspendedFlag = Atomic<Bool>(false)
    private let inRenderBodyFlag = Atomic<Bool>(false)
    private let ioCallbackCounter = Atomic<UInt64>(0)

    /// Lock-free hot-attach/detach atomic pointer to `SurroundHRTFEngine` (strongly owned by coordinator).
    private let surroundEnginePtr = Atomic<UInt>(0)
    private let surroundInFlightFlag = Atomic<Bool>(false)
    private let surroundFadedOutFlag = Atomic<Bool>(true)

    /// Discrete 12-channel Atmos 7.1.4 virtual receiver mode (only mutated while stopped or render-suspended).
    private let discreteAtmosActiveFlag = Atomic<Bool>(false)
    private let atmosTrackHintFlag = Atomic<Bool>(false)
    private let liveMultichannelFlag = Atomic<Bool>(false)
    /// Lock-free inverse gain compensating BlackHole 16ch's internal 32-bit float dB volume scaling.
    private let virtualInputGainBits = Atomic<UInt32>(Float(1.0).bitPattern)
    /// Lock-free user-adjustable Atmos 7.1.4 loudness gain (-3..+8 dB), smoothed over 25 ms.
    private let atmosGainBits = Atomic<UInt32>(AtmosGainPreset.plus2.linearGain.bitPattern)
    private var discrete71Engine: Discrete71HRTFEngine?

    /// Lock-free unretained pointers to Stereo Music & Atmos 7.1.4 `MIMOConvolverEngine` instances
    /// (strongly owned by `AudioPipelineCoordinator`), plus incoming slots for zero-stop 45 ms true crossfades.
    private let musicBRIRPtr = Atomic<UInt>(0)
    private let incomingMusicBRIRPtr = Atomic<UInt>(0)
    private let musicBRIRSwapDoneFlag = Atomic<Bool>(true)
    private let atmosBRIRPtr = Atomic<UInt>(0)
    private let incomingAtmosBRIRPtr = Atomic<UInt>(0)
    private let atmosBRIRSwapDoneFlag = Atomic<Bool>(true)
    private var musicBRIRNeedsReset: Bool = false
    private var atmosBRIRNeedsReset: Bool = false
    private var musicBRIRCrossfadeProgress: Float = 0.0
    private var atmosBRIRCrossfadeProgress: Float = 0.0

    private let inLeft: UnsafeMutablePointer<Float>
    private let inRight: UnsafeMutablePointer<Float>
    private let discreteCh0: UnsafeMutablePointer<Float>
    private let discreteCh1: UnsafeMutablePointer<Float>
    private let discreteCh2: UnsafeMutablePointer<Float>
    private let discreteCh3: UnsafeMutablePointer<Float>
    private let discreteCh4: UnsafeMutablePointer<Float>
    private let discreteCh5: UnsafeMutablePointer<Float>
    private let discreteCh6: UnsafeMutablePointer<Float>
    private let discreteCh7: UnsafeMutablePointer<Float>
    private let discreteCh8: UnsafeMutablePointer<Float>
    private let discreteCh9: UnsafeMutablePointer<Float>
    private let discreteCh10: UnsafeMutablePointer<Float>
    private let discreteCh11: UnsafeMutablePointer<Float>
    private let spatialLeft: UnsafeMutablePointer<Float>
    private let spatialRight: UnsafeMutablePointer<Float>
    private let altSpatialLeft: UnsafeMutablePointer<Float>
    private let altSpatialRight: UnsafeMutablePointer<Float>
    private let xfadeLeft: UnsafeMutablePointer<Float>
    private let xfadeRight: UnsafeMutablePointer<Float>
    private let outLeft: UnsafeMutablePointer<Float>
    private let outRight: UnsafeMutablePointer<Float>

    /// Pre-allocated 2-buffer AudioBufferList for non-interleaved stereo AU rendering.
    private let auOutputBufferList: UnsafeMutableAudioBufferListPointer

    /// Pre-captured AU renderBlock. Only mutated while the Core Audio IOProc is stopped or render-suspended.
    private var auRenderBlock: AURenderBlock?

    /// Pre-created pull-input closure so invoking AURenderBlock allocates nothing on the RT thread.
    private var pullInputBlock: AURenderPullInputBlock?

    /// Per-callback state written and read strictly on the single Core Audio IO thread.
    private var currentCallbackFrames: Int = 0
    private var sampleTimeCounter: Double = 0

    /// Sample-rate-adaptive normalized progress values `[0, 1]` mapped through Raised-Cosine S-curve.
    private var bypassStep: Float = Float(1.0 / (48_000.0 * 0.035))
    private var nearfieldStep: Float = Float(1.0 / (48_000.0 * 0.040))
    private var multichannelStep: Float = Float(1.0 / (48_000.0 * 0.040))
    private var brirCrossfadeStep: Float = Float(1.0 / (48_000.0 * 0.045))
    private var multichannelHoldFrames: Int = Int(48_000.0 * 1.50)
    private var masterFadeOutStep: Float = Float(1.0 / (48_000.0 * 0.035))
    private var masterSilentHoldFrames: Int = Int(48_000.0 * 0.030)
    private var masterSilentFramesRemaining: Int = 0
    private var masterFadeInStep: Float = Float(1.0 / (48_000.0 * 0.045))
    private var maxSignalWaitFrames: Int = Int(48_000.0 * 0.80)

    private var wetProgress: Float = 1.0
    private var nearfieldProgress: Float = 0.0
    private var multichannelProgress: Float = 0.0
    private var multichannelHoldRemaining: Int = 0
    private var currentVirtualInputGain: Float = 1.0
    private var virtualGainSmoothCoeff: Float = 0.0042
    private var currentAtmosGain: Float = AtmosGainPreset.plus2.linearGain
    private var atmosGainSmoothCoeff: Float = 0.00083
    private var masterProgress: Float = 0.0
    private var waitingForSignalOnFadeIn: Bool = false
    private var signalWaitFramesRemaining: Int = 0

    /// Single-pole IIR low-pass state for side-channel BS2B crossfeed.
    private var crossfeedLPState: Float = 0.0
    private var crossfeedAlpha: Float = Float(exp(-2.0 * .pi * 700.0 / 48_000.0))

    init() {
        let count = Self.maxFrames
        inLeft = .allocate(capacity: count); inLeft.initialize(repeating: 0, count: count)
        inRight = .allocate(capacity: count); inRight.initialize(repeating: 0, count: count)
        discreteCh0 = .allocate(capacity: count); discreteCh0.initialize(repeating: 0, count: count)
        discreteCh1 = .allocate(capacity: count); discreteCh1.initialize(repeating: 0, count: count)
        discreteCh2 = .allocate(capacity: count); discreteCh2.initialize(repeating: 0, count: count)
        discreteCh3 = .allocate(capacity: count); discreteCh3.initialize(repeating: 0, count: count)
        discreteCh4 = .allocate(capacity: count); discreteCh4.initialize(repeating: 0, count: count)
        discreteCh5 = .allocate(capacity: count); discreteCh5.initialize(repeating: 0, count: count)
        discreteCh6 = .allocate(capacity: count); discreteCh6.initialize(repeating: 0, count: count)
        discreteCh7 = .allocate(capacity: count); discreteCh7.initialize(repeating: 0, count: count)
        discreteCh8 = .allocate(capacity: count); discreteCh8.initialize(repeating: 0, count: count)
        discreteCh9 = .allocate(capacity: count); discreteCh9.initialize(repeating: 0, count: count)
        discreteCh10 = .allocate(capacity: count); discreteCh10.initialize(repeating: 0, count: count)
        discreteCh11 = .allocate(capacity: count); discreteCh11.initialize(repeating: 0, count: count)
        spatialLeft = .allocate(capacity: count); spatialLeft.initialize(repeating: 0, count: count)
        spatialRight = .allocate(capacity: count); spatialRight.initialize(repeating: 0, count: count)
        altSpatialLeft = .allocate(capacity: count); altSpatialLeft.initialize(repeating: 0, count: count)
        altSpatialRight = .allocate(capacity: count); altSpatialRight.initialize(repeating: 0, count: count)
        xfadeLeft = .allocate(capacity: count); xfadeLeft.initialize(repeating: 0, count: count)
        xfadeRight = .allocate(capacity: count); xfadeRight.initialize(repeating: 0, count: count)
        outLeft = .allocate(capacity: count); outLeft.initialize(repeating: 0, count: count)
        outRight = .allocate(capacity: count); outRight.initialize(repeating: 0, count: count)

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
        discrete71Engine = nil
        musicBRIRPtr.store(0, ordering: .releasing)
        incomingMusicBRIRPtr.store(0, ordering: .releasing)
        atmosBRIRPtr.store(0, ordering: .releasing)
        incomingAtmosBRIRPtr.store(0, ordering: .releasing)
        discreteAtmosActiveFlag.store(false, ordering: .releasing)
        surroundEnginePtr.store(0, ordering: .releasing)
        auOutputBufferList.unsafeMutablePointer.deallocate()

        let count = Self.maxFrames
        for ptr in [
            inLeft, inRight,
            discreteCh0, discreteCh1, discreteCh2, discreteCh3,
            discreteCh4, discreteCh5, discreteCh6, discreteCh7,
            discreteCh8, discreteCh9, discreteCh10, discreteCh11,
            spatialLeft, spatialRight, altSpatialLeft, altSpatialRight,
            xfadeLeft, xfadeRight,
            outLeft, outRight
        ] {
            ptr.deinitialize(count: count)
            ptr.deallocate()
        }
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

    var isCenterFocusEnabled: Bool {
        get { centerFocusFlag.load(ordering: .relaxed) }
        set { centerFocusFlag.store(newValue, ordering: .relaxed) }
    }

    var isActive: Bool {
        get { activeFlag.load(ordering: .acquiring) }
        set { activeFlag.store(newValue, ordering: .releasing) }
    }

    /// Lock-free hint from Apple Music stream observer indicating the active track is Dolby Atmos
    /// (prevents false Stereo fallback during a quiet 2-channel intro of an Atmos song).
    var isAtmosTrackHintActive: Bool {
        get { atmosTrackHintFlag.load(ordering: .relaxed) }
        set { atmosTrackHintFlag.store(newValue, ordering: .releasing) }
    }

    /// Live indicator updated on the IOProc thread: `true` when Atmos 7.1.4 mode is actively rendering
    /// multichannel audio (`Ch 2..11` active or Atmos track hint), `false` when auto-routed to Stereo Music chain.
    var isLiveMultichannelDetected: Bool {
        liveMultichannelFlag.load(ordering: .acquiring)
    }

    /// Lock-free setter for BlackHole 16ch inverse gain compensation (1.0 when inactive or unattenuated).
    func setVirtualInputGain(_ gain: Float) {
        let clamped = (gain.isFinite && gain >= 0.0) ? min(gain, 2000.0) : 1.0
        virtualInputGainBits.store(clamped.bitPattern, ordering: .releasing)
    }

    /// Lock-free setter for user-adjustable Atmos 7.1.4 loudness gain (e.g. -3 dB .. +8 dB).
    func setAtmosGainLinear(_ gain: Float) {
        let clamped = (gain.isFinite && gain > 0.0) ? max(0.25, min(gain, 4.0)) : 1.0
        atmosGainBits.store(clamped.bitPattern, ordering: .releasing)
    }

    // MARK: - Master Fade & Zero-Stop Render Suspension Control (Lock-Free)

    func requestMasterFadeOut() {
        masterFadedOutFlag.store(false, ordering: .releasing)
        masterMutedZeroFlag.store(false, ordering: .releasing)
        masterMuteFlag.store(true, ordering: .releasing)
    }

    /// True once master gain reached 0.0 AND >= 30 ms of pure digital zeros drained through the hardware DMA.
    var isMasterFadedOut: Bool {
        masterFadedOutFlag.load(ordering: .acquiring)
    }

    /// True as soon as master gain reached 0.0 (safe for zero-stop render-body suspension without AudioDeviceStop).
    var isMasterMutedZero: Bool {
        masterMutedZeroFlag.load(ordering: .acquiring)
    }

    /// Resets master output envelope to 0.0 so the next active callback performs a silky 45 ms S-curve fade-in.
    /// Must only be called while the Core Audio IOProc is stopped or render-suspended.
    func prepareForFadeIn(waitForSignal: Bool = false) {
        masterProgress = 0.0
        masterSilentFramesRemaining = 0
        waitingForSignalOnFadeIn = waitForSignal
        signalWaitFramesRemaining = waitForSignal ? maxSignalWaitFrames : 0
        masterFadedOutFlag.store(false, ordering: .releasing)
        masterMutedZeroFlag.store(false, ordering: .releasing)
        masterMuteFlag.store(false, ordering: .releasing)
    }

    func setRenderSuspended(_ suspended: Bool) {
        renderSuspendedFlag.store(suspended, ordering: .sequentiallyConsistent)
    }

    var isInRenderBody: Bool {
        inRenderBodyFlag.load(ordering: .sequentiallyConsistent)
    }

    var currentIOCallbackCount: UInt64 {
        ioCallbackCounter.load(ordering: .acquiring)
    }

    // MARK: - Zero-Stop Lock-Free BRIR Crossfade Control

    func beginMusicBRIRCrossfade(to engine: MIMOConvolverEngine) {
        musicBRIRSwapDoneFlag.store(false, ordering: .releasing)
        let bits = UInt(bitPattern: Unmanaged.passUnretained(engine).toOpaque())
        incomingMusicBRIRPtr.store(bits, ordering: .sequentiallyConsistent)
    }

    var isMusicBRIRCrossfadeDone: Bool {
        musicBRIRSwapDoneFlag.load(ordering: .acquiring)
    }

    func commitMusicBRIRCrossfade(to engine: MIMOConvolverEngine) {
        let bits = UInt(bitPattern: Unmanaged.passUnretained(engine).toOpaque())
        musicBRIRPtr.store(bits, ordering: .sequentiallyConsistent)
        incomingMusicBRIRPtr.store(0, ordering: .sequentiallyConsistent)
        musicBRIRSwapDoneFlag.store(true, ordering: .releasing)
    }

    func beginAtmosBRIRCrossfade(to engine: MIMOConvolverEngine) {
        atmosBRIRSwapDoneFlag.store(false, ordering: .releasing)
        let bits = UInt(bitPattern: Unmanaged.passUnretained(engine).toOpaque())
        incomingAtmosBRIRPtr.store(bits, ordering: .sequentiallyConsistent)
    }

    var isAtmosBRIRCrossfadeDone: Bool {
        atmosBRIRSwapDoneFlag.load(ordering: .acquiring)
    }

    func commitAtmosBRIRCrossfade(to engine: MIMOConvolverEngine) {
        let bits = UInt(bitPattern: Unmanaged.passUnretained(engine).toOpaque())
        atmosBRIRPtr.store(bits, ordering: .sequentiallyConsistent)
        incomingAtmosBRIRPtr.store(0, ordering: .sequentiallyConsistent)
        atmosBRIRSwapDoneFlag.store(true, ordering: .releasing)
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
        multichannelStep = Float(1.0 / max(1.0, sr * Self.multichannelFadeSeconds))
        brirCrossfadeStep = Float(1.0 / max(1.0, sr * Self.brirCrossfadeSeconds))
        multichannelHoldFrames = max(1, Int(sr * Self.multichannelHoldSeconds))
        masterFadeOutStep = Float(1.0 / max(1.0, sr * Self.masterFadeOutSeconds))
        masterSilentHoldFrames = max(1, Int(sr * Self.masterSilentHoldSeconds))
        masterFadeInStep = Float(1.0 / max(1.0, sr * Self.masterFadeInSeconds))
        maxSignalWaitFrames = max(1, Int(sr * Self.maxSignalWaitSeconds))

        crossfeedLPState = 0.0
        nearfieldProgress = spatialMode.usesNearfieldFront ? 1.0 : 0.0
        let initialMC = discreteAtmosActiveFlag.load(ordering: .acquiring) && atmosTrackHintFlag.load(ordering: .relaxed)
        multichannelProgress = initialMC ? 1.0 : 0.0
        multichannelHoldRemaining = 0
        musicBRIRCrossfadeProgress = 0.0
        atmosBRIRCrossfadeProgress = 0.0
        virtualGainSmoothCoeff = 1.0 - Float(exp(-1.0 / (0.005 * sr)))
        currentVirtualInputGain = Float(bitPattern: virtualInputGainBits.load(ordering: .acquiring))
        atmosGainSmoothCoeff = 1.0 - Float(exp(-1.0 / (0.025 * sr)))
        currentAtmosGain = Float(bitPattern: atmosGainBits.load(ordering: .acquiring))
        liveMultichannelFlag.store(initialMC, ordering: .releasing)
        wetProgress = bypassedFlag.load(ordering: .relaxed) ? 0.0 : 1.0
        prepareForFadeIn(waitForSignal: false)
    }

    /// Must only be called while the Core Audio IOProc is stopped or render-suspended.
    func setAURenderBlock(_ renderBlock: AURenderBlock?) {
        auRenderBlock = renderBlock
        sampleTimeCounter = 0
        wetProgress = bypassedFlag.load(ordering: .relaxed) ? 0.0 : 1.0
        crossfeedLPState = 0.0
    }

    /// Configures discrete 12-channel Atmos 7.1.4 mode. Must only be called while stopped or render-suspended.
    func setDiscreteAtmosMode(active: Bool, builtInEngine: Discrete71HRTFEngine?) {
        discrete71Engine = builtInEngine
        discreteAtmosActiveFlag.store(active, ordering: .releasing)
        if !active {
            multichannelProgress = 0.0
            multichannelHoldRemaining = 0
            liveMultichannelFlag.store(false, ordering: .releasing)
        }
    }

    /// Configures optional Custom BRIR MIMO convolver for Stereo / Music tracks (stopped or render-suspended).
    func setMusicBRIREngine(_ engine: MIMOConvolverEngine?) {
        let bits = engine.map { UInt(bitPattern: Unmanaged.passUnretained($0).toOpaque()) } ?? 0
        musicBRIRPtr.store(bits, ordering: .sequentiallyConsistent)
        incomingMusicBRIRPtr.store(0, ordering: .sequentiallyConsistent)
        musicBRIRSwapDoneFlag.store(true, ordering: .releasing)
        musicBRIRCrossfadeProgress = 0.0
        musicBRIRNeedsReset = false
        crossfeedLPState = 0.0
        nearfieldProgress = spatialMode.usesNearfieldFront ? 1.0 : 0.0
    }

    /// Configures optional Custom BRIR MIMO convolver for Multichannel Atmos 7.1.4 tracks (stopped or render-suspended).
    func setAtmosBRIREngine(_ engine: MIMOConvolverEngine?) {
        let bits = engine.map { UInt(bitPattern: Unmanaged.passUnretained($0).toOpaque()) } ?? 0
        atmosBRIRPtr.store(bits, ordering: .sequentiallyConsistent)
        incomingAtmosBRIRPtr.store(0, ordering: .sequentiallyConsistent)
        atmosBRIRSwapDoneFlag.store(true, ordering: .releasing)
        atmosBRIRCrossfadeProgress = 0.0
        atmosBRIRNeedsReset = false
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

        if renderSuspendedFlag.load(ordering: .sequentiallyConsistent) {
            zeroOutputBuffers(outBuffers)
            ioCallbackCounter.wrappingAdd(1, ordering: .releasing)
            return noErr
        }
        inRenderBodyFlag.store(true, ordering: .sequentiallyConsistent)
        defer {
            inRenderBodyFlag.store(false, ordering: .releasing)
            ioCallbackCounter.wrappingAdd(1, ordering: .releasing)
        }
        if renderSuspendedFlag.load(ordering: .sequentiallyConsistent) {
            zeroOutputBuffers(outBuffers)
            return noErr
        }

        let isDiscreteAtmos = discreteAtmosActiveFlag.load(ordering: .acquiring)
            && (atmosBRIRPtr.load(ordering: .acquiring) != 0 || discrete71Engine != nil)
        let inBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
        let inFrames = isDiscreteAtmos ? discreteInputFrameCount(of: inBuffers) : frameCount(of: inBuffers)
        let frames = min(inFrames, outFrames, Self.maxFrames)

        guard frames > 0 else {
            zeroOutputBuffers(outBuffers)
            return noErr
        }

        // Fast silence exit + hardware DMA pure-zero drain hold once master fade-out reaches 0.0.
        let masterMuted = masterMuteFlag.load(ordering: .acquiring)
        if masterMuted && masterProgress <= 0.0 {
            masterMutedZeroFlag.store(true, ordering: .releasing)
            if masterSilentFramesRemaining > 0 {
                masterSilentFramesRemaining = max(0, masterSilentFramesRemaining - frames)
            }
            if masterSilentFramesRemaining <= 0 {
                masterFadedOutFlag.store(true, ordering: .releasing)
            }
            zeroOutputBuffers(outBuffers)
            return noErr
        }

        var targetIsMultichannel = false
        if isDiscreteAtmos {
            let hasCh2To11Activity = readDiscrete12Input(from: inBuffers, frameCount: frames)
            if hasCh2To11Activity {
                // 0 ms instant attack whenever any discrete center/LFE/surround/height channel has audio.
                multichannelHoldRemaining = multichannelHoldFrames
                targetIsMultichannel = true
            } else if atmosTrackHintFlag.load(ordering: .relaxed) {
                // Apple Music metadata says this track is Dolby Atmos (protects quiet 2ch intros).
                targetIsMultichannel = true
            } else if multichannelHoldRemaining > 0 {
                // 1.5 s release hysteresis protects AutoMix crossfade tails cleanly.
                multichannelHoldRemaining = max(0, multichannelHoldRemaining - frames)
                targetIsMultichannel = (multichannelHoldRemaining > 0)
            } else {
                targetIsMultichannel = false
            }
            liveMultichannelFlag.store(targetIsMultichannel, ordering: .releasing)
        } else {
            readStereoInput(from: inBuffers, frameCount: frames)
        }

        let targetWet: Float = bypassedFlag.load(ordering: .relaxed) ? 0.0 : 1.0
        let modeRaw = spatialModeRaw.load(ordering: .acquiring)
        let targetNearfield: Float = (modeRaw != 0) ? 1.0 : 0.0
        let needsProcessedChain = (targetWet > 0.0 || wetProgress > 0.0)

        if isDiscreteAtmos {
            // Prepare Bypass dry stereo reference with smooth 30 ms S-curve Stereo <-> Atmos loudness blend.
            prepareDiscreteBypassReference(
                frames: frames,
                targetIsMultichannel: targetIsMultichannel,
                advanceProgress: !needsProcessedChain
            )
        }

        var renderedLeft: UnsafePointer<Float> = UnsafePointer(inLeft)
        var renderedRight: UnsafePointer<Float> = UnsafePointer(inRight)

        if needsProcessedChain {
            if isDiscreteAtmos {
                // Stage 1 (Atmos 7.1.4 Seamless Auto Stereo <-> Multichannel Routing):
                // - Stereo tracks (Ch 0..1 only): 0 dB Music chain (Layout + Music BRIR / Built-in)
                // - Multichannel tracks (Atmos / 5.1 / 7.1): -2.0 dB 12ch discrete chain (Atmos BRIR / Built-in 12ch)
                // - Seamless 30 ms Raised-Cosine S-curve crossfade with ZERO AudioDeviceStop!
                let targetMC: Float = targetIsMultichannel ? 1.0 : 0.0
                let needMC = (targetMC > 0.0 || multichannelProgress > 0.0)
                let needStereo = (targetMC < 1.0 || multichannelProgress < 1.0)

                if needStereo && !needMC {
                    // Steady-state Stereo track in Atmos 7.1.4 mode (0% CPU on 12ch engine!)
                    if atmosBRIRNeedsReset {
                        let aBits = atmosBRIRPtr.load(ordering: .acquiring)
                        if aBits != 0, let ptr = UnsafeRawPointer(bitPattern: aBits) {
                            Unmanaged<MIMOConvolverEngine>.fromOpaque(ptr).takeUnretainedValue().resetState()
                        }
                        atmosBRIRNeedsReset = false
                    }
                    renderStereoChain(
                        srcLeft: UnsafePointer(discreteCh0),
                        srcRight: UnsafePointer(discreteCh1),
                        frames: frames,
                        modeRaw: modeRaw,
                        targetNearfield: targetNearfield,
                        destLeft: spatialLeft,
                        destRight: spatialRight
                    )
                } else if needMC && !needStereo {
                    // Steady-state Multichannel Atmos / 5.1 / 7.1 track (0% CPU on Stereo chain!)
                    if musicBRIRNeedsReset {
                        let mBits = musicBRIRPtr.load(ordering: .acquiring)
                        if mBits != 0, let ptr = UnsafeRawPointer(bitPattern: mBits) {
                            Unmanaged<MIMOConvolverEngine>.fromOpaque(ptr).takeUnretainedValue().resetState()
                        }
                        musicBRIRNeedsReset = false
                    }
                    renderMultichannelChain(
                        frames: frames,
                        destLeft: spatialLeft,
                        destRight: spatialRight
                    )
                } else {
                    // 30 ms Raised-Cosine S-curve crossfade between Stereo chain and Multichannel chain!
                    renderStereoChain(
                        srcLeft: UnsafePointer(discreteCh0),
                        srcRight: UnsafePointer(discreteCh1),
                        frames: frames,
                        modeRaw: modeRaw,
                        targetNearfield: targetNearfield,
                        destLeft: spatialLeft,
                        destRight: spatialRight
                    )
                    renderMultichannelChain(
                        frames: frames,
                        destLeft: altSpatialLeft,
                        destRight: altSpatialRight
                    )

                    let mcStep = multichannelStep
                    var mcProg = multichannelProgress
                    for frame in 0..<frames {
                        if mcProg < targetMC {
                            mcProg = min(1.0, mcProg + mcStep)
                        } else if mcProg > targetMC {
                            mcProg = max(0.0, mcProg - mcStep)
                        }
                        let gMC = Self.raisedCosine(mcProg)
                        let gStereo = 1.0 - gMC
                        spatialLeft[frame] = spatialLeft[frame] * gStereo + altSpatialLeft[frame] * gMC
                        spatialRight[frame] = spatialRight[frame] * gStereo + altSpatialRight[frame] * gMC
                    }
                    multichannelProgress = mcProg
                }
            } else {
                // Stage 1 (Stereo Capture Mode): Music/Stereo chain directly on `inLeft / inRight`.
                renderStereoChain(
                    srcLeft: UnsafePointer(inLeft),
                    srcRight: UnsafePointer(inRight),
                    frames: frames,
                    modeRaw: modeRaw,
                    targetNearfield: targetNearfield,
                    destLeft: spatialLeft,
                    destRight: spatialRight
                )
            }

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
                masterMutedZeroFlag.store(true, ordering: .releasing)
                if masterSilentFramesRemaining <= 0 {
                    masterSilentFramesRemaining = masterSilentHoldFrames
                }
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

    // MARK: - Stage 1 Sub-Chains (RT-Safe)

    @inline(__always)
    private func renderMultichannelChain(
        frames: Int,
        destLeft: UnsafeMutablePointer<Float>,
        destRight: UnsafeMutablePointer<Float>
    ) {
        let activeBits = atmosBRIRPtr.load(ordering: .acquiring)
        let incomingBits = incomingAtmosBRIRPtr.load(ordering: .acquiring)

        if activeBits != 0, let activeOpaque = UnsafeRawPointer(bitPattern: activeBits) {
            let activeBRIR = Unmanaged<MIMOConvolverEngine>.fromOpaque(activeOpaque).takeUnretainedValue()

            if incomingBits != 0, let incomingOpaque = UnsafeRawPointer(bitPattern: incomingBits) {
                let incomingBRIR = Unmanaged<MIMOConvolverEngine>.fromOpaque(incomingOpaque).takeUnretainedValue()
                if atmosBRIRCrossfadeProgress >= 1.0 {
                    incomingBRIR.renderAtmos714(
                        chL: UnsafePointer(discreteCh0),
                        chR: UnsafePointer(discreteCh1),
                        chC: UnsafePointer(discreteCh2),
                        chLFE: UnsafePointer(discreteCh3),
                        chLs: UnsafePointer(discreteCh4),
                        chRs: UnsafePointer(discreteCh5),
                        chLb: UnsafePointer(discreteCh6),
                        chRb: UnsafePointer(discreteCh7),
                        chTfl: UnsafePointer(discreteCh8),
                        chTfr: UnsafePointer(discreteCh9),
                        chTrl: UnsafePointer(discreteCh10),
                        chTrr: UnsafePointer(discreteCh11),
                        frames: frames,
                        destLeft: destLeft,
                        destRight: destRight
                    )
                    atmosBRIRSwapDoneFlag.store(true, ordering: .releasing)
                } else {
                    activeBRIR.renderAtmos714(
                        chL: UnsafePointer(discreteCh0),
                        chR: UnsafePointer(discreteCh1),
                        chC: UnsafePointer(discreteCh2),
                        chLFE: UnsafePointer(discreteCh3),
                        chLs: UnsafePointer(discreteCh4),
                        chRs: UnsafePointer(discreteCh5),
                        chLb: UnsafePointer(discreteCh6),
                        chRb: UnsafePointer(discreteCh7),
                        chTfl: UnsafePointer(discreteCh8),
                        chTfr: UnsafePointer(discreteCh9),
                        chTrl: UnsafePointer(discreteCh10),
                        chTrr: UnsafePointer(discreteCh11),
                        frames: frames,
                        destLeft: destLeft,
                        destRight: destRight
                    )
                    incomingBRIR.renderAtmos714(
                        chL: UnsafePointer(discreteCh0),
                        chR: UnsafePointer(discreteCh1),
                        chC: UnsafePointer(discreteCh2),
                        chLFE: UnsafePointer(discreteCh3),
                        chLs: UnsafePointer(discreteCh4),
                        chRs: UnsafePointer(discreteCh5),
                        chLb: UnsafePointer(discreteCh6),
                        chRb: UnsafePointer(discreteCh7),
                        chTfl: UnsafePointer(discreteCh8),
                        chTfr: UnsafePointer(discreteCh9),
                        chTrl: UnsafePointer(discreteCh10),
                        chTrr: UnsafePointer(discreteCh11),
                        frames: frames,
                        destLeft: xfadeLeft,
                        destRight: xfadeRight
                    )
                    let step = brirCrossfadeStep
                    var prog = atmosBRIRCrossfadeProgress
                    for frame in 0..<frames {
                        prog = min(1.0, prog + step)
                        let gNew = Self.raisedCosine(prog)
                        let gOld = 1.0 - gNew
                        destLeft[frame] = destLeft[frame] * gOld + xfadeLeft[frame] * gNew
                        destRight[frame] = destRight[frame] * gOld + xfadeRight[frame] * gNew
                    }
                    atmosBRIRCrossfadeProgress = prog
                    if prog >= 1.0 {
                        atmosBRIRSwapDoneFlag.store(true, ordering: .releasing)
                    }
                }
            } else {
                atmosBRIRCrossfadeProgress = 0.0
                activeBRIR.renderAtmos714(
                    chL: UnsafePointer(discreteCh0),
                    chR: UnsafePointer(discreteCh1),
                    chC: UnsafePointer(discreteCh2),
                    chLFE: UnsafePointer(discreteCh3),
                    chLs: UnsafePointer(discreteCh4),
                    chRs: UnsafePointer(discreteCh5),
                    chLb: UnsafePointer(discreteCh6),
                    chRb: UnsafePointer(discreteCh7),
                    chTfl: UnsafePointer(discreteCh8),
                    chTfr: UnsafePointer(discreteCh9),
                    chTrl: UnsafePointer(discreteCh10),
                    chTrr: UnsafePointer(discreteCh11),
                    frames: frames,
                    destLeft: destLeft,
                    destRight: destRight
                )
            }
            atmosBRIRNeedsReset = true
        } else if let d71 = discrete71Engine {
            d71.render(
                chL: UnsafePointer(discreteCh0),
                chR: UnsafePointer(discreteCh1),
                chC: UnsafePointer(discreteCh2),
                chLFE: UnsafePointer(discreteCh3),
                chLs: UnsafePointer(discreteCh4),
                chRs: UnsafePointer(discreteCh5),
                chLb: UnsafePointer(discreteCh6),
                chRb: UnsafePointer(discreteCh7),
                chTfl: UnsafePointer(discreteCh8),
                chTfr: UnsafePointer(discreteCh9),
                chTrl: UnsafePointer(discreteCh10),
                chTrr: UnsafePointer(discreteCh11),
                frames: frames,
                destLeft: destLeft,
                destRight: destRight
            )
        } else {
            destLeft.update(from: discreteCh0, count: frames)
            destRight.update(from: discreteCh1, count: frames)
        }

        // Apply lock-free smoothed Atmos Gain (-3..+8 dB) uniformly to Built-in 12ch and Custom BRIR 12ch.
        let targetGain = Float(bitPattern: atmosGainBits.load(ordering: .acquiring))
        if currentAtmosGain == targetGain {
            if abs(targetGain - 1.0) > 1e-5 {
                for frame in 0..<frames {
                    destLeft[frame] *= targetGain
                    destRight[frame] *= targetGain
                }
            }
        } else {
            let gCoeff = atmosGainSmoothCoeff
            var g = currentAtmosGain
            for frame in 0..<frames {
                g += gCoeff * (targetGain - g)
                destLeft[frame] *= g
                destRight[frame] *= g
            }
            if abs(targetGain - g) < 1e-4 { g = targetGain }
            currentAtmosGain = g
        }
    }

    @inline(__always)
    private func renderStereoChain(
        srcLeft: UnsafePointer<Float>,
        srcRight: UnsafePointer<Float>,
        frames: Int,
        modeRaw: UInt8,
        targetNearfield: Float,
        destLeft: UnsafeMutablePointer<Float>,
        destRight: UnsafeMutablePointer<Float>
    ) {
        let activeBits = musicBRIRPtr.load(ordering: .acquiring)
        if activeBits != 0, let activeOpaque = UnsafeRawPointer(bitPattern: activeBits) {
            let activeBRIR = Unmanaged<MIMOConvolverEngine>.fromOpaque(activeOpaque).takeUnretainedValue()
            let incomingBits = incomingMusicBRIRPtr.load(ordering: .acquiring)
            let wide = wideEnvelopmentFlag.load(ordering: .relaxed)
            let centerFocus = centerFocusFlag.load(ordering: .relaxed)

            if targetNearfield > 0.0 || nearfieldProgress > 0.0 {
                if incomingBits != 0, let incomingOpaque = UnsafeRawPointer(bitPattern: incomingBits) {
                    let incomingBRIR = Unmanaged<MIMOConvolverEngine>.fromOpaque(incomingOpaque).takeUnretainedValue()
                    if musicBRIRCrossfadeProgress >= 1.0 {
                        incomingBRIR.renderStereo(
                            inLeft: srcLeft,
                            inRight: srcRight,
                            frames: frames,
                            modeRaw: modeRaw,
                            wideEnvelopment: wide,
                            centerFocus: centerFocus,
                            destLeft: destLeft,
                            destRight: destRight
                        )
                        musicBRIRSwapDoneFlag.store(true, ordering: .releasing)
                    } else {
                        activeBRIR.renderStereo(
                            inLeft: srcLeft,
                            inRight: srcRight,
                            frames: frames,
                            modeRaw: modeRaw,
                            wideEnvelopment: wide,
                            centerFocus: centerFocus,
                            destLeft: destLeft,
                            destRight: destRight
                        )
                        incomingBRIR.renderStereo(
                            inLeft: srcLeft,
                            inRight: srcRight,
                            frames: frames,
                            modeRaw: modeRaw,
                            wideEnvelopment: wide,
                            centerFocus: centerFocus,
                            destLeft: xfadeLeft,
                            destRight: xfadeRight
                        )
                        let step = brirCrossfadeStep
                        var prog = musicBRIRCrossfadeProgress
                        for frame in 0..<frames {
                            prog = min(1.0, prog + step)
                            let gNew = Self.raisedCosine(prog)
                            let gOld = 1.0 - gNew
                            destLeft[frame] = destLeft[frame] * gOld + xfadeLeft[frame] * gNew
                            destRight[frame] = destRight[frame] * gOld + xfadeRight[frame] * gNew
                        }
                        musicBRIRCrossfadeProgress = prog
                        if prog >= 1.0 {
                            musicBRIRSwapDoneFlag.store(true, ordering: .releasing)
                        }
                    }
                } else {
                    musicBRIRCrossfadeProgress = 0.0
                    activeBRIR.renderStereo(
                        inLeft: srcLeft,
                        inRight: srcRight,
                        frames: frames,
                        modeRaw: modeRaw,
                        wideEnvelopment: wide,
                        centerFocus: centerFocus,
                        destLeft: destLeft,
                        destRight: destRight
                    )
                }
                musicBRIRNeedsReset = true

                if nearfieldProgress != targetNearfield {
                    let nfStep = nearfieldStep
                    var nfProg = nearfieldProgress
                    for frame in 0..<frames {
                        if nfProg < targetNearfield {
                            nfProg = min(1.0, nfProg + nfStep)
                        } else if nfProg > targetNearfield {
                            nfProg = max(0.0, nfProg - nfStep)
                        }
                        let gWet = Self.raisedCosine(nfProg)
                        let gDry = 1.0 - gWet
                        destLeft[frame] = srcLeft[frame] * gDry + destLeft[frame] * gWet
                        destRight[frame] = srcRight[frame] * gDry + destRight[frame] * gWet
                    }
                    nearfieldProgress = nfProg
                }
            } else {
                if incomingBits != 0 {
                    musicBRIRCrossfadeProgress = 1.0
                    musicBRIRSwapDoneFlag.store(true, ordering: .releasing)
                } else {
                    musicBRIRCrossfadeProgress = 0.0
                }
                if musicBRIRNeedsReset {
                    activeBRIR.resetState()
                    musicBRIRNeedsReset = false
                }
                destLeft.update(from: srcLeft, count: frames)
                destRight.update(from: srcRight, count: frames)
            }
            return
        }

        // Built-in Stereo: Front BS2B Nearfield (0.000 dB flat mono/bass, 30 ms S-curve).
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

                let l = srcLeft[frame]
                let r = srcRight[frame]
                lpState = oneMinusAlpha * (l - r) + alpha * lpState
                let delta = lpState * feedGain * nfGain
                destLeft[frame] = l - delta
                destRight[frame] = r + delta
            }
            crossfeedLPState = abs(lpState) < 1e-20 ? 0.0 : lpState
            nearfieldProgress = nfProg
        } else {
            crossfeedLPState = 0.0
            destLeft.update(from: srcLeft, count: frames)
            destRight.update(from: srcRight, count: frames)
        }

        // Built-in Stereo: Lock-Free Hot-Attached Apple AUSpatialMixer (HRTFHQ) Side/Rear Surround.
        surroundInFlightFlag.store(true, ordering: .sequentiallyConsistent)
        let rawPtr = surroundEnginePtr.load(ordering: .sequentiallyConsistent)
        if rawPtr != 0, let opaque = UnsafeRawPointer(bitPattern: rawPtr) {
            let surround = Unmanaged<SurroundHRTFEngine>.fromOpaque(opaque).takeUnretainedValue()
            let surroundActive = (modeRaw == 2 || modeRaw == 3)
            let isSilent = surround.renderAndAdd(
                inLeft: srcLeft,
                inRight: srcRight,
                frames: frames,
                targetActive: surroundActive,
                enableSide: (modeRaw == 3),
                wideEnvelopment: wideEnvelopmentFlag.load(ordering: .relaxed),
                destLeft: destLeft,
                destRight: destRight
            )
            if isSilent {
                surroundFadedOutFlag.store(true, ordering: .releasing)
            }
        }
        surroundInFlightFlag.store(false, ordering: .releasing)
    }

    @inline(__always)
    private func prepareDiscreteBypassReference(
        frames: Int,
        targetIsMultichannel: Bool,
        advanceProgress: Bool
    ) {
        let targetMC: Float = targetIsMultichannel ? 1.0 : 0.0
        if multichannelProgress <= 0.0 && targetMC <= 0.0 {
            inLeft.update(from: discreteCh0, count: frames)
            inRight.update(from: discreteCh1, count: frames)
            return
        }

        let targetGain = Float(bitPattern: atmosGainBits.load(ordering: .acquiring))
        let gCoeff = atmosGainSmoothCoeff
        var gAtmos = advanceProgress ? currentAtmosGain : targetGain
        let kBed: Float = 0.70710678
        let kHeight: Float = 0.5

        if multichannelProgress >= 1.0 && targetMC >= 1.0 {
            for frame in 0..<frames {
                if advanceProgress && gAtmos != targetGain {
                    gAtmos += gCoeff * (targetGain - gAtmos)
                    if abs(targetGain - gAtmos) < 1e-4 { gAtmos = targetGain }
                }
                let c0 = discreteCh0[frame]
                let c1 = discreteCh1[frame]
                let c2 = discreteCh2[frame]
                let c4 = discreteCh4[frame]
                let c5 = discreteCh5[frame]
                let c6 = discreteCh6[frame]
                let c7 = discreteCh7[frame]
                let c8 = discreteCh8[frame]
                let c9 = discreteCh9[frame]
                let c10 = discreteCh10[frame]
                let c11 = discreteCh11[frame]
                inLeft[frame] = (c0 + (c2 + c4 + c6) * kBed + (c8 + c10) * kHeight) * gAtmos
                inRight[frame] = (c1 + (c2 + c5 + c7) * kBed + (c9 + c11) * kHeight) * gAtmos
            }
            if advanceProgress {
                currentAtmosGain = gAtmos
            }
            return
        }

        // Smooth 30 ms Raised-Cosine S-curve transition between 0 dB Stereo dry and Atmos ITU dry.
        let mcStep = multichannelStep
        var mcProg = multichannelProgress
        for frame in 0..<frames {
            if mcProg < targetMC {
                mcProg = min(1.0, mcProg + mcStep)
            } else if mcProg > targetMC {
                mcProg = max(0.0, mcProg - mcStep)
            }
            if advanceProgress && gAtmos != targetGain {
                gAtmos += gCoeff * (targetGain - gAtmos)
                if abs(targetGain - gAtmos) < 1e-4 { gAtmos = targetGain }
            }
            let gMC = Self.raisedCosine(mcProg)
            let gStereo = 1.0 - gMC

            let c0 = discreteCh0[frame]
            let c1 = discreteCh1[frame]
            let c2 = discreteCh2[frame]
            let c4 = discreteCh4[frame]
            let c5 = discreteCh5[frame]
            let c6 = discreteCh6[frame]
            let c7 = discreteCh7[frame]
            let c8 = discreteCh8[frame]
            let c9 = discreteCh9[frame]
            let c10 = discreteCh10[frame]
            let c11 = discreteCh11[frame]
            let ituL = (c0 + (c2 + c4 + c6) * kBed + (c8 + c10) * kHeight) * gAtmos
            let ituR = (c1 + (c2 + c5 + c7) * kBed + (c9 + c11) * kHeight) * gAtmos

            inLeft[frame] = c0 * gStereo + ituL * gMC
            inRight[frame] = c1 * gStereo + ituR * gMC
        }
        if advanceProgress {
            multichannelProgress = mcProg
            currentAtmosGain = gAtmos
        }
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
    private func discreteInputFrameCount(of buffers: UnsafeMutableAudioBufferListPointer) -> Int {
        // Prefer the >=12-channel interleaved buffer (BlackHole 16ch) even if a headset mic occupies buffer 0.
        for index in 0..<buffers.count {
            let buf = buffers[index]
            if buf.mNumberChannels >= 12, buf.mData != nil {
                let bytesPerFrame = Int(buf.mNumberChannels) * MemoryLayout<Float>.size
                return bytesPerFrame > 0 ? Int(buf.mDataByteSize) / bytesPerFrame : 0
            }
        }
        for index in 0..<buffers.count {
            let buf = buffers[index]
            if buf.mNumberChannels >= 8, buf.mData != nil {
                let bytesPerFrame = Int(buf.mNumberChannels) * MemoryLayout<Float>.size
                return bytesPerFrame > 0 ? Int(buf.mDataByteSize) / bytesPerFrame : 0
            }
        }
        return frameCount(of: buffers)
    }

    /// Reads 12 discrete Atmos 7.1.4 channels (L, R, C, LFE, Ls, Rs, Rls, Rrs, Vhl, Vhr, Ltr, Rtr)
    /// from BlackHole 16ch input, applies lock-free 32-bit float inverse volume compensation (restoring 0 dBFS),
    /// and returns `true` if ANY multichannel channel (`Ch 2..11`) exceeds `-96 dBFS`.
    @inline(__always)
    private func readDiscrete12Input(from buffers: UnsafeMutableAudioBufferListPointer, frameCount: Int) -> Bool {
        let thresh = Self.multichannelDetectThreshold
        let targetGain = Float(bitPattern: virtualInputGainBits.load(ordering: .acquiring))
        let gCoeff = virtualGainSmoothCoeff
        var gComp = currentVirtualInputGain
        var peakMC: Float = 0.0

        // Case 1: Interleaved >=8-channel buffer (BlackHole 16ch default: 16ch interleaved Float32).
        for index in 0..<buffers.count {
            let buf = buffers[index]
            if buf.mNumberChannels >= 8, let data = buf.mData {
                let channels = Int(buf.mNumberChannels)
                let hasHeights = (channels >= 12)
                let src = data.assumingMemoryBound(to: Float.self)
                var base = 0
                for frame in 0..<frameCount {
                    if gComp != targetGain {
                        gComp += gCoeff * (targetGain - gComp)
                        if abs(targetGain - gComp) < 1e-4 { gComp = targetGain }
                    }
                    let c0 = src[base + 0] * gComp
                    let c1 = src[base + 1] * gComp
                    let c2 = src[base + 2] * gComp
                    let c3 = src[base + 3] * gComp
                    let c4 = src[base + 4] * gComp
                    let c5 = src[base + 5] * gComp
                    let c6 = src[base + 6] * gComp
                    let c7 = src[base + 7] * gComp
                    let c8: Float = hasHeights ? (src[base + 8] * gComp) : 0.0
                    let c9: Float = hasHeights ? (src[base + 9] * gComp) : 0.0
                    let c10: Float = hasHeights ? (src[base + 10] * gComp) : 0.0
                    let c11: Float = hasHeights ? (src[base + 11] * gComp) : 0.0

                    discreteCh0[frame] = c0
                    discreteCh1[frame] = c1
                    discreteCh2[frame] = c2
                    discreteCh3[frame] = c3
                    discreteCh4[frame] = c4
                    discreteCh5[frame] = c5
                    discreteCh6[frame] = c6
                    discreteCh7[frame] = c7
                    discreteCh8[frame] = c8
                    discreteCh9[frame] = c9
                    discreteCh10[frame] = c10
                    discreteCh11[frame] = c11

                    let frameMC = max(
                        max(abs(c2), abs(c3)),
                        max(
                            max(max(abs(c4), abs(c5)), max(abs(c6), abs(c7))),
                            max(max(abs(c8), abs(c9)), max(abs(c10), abs(c11)))
                        )
                    )
                    if frameMC > peakMC { peakMC = frameMC }
                    base += channels
                }
                currentVirtualInputGain = gComp
                return peakMC > thresh
            }
        }

        // Case 2: Non-interleaved >=12 mono buffers fallback.
        if buffers.count >= 12 {
            let startIdx = max(0, buffers.count - 16)
            if startIdx + 12 <= buffers.count,
               let p0 = buffers[startIdx + 0].mData?.assumingMemoryBound(to: Float.self),
               let p1 = buffers[startIdx + 1].mData?.assumingMemoryBound(to: Float.self),
               let p2 = buffers[startIdx + 2].mData?.assumingMemoryBound(to: Float.self),
               let p3 = buffers[startIdx + 3].mData?.assumingMemoryBound(to: Float.self),
               let p4 = buffers[startIdx + 4].mData?.assumingMemoryBound(to: Float.self),
               let p5 = buffers[startIdx + 5].mData?.assumingMemoryBound(to: Float.self),
               let p6 = buffers[startIdx + 6].mData?.assumingMemoryBound(to: Float.self),
               let p7 = buffers[startIdx + 7].mData?.assumingMemoryBound(to: Float.self),
               let p8 = buffers[startIdx + 8].mData?.assumingMemoryBound(to: Float.self),
               let p9 = buffers[startIdx + 9].mData?.assumingMemoryBound(to: Float.self),
               let p10 = buffers[startIdx + 10].mData?.assumingMemoryBound(to: Float.self),
               let p11 = buffers[startIdx + 11].mData?.assumingMemoryBound(to: Float.self)
            {
                for frame in 0..<frameCount {
                    if gComp != targetGain {
                        gComp += gCoeff * (targetGain - gComp)
                        if abs(targetGain - gComp) < 1e-4 { gComp = targetGain }
                    }
                    let c0 = p0[frame] * gComp
                    let c1 = p1[frame] * gComp
                    let c2 = p2[frame] * gComp
                    let c3 = p3[frame] * gComp
                    let c4 = p4[frame] * gComp
                    let c5 = p5[frame] * gComp
                    let c6 = p6[frame] * gComp
                    let c7 = p7[frame] * gComp
                    let c8 = p8[frame] * gComp
                    let c9 = p9[frame] * gComp
                    let c10 = p10[frame] * gComp
                    let c11 = p11[frame] * gComp
                    discreteCh0[frame] = c0
                    discreteCh1[frame] = c1
                    discreteCh2[frame] = c2
                    discreteCh3[frame] = c3
                    discreteCh4[frame] = c4
                    discreteCh5[frame] = c5
                    discreteCh6[frame] = c6
                    discreteCh7[frame] = c7
                    discreteCh8[frame] = c8
                    discreteCh9[frame] = c9
                    discreteCh10[frame] = c10
                    discreteCh11[frame] = c11

                    let frameMC = max(
                        max(abs(c2), abs(c3)),
                        max(
                            max(max(abs(c4), abs(c5)), max(abs(c6), abs(c7))),
                            max(max(abs(c8), abs(c9)), max(abs(c10), abs(c11)))
                        )
                    )
                    if frameMC > peakMC { peakMC = frameMC }
                }
                currentVirtualInputGain = gComp
                return peakMC > thresh
            }
        }

        for ptr in [
            discreteCh0, discreteCh1, discreteCh2, discreteCh3,
            discreteCh4, discreteCh5, discreteCh6, discreteCh7,
            discreteCh8, discreteCh9, discreteCh10, discreteCh11
        ] {
            ptr.update(repeating: 0, count: frameCount)
        }
        return false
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
