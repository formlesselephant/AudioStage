import AudioToolbox
import CoreAudio
import Darwin
import Foundation
import Synchronization

/// Lock-free telemetry snapshot polled at 30 Hz only while `Signal Monitor` is visible.
struct RenderTelemetrySnapshot: Sendable {
    var isDiscreteAtmos: Bool = false
    var isLiveMultichannel: Bool = false
    var isBypassed: Bool = false
    /// True when Stereo audio is actively routed through virtual speakers (Nearfield / Surround 7.1.4).
    var isStereoSpatialized: Bool = false
    /// Bitmask of active virtual speakers in Stereo mode: bit0=L, bit1=R, bit2=C, bit3=Ls, bit4=Rs, bit5=Lb, bit6=Rb, bits7…10=Tfl/Tfr/Trl/Trr.
    var stereoSpeakerMask: UInt16 = 0b0000_0011
    var sampleRate: Double = 48_000.0
    var bufferFrames: Int = 512
    var schedulingDelayFrames: Int = 0
    /// 12 channels in canonical Atmos 7.1.4 order: L, R, C, LFE, Ls, Rs, Lb, Rb, Tfl, Tfr, Trl, Trr.
    /// Stereo has no LFE; index 3 then holds the lows of the source's mid, for the monitor's bass.
    var channelRMS: [Float] = Array(repeating: 0.0, count: 12)
    var outPeakL: Float = 0.0
    var outPeakR: Float = 0.0
    /// Short-term Post-Output-Gain Wet minus Dry RMS in dB (`nil` when silent or bypassed).
    var gainDeltaDB: Float? = nil
    /// Live lookahead limiter gain reduction in dB (`<= 0.0`, e.g. `-1.8` when actively limiting).
    var limiterGRdB: Float = 0.0
    /// Actual N-1 limiter delay, including Atmos Bypass.
    var limiterLookaheadFrames: Int = 0
    var clipCount: UInt64 = 0
    var dspLoadPercent: Float = 0.0
    /// Highest block load of about the last two seconds, which the average above hides.
    var dspPeakLoadPercent: Float = 0.0
    /// Blocks that took longer than the audio they made.
    var overrunCount: UInt64 = 0
    /// Render callbacks measured so far. The levels keep their last values when it stands still.
    var callbackCount: UInt64 = 0
    var movableSpeakersActive = false
    var moving: [MovingPoint] = []
}

/// Result of a 3.5-second integrated `Match Dry Level` measurement, including pre-limiter wet peak.
struct LoudnessMatchMeasurement: Sendable {
    let gainDeltaDB: Float
    let rawWetPeakDB: Float
}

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
/// - Output Gain: 15 ms per-sample linear ramp (0.0 dB = bit-perfect bypass, zero multiplication)
/// - Built-in <-> BRIR / AU Plugin: zero-stop render-body suspension mute-swap (never stops hardware DAC!)
/// - Surround 7.1.4: one bus shared across both room slots
/// - Master Output (Enable, Source, DAC sample-rate switch):
///   35 ms S-curve fade-out + 30 ms pure-zero DMA drain hold before stop, 45 ms signal-triggered S-curve fade-in
final class RealtimeRenderEngine: @unchecked Sendable {
    static let maxFrames: Int = 8192

    private static let bypassFadeSeconds: Double = 0.035
    private static let nearfieldFadeSeconds: Double = 0.040
    private static let multichannelFadeSeconds: Double = 0.040
    private static let brirCrossfadeSeconds: Double = 0.045
    private static let outputGainRampSeconds: Double = 0.015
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

    /// Backstop or overrange Stereo Dry corrections, merged across a 150 ms window.
    private static let clipDebounceSeconds: Double = 0.150
    /// Auto Clip Guard: triggers when Output Gain > 0 dB and limiter GR exceeds 1.5 dB (`0.8414`), with 600 ms cooldown.
    private static let autoClipGuardGRThresholdLinear: Float = 0.84139514
    private static let autoClipGuardCooldownSeconds: Double = 0.600

    private let activeFlag = Atomic<Bool>(false)
    private let bypassedFlag = Atomic<Bool>(false)
    private let spatialModeRaw = Atomic<UInt8>(SpatialMode.off.rawIndex)
    private let focusedFlag = Atomic<Bool>(true)
    private let centerFocusFlag = Atomic<Bool>(false)

    /// Lock-free master fade-out control for clickless switches & DMA-drained hardware teardown.
    private let masterMuteFlag = Atomic<Bool>(false)
    private let masterFadedOutFlag = Atomic<Bool>(false)
    private let masterMutedZeroFlag = Atomic<Bool>(false)

    let gate = RenderGate()
    private(set) var upmix = SurroundBus(rate: 48_000)
    private let movingFlag = Atomic<Bool>(false)
    private let fullAtmos = Atomic<Bool>(true)
    var movingAtmosAllowed: Bool {
        get { fullAtmos.load(ordering:.relaxed) }
        set { fullAtmos.store(newValue,ordering:.relaxed) }
    }
    private let movingLive = Atomic<Int>(0)
    let movingSlot = RenderSlot<MovingBank>()
    // A single acquired address for both chains, valid until gate.leave(). Only
    // control-side code reads slot.current; the gate pins any retired owner.
    private var bankAddress: UInt = 0
    private var bank: MovingBank? {
        guard let p = UnsafeRawPointer(bitPattern: bankAddress) else { return nil }
        return Unmanaged<MovingBank>.fromOpaque(p).takeUnretainedValue()
    }
    private var retireMoving = false
    private var movingDry: MovingDelay? { bank?.dry }
    private var movingFront: MovingDelay? { bank?.front }
    private var routeMusic: MovingDelay? { bank?.musicRoute }
    private var routeAtmos: MovingDelay? { bank?.atmosRoute }
    private var dryRelease: Float = 0
    private var dryOffset = 0
    private var movingCold = false
    var movingMusic: MovingPath? { movingSlot.current?.music }
    var movingAtmos: MovingPath? { movingSlot.current?.atmos }
    var movingSpeakers: Bool {
        get { movingFlag.load(ordering:.relaxed) }
        set { movingFlag.store(newValue, ordering:.relaxed) }
    }
    func configureMoving(_ head: [Float]?) {
        precondition(gate.drained)
        movingSlot.replaceWhileDrained(head.flatMap { MovingBank(rate:currentSampleRate,head:$0) })
        bankAddress = movingSlot.active.load(ordering:.acquiring)
        // Only the finite-clip test entry points start with a fixed, fully wet delay.
        movingCold = head != nil
        movingLive.store(0,ordering:.releasing)
        retireMoving=false;dryRelease=0;dryOffset=0
    }

    /// Discrete 12-channel Atmos 7.1.4 virtual receiver mode (only mutated while stopped or render-suspended).
    private let discreteAtmosActiveFlag = Atomic<Bool>(false)
    private let atmosTrackHintFlag = Atomic<Bool>(false)
    private let liveMultichannelFlag = Atomic<Bool>(false)
    /// Lock-free user-adjustable Atmos 7.1.4 Pre-EQ balance (-6..+4 dB, default 0 dB), smoothed over 25 ms.
    private let atmosGainBits = Atomic<UInt32>(Float(1).bitPattern)
    /// Lock-free static Output Gain on Wet chain (`1.0` = `0.0 dB` bit-perfect bypass).
    private let outputGainBits = Atomic<UInt32>(Float(1.0).bitPattern)
    /// Lock-free Auto Clip Guard enable flag (trims positive Output Gain toward 0 dB on sustained limiting).
    private let autoClipGuardEnabledFlag = Atomic<Bool>(true)
    private let clipRequests = AutoClipPublication()
    private var discrete71Engine: Discrete71HRTFEngine?
    /// Shared final Atmos limiter; native Stereo keeps its zero-delay Dry path.
    private let peakLimiter = LookaheadPeakLimiter()
    private var dryEnvelope = false
    private var mixedDelayRemaining = 0
    private var auSafety = AUOutputSafety()
    private let auRequired = Atomic<Bool>(false)
    // The previous owner can remain pinned after a failed drain, not authorized.
    private let auRevoked = Atomic<Bool>(false)
    private var clearedRevokedLimiter = false // IO thread or drained graph only
    private let auFault = Atomic<Bool>(false)
    private let foldActive = Atomic<Bool>(false)
    var hasAUOutputFault: Bool { auFault.load(ordering: .acquiring) }
    var isUsingAtmosFold: Bool { foldActive.load(ordering: .acquiring) }
    /// The render path outputs silence until a selected unit is back.
    var isAwaitingAU: Bool {
        auRevoked.load(ordering: .acquiring) || (!hasAURenderBlock && auRequired.load(ordering: .acquiring))
    }
    func requireAU(_ required: Bool) {
        auRevoked.store(required, ordering: .releasing)
        auRequired.store(required, ordering: .releasing)
    }

    @MainActor func onRenderStatus(_ handler: @escaping @MainActor @Sendable () -> Void) {
        events.listen(.renderStatus, handler: handler)
    }

    /// Lock-free RT-safe notifiers fired on `DispatchQueue.main`.
    private let events = RenderEvents()

    // Single producer (admitted IOProc), single consumer (MainActor). The event is
    // only a wakeup. While ownership is transferred, RT can render Dry but cannot
    // touch the AU or either spatial mixer, even on an immediate reversal.
    private let wetResetPending = Atomic<Bool>(false)
    private var hasAUOwner = false
    private var resetAttachedAU = false
    @MainActor private var servicingReset = false

    @MainActor func installWetResetHandler() {
        events.listen(.wetReset) { [weak self] in self?.finishParkedReset() }
    }

    @MainActor func finishParkedReset() {
        guard wetResetPending.load(ordering: .acquiring), !servicingReset else { return }
        servicingReset = true
        discrete71Engine?.resetState()
        if resetAttachedAU { auOwner?.resetRenderHistory() }
        servicingReset = false
        wetResetPending.store(false, ordering: .releasing)
    }

    // Only control code may replace this while closed and drained. Direct offline calls
    // without HAL registration use the single stereo fixture layout.
    private var tapLayout = TapInputLayout(aggregate: [2], physical: [], channels: 2, planar: false)!
    private let invalidSession = Atomic<UInt64>(.max)

    func configureInput(_ layout: TapInputLayout) {
        precondition(gate.drained)
        tapLayout = layout
        invalidSession.store(.max, ordering: .releasing)
    }

    @MainActor func onInvalidLayout(_ recover: @escaping @MainActor @Sendable () -> Void) {
        events.listen(.layout) { [weak self] in
            guard let self, self.invalidSession.load(ordering: .acquiring) == self.gate.session,
                  self.isActive else { return }
            recover()
        }
    }

    // 0: authorized. Even: awaiting first signal. Odd: one control-side check pending.
    // A new attachment invalidates late confirmations, even with an identical device UID.
    private let volumeTicket = Atomic<UInt64>(0)

    @MainActor func armVolumeCheck(_ ticket: UInt64) {
        precondition(ticket > 0 && ticket.isMultiple(of: 2))
        volumeTicket.store(ticket, ordering: .releasing)
    }

    @MainActor func onFirstSignal(_ handler: @escaping @MainActor @Sendable (UInt64) -> Void) {
        events.listen(.verifyVolume) { [weak self] in
            guard let self, self.isActive,
                  self.invalidSession.load(ordering: .acquiring) != self.gate.session else { return }
            let pending = self.volumeTicket.load(ordering: .acquiring)
            if pending & 1 != 0 { handler(pending & ~1) }
        }
    }

    @MainActor func authorizeVolume(_ ticket: UInt64) -> Bool {
        guard isActive, invalidSession.load(ordering: .acquiring) != gate.session else { return false }
        return volumeTicket.compareExchange(expected: ticket | 1, desired: 0, ordering: .acquiringAndReleasing).exchanged
    }

    /// Lock-free telemetry & loudness-match atomics (zero idle overhead when `telemetryEnabledFlag` is false).
    private let telemetryEnabledFlag = Atomic<Bool>(false)
    private let match = MatchPublication()
    private let clipCountAtomic = Atomic<UInt64>(0)
    private let limiterGRdBBits = Atomic<UInt32>(0)
    private let limiterLookaheadFramesAtomic = Atomic<Int>(95)
    private let lastBufferFramesAtomic = Atomic<Int>(512)
    private let schedulingDelayAtomic = Atomic<Int>(0)
    private var graphDelay = 0
    private var stereoAlignment = AlignmentDelay()
    private var multichannelAlignment = AlignmentDelay()
    private var dryAlignment = AlignmentDelay()
    private let lastSampleRateBits = Atomic<UInt64>(Double(48_000.0).bitPattern)
    private let outPeakLBits = Atomic<UInt32>(0)
    private let outPeakRBits = Atomic<UInt32>(0)
    private let dryRMSBits = Atomic<UInt32>(0)
    private let wetRMSBits = Atomic<UInt32>(0)
    private let dspLoadBits = Atomic<UInt32>(0)
    private let dspPeakBits = Atomic<UInt32>(0)
    private let overrunCountAtomic = Atomic<UInt64>(0)
    private let callbackCountAtomic = Atomic<UInt64>(0)
    /// When a discrete input last carried sound, in uptime nanoseconds.
    private let lastInputSignalNanos = Atomic<UInt64>(0)
    private let chRMS0Bits = Atomic<UInt32>(0)
    private let chRMS1Bits = Atomic<UInt32>(0)
    private let chRMS2Bits = Atomic<UInt32>(0)
    private let chRMS3Bits = Atomic<UInt32>(0)
    private let chRMS4Bits = Atomic<UInt32>(0)
    private let chRMS5Bits = Atomic<UInt32>(0)
    private let chRMS6Bits = Atomic<UInt32>(0)
    private let chRMS7Bits = Atomic<UInt32>(0)
    private let chRMS8Bits = Atomic<UInt32>(0)
    private let chRMS9Bits = Atomic<UInt32>(0)
    private let chRMS10Bits = Atomic<UInt32>(0)
    private let chRMS11Bits = Atomic<UInt32>(0)
    private let stereoSpeakerMaskAtomic = Atomic<UInt16>(0b0000_0011)
    private let stereoSpatializedAtomic = Atomic<Bool>(false)

    struct StereoMeteringSample {
        var mask: UInt16 = 0b0000_0011
        var isSpatialized: Bool = false
        var rmsL: Float = 0.0
        var rmsR: Float = 0.0
        var rmsC: Float = 0.0
        var rmsLs: Float = 0.0
        var rmsRs: Float = 0.0
        var rmsLb: Float = 0.0
        var rmsRb: Float = 0.0
        var tops: (Float, Float, Float, Float) = (0, 0, 0, 0)
    }

    private let music = RenderSlot<MIMOConvolverEngine>()
    private var lastMusicCandidate: UInt = 0
    private var lastAtmosCandidate: UInt = 0
    private var musicPriming = 0
    private var atmosPriming = 0
    private var resumePriming = 0
    private var renderedSinceDry = false
    private var partitionEpoch: UInt64 = 0
    private let musicBRIRSwapDoneFlag = Atomic<Bool>(true)
    private let atmos = RenderSlot<MIMOConvolverEngine>()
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
    // Retain the actual instance, not just its block, even on invalidation or failed HAL teardown.
    private var auOwner: (any AUTransientOwner)?
    var hasAURenderBlock: Bool { auRenderBlock != nil }

    /// Pre-created pull-input closure so invoking AURenderBlock allocates nothing on the RT thread.
    private var pullInputBlock: AURenderPullInputBlock?

    /// Per-callback state written and read strictly on the single Core Audio IO thread.
    private final class PullStorage {
        let left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>
        var sampleTime = 0.0
        var frames = 0
        var failed = false

        func reject() -> OSStatus {
            failed = true
            return kAudio_ParamError
        }

        // A previously borrowed slice must never become scratch for another pull.
        func isCopyTarget(_ dst: UnsafeMutableRawPointer) -> Bool {
            let address = UInt(bitPattern: dst)
            let bytes = UInt(RealtimeRenderEngine.maxFrames * MemoryLayout<Float>.stride)
            return address.isMultiple(of: UInt(MemoryLayout<Float>.alignment)) &&
                (address &- UInt(bitPattern: left)) >= bytes && (address &- UInt(bitPattern: right)) >= bytes
        }

        init(count: Int) {
            left = .allocate(capacity: count); left.initialize(repeating: 0, count: count)
            right = .allocate(capacity: count); right.initialize(repeating: 0, count: count)
        }
        deinit { left.deallocate(); right.deallocate() }
    }
    private let pullStorage: PullStorage
    private var currentSampleRate: Double = 48_000.0
    private var sampleTimeCounter: Double = 0
    private var lastLiveMultichannel: Bool = false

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
    private var currentAtmosGain: Float = 1
    private var atmosGainSmoothCoeff: Float = 0.00083
    private var currentOutputGain: Float = 1.0
    private var outputGainStart: Float = 1.0
    private var outputGainTargetCached: Float = 1.0
    private var outputGainRampFrames: Int = Int(48_000.0 * 0.015)
    private var outputGainRampRemaining: Int = 0
    private var clipDebounceFrames: Int = Int(48_000.0 * 0.150)
    private var clipCooldownRemaining: Int = 0
    private var clipGuardCooldownFrames: Int = Int(48_000.0 * 0.600)
    private var clipGuardCooldownRemaining: Int = 0
    private var masterProgress: Float = 0.0
    private var waitingForSignalOnFadeIn: Bool = false
    private var signalWaitFramesRemaining: Int = 0

    /// RT-only telemetry smoothing & loudness-match state (touched ONLY when telemetry or loudness match is active).
    private var rtChRMS: (Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float) = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    /// The LFE's 120 Hz Butterworth low-pass, run beside the audio over the stereo source's mid.
    private var bassB0 = 0.0
    private var bassA1 = 0.0
    private var bassA2 = 0.0
    private var rtBassZ1 = 0.0
    private var rtBassZ2 = 0.0
    private var rtOutPeakL: Float = 0.0
    private var rtOutPeakR: Float = 0.0
    private var rtLimiterGRdB: Float = 0.0
    private var rtDryPower: Double = 0.0
    private var rtWetPower: Double = 0.0
    private var rtDSPLoadPercent: Float = 0.0
    private var rtDSPPeakPercent: Float = 0.0
    private var rtMeasureDrySumSq: Double = 0.0
    private var rtMeasureWetSumSq: Double = 0.0
    private var rtMeasureWetPeak: Float = 0.0
    private var rtMeasureSamples: Int = 0

    /// Single-pole IIR low-pass state for side-channel BS2B crossfeed.
    private var crossfeedLPState: Float = 0.0
    private var crossfeedAlpha: Float = Float(exp(-2.0 * .pi * 700.0 / 48_000.0))
    /// Brings Built-in stereo to the level of the rooms, as in Atmos. Spatial Off stays bit-perfect.
    private var builtInTrim: Float = 1.0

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
        pullStorage = PullStorage(count: count)
        spatialLeft = pullStorage.left
        spatialRight = pullStorage.right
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
        configureBassFilter(sampleRate: 48_000.0)
    }

    deinit {
        pullInputBlock = nil
        auRenderBlock = nil
        discrete71Engine = nil
        auOwner = nil
        discreteAtmosActiveFlag.store(false, ordering: .releasing)
        auOutputBufferList.unsafeMutablePointer.deallocate()

        let count = Self.maxFrames
        for ptr in [
            inLeft, inRight,
            discreteCh0, discreteCh1, discreteCh2, discreteCh3,
            discreteCh4, discreteCh5, discreteCh6, discreteCh7,
            discreteCh8, discreteCh9, discreteCh10, discreteCh11,
            altSpatialLeft, altSpatialRight,
            xfadeLeft, xfadeRight,
            outLeft, outRight
        ] {
            ptr.deinitialize(count: count)
            ptr.deallocate()
        }
    }

    /// Registers a MainActor-safe notification callback invoked whenever `liveMultichannelFlag` flips.
    @MainActor func setOnLiveMultichannelChanged(_ handler: @escaping @Sendable () -> Void) {
        events.listen(.multichannel, handler: handler)
    }

    /// Coalesced wakeups have no identity. Bind the delivery to the pending trim
    /// here, before any further hop or deferral by the host.
    @MainActor func setOnAutoClipGuardRequested(_ handler: @escaping @MainActor @Sendable (UInt64) -> Void) {
        events.listen(.clipGuard) { [weak self] in
            if let ticket = self?.pendingAutoClipTicket { handler(ticket) }
        }
    }

    /// Compatibility for synchronous consumers. Deferred work must carry the ticket.
    @MainActor func setOnAutoClipGuardTriggered(_ handler: @escaping @Sendable () -> Void) {
        setOnAutoClipGuardRequested { _ in handler() }
    }

    var isAutoClipGuardEnabled: Bool {
        get { autoClipGuardEnabledFlag.load(ordering: .relaxed) }
        set {
            autoClipGuardEnabledFlag.store(newValue, ordering: .releasing)
            clipRequests.invalidate()
        }
    }

    var pendingAutoClipTicket: UInt64? { clipRequests.pending }

    func consumePendingAutoClipTrimDB(for ticket: UInt64) -> Float {
        clipRequests.consume(ticket)
    }

    func consumePendingAutoClipTrimDB() -> Float {
        guard let ticket = pendingAutoClipTicket else { return 0 }
        return consumePendingAutoClipTrimDB(for: ticket)
    }

    /// Call on the serialized control plane at gain/profile/graph intent boundaries.
    /// Never reset the RT cooldown here: applying a trim is itself a gain change.
    func invalidateGainIntent() {
        cancelLoudnessMatchMeasurement()
        clipRequests.invalidate()
    }

    var isBypassed: Bool {
        get { bypassedFlag.load(ordering: .relaxed) }
        set {
            bypassedFlag.store(newValue, ordering: .releasing)
            if newValue { invalidateGainIntent() }
        }
    }

    var spatialMode: SpatialMode {
        get {
            switch spatialModeRaw.load(ordering: .relaxed) {
            case 1: return .nearfield
            case 2: return .surround714
            default: return .off
            }
        }
        set {
            spatialModeRaw.store(newValue.rawIndex, ordering: .releasing)
        }
    }

    var surroundSound: SurroundSound {
        get { focusedFlag.load(ordering: .relaxed) ? .focused : .spacious }
        set { focusedFlag.store(newValue == .focused, ordering: .relaxed) }
    }

    var isCenterFocusEnabled: Bool {
        get { centerFocusFlag.load(ordering: .relaxed) }
        set { centerFocusFlag.store(newValue, ordering: .relaxed) }
    }

    var isActive: Bool {
        get { activeFlag.load(ordering: .acquiring) }
        set {
            activeFlag.store(newValue, ordering: .releasing)
            if !newValue { invalidateGainIntent() }
        }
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

    /// Lock-free setter for user-adjustable Atmos 7.1.4 loudness gain (-6 dB .. +4 dB).
    func setAtmosGainLinear(_ gain: Float) {
        let clamped = (gain.isFinite && gain > 0.0) ? max(0.25, min(gain, 4.0)) : 1.0
        atmosGainBits.store(clamped.bitPattern, ordering: .releasing)
    }

    /// Lock-free setter for static Wet-chain Output Gain (`1.0` = `0.0 dB` exact bit-perfect bypass).
    func setOutputGainLinear(_ gain: Float) {
        let clamped = (gain.isFinite && gain > 0.0) ? max(0.25, min(gain, 4.0)) : 1.0
        let normalized: Float = abs(clamped - 1.0) < 1e-6 ? 1.0 : clamped
        outputGainBits.store(normalized.bitPattern, ordering: .releasing)
        invalidateGainIntent()
    }

    // MARK: - Lock-Free Telemetry & Loudness Match Control

    var isTelemetryEnabled: Bool {
        get { telemetryEnabledFlag.load(ordering: .relaxed) }
        set {
            telemetryEnabledFlag.store(newValue, ordering: .releasing)
            if !newValue {
                outPeakLBits.store(0, ordering: .relaxed)
                outPeakRBits.store(0, ordering: .relaxed)
                dryRMSBits.store(0, ordering: .relaxed)
                wetRMSBits.store(0, ordering: .relaxed)
                limiterGRdBBits.store(0, ordering: .relaxed)
                dspLoadBits.store(0, ordering: .relaxed)
                dspPeakBits.store(0, ordering: .relaxed)
                overrunCountAtomic.store(0, ordering: .relaxed)
            }
        }
    }

    /// Sound within the last second on the discrete (Atmos) input, not merely a running player.
    var hasRecentInputSignal: Bool {
        let last = lastInputSignalNanos.load(ordering: .relaxed)
        return last != 0 && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - last < 1_000_000_000
    }

    var clipCount: UInt64 {
        clipCountAtomic.load(ordering: .relaxed)
    }

    func resetClipCount() {
        clipCountAtomic.store(0, ordering: .relaxed)
    }

    func beginLoudnessMatchMeasurement() {
        clipRequests.invalidate()
        match.begin()
    }

    /// Stops loudness measurement and returns integrated `Wet - Dry` RMS delta plus pre-softclip wet peak.
    func finishLoudnessMatchMeasurement() -> LoudnessMatchMeasurement? {
        guard let (dry, wet, rawPeak) = match.finish(), rawPeak.isFinite else { return nil }
        guard dry > 1e-3, wet > 1e-3 else { return nil } // > -60 dBFS
        let delta = 20.0 * log10f(wet / dry)
        let peakDB = 20.0 * log10f(max(rawPeak, 1e-6))
        guard delta.isFinite, peakDB.isFinite else { return nil }
        return LoudnessMatchMeasurement(gainDeltaDB: delta, rawWetPeakDB: peakDB)
    }

    func cancelLoudnessMatchMeasurement() {
        match.cancel()
    }

    func readTelemetrySnapshot() -> RenderTelemetrySnapshot {
        let dry = Float(bitPattern: dryRMSBits.load(ordering: .relaxed))
        let wet = Float(bitPattern: wetRMSBits.load(ordering: .relaxed))
        let bypassed = bypassedFlag.load(ordering: .relaxed)
        let gainDelta: Float?
        if !bypassed, dry > 1e-3, wet > 1e-3 {
            let delta = 20.0 * log10f(wet / dry)
            gainDelta = delta.isFinite ? delta : nil
        } else {
            gainDelta = nil
        }

        var result = RenderTelemetrySnapshot(
            isDiscreteAtmos: discreteAtmosActiveFlag.load(ordering: .relaxed),
            isLiveMultichannel: liveMultichannelFlag.load(ordering: .relaxed),
            isBypassed: bypassed,
            isStereoSpatialized: stereoSpatializedAtomic.load(ordering: .relaxed),
            stereoSpeakerMask: stereoSpeakerMaskAtomic.load(ordering: .relaxed),
            sampleRate: Double(bitPattern: lastSampleRateBits.load(ordering: .relaxed)),
            bufferFrames: max(1, lastBufferFramesAtomic.load(ordering: .relaxed)),
            schedulingDelayFrames: schedulingDelayAtomic.load(ordering: .relaxed) +
                (spatialMode.isSurround && !liveMultichannelFlag.load(ordering: .relaxed) ? upmix.latency : 0),
            channelRMS: [
                Float(bitPattern: chRMS0Bits.load(ordering: .relaxed)),
                Float(bitPattern: chRMS1Bits.load(ordering: .relaxed)),
                Float(bitPattern: chRMS2Bits.load(ordering: .relaxed)),
                Float(bitPattern: chRMS3Bits.load(ordering: .relaxed)),
                Float(bitPattern: chRMS4Bits.load(ordering: .relaxed)),
                Float(bitPattern: chRMS5Bits.load(ordering: .relaxed)),
                Float(bitPattern: chRMS6Bits.load(ordering: .relaxed)),
                Float(bitPattern: chRMS7Bits.load(ordering: .relaxed)),
                Float(bitPattern: chRMS8Bits.load(ordering: .relaxed)),
                Float(bitPattern: chRMS9Bits.load(ordering: .relaxed)),
                Float(bitPattern: chRMS10Bits.load(ordering: .relaxed)),
                Float(bitPattern: chRMS11Bits.load(ordering: .relaxed))
            ],
            outPeakL: Float(bitPattern: outPeakLBits.load(ordering: .relaxed)),
            outPeakR: Float(bitPattern: outPeakRBits.load(ordering: .relaxed)),
            gainDeltaDB: gainDelta,
            limiterGRdB: Float(bitPattern: limiterGRdBBits.load(ordering: .relaxed)),
            limiterLookaheadFrames: limiterLookaheadFramesAtomic.load(ordering: .relaxed),
            clipCount: clipCountAtomic.load(ordering: .relaxed),
            dspLoadPercent: Float(bitPattern: dspLoadBits.load(ordering: .relaxed)),
            dspPeakLoadPercent: Float(bitPattern: dspPeakBits.load(ordering: .relaxed)),
            overrunCount: overrunCountAtomic.load(ordering: .relaxed),
            callbackCount: callbackCountAtomic.load(ordering: .relaxed)
        )
        let path = movingLive.load(ordering:.acquiring)
        if !bypassed, path != 0, let source = path == 1 ? movingMusic : movingAtmos {
            let heardMC = path == 2
            result.schedulingDelayFrames = schedulingDelayAtomic.load(ordering:.relaxed) + source.latency + (heardMC ? 0 : upmix.latency)
            result.isLiveMultichannel = heardMC
            result.movableSpeakersActive = true
            if isTelemetryEnabled { result.moving = source.read(&result.channelRMS) }
        }
        return result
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

    func cancelMasterFadeOut() { masterMuteFlag.store(false, ordering: .releasing) }

    @discardableResult func collectRetiredEngines() -> Bool {
        let musicFree = music.collect(gate: gate)
        let atmosFree = atmos.collect(gate: gate)
        return musicFree && atmosFree
    }

    func cancelPendingCrossfadesWhileStopped() {
        precondition(gate.drained)
        music.replaceWhileDrained(music.current)
        atmos.replaceWhileDrained(atmos.current)
        musicBRIRSwapDoneFlag.store(true, ordering: .releasing)
        atmosBRIRSwapDoneFlag.store(true, ordering: .releasing)
        lastMusicCandidate = 0
        lastAtmosCandidate = 0
    }

    // MARK: - Zero-Stop Lock-Free BRIR Crossfade Control

    func beginMusicBRIRCrossfade(to engine: MIMOConvolverEngine) {
        engine.configureSchedulingDelay(graphDelay)
        musicBRIRSwapDoneFlag.store(false, ordering: .releasing)
        music.begin(engine)
    }

    var isMusicBRIRCrossfadeDone: Bool {
        musicBRIRSwapDoneFlag.load(ordering: .acquiring)
    }

    func commitMusicBRIRCrossfade(to engine: MIMOConvolverEngine) {
        if music.incoming.load(ordering: .acquiring) == 0 { engine.configureSchedulingDelay(graphDelay) }
        guard music.publish(engine, gate: gate) else { return }
        musicBRIRSwapDoneFlag.store(true, ordering: .releasing)
    }

    func beginAtmosBRIRCrossfade(to engine: MIMOConvolverEngine) {
        engine.configureSchedulingDelay(graphDelay)
        atmosBRIRSwapDoneFlag.store(false, ordering: .releasing)
        atmos.begin(engine)
    }

    var isAtmosBRIRCrossfadeDone: Bool {
        atmosBRIRSwapDoneFlag.load(ordering: .acquiring)
    }

    func commitAtmosBRIRCrossfade(to engine: MIMOConvolverEngine) {
        if atmos.incoming.load(ordering: .acquiring) == 0 { engine.configureSchedulingDelay(graphDelay) }
        guard atmos.publish(engine, gate: gate) else { return }
        atmosBRIRSwapDoneFlag.store(true, ordering: .releasing)
    }

    // MARK: - Stopped-IOProc Configuration

    /// Called once before registration. A graph started without convolution stays
    /// zero-delay, including a later hot attach (causal previews cover short blocks).
    func configureSchedule(fixedFrames: Int?) {
        precondition(gate.drained)
        let schedule = PartitionSchedule(rate: currentSampleRate, fixedFrames: fixedFrames)
        graphDelay = music.current == nil && atmos.current == nil ? 0 : schedule.delay
        renderedSinceDry = false
        resumePriming = 0
        schedulingDelayAtomic.store(graphDelay, ordering: .relaxed)
        alignDrainedEngines()
    }

    func alignDrainedEngines() {
        precondition(gate.drained)
        music.current?.configureSchedulingDelay(graphDelay)
        atmos.current?.configureSchedulingDelay(graphDelay)
        stereoAlignment.clear(); multichannelAlignment.clear(); dryAlignment.clear()
    }

    /// Must only be called while the Core Audio IOProc is stopped.
    func setSampleRate(_ sampleRate: Double) {
        let sr = max(8_000.0, sampleRate)
        if currentSampleRate != sr { upmix = SurroundBus(rate: sr) } else { upmix.reset() }
        currentSampleRate = sr
        if movingSlot.current != nil { configureMoving(nil) }
        lastSampleRateBits.store(sr.bitPattern, ordering: .relaxed)
        crossfeedAlpha = Float(exp(-2.0 * .pi * Self.crossfeedCutoffHz / sr))
        builtInTrim = Discrete71HRTFEngine.roomLevelTrim(crossfeedAlpha: crossfeedAlpha, sampleRate: sr)
        bypassStep = Float(1.0 / max(1.0, sr * Self.bypassFadeSeconds))
        nearfieldStep = Float(1.0 / max(1.0, sr * Self.nearfieldFadeSeconds))
        multichannelStep = Float(1.0 / max(1.0, sr * Self.multichannelFadeSeconds))
        brirCrossfadeStep = Float(1.0 / max(1.0, sr * Self.brirCrossfadeSeconds))
        outputGainRampFrames = max(1, Int(sr * Self.outputGainRampSeconds))
        clipDebounceFrames = max(1, Int(sr * Self.clipDebounceSeconds))
        clipCooldownRemaining = 0
        clipGuardCooldownFrames = max(1, Int(sr * Self.autoClipGuardCooldownSeconds))
        clipGuardCooldownRemaining = 0
        peakLimiter.configure(sampleRate: sr)
        limiterLookaheadFramesAtomic.store(peakLimiter.latencyFrames, ordering: .relaxed)
        dryEnvelope = false
        mixedDelayRemaining = 0
        invalidateGainIntent()
        foldActive.store(false, ordering: .releasing)
        auSafety.reset(rate: sr)
        auFault.store(false, ordering: .releasing)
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
        atmosGainSmoothCoeff = 1.0 - Float(exp(-1.0 / (0.025 * sr)))
        currentAtmosGain = Float(bitPattern: atmosGainBits.load(ordering: .acquiring))
        let outGain = Float(bitPattern: outputGainBits.load(ordering: .acquiring))
        currentOutputGain = outGain
        outputGainStart = outGain
        outputGainTargetCached = outGain
        outputGainRampRemaining = 0
        lastLiveMultichannel = initialMC
        liveMultichannelFlag.store(initialMC, ordering: .releasing)
        wetProgress = bypassedFlag.load(ordering: .relaxed) ? 0.0 : 1.0
        rtChRMS = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        configureBassFilter(sampleRate: sr)
        rtOutPeakL = 0.0
        rtOutPeakR = 0.0
        rtLimiterGRdB = 0.0
        rtDryPower = 0.0
        rtWetPower = 0.0
        rtDSPLoadPercent = 0.0
        rtDSPPeakPercent = 0.0
        dspPeakBits.store(0, ordering: .relaxed)
        overrunCountAtomic.store(0, ordering: .relaxed)
        prepareForFadeIn(waitForSignal: false)
    }

    /// Must only be called while the Core Audio IOProc is stopped or render-suspended.
    func setAURenderBlock(_ renderBlock: AURenderBlock?, owner: (any AUTransientOwner)? = nil) {
        invalidateGainIntent()
        auSafety.reset(rate: currentSampleRate)
        auFault.store(false, ordering: .releasing)
        if auRenderBlock != nil || renderBlock != nil { peakLimiter.reset() }
        clearedRevokedLimiter = false
        auRenderBlock = renderBlock
        if renderBlock != nil { auRevoked.store(false, ordering: .releasing) }
        // A late event belongs to the instance, not to a newly captured block.
        // Preserve the obligation on reattachment, never transfer it to a new AU.
        if renderBlock == nil || auOwner !== owner { resetAttachedAU = false }
        auOwner = renderBlock == nil ? nil : owner
        hasAUOwner = auOwner != nil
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
            lastLiveMultichannel = false
            liveMultichannelFlag.store(false, ordering: .releasing)
        }
    }

    /// Configures optional Custom BRIR MIMO convolver for Stereo / Music tracks (stopped or render-suspended).
    func setMusicBRIREngine(_ engine: MIMOConvolverEngine?) {
        upmix.reset()
        movingMusic?.stop();movingSlot.current?.front.clear()
        music.replaceWhileDrained(engine)
        lastMusicCandidate = 0
        musicBRIRSwapDoneFlag.store(true, ordering: .releasing)
        musicBRIRCrossfadeProgress = 0.0
        musicBRIRNeedsReset = false
        crossfeedLPState = 0.0
        nearfieldProgress = spatialMode.usesNearfieldFront ? 1.0 : 0.0
    }

    /// Configures optional Custom BRIR MIMO convolver for Multichannel Atmos 7.1.4 tracks (stopped or render-suspended).
    func setAtmosBRIREngine(_ engine: MIMOConvolverEngine?) {
        movingAtmos?.stop()
        atmos.replaceWhileDrained(engine)
        lastAtmosCandidate = 0
        atmosBRIRSwapDoneFlag.store(true, ordering: .releasing)
        atmosBRIRCrossfadeProgress = 0.0
        atmosBRIRNeedsReset = false
    }

    // Offline finite-clip entry points exercise the same room paths without an IOProc.
    func loadMovingInput(_ x: UnsafePointer<Float>, frames: Int) {
        for i in 0..<frames {
            let a = x + i*11
            discreteCh0[i]=a[0]; discreteCh1[i]=a[1]; discreteCh2[i]=a[2]; discreteCh3[i]=0
            discreteCh4[i]=a[3]; discreteCh5[i]=a[4]; discreteCh6[i]=a[5]; discreteCh7[i]=a[6]
            discreteCh8[i]=a[7]; discreteCh9[i]=a[8]; discreteCh10[i]=a[9]; discreteCh11[i]=a[10]
        }
    }
    func drainMoving(_ on: Bool) { movingMusic?.draining=on;movingAtmos?.draining=on }

    /// Creates the Core Audio IOProc block outside any actor isolation so Swift 6
    /// does not emit MainActor runtime queue assertions on the real-time audio thread.
    func registerIOProc(on deviceID: AudioDeviceID) throws -> AudioDeviceIOProcID {
        precondition(gate.drained)
        guard events.isAvailable else { throw CoreAudioError.missingProperty("Render event semaphore") }
        let session = gate.session
        var createdIOProcID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&createdIOProcID, deviceID, nil) {
            inNow, inInputData, _, outOutputData, _ in
            _ = self.processIO(
                inNow: inNow,
                inInputData: inInputData,
                outOutputData: outOutputData,
                session: session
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
        outOutputData: UnsafeMutablePointer<AudioBufferList>,
        session: UInt64 = 0
    ) -> OSStatus {
        let outBuffers = UnsafeMutableAudioBufferListPointer(outOutputData)
        guard outBuffers.count > 0 else { return noErr }

        guard gate.enter(session) else {
            zeroOutputBuffers(outBuffers)
            return noErr
        }
        defer { gate.leave() }
        bankAddress = movingSlot.active.load(ordering:.acquiring)
        movingCold = false
        retireMoving = bank?.retiring.load(ordering:.acquiring) == true
        if retireMoving && bank?.idle.load(ordering:.acquiring) == true { bankAddress = 0 }
        let movingMusic = bank?.music, movingAtmos = bank?.atmos
        defer {
            if let bank {
                let idle = !bank.music.running && !bank.atmos.running && dryRelease == 0
                    && !bank.musicRoute.compensating && !bank.atmosRoute.compensating
                bank.idle.store(idle,ordering:.releasing)
            }
            bankAddress = 0
        }
        let matchTicket = match.capture()
        let clipTicket = clipRequests.capture()
        // A later well-formed block cannot rehabilitate an invalid graph while the
        // control thread is still handling the fault or a pending volume decision.
        guard activeFlag.load(ordering: .acquiring), invalidSession.load(ordering: .acquiring) != session else {
            zeroOutputBuffers(outBuffers)
            return noErr
        }

        let telemetryEnabled = telemetryEnabledFlag.load(ordering: .relaxed)
        let loudnessMeasureActive = matchTicket != nil
        let startNsec: UInt64 = telemetryEnabled ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0

        // Input identity is independent of renderer availability. Layout is still checked below.
        let isDiscreteAtmos = discreteAtmosActiveFlag.load(ordering: .acquiring)
        let inBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
        let outFrames = Self.outputFrameCount(outBuffers)
        if outFrames == 0 {
            var empty = true
            for i in 0..<outBuffers.count where outBuffers[i].mDataByteSize != 0 { empty = false; break }
            if empty { return noErr }
        }
        let inFrames = tapLayout.frames(inBuffers)
        guard outFrames > 0, outFrames <= Self.maxFrames,
              inFrames == 0 || inFrames == outFrames,
              isDiscreteAtmos == (tapLayout.channels >= 8) else {
            zeroOutputBuffers(outBuffers)
            if invalidSession.exchange(session, ordering: .acquiringAndReleasing) != session { events.post(.layout) }
            return noErr
        }
        let frames = min(inFrames, outFrames)

        guard frames > 0 else {
            zeroOutputBuffers(outBuffers)
            return noErr
        }

        // Observe actual validated size changes, even without Monitor. The session
        // delay stays fixed; the FIFO absorbs them without HAL calls or a restart.
        if lastBufferFramesAtomic.load(ordering: .relaxed) != frames {
            lastBufferFramesAtomic.store(frames, ordering: .relaxed)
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
        var discreteSignal = false
        if isDiscreteAtmos {
            let hasCh2To11Activity = readDiscrete12Input(from: inBuffers, frameCount: frames)
            discreteSignal = hasCh2To11Activity
            if hasCh2To11Activity || (0..<frames).contains(where: {
                abs(discreteCh0[$0]) > Self.signalDetectThreshold || abs(discreteCh1[$0]) > Self.signalDetectThreshold
            }) {
                lastInputSignalNanos.store(clock_gettime_nsec_np(CLOCK_UPTIME_RAW), ordering: .relaxed)
            }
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
            if targetIsMultichannel != lastLiveMultichannel {
                lastLiveMultichannel = targetIsMultichannel
                events.post(.multichannel)
            }
        } else {
            readStereoInput(from: inBuffers, frameCount: frames)
        }

        // Check source activity, not AU noise or a wall-clock timeout. Until confirmed,
        // discard the whole block and leave the normal master fade at its silent origin.
        let ticket = volumeTicket.load(ordering: .acquiring)
        if ticket != 0 {
            masterProgress = 0
            if !masterMuted && ticket & 1 == 0 {
                let l = isDiscreteAtmos ? discreteCh0 : inLeft
                let r = isDiscreteAtmos ? discreteCh1 : inRight
                var signal = discreteSignal
                if !signal {
                    for i in 0..<frames where abs(l[i]) > Self.signalDetectThreshold || abs(r[i]) > Self.signalDetectThreshold {
                        signal = true
                        break
                    }
                }
                if signal && volumeTicket.compareExchange(expected: ticket, desired: ticket | 1, ordering: .acquiringAndReleasing).exchanged {
                    events.post(.verifyVolume)
                }
            }
            zeroOutputBuffers(outBuffers)
            return noErr
        }

        let resetting = wetResetPending.load(ordering: .acquiring)
        if resetting { wetProgress = 0 }
        let targetWet: Float = resetting || bypassedFlag.load(ordering: .acquiring) ? 0.0 : 1.0
        let modeRaw = spatialModeRaw.load(ordering: .acquiring)
        let targetNearfield: Float = (modeRaw != 0) ? 1.0 : 0.0
        let needsProcessedChain = (targetWet > 0.0 || wetProgress > 0.0)
        let fullyWet = targetWet == 1 && wetProgress == 1
        if isDiscreteAtmos && !fullyWet {
            dryEnvelope = true
            mixedDelayRemaining = peakLimiter.latencyFrames
        }
        let wetOnly = fullyWet && !dryEnvelope
        var unitFailed = false
        let awaitingAU = auRevoked.load(ordering: .acquiring) ||
            (auRenderBlock == nil && auRequired.load(ordering: .acquiring))
        // A failed detach retains the old owner. Purge its lookahead once before
        // mixing even a single Dry frame; Atmos shares the limiter with Bypass.
        if awaitingAU && !clearedRevokedLimiter { peakLimiter.reset() }
        clearedRevokedLimiter = awaitingAU
        let wantDryReference = (targetWet < 1.0 || wetProgress < 1.0 || telemetryEnabled || loudnessMeasureActive)

        if isDiscreteAtmos && (wantDryReference || graphDelay > 0 || movingSpeakers || movingLive.load(ordering:.relaxed) != 0) {
            // For delayed graphs keep the reference warm before a Bypass transition.
            prepareDiscreteBypassReference(
                frames: frames,
                targetIsMultichannel: targetIsMultichannel,
                advanceProgress: !needsProcessedChain
            )
            dryAlignment.align(inLeft, inRight, frames: frames, delay: graphDelay)
        }

        var renderedLeft: UnsafePointer<Float> = UnsafePointer(inLeft)
        var renderedRight: UnsafePointer<Float> = UnsafePointer(inRight)
        var didClipInCallback = false
        var callbackMinLimiterGain: Float = 1.0
        var callbackRawWetPeak: Float = 0.0
        var callbackFilteredLFERMS: Float? = nil
        var callbackStereoMeter: StereoMeteringSample? = nil

        let targetOutputGain = Float(bitPattern: outputGainBits.load(ordering: .acquiring))
        if targetOutputGain != outputGainTargetCached {
            outputGainStart = currentOutputGain
            outputGainTargetCached = targetOutputGain
            outputGainRampRemaining = outputGainRampFrames
        }

        if needsProcessedChain {
            renderedSinceDry = true
            if isDiscreteAtmos {
                // Stage 1 (Atmos 7.1.4 Seamless Auto Stereo <-> Multichannel Routing):
                // - Stereo tracks (Ch 0..1 only): 0 dB Music chain (Layout + Music BRIR / Built-in)
                // - Multichannel tracks (Atmos / 5.1 / 7.1): 12ch discrete chain + user Atmos Gain
                // - Seamless 40 ms Raised-Cosine S-curve crossfade with ZERO AudioDeviceStop!
                let targetMC: Float = targetIsMultichannel ? 1.0 : 0.0
                let needMC = (targetMC > 0.0 || multichannelProgress > 0.0)
                let needStereo = (targetMC < 1.0 || multichannelProgress < 1.0)

                if !needStereo { stereoAlignment.clear(); movingMusic?.stop(); movingFront?.clear();routeMusic?.clear() }
                if !needMC { multichannelAlignment.clear(); movingAtmos?.stop();routeAtmos?.clear() }
                if needStereo && !needMC {
                    // Steady-state Stereo track in Atmos 7.1.4 mode (0% CPU on 12ch engine!)
                    if atmosBRIRNeedsReset {
                        let aBits = atmos.active.load(ordering: .acquiring)
                        if aBits != 0, let ptr = UnsafeRawPointer(bitPattern: aBits) {
                            Unmanaged<MIMOConvolverEngine>.fromOpaque(ptr).takeUnretainedValue().resetState()
                        }
                        atmosBRIRNeedsReset = false
                    }
                    callbackStereoMeter = renderStereoChain(
                        srcLeft: UnsafePointer(discreteCh0),
                        srcRight: UnsafePointer(discreteCh1),
                        frames: frames,
                        modeRaw: modeRaw,
                        targetNearfield: targetNearfield,
                        destLeft: spatialLeft,
                        destRight: spatialRight,
                        measureSpeakers: telemetryEnabled
                    )
                } else if needMC && !needStereo {
                    upmix.reset()
                    // Steady-state Multichannel Atmos / 5.1 / 7.1 track (0% CPU on Stereo chain!)
                    if musicBRIRNeedsReset {
                        let mBits = music.active.load(ordering: .acquiring)
                        if mBits != 0, let ptr = UnsafeRawPointer(bitPattern: mBits) {
                            Unmanaged<MIMOConvolverEngine>.fromOpaque(ptr).takeUnretainedValue().resetState()
                        }
                        musicBRIRNeedsReset = false
                    }
                    callbackFilteredLFERMS = renderMultichannelChain(
                        frames: frames,
                        destLeft: spatialLeft,
                        destRight: spatialRight,
                        measureLFE: telemetryEnabled || loudnessMeasureActive
                    )
                } else {
                    // 40 ms Raised-Cosine S-curve crossfade between Stereo chain and Multichannel chain!
                    callbackStereoMeter = renderStereoChain(
                        srcLeft: UnsafePointer(discreteCh0),
                        srcRight: UnsafePointer(discreteCh1),
                        frames: frames,
                        modeRaw: modeRaw,
                        targetNearfield: targetNearfield,
                        destLeft: spatialLeft,
                        destRight: spatialRight,
                        measureSpeakers: telemetryEnabled && (!targetIsMultichannel || movingSpeakers)
                    )
                    callbackFilteredLFERMS = renderMultichannelChain(
                        frames: frames,
                        destLeft: altSpatialLeft,
                        destRight: altSpatialRight,
                        measureLFE: telemetryEnabled || loudnessMeasureActive
                    )

                    let mcMoving = movingAtmos?.running == true
                    let stereoMoving = movingMusic?.running == true
                    var ready = true
                    if let routeMusic, let routeAtmos,
                       mcMoving || stereoMoving || routeMusic.compensating || routeAtmos.compensating {
                        let mcDelay = mcMoving ? movingAtmos!.latency : 0
                        let stereoDelay = (stereoMoving ? movingMusic!.latency : 0) + ((mcMoving || stereoMoving) && modeRaw == 2 ? upmix.latency : 0)
                        let musicReady = routeMusic.route(spatialLeft,spatialRight,frames:frames,
                            extra:max(0,mcDelay-stereoDelay),step:2*multichannelStep)
                        let atmosReady = routeAtmos.route(altSpatialLeft,altSpatialRight,frames:frames,
                            extra:max(0,stereoDelay-mcDelay),step:2*multichannelStep)
                        ready = musicReady && atmosReady && (!mcMoving || movingAtmos!.aligned) && (!stereoMoving || movingMusic!.aligned)
                    }
                    let mcStep: Float = ready ? multichannelStep : 0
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
                if needMC != needStereo, let line = needMC ? routeAtmos : routeMusic,
                   movingSpeakers || line.compensating {
                    _ = line.route(spatialLeft,spatialRight,frames:frames,extra:0,step:2*multichannelStep)
                }
            } else {
                // Stage 1 (Stereo Capture Mode): Music/Stereo chain directly on `inLeft / inRight`.
                callbackStereoMeter = renderStereoChain(
                    srcLeft: UnsafePointer(inLeft),
                    srcRight: UnsafePointer(inRight),
                    frames: frames,
                    modeRaw: modeRaw,
                    targetNearfield: targetNearfield,
                    destLeft: spatialLeft,
                    destRight: spatialRight,
                    measureSpeakers: telemetryEnabled
                )
            }

            let heardMC = isDiscreteAtmos && multichannelProgress >= 0.5
            let source = heardMC ? movingAtmos : movingMusic
            if let source, source.running, let movingDry {
                movingLive.store(heardMC ? 2 : 1,ordering:.releasing)
                let delay = source.latency + (heardMC ? 0 : upmix.latency) + (isDiscreteAtmos ? 0 : graphDelay)
                dryOffset=delay;dryRelease=source.amount(frames-1)
                for i in 0..<frames {
                    let dry = movingDry.aligned(.init(inLeft[i],inRight[i]),delay:delay,amount:source.amount(i))
                    inLeft[i]=dry.x; inRight[i]=dry.y
                }
            } else if movingLive.load(ordering:.relaxed) != 0 {
                movingLive.store(0,ordering:.releasing);movingDry?.clear();dryRelease=0
            } else {
                // Bypass can end before its own release does, with no path left to take over.
                releaseMovingDry(frames)
            }
            // Stage 2: Headphone Calibration AU (e.g. AIAIAI TMA-2 EQ Machine).
            var postAULeft: UnsafePointer<Float> = UnsafePointer(spatialLeft)
            var postAURight: UnsafePointer<Float> = UnsafePointer(spatialRight)

            if !awaitingAU, let renderBlock = auRenderBlock, let pullBlock = pullInputBlock {
                let byteSize = UInt32(frames * MemoryLayout<Float>.size)
                // A successful AU may still write fewer frames than requested. Do not
                // leave previous audio in the unwritten suffix. Restore a corrupted header.
                outLeft.update(repeating: 0, count: frames)
                outRight.update(repeating: 0, count: frames)
                auOutputBufferList.unsafeMutablePointer.pointee.mNumberBuffers = 2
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
                timestamp.mFlags = AudioTimeStampFlags.sampleTimeValid.union(.hostTimeValid)

                pullStorage.sampleTime = timestamp.mSampleTime
                pullStorage.frames = frames
                pullStorage.failed = false
                let status = renderBlock(
                    &actionFlags,
                    &timestamp,
                    AUAudioFrameCount(frames),
                    0,
                    auOutputBufferList.unsafeMutablePointer,
                    pullBlock
                )

                pullStorage.frames = 0
                // An AU can swallow a failed pull and still return its stale scratch data.
                let valid = status == noErr && !pullStorage.failed &&
                    AUOutputSafety.valid(auOutputBufferList, outLeft, outRight, bytes: byteSize)
                if valid && actionFlags.contains(.unitRenderAction_OutputIsSilence) {
                    outLeft.update(repeating: 0, count: frames)
                    outRight.update(repeating: 0, count: frames)
                }
                unitFailed = !auSafety.finish(outLeft, outRight, frames: frames, valid: valid)
                postAULeft = UnsafePointer(outLeft)
                postAURight = UnsafePointer(outRight)
            } else if awaitingAU {
                // A selected unit is loading or invalidated. Never silently remove its preamp.
                outLeft.update(repeating: 0, count: frames)
                outRight.update(repeating: 0, count: frames)
                postAULeft = UnsafePointer(outLeft)
                postAURight = UnsafePointer(outRight)
            }
            if unitFailed != hasAUOutputFault {
                auFault.store(unitFailed, ordering: .releasing)
                events.post(.renderStatus)
            }

            sampleTimeCounter += Double(frames)

            // Stage 3: Static Output Gain (0.0 dB bit-perfect bypass, 15 ms ramp on change, Wet-only)
            //          + 35 ms S-Curve Bypass Crossfade. Atmos mixes first so both
            //          branches see one continuous 2 ms stereo-linked limiter.
            let isUnityOutputGain = (outputGainRampRemaining == 0 && targetOutputGain == 1.0 && currentOutputGain == 1.0)
            let isSteadyWet = (wetProgress == targetWet && targetWet >= 1.0)

            // While a shared release may still include Dry, bound Guard attribution
            // by the peak measured on the current, fully Wet input only.
            let measureWetPeak = loudnessMeasureActive || (fullyWet && dryEnvelope && targetOutputGain > 1.005
                && autoClipGuardEnabledFlag.load(ordering: .relaxed))
            if isSteadyWet && isUnityOutputGain {
                if measureWetPeak {
                    var rawPk: Float = 0.0
                    for frame in 0..<frames {
                        let rawL = postAULeft[frame]
                        let rawR = postAURight[frame]
                        let al = abs(rawL); let ar = abs(rawR)
                        if al > rawPk { rawPk = al }
                        if ar > rawPk { rawPk = ar }
                        var limL: Float = 0.0
                        var limR: Float = 0.0
                        peakLimiter.processSample(
                            inLeft: rawL,
                            inRight: rawR,
                            outLeft: &limL,
                            outRight: &limR,
                            minGainApplied: &callbackMinLimiterGain,
                            clipped: &didClipInCallback
                        )
                        outLeft[frame] = limL
                        outRight[frame] = limR
                    }
                    callbackRawWetPeak = rawPk
                } else {
                    for frame in 0..<frames {
                        var limL: Float = 0.0
                        var limR: Float = 0.0
                        peakLimiter.processSample(
                            inLeft: postAULeft[frame],
                            inRight: postAURight[frame],
                            outLeft: &limL,
                            outRight: &limR,
                            minGainApplied: &callbackMinLimiterGain,
                            clipped: &didClipInCallback
                        )
                        outLeft[frame] = limL
                        outRight[frame] = limR
                    }
                }
            } else if isSteadyWet && outputGainRampRemaining == 0 {
                let gOut = currentOutputGain
                if measureWetPeak {
                    var rawPk: Float = 0.0
                    for frame in 0..<frames {
                        let rawL = postAULeft[frame] * gOut
                        let rawR = postAURight[frame] * gOut
                        let al = abs(rawL); let ar = abs(rawR)
                        if al > rawPk { rawPk = al }
                        if ar > rawPk { rawPk = ar }
                        var limL: Float = 0.0
                        var limR: Float = 0.0
                        peakLimiter.processSample(
                            inLeft: rawL,
                            inRight: rawR,
                            outLeft: &limL,
                            outRight: &limR,
                            minGainApplied: &callbackMinLimiterGain,
                            clipped: &didClipInCallback
                        )
                        outLeft[frame] = limL
                        outRight[frame] = limR
                    }
                    callbackRawWetPeak = rawPk
                } else {
                    for frame in 0..<frames {
                        var limL: Float = 0.0
                        var limR: Float = 0.0
                        peakLimiter.processSample(
                            inLeft: postAULeft[frame] * gOut,
                            inRight: postAURight[frame] * gOut,
                            outLeft: &limL,
                            outRight: &limR,
                            minGainApplied: &callbackMinLimiterGain,
                            clipped: &didClipInCallback
                        )
                        outLeft[frame] = limL
                        outRight[frame] = limR
                    }
                }
            } else {
                let bStep = bypassStep
                var wProg = wetProgress
                var rem = outputGainRampRemaining
                let totalRamp = Float(outputGainRampFrames)
                let startG = outputGainStart
                let targetG = targetOutputGain
                var gOut = currentOutputGain
                var rawPk: Float = 0.0

                for frame in 0..<frames {
                    if rem > 0 {
                        rem -= 1
                        let t = 1.0 - (Float(rem) / totalRamp)
                        gOut = startG + (targetG - startG) * t
                        if rem == 0 { gOut = targetG }
                    }

                    let rawWetL = (gOut == 1.0) ? postAULeft[frame] : (postAULeft[frame] * gOut)
                    let rawWetR = (gOut == 1.0) ? postAURight[frame] : (postAURight[frame] * gOut)
                    if measureWetPeak {
                        let al = abs(rawWetL); let ar = abs(rawWetR)
                        if al > rawPk { rawPk = al }
                        if ar > rawPk { rawPk = ar }
                    }
                    let gWet: Float
                    if resumePriming > 0 && wProg == 0 {
                        resumePriming -= 1
                        gWet = 0
                    } else if wProg == targetWet {
                        gWet = targetWet
                    } else {
                        wProg = wProg < targetWet ? min(1, wProg + bStep) : max(0, wProg - bStep)
                        gWet = Self.raisedCosine(wProg)
                    }
                    let mixAtmos = isDiscreteAtmos && !isSteadyWet
                    let gDry = 1 - gWet
                    var wetL: Float = 0.0
                    var wetR: Float = 0.0
                    peakLimiter.processSample(
                        inLeft: mixAtmos ? inLeft[frame] * gDry + rawWetL * gWet : rawWetL,
                        inRight: mixAtmos ? inRight[frame] * gDry + rawWetR * gWet : rawWetR,
                        outLeft: &wetL,
                        outRight: &wetR,
                        minGainApplied: &callbackMinLimiterGain,
                        clipped: &didClipInCallback
                    )

                    if isSteadyWet || isDiscreteAtmos {
                        outLeft[frame] = wetL
                        outRight[frame] = wetR
                    } else {
                        outLeft[frame] = inLeft[frame] * gDry + wetL * gWet
                        outRight[frame] = inRight[frame] * gDry + wetR * gWet
                    }
                }
                wetProgress = wProg
                outputGainRampRemaining = rem
                currentOutputGain = gOut
                callbackRawWetPeak = rawPk
            }

            renderedLeft = UnsafePointer(outLeft)
            renderedRight = UnsafePointer(outRight)
        } else {
            wetProgress = 0.0
            if renderedSinceDry {
                // Parked chains also discard pending partitions on their next use.
                partitionEpoch &+= 1
                renderedSinceDry = false
                movingMusic?.stop();movingAtmos?.stop();movingLive.store(0,ordering:.releasing)
                movingFront?.clear();routeMusic?.clear();routeAtmos?.clear()
                if !isDiscreteAtmos { peakLimiter.reset() }
                upmix.reset()
                if hasAUOwner || discrete71Engine != nil {
                    resetAttachedAU = hasAUOwner
                    wetResetPending.store(true, ordering: .releasing)
                    events.post(.wetReset)
                }
            }
            releaseMovingDry(frames)
            resumePriming = graphDelay
            // A future render failure must never fade out a pre-Bypass sample.
            auSafety.discardHistory()
            stereoAlignment.clear(); multichannelAlignment.clear()
            crossfeedLPState = 0.0
            nearfieldProgress = targetNearfield
            currentOutputGain = targetOutputGain
            outputGainStart = targetOutputGain
            outputGainTargetCached = targetOutputGain
            outputGainRampRemaining = 0
            if isDiscreteAtmos {
                for i in 0..<frames {
                    peakLimiter.processSample(inLeft: inLeft[i], inRight: inRight[i],
                        outLeft: &outLeft[i], outRight: &outRight[i],
                        minGainApplied: &callbackMinLimiterGain, clipped: &didClipInCallback)
                }
                renderedLeft = UnsafePointer(outLeft)
                renderedRight = UnsafePointer(outRight)
            }
            sampleTimeCounter += Double(frames)
        }

        // Stereo Bypass is transparent for finite in-range PCM. Only correct a pair
        // outside full scale; no added delay, independent channel clipping or DSP gain.
        if !isDiscreteAtmos && !fullyWet {
            for i in 0..<frames {
                let l = renderedLeft[i], r = renderedRight[i]
                let peak = max(abs(l), abs(r))
                if peak > 1 {
                    outLeft[i] = l / peak
                    outRight[i] = r / peak
                    didClipInCallback = true
                } else if !needsProcessedChain {
                    outLeft[i] = l
                    outRight[i] = r
                }
            }
            renderedLeft = UnsafePointer(outLeft)
            renderedRight = UnsafePointer(outRight)
        }

        if didClipInCallback && clipCooldownRemaining <= 0 {
            clipCountAtomic.wrappingAdd(1, ordering: .relaxed)
            clipCooldownRemaining = clipDebounceFrames
        }
        if clipCooldownRemaining > 0 {
            clipCooldownRemaining = max(0, clipCooldownRemaining - frames)
        }

        // Auto Clip Guard: when positive Output Gain drives sustained limiting (> 1.5 dB GR) or backstop clip,
        // signal MainActor to adaptively trim Output Gain down toward 0.0 dB (600 ms cooldown).
        if clipGuardCooldownRemaining > 0 {
            clipGuardCooldownRemaining = max(0, clipGuardCooldownRemaining - frames)
        }
        // A loud Dry fold can leave gain reduction long after a transition. Do not
        // persist it as a Wet trim or include the delayed mixture in Match.
        if fullyWet && dryEnvelope {
            mixedDelayRemaining = max(0, mixedDelayRemaining - frames)
            if mixedDelayRemaining == 0 && peakLimiter.hasReleased { dryEnvelope = false }
        }
        let processedWet = fullyWet && !unitFailed && !awaitingAU && !(isUsingAtmosFold && targetIsMultichannel)
        let validWet = wetOnly && processedWet
        if let matchTicket, !validWet { match.reject(matchTicket) }
        if processedWet,
           autoClipGuardEnabledFlag.load(ordering: .relaxed),
           currentOutputGain > 1.005,
           clipGuardCooldownRemaining <= 0
        {
            let attributable = wetOnly ? callbackMinLimiterGain : max(callbackMinLimiterGain,
                peakLimiter.ceiling / max(peakLimiter.ceiling, callbackRawWetPeak))
            if attributable < Self.autoClipGuardGRThresholdLinear || (wetOnly && didClipInCallback) {
                let grDB = -20.0 * log10f(max(attributable, 1e-4))
                let excessDB = max(0.5, grDB - 1.0)
                if clipRequests.publish(clipTicket, trim: excessDB) {
                    clipGuardCooldownRemaining = clipGuardCooldownFrames
                    events.post(.clipGuard)
                }
            }
        }

        // Stage 4: Master Output Raised-Cosine S-Curve Envelope (35 ms fade-out / 45 ms signal-triggered fade-in).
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

        // Recheck at publication: the limiter can still contain the previous owner's samples.
        if volumeTicket.load(ordering: .acquiring) != 0 ||
            (targetWet > 0 && awaitingAU) || (!awaitingAU && auRevoked.load(ordering: .acquiring)) {
            masterProgress = 0
            zeroOutputBuffers(outBuffers)
            return noErr
        }
        writeStereoOutput(
            left: renderedLeft,
            right: renderedRight,
            to: outBuffers,
            processedFrames: frames,
            totalOutputFrames: outFrames
        )

        // Optional Zero-Idle-Cost RT Telemetry & Loudness Match Update (strictly skipped when closed/inactive).
        if telemetryEnabled || loudnessMeasureActive {
            updateTelemetry(
                frames: frames,
                isDiscreteAtmos: isDiscreteAtmos,
                isLiveMultichannel: targetIsMultichannel,
                isSteadyWet: validWet,
                renderedLeft: renderedLeft,
                renderedRight: renderedRight,
                callbackRawWetPeak: callbackRawWetPeak,
                callbackMinLimiterGain: callbackMinLimiterGain,
                filteredLFERMS: callbackFilteredLFERMS,
                stereoMeter: callbackStereoMeter,
                telemetryEnabled: telemetryEnabled,
                matchTicket: matchTicket,
                startNsec: startNsec
            )
        }

        return noErr
    }

    // MARK: - Telemetry & Loudness Match (RT-Safe, Only Executed When Active)

    @inline(__always)
    private func updateTelemetry(
        frames: Int,
        isDiscreteAtmos: Bool,
        isLiveMultichannel: Bool,
        isSteadyWet: Bool,
        renderedLeft: UnsafePointer<Float>,
        renderedRight: UnsafePointer<Float>,
        callbackRawWetPeak: Float,
        callbackMinLimiterGain: Float,
        filteredLFERMS: Float?,
        stereoMeter: StereoMeteringSample?,
        telemetryEnabled: Bool,
        matchTicket: MatchPublication.Ticket?,
        startNsec: UInt64
    ) {
        let invFrames = 1.0 / Double(frames)
        let blockSec = Double(frames) / max(8_000.0, currentSampleRate)

        var drySq = 0.0
        var wetSq = 0.0
        var peakL: Float = 0.0
        var peakR: Float = 0.0

        for frame in 0..<frames {
            let dl = Double(inLeft[frame])
            let dr = Double(inRight[frame])
            drySq += dl * dl + dr * dr

            let wl = renderedLeft[frame]
            let wr = renderedRight[frame]
            let dwl = Double(wl)
            let dwr = Double(wr)
            wetSq += dwl * dwl + dwr * dwr

            let al = abs(wl)
            let ar = abs(wr)
            if al > peakL { peakL = al }
            if ar > peakR { peakR = ar }
        }

        // The Dry mix leaves the LFE out, as a stereo fold may. Count it here at the same +10 dB over
        // the centre as the rooms, or Match Dry Level would turn bass-heavy tracks down.
        if let lfe = filteredLFERMS {
            drySq += 2.0 * Double(frames) * LFEChannel.dryPower * Double(lfe) * Double(lfe)
        }

        if isSteadyWet, let ticket = matchTicket, match.reserve(ticket) {
            if ticket.firstBlock {
                rtMeasureDrySumSq = 0.0
                rtMeasureWetSumSq = 0.0
                rtMeasureWetPeak = 0.0
                rtMeasureSamples = 0
            }
            rtMeasureDrySumSq += drySq
            rtMeasureWetSumSq += wetSq
            rtMeasureWetPeak = max(rtMeasureWetPeak, callbackRawWetPeak)
            rtMeasureSamples += frames * 2
            let count = Double(rtMeasureSamples)
            match.publish(ticket, dryRMS: Float(sqrt(rtMeasureDrySumSq / count)),
                          wetRMS: Float(sqrt(rtMeasureWetSumSq / count)), rawPeak: rtMeasureWetPeak)
        }

        guard telemetryEnabled else { return }
        callbackCountAtomic.wrappingAdd(1, ordering: .relaxed)

        // Smooth output peak with instant attack and ~110 ms release for the 30 Hz monitor.
        let peakDecay = Float(exp(-blockSec / 0.110))
        rtOutPeakL = max(peakL, rtOutPeakL * peakDecay)
        rtOutPeakR = max(peakR, rtOutPeakR * peakDecay)
        outPeakLBits.store(rtOutPeakL.bitPattern, ordering: .relaxed)
        outPeakRBits.store(rtOutPeakR.bitPattern, ordering: .relaxed)

        // Smooth lookahead limiter gain reduction (instant attack, 300 ms release toward 0.0 dB).
        let instantGRdB: Float = (callbackMinLimiterGain < 0.999)
            ? (20.0 * log10f(max(callbackMinLimiterGain, 1e-4)))
            : 0.0
        let grDecay = Float(exp(-blockSec / 0.300))
        rtLimiterGRdB = min(instantGRdB, rtLimiterGRdB * grDecay)
        if rtLimiterGRdB > -0.02 { rtLimiterGRdB = 0.0 }
        limiterGRdBBits.store(rtLimiterGRdB.bitPattern, ordering: .relaxed)

        // Short-term (~0.8 s) Wet/Dry RMS for live Gain Delta display.
        let powerAlpha = 1.0 - exp(-blockSec / 0.80)
        let dryMeanSq = drySq * (0.5 * invFrames)
        let wetMeanSq = wetSq * (0.5 * invFrames)
        rtDryPower += powerAlpha * (dryMeanSq - rtDryPower)
        rtWetPower += powerAlpha * (wetMeanSq - rtWetPower)
        let smoothDryRMS = Float(sqrt(max(0.0, rtDryPower)))
        let smoothWetRMS = Float(sqrt(max(0.0, rtWetPower)))
        dryRMSBits.store(smoothDryRMS.bitPattern, ordering: .relaxed)
        wetRMSBits.store(smoothWetRMS.bitPattern, ordering: .relaxed)

        // Per-channel RMS for Spatial Stage Monitor (LFE reflects post-120 Hz Butterworth LPF energy when active).
        let chDecay = Float(exp(-blockSec / 0.120))
        @inline(__always)
        func measureRMS(_ ptr: UnsafePointer<Float>, prev: Float) -> Float {
            var sumSq: Float = 0.0
            for i in 0..<frames {
                let v = ptr[i]
                sumSq += v * v
            }
            let rms = sqrtf(sumSq * Float(invFrames))
            return max(rms, prev * chDecay)
        }

        if isDiscreteAtmos && isLiveMultichannel {
            rtChRMS.0 = measureRMS(UnsafePointer(discreteCh0), prev: rtChRMS.0)
            rtChRMS.1 = measureRMS(UnsafePointer(discreteCh1), prev: rtChRMS.1)
            rtChRMS.2 = measureRMS(UnsafePointer(discreteCh2), prev: rtChRMS.2)
            if let postLPFLFE = filteredLFERMS {
                rtChRMS.3 = max(postLPFLFE, rtChRMS.3 * chDecay)
            } else {
                rtChRMS.3 = measureRMS(UnsafePointer(discreteCh3), prev: rtChRMS.3)
            }
            rtChRMS.4 = measureRMS(UnsafePointer(discreteCh4), prev: rtChRMS.4)
            rtChRMS.5 = measureRMS(UnsafePointer(discreteCh5), prev: rtChRMS.5)
            rtChRMS.6 = measureRMS(UnsafePointer(discreteCh6), prev: rtChRMS.6)
            rtChRMS.7 = measureRMS(UnsafePointer(discreteCh7), prev: rtChRMS.7)
            rtChRMS.8 = measureRMS(UnsafePointer(discreteCh8), prev: rtChRMS.8)
            rtChRMS.9 = measureRMS(UnsafePointer(discreteCh9), prev: rtChRMS.9)
            rtChRMS.10 = measureRMS(UnsafePointer(discreteCh10), prev: rtChRMS.10)
            rtChRMS.11 = measureRMS(UnsafePointer(discreteCh11), prev: rtChRMS.11)
            stereoSpeakerMaskAtomic.store(0b0000_0011, ordering: .relaxed)
            stereoSpatializedAtomic.store(false, ordering: .relaxed)
            rtBassZ1 = 0
            rtBassZ2 = 0
        } else if let sm = stereoMeter {
            rtChRMS.0 = max(sm.rmsL, rtChRMS.0 * chDecay)
            rtChRMS.1 = max(sm.rmsR, rtChRMS.1 * chDecay)
            rtChRMS.2 = max(sm.rmsC, rtChRMS.2 * chDecay)
            rtChRMS.4 = max(sm.rmsLs, rtChRMS.4 * chDecay)
            rtChRMS.5 = max(sm.rmsRs, rtChRMS.5 * chDecay)
            rtChRMS.6 = max(sm.rmsLb, rtChRMS.6 * chDecay)
            rtChRMS.7 = max(sm.rmsRb, rtChRMS.7 * chDecay)
            rtChRMS.8 = max(sm.tops.0, rtChRMS.8 * chDecay)
            rtChRMS.9 = max(sm.tops.1, rtChRMS.9 * chDecay)
            rtChRMS.10 = max(sm.tops.2, rtChRMS.10 * chDecay)
            rtChRMS.11 = max(sm.tops.3, rtChRMS.11 * chDecay)
            stereoSpeakerMaskAtomic.store(sm.mask, ordering: .relaxed)
            stereoSpatializedAtomic.store(sm.isSpatialized, ordering: .relaxed)
        } else {
            let rawL = isDiscreteAtmos ? UnsafePointer(discreteCh0) : UnsafePointer(inLeft)
            let rawR = isDiscreteAtmos ? UnsafePointer(discreteCh1) : UnsafePointer(inRight)
            rtChRMS.0 = measureRMS(rawL, prev: rtChRMS.0)
            rtChRMS.1 = measureRMS(rawR, prev: rtChRMS.1)
            rtChRMS.2 = 0; rtChRMS.4 = 0; rtChRMS.5 = 0
            rtChRMS.6 = 0; rtChRMS.7 = 0; rtChRMS.8 = 0; rtChRMS.9 = 0
            rtChRMS.10 = 0; rtChRMS.11 = 0
            stereoSpeakerMaskAtomic.store(0b0000_0011, ordering: .relaxed)
            stereoSpatializedAtomic.store(false, ordering: .relaxed)
        }

        if !(isDiscreteAtmos && isLiveMultichannel) {
            let bass = measureStereoBass(
                isDiscreteAtmos ? UnsafePointer(discreteCh0) : UnsafePointer(inLeft),
                isDiscreteAtmos ? UnsafePointer(discreteCh1) : UnsafePointer(inRight),
                frames: frames
            )
            rtChRMS.3 = max(bass, rtChRMS.3 * chDecay)
        }

        chRMS0Bits.store(rtChRMS.0.bitPattern, ordering: .relaxed)
        chRMS1Bits.store(rtChRMS.1.bitPattern, ordering: .relaxed)
        chRMS2Bits.store(rtChRMS.2.bitPattern, ordering: .relaxed)
        chRMS3Bits.store(rtChRMS.3.bitPattern, ordering: .relaxed)
        chRMS4Bits.store(rtChRMS.4.bitPattern, ordering: .relaxed)
        chRMS5Bits.store(rtChRMS.5.bitPattern, ordering: .relaxed)
        chRMS6Bits.store(rtChRMS.6.bitPattern, ordering: .relaxed)
        chRMS7Bits.store(rtChRMS.7.bitPattern, ordering: .relaxed)
        chRMS8Bits.store(rtChRMS.8.bitPattern, ordering: .relaxed)
        chRMS9Bits.store(rtChRMS.9.bitPattern, ordering: .relaxed)
        chRMS10Bits.store(rtChRMS.10.bitPattern, ordering: .relaxed)
        chRMS11Bits.store(rtChRMS.11.bitPattern, ordering: .relaxed)

        let endNsec = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let elapsedNsec = Double(endNsec &- startNsec)
        let budgetNsec = max(1.0, blockSec * 1_000_000_000.0)
        let instantLoad = Float((elapsedNsec / budgetNsec) * 100.0)
        rtDSPLoadPercent += 0.15 * (instantLoad - rtDSPLoadPercent)
        dspLoadBits.store(rtDSPLoadPercent.bitPattern, ordering: .relaxed)
        rtDSPPeakPercent = max(instantLoad, rtDSPPeakPercent * Float(exp(-blockSec / 0.7)))
        dspPeakBits.store(rtDSPPeakPercent.bitPattern, ordering: .relaxed)
        if instantLoad > 100 { overrunCountAtomic.wrappingAdd(1, ordering: .relaxed) }
    }

    /// Only while the IOProc is stopped: sets the coefficients and clears the history.
    private func configureBassFilter(sampleRate sr: Double) {
        let lowPass = LFEChannel.LowPass(sampleRate: sr)
        bassB0 = lowPass.b0
        bassA1 = lowPass.a1
        bassA2 = lowPass.a2
        rtBassZ1 = 0
        rtBassZ2 = 0
    }

    /// Block RMS of the lows of (L + R) / 2. Reads the source and writes no audio.
    @inline(__always)
    private func measureStereoBass(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, frames: Int) -> Float {
        let b0 = bassB0, a1 = bassA1, a2 = bassA2
        var z1 = rtBassZ1, z2 = rtBassZ2
        var sumSq = 0.0
        for i in 0..<frames {
            let x = b0 * 0.5 * (Double(left[i]) + Double(right[i]))
            let y = x + z1
            z1 = 2 * x - a1 * y + z2
            z2 = x - a2 * y
            sumSq += y * y
        }
        guard sumSq.isFinite, z1.isFinite, z2.isFinite else {
            rtBassZ1 = 0
            rtBassZ2 = 0
            return 0
        }
        rtBassZ1 = abs(z1) >= 1e-20 ? z1 : 0
        rtBassZ2 = abs(z2) >= 1e-20 ? z2 : 0
        return Float((sumSq / Double(max(1, frames))).squareRoot())
    }

    /// Returns the dry reference from the moving speakers' delay to its own time.
    @inline(__always)
    private func releaseMovingDry(_ frames: Int) {
        guard dryRelease > 0 else { return }
        guard let movingDry else { dryRelease = 0; return }
        for i in 0..<frames {
            dryRelease = max(0, dryRelease - 2 * multichannelStep)
            let dry = movingDry.aligned(.init(inLeft[i], inRight[i]), delay: dryOffset, amount: dryRelease)
            inLeft[i] = dry.x; inRight[i] = dry.y
        }
        if dryRelease == 0 { movingDry.clear() }
    }

    // MARK: - Stage 1 Sub-Chains (RT-Safe)

    @inline(__always)
    func renderMultichannelChain(
        frames: Int,
        destLeft: UnsafeMutablePointer<Float>,
        destRight: UnsafeMutablePointer<Float>,
        measureLFE: Bool = false
    ) -> Float? {
        // Load incoming BEFORE active to pair lock-free with commitAtmosBRIRCrossfade (which writes active then clears incoming).
        let incomingBits = atmos.incoming.load(ordering: .acquiring)
        let activeBits = atmos.active.load(ordering: .acquiring)
        let movingAtmos = bank?.atmos
        if incomingBits != lastAtmosCandidate {
            atmosBRIRCrossfadeProgress = 0
            lastAtmosCandidate = incomingBits
            atmosPriming = graphDelay
            if movingSpeakers, movingAtmosAllowed, let ptr = UnsafeRawPointer(bitPattern:incomingBits),
               Unmanaged<MIMOConvolverEngine>.fromOpaque(ptr).takeUnretainedValue().movingGain != nil {
                atmosPriming += movingAtmos?.latency ?? 0
            }
        }
        var filteredLFERMS: Float? = nil

        var folded = false
        if activeBits != 0, let activeOpaque = UnsafeRawPointer(bitPattern: activeBits) {
            let activeBRIR = Unmanaged<MIMOConvolverEngine>.fromOpaque(activeOpaque).takeUnretainedValue()
            activeBRIR.enterPartitionEpoch(partitionEpoch)
            let candidate = UnsafeRawPointer(bitPattern:incomingBits).map { Unmanaged<MIMOConvolverEngine>.fromOpaque($0).takeUnretainedValue() }
            let eligible = (atmosBRIRCrossfadeProgress < 1 && activeBRIR.movingGain != nil) || candidate?.movingGain != nil || (candidate == nil && activeBRIR.movingGain != nil)
            let enabled = !retireMoving && movingSpeakers && movingAtmosAllowed && eligible
            let path = (enabled || movingAtmos?.running == true) && eligible ? movingAtmos : nil
            if let path {
                path.copy(discreteCh0,0,frames);path.copy(discreteCh1,1,frames);path.copy(discreteCh2,2,frames)
                path.copy(discreteCh4,3,frames);path.copy(discreteCh5,4,frames);path.copy(discreteCh6,5,frames)
                path.copy(discreteCh7,6,frames);path.copy(discreteCh8,7,frames);path.copy(discreteCh9,8,frames)
                path.copy(discreteCh10,9,frames);path.copy(discreteCh11,10,frames)
                path.prepare(frames,graph:graphDelay,enabled:enabled,monitor:isTelemetryEnabled,cold:movingCold)
            } else { movingAtmos?.stop() }
            defer { path?.finish(enabled) }

            if incomingBits != 0, incomingBits != activeBits, let incomingOpaque = UnsafeRawPointer(bitPattern: incomingBits) {
                let incomingBRIR = Unmanaged<MIMOConvolverEngine>.fromOpaque(incomingOpaque).takeUnretainedValue()
                incomingBRIR.enterPartitionEpoch(partitionEpoch)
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
                        destRight: destRight,
                        measureLFE: measureLFE
                    )
                    path?.apply(incomingBRIR,destLeft,destRight,frames)
                    if measureLFE { filteredLFERMS = incomingBRIR.lastFilteredLFERMS }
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
                        destRight: destRight,
                        measureLFE: measureLFE
                    )
                    if measureLFE { filteredLFERMS = activeBRIR.lastFilteredLFERMS }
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
                        destRight: xfadeRight,
                        measureLFE: false
                    )
                    path?.apply(activeBRIR,destLeft,destRight,frames)
                    path?.apply(incomingBRIR,xfadeLeft,xfadeRight,frames)
                    let step = brirCrossfadeStep
                    var prog = atmosBRIRCrossfadeProgress
                    // Do not mix the incoming scheduler's startup zeros into a live stream.
                    let skip = min(atmosPriming, frames)
                    atmosPriming -= skip
                    for frame in skip..<frames {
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
                    destRight: destRight,
                    measureLFE: measureLFE
                )
                path?.apply(activeBRIR,destLeft,destRight,frames)
                if measureLFE { filteredLFERMS = activeBRIR.lastFilteredLFERMS }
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
                destRight: destRight,
                measureLFE: measureLFE
            )
            if measureLFE { filteredLFERMS = d71.lastFilteredLFERMS }
            folded = d71.usingBedFallback
        } else {
            // Same fold as the Dry reference; no unfiltered LFE in this fallback.
            folded = true
            for i in 0..<frames {
                destLeft[i] = discreteCh0[i] + (discreteCh2[i] + discreteCh4[i] + discreteCh6[i]) * 0.70710678 + (discreteCh8[i] + discreteCh10[i]) * 0.5
                destRight[i] = discreteCh1[i] + (discreteCh2[i] + discreteCh5[i] + discreteCh7[i]) * 0.70710678 + (discreteCh9[i] + discreteCh11[i]) * 0.5
            }
        }
        if activeBits == 0 {
            multichannelAlignment.align(destLeft, destRight, frames: frames, delay: graphDelay)
        }
        if folded != isUsingAtmosFold {
            foldActive.store(folded, ordering: .releasing)
            events.post(.renderStatus)
        }

        // Apply lock-free smoothed Atmos Pre-EQ balance (-6..+4 dB, default 0 dB) uniformly to Built-in 12ch and Custom BRIR 12ch.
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

        return filteredLFERMS
    }

    @inline(__always)
    func renderStereoChain(
        srcLeft: UnsafePointer<Float>,
        srcRight: UnsafePointer<Float>,
        frames: Int,
        modeRaw: UInt8,
        targetNearfield: Float,
        destLeft: UnsafeMutablePointer<Float>,
        destRight: UnsafeMutablePointer<Float>,
        measureSpeakers: Bool = false
    ) -> StereoMeteringSample? {
        @inline(__always)
        func computePairRMS(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>) -> (Float, Float) {
            let inv = 1.0 / Float(frames)
            var sumL: Float = 0.0
            var sumR: Float = 0.0
            for i in 0..<frames {
                let lv = l[i]; let rv = r[i]
                sumL += lv * lv
                sumR += rv * rv
            }
            return (sqrtf(sumL * inv), sqrtf(sumR * inv))
        }

        // Load incoming BEFORE active to pair lock-free with commitMusicBRIRCrossfade (which writes active then clears incoming).
        let incomingBits = music.incoming.load(ordering: .acquiring)
        let activeBits = music.active.load(ordering: .acquiring)
        let movingMusic = bank?.music
        if incomingBits != lastMusicCandidate {
            musicBRIRCrossfadeProgress = 0
            lastMusicCandidate = incomingBits
            musicPriming = graphDelay
            if movingSpeakers, modeRaw == 2, let ptr = UnsafeRawPointer(bitPattern:incomingBits),
               Unmanaged<MIMOConvolverEngine>.fromOpaque(ptr).takeUnretainedValue().movingGain != nil {
                musicPriming += movingMusic?.latency ?? 0
            }
        }
        if activeBits != 0, let activeOpaque = UnsafeRawPointer(bitPattern: activeBits) {
            let activeBRIR = Unmanaged<MIMOConvolverEngine>.fromOpaque(activeOpaque).takeUnretainedValue()
            activeBRIR.enterPartitionEpoch(partitionEpoch)
            let bus = upmix.prepare(srcLeft, srcRight, count: frames,
                                     enabled: modeRaw == 2 && activeBRIR.supportsSurround,
                                     focused: focusedFlag.load(ordering: .relaxed))
            let centerFocus = centerFocusFlag.load(ordering: .relaxed)
            let candidate = UnsafeRawPointer(bitPattern:incomingBits).map { Unmanaged<MIMOConvolverEngine>.fromOpaque($0).takeUnretainedValue() }
            let eligible = (musicBRIRCrossfadeProgress < 1 && activeBRIR.movingGain != nil) || candidate?.movingGain != nil || (candidate == nil && activeBRIR.movingGain != nil)
            let enabled = !retireMoving && movingSpeakers && eligible && modeRaw == 2 && bus != nil
            let path = (enabled || movingMusic?.running == true) && eligible ? movingMusic : nil
            if let path {
                path.copy(bus,frames)
                path.prepare(frames,graph:graphDelay,enabled:enabled,monitor:measureSpeakers,cold:movingCold)
            } else { movingMusic?.stop() }
            defer { path?.finish(enabled) }

            if targetNearfield > 0.0 || nearfieldProgress > 0.0 {
                var meteredBRIR: MIMOConvolverEngine = activeBRIR
                if incomingBits != 0, incomingBits != activeBits, let incomingOpaque = UnsafeRawPointer(bitPattern: incomingBits) {
                    let incomingBRIR = Unmanaged<MIMOConvolverEngine>.fromOpaque(incomingOpaque).takeUnretainedValue()
                    incomingBRIR.enterPartitionEpoch(partitionEpoch)
                    if musicBRIRCrossfadeProgress >= 1.0 {
                        incomingBRIR.renderStereo(
                            inLeft: srcLeft,
                            inRight: srcRight,
                            frames: frames,
                            modeRaw: modeRaw,
                            bus: bus,
                            centerFocus: centerFocus,
                            destLeft: destLeft,
                            destRight: destRight,
                            measureSpeakers: measureSpeakers
                        )
                        path?.apply(incomingBRIR,destLeft,destRight,frames)
                        meteredBRIR = incomingBRIR
                        musicBRIRSwapDoneFlag.store(true, ordering: .releasing)
                    } else {
                        activeBRIR.renderStereo(
                            inLeft: srcLeft,
                            inRight: srcRight,
                            frames: frames,
                            modeRaw: modeRaw,
                            bus: bus,
                            centerFocus: centerFocus,
                            destLeft: destLeft,
                            destRight: destRight,
                            measureSpeakers: measureSpeakers
                        )
                        incomingBRIR.renderStereo(
                            inLeft: srcLeft,
                            inRight: srcRight,
                            frames: frames,
                            modeRaw: modeRaw,
                            bus: bus,
                            centerFocus: centerFocus,
                            destLeft: xfadeLeft,
                            destRight: xfadeRight,
                            measureSpeakers: false
                        )
                        let step = brirCrossfadeStep
                        path?.apply(activeBRIR,destLeft,destRight,frames)
                        path?.apply(incomingBRIR,xfadeLeft,xfadeRight,frames)
                        var prog = musicBRIRCrossfadeProgress
                        let skip = min(musicPriming, frames)
                        musicPriming -= skip
                        for frame in skip..<frames {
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
                        bus: bus,
                        centerFocus: centerFocus,
                        destLeft: destLeft,
                        destRight: destRight,
                        measureSpeakers: measureSpeakers
                    )
                    path?.apply(activeBRIR,destLeft,destRight,frames)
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
                        var pair = stereoAlignment.push(srcLeft[frame], srcRight[frame], delay: graphDelay)
                        if let path, let movingFront { pair = movingFront.aligned(pair,delay:path.latency,amount:path.amount(frame)) }
                        destLeft[frame] = pair.x * gDry + destLeft[frame] * gWet
                        destRight[frame] = pair.y * gDry + destRight[frame] * gWet
                    }
                    nearfieldProgress = nfProg
                } else if graphDelay > 0 || path != nil {
                    // Keep the parallel front path warm before a spatial-mode change.
                    for i in 0..<frames {
                        let pair = stereoAlignment.push(srcLeft[i],srcRight[i],delay:graphDelay)
                        if let path { _ = movingFront?.push(pair,path.latency) }
                    }
                }

                guard measureSpeakers else { return nil }
                if modeRaw == 0 {
                    let (rl, rr) = computePairRMS(srcLeft, srcRight)
                    return StereoMeteringSample(mask: 0b0000_0011, isSpatialized: false, rmsL: rl, rmsR: rr)
                }
                let sp = meteredBRIR.lastStereoSpeakerRMS
                return StereoMeteringSample(
                    mask: meteredBRIR.lastStereoActiveMask,
                    isSpatialized: true,
                    rmsL: sp.0, rmsR: sp.1, rmsC: sp.2,
                    rmsLs: sp.3, rmsRs: sp.4, rmsLb: sp.5, rmsRb: sp.6, tops: meteredBRIR.lastTopRMS
                )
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
                stereoAlignment.align(destLeft, destRight, frames: frames, delay: graphDelay)
                guard measureSpeakers else { return nil }
                let (rl, rr) = computePairRMS(srcLeft, srcRight)
                return StereoMeteringSample(mask: 0b0000_0011, isSpatialized: false, rmsL: rl, rmsR: rr)
            }
        }

        upmix.reset()
        // Built-in Stereo: Front BS2B Nearfield (flat mono/bass, 40 ms S-curve), trimmed below.
        let trimStart = nearfieldProgress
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
            crossfeedLPState = (abs(lpState) >= 1e-20) ? lpState : 0.0
            nearfieldProgress = nfProg
        } else {
            crossfeedLPState = 0.0
            destLeft.update(from: srcLeft, count: frames)
            destRight.update(from: srcRight, count: frames)
        }

        // The level follows the same S-curve as the crossfeed, so a mode change cannot step.
        if trimStart > 0.0 || targetNearfield > 0.0 {
            var prog = trimStart
            for frame in 0..<frames {
                if prog < targetNearfield {
                    prog = min(1.0, prog + nearfieldStep)
                } else if prog > targetNearfield {
                    prog = max(0.0, prog - nearfieldStep)
                }
                let wet = prog == targetNearfield ? targetNearfield : Self.raisedCosine(prog)
                let gain = 1.0 + (builtInTrim - 1.0) * wet
                destLeft[frame] *= gain
                destRight[frame] *= gain
            }
        }

        stereoAlignment.align(destLeft, destRight, frames: frames, delay: graphDelay)
        guard measureSpeakers else { return nil }
        let (rl, rr) = computePairRMS(srcLeft, srcRight)
        if modeRaw == 0 {
            return StereoMeteringSample(mask: 0b0000_0011, isSpatialized: false, rmsL: rl, rmsR: rr)
        }
        return StereoMeteringSample(mask: 3, isSpatialized: true, rmsL: rl, rmsR: rr)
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

        // Pure 0 dB ITU dry downmix reference (never scaled by Atmos Gain so Bypass & Gain Delta remain truthful).
        let kBed: Float = 0.70710678
        let kHeight: Float = 0.5

        if multichannelProgress >= 1.0 && targetMC >= 1.0 {
            for frame in 0..<frames {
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
                inLeft[frame] = c0 + (c2 + c4 + c6) * kBed + (c8 + c10) * kHeight
                inRight[frame] = c1 + (c2 + c5 + c7) * kBed + (c9 + c11) * kHeight
            }
            return
        }

        // Smooth 40 ms Raised-Cosine S-curve transition between 0 dB Stereo dry and 0 dB Atmos ITU dry.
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
            let ituL = c0 + (c2 + c4 + c6) * kBed + (c8 + c10) * kHeight
            let ituR = c1 + (c2 + c5 + c7) * kBed + (c9 + c11) * kHeight

            inLeft[frame] = c0 * gStereo + ituL * gMC
            inRight[frame] = c1 * gStereo + ituR * gMC
        }
        if advanceProgress {
            multichannelProgress = mcProg
        }
    }

    @inline(__always)
    private static func raisedCosine(_ t: Float) -> Float {
        0.5 * (1.0 - cosf(.pi * t))
    }


    private func setupPullInputBlock() {
        pullInputBlock = { [pullStorage] _, time, frameCount, bus, inputDataList in
            // The host has exactly one live slice. A repeated pull is not a cursor advance.
            let frames = pullStorage.frames
            let requested = Int(frameCount)
            guard bus == 0, frames > 0, time.pointee.mFlags.contains(.sampleTimeValid),
                  let offset = Int(exactly: time.pointee.mSampleTime - pullStorage.sampleTime),
                  offset >= 0, offset <= frames, requested <= frames - offset else {
                return pullStorage.reject()
            }

            let buffers = UnsafeMutableAudioBufferListPointer(inputDataList)
            guard buffers.count == 1 || buffers.count == 2 else { return pullStorage.reject() }
            let bytes = UInt32(requested * MemoryLayout<Float>.stride)
            let left = pullStorage.left.advanced(by: offset)
            let right = pullStorage.right.advanced(by: offset)
            if buffers.count == 1 && buffers[0].mNumberChannels == 2 {
                // There is no interleaved backing store to lend.
                guard let data = buffers[0].mData, buffers[0].mDataByteSize >= 2 * bytes,
                      pullStorage.isCopyTarget(data) else { return pullStorage.reject() }
                let dst = data.assumingMemoryBound(to: Float.self)
                for i in 0..<requested {
                    dst[2 * i] = left[i]
                    dst[2 * i + 1] = right[i]
                }
                buffers[0].mDataByteSize = 2 * bytes
                return noErr
            }

            // Preflight both planes before publishing a pointer, changing a size or copying.
            if buffers.count == 2, let a = buffers[0].mData, let b = buffers[1].mData {
                let x = UInt(bitPattern: a), y = UInt(bitPattern: b)
                guard max(x, y) - min(x, y) >= UInt(bytes) else { return pullStorage.reject() }
            }
            for ch in 0..<buffers.count {
                let b = buffers[ch]
                if let dst = b.mData {
                    let source = ch == 0 ? left : right
                    guard b.mNumberChannels == 1, b.mDataByteSize >= bytes,
                          dst == UnsafeMutableRawPointer(source) || pullStorage.isCopyTarget(dst) else {
                        return pullStorage.reject()
                    }
                } else if b.mNumberChannels != 1 && !(buffers.count == 2 && b.mNumberChannels == 0) {
                    return pullStorage.reject()
                }
            }
            for ch in 0..<buffers.count {
                let source = ch == 0 ? left : right
                buffers[ch].mNumberChannels = 1
                buffers[ch].mDataByteSize = bytes
                if let dst = buffers[ch].mData {
                    if dst != UnsafeMutableRawPointer(source) {
                        dst.assumingMemoryBound(to: Float.self).update(from: source, count: requested)
                    }
                } else if requested > 0 {
                    buffers[ch].mData = UnsafeMutableRawPointer(source)
                }
            }
            return noErr
        }
    }

    /// A planar right buffer is an independent allocation. Never use left's frame
    /// count to write or zero the right plane until its capacity is established.
    @inline(__always)
    static func outputFrameCount(_ buffers: UnsafeMutableAudioBufferListPointer) -> Int {
        guard buffers.count > 0 else { return 0 }
        let first = buffers[0]
        guard let ptr = first.mData, Int(bitPattern: ptr) % MemoryLayout<Float>.alignment == 0,
              first.mNumberChannels > 0 else { return 0 }
        let stride = Int(first.mNumberChannels) * MemoryLayout<Float>.stride
        guard Int(first.mDataByteSize).isMultiple(of: stride) else { return 0 }
        if first.mNumberChannels == 1 && buffers.count > 1 {
            let right = buffers[1]
            guard right.mNumberChannels == 1, right.mDataByteSize == first.mDataByteSize,
                  let rightPtr = right.mData, Int(bitPattern: rightPtr) % MemoryLayout<Float>.alignment == 0 else { return 0 }
        }
        return Int(first.mDataByteSize) / stride
    }

    /// Drop non-finite values before activity detection, recursive filters and FFT
    /// history. Exclude pathological exponents that can overflow intermediate products.
    @inline(__always) private static func sourcePCM(_ x: Float) -> Float {
        abs(x) <= 1e12 ? x : 0
    }

    /// Reads 12 discrete Atmos 7.1.4 channels (L, R, C, LFE, Ls, Rs, Rls, Rrs, Vhl, Vhr, Ltr, Rtr)
    /// directly at native 0 dBFS from the 16-channel Process Tap, and returns `true` if ANY
    /// multichannel channel (`Ch 2..11`) exceeds `-96 dBFS`.
    @inline(__always)
    private func readDiscrete12Input(from buffers: UnsafeMutableAudioBufferListPointer, frameCount: Int) -> Bool {
        let thresh = Self.multichannelDetectThreshold
        var peakMC: Float = 0.0

        if tapLayout.planes == 1 {
            let buf = buffers[tapLayout.offset]
            if buf.mNumberChannels >= 8, let data = buf.mData {
                let channels = Int(buf.mNumberChannels)
                let hasHeights = (channels >= 12)
                let src = data.assumingMemoryBound(to: Float.self)
                var base = 0
                for frame in 0..<frameCount {
                    let c0 = Self.sourcePCM(src[base])
                    let c1 = Self.sourcePCM(src[base + 1])
                    let c2 = Self.sourcePCM(src[base + 2])
                    let c3 = Self.sourcePCM(src[base + 3])
                    let c4 = Self.sourcePCM(src[base + 4])
                    let c5 = Self.sourcePCM(src[base + 5])
                    let c6 = Self.sourcePCM(src[base + 6])
                    let c7 = Self.sourcePCM(src[base + 7])
                    let c8: Float = hasHeights ? Self.sourcePCM(src[base + 8]) : 0
                    let c9: Float = hasHeights ? Self.sourcePCM(src[base + 9]) : 0
                    let c10: Float = hasHeights ? Self.sourcePCM(src[base + 10]) : 0
                    let c11: Float = hasHeights ? Self.sourcePCM(src[base + 11]) : 0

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
                return peakMC > thresh
            }
        }

        if tapLayout.planes >= 12 {
            let startIdx = tapLayout.offset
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
                    let c0 = Self.sourcePCM(p0[frame])
                    let c1 = Self.sourcePCM(p1[frame])
                    let c2 = Self.sourcePCM(p2[frame])
                    let c3 = Self.sourcePCM(p3[frame])
                    let c4 = Self.sourcePCM(p4[frame])
                    let c5 = Self.sourcePCM(p5[frame])
                    let c6 = Self.sourcePCM(p6[frame])
                    let c7 = Self.sourcePCM(p7[frame])
                    let c8 = Self.sourcePCM(p8[frame])
                    let c9 = Self.sourcePCM(p9[frame])
                    let c10 = Self.sourcePCM(p10[frame])
                    let c11 = Self.sourcePCM(p11[frame])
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

    /// Use exactly the planes whose lengths were checked for this callback.
    @inline(__always)
    private func readStereoInput(from buffers: UnsafeMutableAudioBufferListPointer, frameCount: Int) {
        let start = tapLayout.offset
        if tapLayout.planes == 2,
           let lData = buffers[start].mData,
           let rData = buffers[start + 1].mData
        {
            let srcL = lData.assumingMemoryBound(to: Float.self)
            let srcR = rData.assumingMemoryBound(to: Float.self)
            for i in 0..<frameCount {
                inLeft[i] = Self.sourcePCM(srcL[i])
                inRight[i] = Self.sourcePCM(srcR[i])
            }
            return
        }

        if let data = buffers[start].mData {
            let channels = Int(buffers[start].mNumberChannels)
            let src = data.assumingMemoryBound(to: Float.self)
            if channels >= 2 {
                var idx = 0
                for frame in 0..<frameCount {
                    inLeft[frame] = Self.sourcePCM(src[idx])
                    inRight[frame] = Self.sourcePCM(src[idx + 1])
                    idx += channels
                }
                return
            } else if channels == 1 {
                for i in 0..<frameCount {
                    inLeft[i] = Self.sourcePCM(src[i]); inRight[i] = inLeft[i]
                }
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
