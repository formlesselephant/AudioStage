import Accelerate
import Foundation

// MARK: - Minimal Pre-allocated RT-Safe Primitives for Clean Constant-Power BRIR Stereo Steering

private struct BRIRShortDelay {
    private let buffer: UnsafeMutablePointer<Float>
    private let capacity: Int
    private var writeIndex: Int = 0
    private var priming = 0
    private var delaySamples: Int = 0

    init(capacity: Int) {
        self.capacity = max(2, capacity)
        self.buffer = .allocate(capacity: self.capacity)
        self.buffer.initialize(repeating: 0, count: self.capacity)
    }

    func deallocate() {
        buffer.deinitialize(count: capacity)
        buffer.deallocate()
    }

    mutating func configure(delaySamples: Int) {
        self.delaySamples = max(0, min(delaySamples, capacity - 1))
        reset()
    }

    mutating func reset() {
        writeIndex = 0
        priming = delaySamples
    }

    @inline(__always)
    mutating func process(_ x: Float) -> Float {
        if delaySamples == 0 { return x }
        buffer[writeIndex] = x
        var readIndex = writeIndex - delaySamples
        if readIndex < 0 { readIndex += capacity }
        let out = priming > 0 ? 0 : buffer[readIndex]
        if priming > 0 { priming -= 1 }
        writeIndex += 1
        if writeIndex >= capacity { writeIndex = 0 }
        return out
    }
}

private struct BRIROnePoleLP {
    private var alpha: Float = 0.0
    private var oneMinusAlpha: Float = 1.0
    private var state: Float = 0.0

    mutating func configure(cutoffHz: Double, sampleRate: Double) {
        let a = Float(exp(-2.0 * .pi * cutoffHz / max(8_000.0, sampleRate)))
        alpha = a
        oneMinusAlpha = 1.0 - a
        state = 0.0
    }

    mutating func reset() {
        state = 0.0
    }

    @inline(__always)
    mutating func process(_ x: Float) -> Float {
        let safeX = x.isFinite ? x : 0.0
        let y = oneMinusAlpha * safeX + alpha * state
        state = (abs(y) >= 1e-20) ? y : 0.0
        return y.isFinite ? y : 0.0
    }
}

/// 100% native Apple Accelerate (`vDSP_DFT_zrop`) Zero-Latency MIMO Uniformly Partitioned
/// Overlap-Save (UPOLS) Convolver supporting 4ch / 7ch / 14ch / 22ch custom & open-source BRIRs.
///
/// Key engineering properties:
/// - No extra buffering for aligned multiples of the partition size with an empty FIFO.
///   Other frame counts use one declared start delay and a causal partial-block fallback.
/// - **Shared Frequency-Domain Delay Line (FDL)**: computes only `K_active` forward FFTs + `2` inverse FFTs
///   and automatically skips inactive speakers once their reverb tail decays to zero.
/// - **Strictly RT-safe**: zero heap allocations, zero locks, zero Objective-C dispatch, and zero logging inside render.
/// - **Pure Standard-Layout BRIR Virtual Room**:
///   - Stereo/Music mode (`renderStereo`):
///     - `Nearfield`: untouched `[L, R]` straight into BRIR Front `FL, FR` (2 active FFTs, zero coloration).
///     - `Surround 4.0 / 6.0`: complementary `200 Hz` bass-locked crossover (all bass/kick stays 100% in `FL/FR`)
///       + **Constant-Power Mid/Side Steering** (`gFront² + gSide² + gRear² == 1.0`, zero loudness jump, zero
///       artificial Schroeder all-pass / long delay smear!) feeding the BRIR's native standard 7.1 `Ls/Rs/Rls/Rrs`.
///   - Atmos 7.1.4 mode (`renderAtmos714`):
///     - Feeds discrete 11 speakers (`L, R, C, Ls, Rs, Rls, Rrs, Vhl, Vhr, Ltr, Rtr`) directly into BRIR
///       (automatically folding heights cleanly when using a 7ch/14ch BRIR, or ITU downmixing for 4ch BRIR)
///       + 120 Hz Butterworth LPF `LFE` summed directly to both ears before adjustable Atmos Gain.
final class MIMOConvolverEngine: @unchecked Sendable {
    static let speakerCount = 11

    private static let maxRearDelayCap = 2048 // > 5 ms @ 384 kHz
    private static let maxLFEDelayCap = 12_288 // > 30 ms @ 384 kHz (covers untrimmed BRIR pre-delays)
    private static let bassCrossoverHz: Double = 200.0
    private static let gainSmoothTauSeconds: Double = 0.012
    private static let lfeCutoffHz: Double = 120.0
    private static let lfeScale: Float = 0.70710678

    let preset: BRIRPreset
    let sampleRate: Double
    let roomTail: BRIRRoomTail
    let autoLevelApplied: Bool
    let format: BRIRChannelFormat
    let blockSize: Int
    let fftSize: Int
    let halfFFT: Int
    let numPartitions: Int
    let maxFrames: Int

    private let activeSpeakers: [Bool]
    private let fdlDecayCountdown: UnsafeMutablePointer<Int>

    private let dftFwd: vDSP_DFT_Setup
    private let dftInv: vDSP_DFT_Setup

    // Pre-allocated UPOLS Overlap-Save buffers
    private let prevInputs: [UnsafeMutablePointer<Float>]
    private let timeBuf: UnsafeMutablePointer<Float>
    private let scratchInRe: UnsafeMutablePointer<Float>
    private let scratchInIm: UnsafeMutablePointer<Float>
    private let scratchOutRe: UnsafeMutablePointer<Float>
    private let scratchOutIm: UnsafeMutablePointer<Float>
    private let accLeftRe: UnsafeMutablePointer<Float>
    private let accLeftIm: UnsafeMutablePointer<Float>
    private let accRightRe: UnsafeMutablePointer<Float>
    private let accRightIm: UnsafeMutablePointer<Float>

    // Shared Frequency-Domain Delay Line: [speaker * numPartitions + slot] * halfFFT
    private let fdlRe: UnsafeMutablePointer<Float>
    private let fdlIm: UnsafeMutablePointer<Float>
    private var fdlHead: Int = 0

    // Pre-transformed IR spectra: [(ear * 11 + speaker) * numPartitions + part] * halfFFT
    private let irRe: UnsafeMutablePointer<Float>
    private let irIm: UnsafeMutablePointer<Float>

    // Pre-allocated speaker input scratch buffers
    private let speakerBufs: [UnsafeMutablePointer<Float>]
    private let zeroBuf: UnsafeMutablePointer<Float>

    // Pre-allocated FIFO fallback for odd/non-multiple callback frame counts
    private let fifoIn: [UnsafeMutablePointer<Float>]
    private let fifoOutL: UnsafeMutablePointer<Float>
    private let fifoOutR: UnsafeMutablePointer<Float>
    private let fifoBlockOutL: UnsafeMutablePointer<Float>
    private let fifoBlockOutR: UnsafeMutablePointer<Float>
    private var fifoInCount: Int = 0
    private var fifoOutRead: Int = 0
    private var fifoOutAvailable: Int = 0
    private var fifoSpeakerMask: UInt16 = 0
    private var previewedFrames = 0
    // Includes this speaker's current head. An idle speaker must not regain
    // access to old spectra just because other speakers have been advancing.
    private let readablePartitions: UnsafeMutablePointer<Int>
    private let directDelay: Int
    private(set) var schedulingDelay = 0

    // Clean Constant-Power Stereo -> BRIR Surround & Center Focus Steering DSP (zero Schroeder all-pass / long artificial reverb!)
    private var bassCrossL = BRIROnePoleLP()
    private var bassCrossR = BRIROnePoleLP()
    private var sideDelayL = BRIRShortDelay(capacity: maxRearDelayCap)
    private var sideDelayR = BRIRShortDelay(capacity: maxRearDelayCap)
    private var rearDelayL = BRIRShortDelay(capacity: maxRearDelayCap)
    private var rearDelayR = BRIRShortDelay(capacity: maxRearDelayCap)
    private var gainSmoothCoeff: Float = 0.0017
    private var currentSideGain: Float = 0.0
    private var currentRearGain: Float = 0.0
    private var currentFrontMidGain: Float = 1.0
    private var currentCenterGain: Float = 0.0

    // 120 Hz 2nd-order Butterworth LPF + direct-peak time alignment for discrete Atmos LFE channel
    private var lfeDelay: BRIRShortDelay
    private var lfeB0: Float = 0.0
    private var lfeB1: Float = 0.0
    private var lfeB2: Float = 0.0
    private var lfeA1: Float = 0.0
    private var lfeA2: Float = 0.0
    private var lfeZ1: Float = 0.0
    private var lfeZ2: Float = 0.0
    private(set) var lastFilteredLFERMS: Float = 0.0
    /// Virtual speaker RMS (L, R, C, Ls, Rs, Lb, Rb) & active mask (bits 0..6) updated only when `measureSpeakers` is true.
    private(set) var lastStereoSpeakerRMS: (Float, Float, Float, Float, Float, Float, Float) = (0, 0, 0, 0, 0, 0, 0)
    private(set) var lastStereoActiveMask: UInt8 = 0b0000_0011

    init?(prepared: PreparedBRIR, maxFrames: Int = RealtimeRenderEngine.maxFrames) {
        let block = PartitionSchedule.partition(rate: prepared.sampleRate)
        let fft = block * 2
        let half = block

        guard let fwd = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(fft), .FORWARD) else { return nil }
        guard let inv = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(fft), .INVERSE) else {
            vDSP_DFT_DestroySetup(fwd)
            return nil
        }

        self.preset = prepared.preset
        self.sampleRate = prepared.sampleRate
        self.roomTail = prepared.roomTail
        self.autoLevelApplied = prepared.autoLevelApplied
        self.format = prepared.format
        self.blockSize = block
        // Leave a full partition of headroom beyond the acoustic direct arrival.
        directDelay = min(max(0, prepared.directPeakDelaySamples), max(0, prepared.maxIRLength - 1))
        lfeDelay = BRIRShortDelay(capacity: max(Self.maxLFEDelayCap, directDelay + block))
        self.fftSize = fft
        self.halfFFT = half
        self.numPartitions = max(1, (prepared.maxIRLength + block - 1) / block)
        self.maxFrames = maxFrames
        self.activeSpeakers = prepared.activeSpeakers
        fdlDecayCountdown = .allocate(capacity: Self.speakerCount)
        fdlDecayCountdown.initialize(repeating: 0, count: Self.speakerCount)
        readablePartitions = .allocate(capacity: Self.speakerCount)
        readablePartitions.initialize(repeating: 1, count: Self.speakerCount)
        self.dftFwd = fwd
        self.dftInv = inv

        self.prevInputs = (0..<Self.speakerCount).map { _ in
            let p = UnsafeMutablePointer<Float>.allocate(capacity: block)
            p.initialize(repeating: 0, count: block)
            return p
        }

        self.timeBuf = .allocate(capacity: fft); timeBuf.initialize(repeating: 0, count: fft)
        self.scratchInRe = .allocate(capacity: half); scratchInRe.initialize(repeating: 0, count: half)
        self.scratchInIm = .allocate(capacity: half); scratchInIm.initialize(repeating: 0, count: half)
        self.scratchOutRe = .allocate(capacity: half); scratchOutRe.initialize(repeating: 0, count: half)
        self.scratchOutIm = .allocate(capacity: half); scratchOutIm.initialize(repeating: 0, count: half)
        self.accLeftRe = .allocate(capacity: half); accLeftRe.initialize(repeating: 0, count: half)
        self.accLeftIm = .allocate(capacity: half); accLeftIm.initialize(repeating: 0, count: half)
        self.accRightRe = .allocate(capacity: half); accRightRe.initialize(repeating: 0, count: half)
        self.accRightIm = .allocate(capacity: half); accRightIm.initialize(repeating: 0, count: half)

        let fdlTotal = Self.speakerCount * numPartitions * half
        self.fdlRe = .allocate(capacity: fdlTotal); fdlRe.initialize(repeating: 0, count: fdlTotal)
        self.fdlIm = .allocate(capacity: fdlTotal); fdlIm.initialize(repeating: 0, count: fdlTotal)

        let irTotal = 2 * Self.speakerCount * numPartitions * half
        self.irRe = .allocate(capacity: irTotal); irRe.initialize(repeating: 0, count: irTotal)
        self.irIm = .allocate(capacity: irTotal); irIm.initialize(repeating: 0, count: irTotal)

        self.speakerBufs = (0..<Self.speakerCount).map { _ in
            let p = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
            p.initialize(repeating: 0, count: maxFrames)
            return p
        }
        // Inactive speakers still feed a full FFT partition while their tails decay.
        self.zeroBuf = .allocate(capacity: block); zeroBuf.initialize(repeating: 0, count: block)

        self.fifoIn = (0..<Self.speakerCount).map { _ in
            let p = UnsafeMutablePointer<Float>.allocate(capacity: block)
            p.initialize(repeating: 0, count: block)
            return p
        }
        let fifoOutCap = block * 2
        self.fifoOutL = .allocate(capacity: fifoOutCap); fifoOutL.initialize(repeating: 0, count: fifoOutCap)
        self.fifoOutR = .allocate(capacity: fifoOutCap); fifoOutR.initialize(repeating: 0, count: fifoOutCap)
        self.fifoBlockOutL = .allocate(capacity: block); fifoBlockOutL.initialize(repeating: 0, count: block)
        self.fifoBlockOutR = .allocate(capacity: block); fifoBlockOutR.initialize(repeating: 0, count: block)

        precomputeIRSpectra(prepared: prepared)
        configureDSP(sampleRate: prepared.sampleRate, lfeDelaySamples: directDelay)
    }

    deinit {
        vDSP_DFT_DestroySetup(dftFwd)
        vDSP_DFT_DestroySetup(dftInv)

        fdlDecayCountdown.deinitialize(count: Self.speakerCount)
        fdlDecayCountdown.deallocate()
        readablePartitions.deinitialize(count: Self.speakerCount)
        readablePartitions.deallocate()
        for p in prevInputs { p.deinitialize(count: blockSize); p.deallocate() }
        timeBuf.deinitialize(count: fftSize); timeBuf.deallocate()
        scratchInRe.deinitialize(count: halfFFT); scratchInRe.deallocate()
        scratchInIm.deinitialize(count: halfFFT); scratchInIm.deallocate()
        scratchOutRe.deinitialize(count: halfFFT); scratchOutRe.deallocate()
        scratchOutIm.deinitialize(count: halfFFT); scratchOutIm.deallocate()
        accLeftRe.deinitialize(count: halfFFT); accLeftRe.deallocate()
        accLeftIm.deinitialize(count: halfFFT); accLeftIm.deallocate()
        accRightRe.deinitialize(count: halfFFT); accRightRe.deallocate()
        accRightIm.deinitialize(count: halfFFT); accRightIm.deallocate()

        let fdlTotal = Self.speakerCount * numPartitions * halfFFT
        fdlRe.deinitialize(count: fdlTotal); fdlRe.deallocate()
        fdlIm.deinitialize(count: fdlTotal); fdlIm.deallocate()

        let irTotal = 2 * Self.speakerCount * numPartitions * halfFFT
        irRe.deinitialize(count: irTotal); irRe.deallocate()
        irIm.deinitialize(count: irTotal); irIm.deallocate()

        for p in speakerBufs { p.deinitialize(count: maxFrames); p.deallocate() }
        zeroBuf.deinitialize(count: blockSize); zeroBuf.deallocate()

        for p in fifoIn { p.deinitialize(count: blockSize); p.deallocate() }
        fifoOutL.deinitialize(count: blockSize * 2); fifoOutL.deallocate()
        fifoOutR.deinitialize(count: blockSize * 2); fifoOutR.deallocate()
        fifoBlockOutL.deinitialize(count: blockSize); fifoBlockOutL.deallocate()
        fifoBlockOutR.deinitialize(count: blockSize); fifoBlockOutR.deallocate()

        sideDelayL.deallocate()
        sideDelayR.deallocate()
        rearDelayL.deallocate()
        rearDelayR.deallocate()
        lfeDelay.deallocate()
    }

    /// Resets convolution delay lines and filter states (RT-safe: zero allocations, zero locks).
    /// A nominal-rate tolerance must not accidentally cross a partition threshold.
    func matchesTimeline(rate: Double) -> Bool {
        abs(sampleRate - rate) < 0.5 && blockSize == PartitionSchedule.partition(rate: rate)
    }

    /// Control plane only: unpublished candidate or drained graph. Never retime a live FDL.
    func configureSchedulingDelay(_ frames: Int) {
        precondition((0..<blockSize).contains(frames))
        guard schedulingDelay != frames else { return }
        schedulingDelay = frames
        lfeDelay.configure(delaySamples: directDelay + frames)
        resetState()
    }

    private var partitionEpoch: UInt64 = 0

    /// A gap invalidates the whole history, even at an exact FFT boundary.
    /// An empty FIFO says nothing about delayed energy in FDL, filters or LFE.
    func enterPartitionEpoch(_ epoch: UInt64) {
        guard partitionEpoch != epoch else { return }
        partitionEpoch = epoch
        resetState()
    }

    func resetState() {
        for p in prevInputs { p.update(repeating: 0, count: blockSize) }
        readablePartitions.update(repeating: 1, count: Self.speakerCount)
        fdlHead = 0
        fifoSpeakerMask = 0
        for k in 0..<Self.speakerCount {
            fdlDecayCountdown[k] = 0
        }
        fifoInCount = 0
        fifoOutRead = 0
        fifoOutAvailable = schedulingDelay
        previewedFrames = 0
        // All inactive input slices are explicitly written, so only the declared
        // startup prefix can be read before being overwritten.
        fifoOutL.update(repeating: 0, count: schedulingDelay)
        fifoOutR.update(repeating: 0, count: schedulingDelay)

        bassCrossL.reset()
        bassCrossR.reset()
        sideDelayL.reset()
        sideDelayR.reset()
        rearDelayL.reset()
        rearDelayR.reset()
        currentSideGain = 0.0
        currentRearGain = 0.0
        currentFrontMidGain = 1.0
        currentCenterGain = 0.0
        lfeDelay.reset()
        lfeZ1 = 0.0
        lfeZ2 = 0.0
        lastFilteredLFERMS = 0.0
        lastStereoSpeakerRMS = (0, 0, 0, 0, 0, 0, 0)
        lastStereoActiveMask = 0b0000_0011
    }

    // MARK: - Real-Time Stereo / Music Unified Virtual Room Render

    /// Renders Stereo/Music audio through the loaded BRIR virtual room (0 allocations, 0 locks):
    /// - `modeRaw == 1` (`Nearfield`): feeds `[L, R]` into BRIR Front `L, R` (2 active FFTs, or 3 with `centerFocus`).
    /// - `modeRaw == 2` (`Surround 4.0`): locks `< 200 Hz` in Front `L, R`, constant-power steers high-band `Side` to `Rls, Rrs`.
    /// - `modeRaw == 3` (`Surround 6.0`): locks `< 200 Hz` in Front `L, R`, constant-power steers high-band `Side` to `Ls, Rs, Rls, Rrs`.
    /// - Center Focus redirects part of high-pass Mid to the BRIR's 0° speaker.
    ///   The complementary low-pass component stays in FL/FR.
    func renderStereo(
        inLeft: UnsafePointer<Float>,
        inRight: UnsafePointer<Float>,
        frames: Int,
        modeRaw: UInt8,
        wideEnvelopment: Bool,
        centerFocus: Bool = false,
        destLeft: UnsafeMutablePointer<Float>,
        destRight: UnsafeMutablePointer<Float>,
        measureSpeakers: Bool = false
    ) {
        let count = min(frames, maxFrames)
        guard count > 0 else { return }

        let allowSurround = format.hasSurroundChannels
        // Never draw Side energy from the front for a missing or one-sided pair.
        let sides = activeSpeakers[3] && activeSpeakers[4]
        let rears = activeSpeakers[5] && activeSpeakers[6]
        let allowCenter = format.hasCenterChannel && activeSpeakers[2]
        let targetSideGain: Float
        let targetRearGain: Float

        if !allowSurround || modeRaw <= 1 {
            targetSideGain = 0.0
            targetRearGain = 0.0
        } else if modeRaw == 3 {
            // Surround 6.0: gFrontSide = sqrt(1 - gSide^2 - gRear^2) -> exact 0.000 dB constant-power conservation!
            targetSideGain = sides ? (wideEnvelopment ? 0.52 : 0.42) : 0
            targetRearGain = rears ? (wideEnvelopment ? 0.48 : 0.36) : 0
        } else {
            // Surround 4.0: gFrontSide = sqrt(1 - gRear^2) -> exact 0.000 dB constant-power conservation!
            targetSideGain = 0.0
            targetRearGain = rears ? (wideEnvelopment ? 0.65 : 0.50) : 0
        }

        // 25% from Off (1, 0) toward the legacy (0.780, 0.468) matrix.
        // Restore front Mid as Center recedes; the single-speaker √2 factor is applied below.
        let useCenter = allowCenter && centerFocus && modeRaw >= 1
        let targetFrontMidGain: Float = useCenter ? 0.945 : 1.0
        let targetCenterGain: Float = useCenter ? 0.117 : 0.0

        // A route fading to zero can still carry an audible prefix. Decide coverage
        // at callback entry, not from the final gain after writing the buffers.
        let feedSides = targetSideGain > 0 || currentSideGain > 0
        let feedRears = targetRearGain > 0 || currentRearGain > 0
        let feedCenter = targetCenterGain > 0 || currentCenterGain > 0
        let needSteeringOrCenter = feedSides || feedRears || feedCenter ||
            (allowCenter && abs(currentFrontMidGain - 1.0) > 1e-5)

        var activeMask: UInt16 = 0b0000_0000_011 // FL (bit 0) and FR (bit 1)

        if !needSteeringOrCenter {
            // Pure 2.0 Nearfield monitoring (2 active FFTs only).
            // Keep the crossover and short delays on the same input clock as the
            // steering path. No delayed output is mixed while the pair is off.
            for frame in 0..<count {
                let l = inLeft[frame], r = inRight[frame]
                let lowL = bassCrossL.process(l), lowR = bassCrossR.process(r)
                if sides || rears {
                    let side = 0.5 * ((l - lowL) - (r - lowR))
                    if sides {
                        _ = sideDelayL.process(side)
                        _ = sideDelayR.process(-side)
                    }
                    if rears {
                        _ = rearDelayL.process(side)
                        _ = rearDelayR.process(-side)
                    }
                }
            }
            speakerBufs[0].update(from: inLeft, count: count)
            speakerBufs[1].update(from: inRight, count: count)
        } else {
            let gCoeff = gainSmoothCoeff
            var sGain = currentSideGain
            var rGain = currentRearGain
            var fmGain = currentFrontMidGain
            var cGain = currentCenterGain
            let flBuf = speakerBufs[0]
            let frBuf = speakerBufs[1]
            let cBuf = speakerBufs[2]
            let lsBuf = speakerBufs[3]
            let rsBuf = speakerBufs[4]
            let rlsBuf = speakerBufs[5]
            let rrsBuf = speakerBufs[6]
            let invSqrt2Scale: Float = 1.41421356

            for frame in 0..<count {
                sGain += gCoeff * (targetSideGain - sGain)
                rGain += gCoeff * (targetRearGain - rGain)
                fmGain += gCoeff * (targetFrontMidGain - fmGain)
                cGain += gCoeff * (targetCenterGain - cGain)
                if abs(sGain) < 1e-5 && targetSideGain == 0.0 { sGain = 0.0 }
                if abs(rGain) < 1e-5 && targetRearGain == 0.0 { rGain = 0.0 }
                if abs(cGain) < 1e-5 && targetCenterGain == 0.0 { cGain = 0.0 }
                if abs(fmGain - 1.0) < 1e-5 && targetFrontMidGain == 1.0 { fmGain = 1.0 }

                let l = inLeft[frame]
                let r = inRight[frame]

                // Exact complementary 200 Hz split (`low + high == x`):
                // Low frequencies (< 200 Hz) stay 100% locked in Front FL/FR for razor-tight kick & bass!
                let lowL = bassCrossL.process(l)
                let lowR = bassCrossR.process(r)
                let highL = l - lowL
                let highR = r - lowR

                let mid = 0.5 * (highL + highR)
                let side = 0.5 * (highL - highR)
                let frontSideGain = sqrtf(max(0.0, 1.0 - sGain * sGain - rGain * rGain))

                flBuf[frame] = lowL + mid * fmGain + side * frontSideGain
                frBuf[frame] = lowR + mid * fmGain - side * frontSideGain
                cBuf[frame] = mid * invSqrt2Scale * cGain

                lsBuf[frame] = sideDelayL.process(side) * sGain
                rsBuf[frame] = sideDelayR.process(-side) * sGain

                rlsBuf[frame] = rearDelayL.process(side) * rGain
                rrsBuf[frame] = rearDelayR.process(-side) * rGain
            }

            currentSideGain = sGain
            currentRearGain = rGain
            currentFrontMidGain = fmGain
            currentCenterGain = cGain

            if feedCenter { activeMask |= (1 << 2) }
            if feedSides { activeMask |= (1 << 3) | (1 << 4) }
            if feedRears { activeMask |= (1 << 5) | (1 << 6) }
        }

        if measureSpeakers {
            var targetMask: UInt8 = 0b0000_0011 // L, R
            if useCenter { targetMask |= (1 << 2) } // C
            if targetSideGain > 0 { targetMask |= (1 << 3) | (1 << 4) } // Ls, Rs
            if targetRearGain > 0 { targetMask |= (1 << 5) | (1 << 6) } // Lb, Rb
            lastStereoActiveMask = targetMask

            let invCount = 1.0 / Float(count)
            @inline(__always)
            func rmsOf(_ idx: Int) -> Float {
                guard (activeMask & (1 << idx)) != 0 else { return 0.0 }
                let buf = speakerBufs[idx]
                var sumSq: Float = 0.0
                for i in 0..<count {
                    let v = buf[i]
                    sumSq += v * v
                }
                return sqrtf(sumSq * invCount)
            }
            lastStereoSpeakerRMS = (
                rmsOf(0), rmsOf(1), rmsOf(2),
                rmsOf(3), rmsOf(4), rmsOf(5), rmsOf(6)
            )
        }

        convolveActiveSpeakers(
            frames: count,
            activeMask: activeMask,
            destLeft: destLeft,
            destRight: destRight
        )
    }

    // MARK: - Real-Time Discrete Atmos 7.1.4 Render

    /// Renders 12 discrete Atmos 7.1.4 channels through the loaded BRIR (0 allocations, 0 locks).
    func renderAtmos714(
        chL: UnsafePointer<Float>,
        chR: UnsafePointer<Float>,
        chC: UnsafePointer<Float>,
        chLFE: UnsafePointer<Float>,
        chLs: UnsafePointer<Float>,
        chRs: UnsafePointer<Float>,
        chLb: UnsafePointer<Float>,
        chRb: UnsafePointer<Float>,
        chTfl: UnsafePointer<Float>,
        chTfr: UnsafePointer<Float>,
        chTrl: UnsafePointer<Float>,
        chTrr: UnsafePointer<Float>,
        frames: Int,
        destLeft: UnsafeMutablePointer<Float>,
        destRight: UnsafeMutablePointer<Float>,
        measureLFE: Bool = false
    ) {
        let count = min(frames, maxFrames)
        guard count > 0 else { return }

        var activeMask: UInt16 = 0

        switch format {
        case .atmos714_22ch:
            speakerBufs[0].update(from: chL, count: count)
            speakerBufs[1].update(from: chR, count: count)
            speakerBufs[2].update(from: chC, count: count)
            speakerBufs[3].update(from: chLs, count: count)
            speakerBufs[4].update(from: chRs, count: count)
            speakerBufs[5].update(from: chLb, count: count)
            speakerBufs[6].update(from: chRb, count: count)
            speakerBufs[7].update(from: chTfl, count: count)
            speakerBufs[8].update(from: chTfr, count: count)
            speakerBufs[9].update(from: chTrl, count: count)
            speakerBufs[10].update(from: chTrr, count: count)
            activeMask = 0b111_1111_1111

        case .hesuvi14ch, .hesuvi7ch:
            // Fold 4 height channels smoothly into the 7.1 horizontal bed (-3 dB energy-preserving).
            let bL = speakerBufs[0], bR = speakerBufs[1], bC = speakerBufs[2]
            let bLs = speakerBufs[3], bRs = speakerBufs[4], bLb = speakerBufs[5], bRb = speakerBufs[6]
            let hFront: Float = 0.5
            let hRear: Float = 0.70710678
            for i in 0..<count {
                let tfl = chTfl[i]
                let tfr = chTfr[i]
                bL[i] = chL[i] + tfl * hFront
                bR[i] = chR[i] + tfr * hFront
                bC[i] = chC[i]
                bLs[i] = chLs[i] + tfl * hFront
                bRs[i] = chRs[i] + tfr * hFront
                bLb[i] = chLb[i] + chTrl[i] * hRear
                bRb[i] = chRb[i] + chTrr[i] * hRear
            }
            activeMask = 0b000_0111_1111

        case .stereo4ch:
            let bL = speakerBufs[0], bR = speakerBufs[1]
            let k707: Float = 0.70710678
            let k500: Float = 0.5
            for i in 0..<count {
                bL[i] = chL[i] + (chC[i] + chLs[i] + chLb[i]) * k707 + (chTfl[i] + chTrl[i]) * k500
                bR[i] = chR[i] + (chC[i] + chRs[i] + chRb[i]) * k707 + (chTfr[i] + chTrr[i]) * k500
            }
            activeMask = 0b000_0000_0011
        }

        convolveActiveSpeakers(
            frames: count,
            activeMask: activeMask,
            destLeft: destLeft,
            destRight: destRight
        )

        // Add 120 Hz Butterworth low-passed LFE (time-aligned to Front L/R direct peak) at unity;
        // user-adjustable Atmos Gain (-6..+4 dB) is applied smoothly in `RealtimeRenderEngine`.
        let b0 = lfeB0, b1 = lfeB1, b2 = lfeB2, a1 = lfeA1, a2 = lfeA2
        let lfeGain = Self.lfeScale
        var z1 = lfeZ1
        var z2 = lfeZ2

        if measureLFE {
            var lfeSq: Float = 0.0
            for i in 0..<count {
                let lfe = chLFE[i]
                let lfeFiltered = b0 * lfe + z1
                z1 = b1 * lfe - a1 * lfeFiltered + z2
                z2 = b2 * lfe - a2 * lfeFiltered
                lfeSq += lfeFiltered * lfeFiltered

                let lfeAligned = lfeDelay.process(lfeFiltered)
                let lfeAdd = lfeAligned * lfeGain
                destLeft[i] += lfeAdd
                destRight[i] += lfeAdd
            }
            lastFilteredLFERMS = sqrtf(lfeSq / Float(count))
        } else {
            for i in 0..<count {
                let lfe = chLFE[i]
                let lfeFiltered = b0 * lfe + z1
                z1 = b1 * lfe - a1 * lfeFiltered + z2
                z2 = b2 * lfe - a2 * lfeFiltered

                let lfeAligned = lfeDelay.process(lfeFiltered)
                let lfeAdd = lfeAligned * lfeGain
                destLeft[i] += lfeAdd
                destRight[i] += lfeAdd
            }
        }

        lfeZ1 = (abs(z1) >= 1e-20) ? z1 : 0.0
        lfeZ2 = (abs(z2) >= 1e-20) ? z2 : 0.0
    }

    // MARK: - Core Zero-Latency UPOLS Partitioned Convolver

    @inline(__always)
    private func convolveActiveSpeakers(
        frames: Int,
        activeMask: UInt16,
        destLeft: UnsafeMutablePointer<Float>,
        destRight: UnsafeMutablePointer<Float>
    ) {
        if fifoInCount == 0 && fifoOutAvailable == 0 && (frames % blockSize == 0) {
            var offset = 0
            while offset < frames {
                processExactBlock(
                    sampleOffset: offset,
                    useFIFOInputs: false,
                    activeMask: activeMask,
                    outL: destLeft.advanced(by: offset),
                    outR: destRight.advanced(by: offset)
                )
                offset += blockSize
            }
            return
        }

        let fifoOutCap = blockSize * 2
        var produced = 0
        var consumed = 0

        while consumed < frames {
            fifoSpeakerMask |= activeMask
            let space = blockSize - fifoInCount
            let toCopy = min(space, frames - consumed)
            for k in 0..<Self.speakerCount where activeSpeakers[k] {
                if (activeMask & (1 << k)) != 0 {
                    fifoIn[k].advanced(by: fifoInCount).update(
                        from: speakerBufs[k].advanced(by: consumed),
                        count: toCopy
                    )
                } else {
                    // A later slice can activate this speaker in the same partition.
                    fifoIn[k].advanced(by: fifoInCount).update(repeating: 0, count: toCopy)
                }
            }
            fifoInCount += toCopy
            consumed += toCopy

            if fifoInCount == blockSize {
                let blockMask = fifoSpeakerMask
                fifoSpeakerMask = 0
                processExactBlock(
                    sampleOffset: 0,
                    useFIFOInputs: true,
                    activeMask: blockMask,
                    outL: fifoBlockOutL,
                    outR: fifoBlockOutR
                )
                fifoInCount = 0

                let writePos = (fifoOutRead + fifoOutAvailable) % fifoOutCap
                let firstChunk = min(blockSize, fifoOutCap - writePos)
                fifoOutL.advanced(by: writePos).update(from: fifoBlockOutL, count: firstChunk)
                fifoOutR.advanced(by: writePos).update(from: fifoBlockOutR, count: firstChunk)
                if firstChunk < blockSize {
                    let rem = blockSize - firstChunk
                    fifoOutL.update(from: fifoBlockOutL.advanced(by: firstChunk), count: rem)
                    fifoOutR.update(from: fifoBlockOutR.advanced(by: firstChunk), count: rem)
                }
                fifoOutAvailable += blockSize
                // A preview is only made after draining the queue. Skip the prefix
                // already delivered when committing that same partition exactly once.
                if previewedFrames > 0 {
                    fifoOutRead = (fifoOutRead + previewedFrames) % fifoOutCap
                    fifoOutAvailable -= previewedFrames
                    previewedFrames = 0
                }
            }

            while fifoOutAvailable > 0 && produced < frames {
                let toPop = min(fifoOutAvailable, frames - produced, fifoOutCap - fifoOutRead)
                destLeft.advanced(by: produced).update(from: fifoOutL.advanced(by: fifoOutRead), count: toPop)
                destRight.advanced(by: produced).update(from: fifoOutR.advanced(by: fifoOutRead), count: toPop)
                fifoOutRead = (fifoOutRead + toPop) % fifoOutCap
                fifoOutAvailable -= toPop
                produced += toPop
            }
        }

        if produced < frames {
            // At callback end: queued - previewed = schedulingDelay - fifoInCount.
            // Unexpected sizes may exhaust the declared delay. Future input cannot
            // affect the causal prefix; preview it without advancing overlap or FDL.
            let need = frames - produced
            assert(previewedFrames + need <= fifoInCount)
            for k in 0..<Self.speakerCount where activeSpeakers[k] {
                fifoIn[k].advanced(by: fifoInCount).update(repeating: 0, count: blockSize - fifoInCount)
            }
            processExactBlock(sampleOffset: 0, useFIFOInputs: true, activeMask: fifoSpeakerMask,
                              outL: fifoBlockOutL, outR: fifoBlockOutR, commit: false)
            destLeft.advanced(by: produced).update(from: fifoBlockOutL.advanced(by: previewedFrames), count: need)
            destRight.advanced(by: produced).update(from: fifoBlockOutR.advanced(by: previewedFrames), count: need)
            previewedFrames += need
        }
    }

    private func processExactBlock(
        sampleOffset: Int,
        useFIFOInputs: Bool,
        activeMask: UInt16,
        outL: UnsafeMutablePointer<Float>,
        outR: UnsafeMutablePointer<Float>,
        commit: Bool = true
    ) {
        let len = vDSP_Length(halfFFT)

        for k in 0..<Self.speakerCount {
            guard activeSpeakers[k] else { continue }
            let isFed = (activeMask & (1 << k)) != 0
            if isFed {
                fdlDecayCountdown[k] = numPartitions + 1
            } else if fdlDecayCountdown[k] <= 0 {
                continue
            }

            let srcPtr: UnsafePointer<Float> = isFed
                ? UnsafePointer(useFIFOInputs ? fifoIn[k] : speakerBufs[k].advanced(by: sampleOffset))
                : UnsafePointer(zeroBuf)

            timeBuf.update(from: prevInputs[k], count: blockSize)
            timeBuf.advanced(by: blockSize).update(from: srcPtr, count: blockSize)
            if commit { prevInputs[k].update(from: srcPtr, count: blockSize) }

            timeBuf.withMemoryRebound(to: DSPComplex.self, capacity: halfFFT) { cPtr in
                var split = DSPSplitComplex(realp: scratchInRe, imagp: scratchInIm)
                vDSP_ctoz(cPtr, 2, &split, 1, len)
            }

            let fdlOffset = (k * numPartitions + fdlHead) * halfFFT
            vDSP_DFT_Execute(
                dftFwd,
                scratchInRe,
                scratchInIm,
                fdlRe.advanced(by: fdlOffset),
                fdlIm.advanced(by: fdlOffset)
            )
        }

        accLeftRe.update(repeating: 0, count: halfFFT)
        accLeftIm.update(repeating: 0, count: halfFFT)
        accRightRe.update(repeating: 0, count: halfFFT)
        accRightIm.update(repeating: 0, count: halfFFT)

        var dcL: Float = 0, nyqL: Float = 0
        var dcR: Float = 0, nyqR: Float = 0

        for k in 0..<Self.speakerCount {
            guard activeSpeakers[k], fdlDecayCountdown[k] > 0 else { continue }

            let fdlBaseK = k * numPartitions
            let irBaseL = (0 * Self.speakerCount + k) * numPartitions
            let irBaseR = (1 * Self.speakerCount + k) * numPartitions

            for p in 0..<readablePartitions[k] {
                var slot = fdlHead - p
                if slot < 0 { slot += numPartitions }

                let xOff = (fdlBaseK + slot) * halfFFT
                let hLOff = (irBaseL + p) * halfFFT
                let hROff = (irBaseR + p) * halfFFT

                let xRePtr = fdlRe.advanced(by: xOff)
                let xImPtr = fdlIm.advanced(by: xOff)
                let hLRePtr = irRe.advanced(by: hLOff)
                let hLImPtr = irIm.advanced(by: hLOff)
                let hRRePtr = irRe.advanced(by: hROff)
                let hRImPtr = irIm.advanced(by: hROff)

                dcL += xRePtr[0] * hLRePtr[0]
                nyqL += xImPtr[0] * hLImPtr[0]
                dcR += xRePtr[0] * hRRePtr[0]
                nyqR += xImPtr[0] * hRImPtr[0]

                var xSplit = DSPSplitComplex(realp: xRePtr, imagp: xImPtr)
                var hLSplit = DSPSplitComplex(realp: hLRePtr, imagp: hLImPtr)
                var hRSplit = DSPSplitComplex(realp: hRRePtr, imagp: hRImPtr)
                var accLSplit = DSPSplitComplex(realp: accLeftRe, imagp: accLeftIm)
                var accRSplit = DSPSplitComplex(realp: accRightRe, imagp: accRightIm)

                vDSP_zvma(&xSplit, 1, &hLSplit, 1, &accLSplit, 1, &accLSplit, 1, len)
                vDSP_zvma(&xSplit, 1, &hRSplit, 1, &accRSplit, 1, &accRSplit, 1, len)
            }

            if commit {
                if readablePartitions[k] < numPartitions { readablePartitions[k] += 1 }
                if (activeMask & (1 << k)) == 0 {
                    fdlDecayCountdown[k] -= 1
                    if fdlDecayCountdown[k] == 0 { readablePartitions[k] = 1 }
                }
            }
        }

        accLeftRe[0] = dcL
        accLeftIm[0] = nyqL
        accRightRe[0] = dcR
        accRightIm[0] = nyqR

        vDSP_DFT_Execute(dftInv, accLeftRe, accLeftIm, scratchOutRe, scratchOutIm)
        timeBuf.withMemoryRebound(to: DSPComplex.self, capacity: halfFFT) { cPtr in
            var split = DSPSplitComplex(realp: scratchOutRe, imagp: scratchOutIm)
            vDSP_ztoc(&split, 1, cPtr, 2, len)
        }
        outL.update(from: timeBuf.advanced(by: blockSize), count: blockSize)

        vDSP_DFT_Execute(dftInv, accRightRe, accRightIm, scratchOutRe, scratchOutIm)
        timeBuf.withMemoryRebound(to: DSPComplex.self, capacity: halfFFT) { cPtr in
            var split = DSPSplitComplex(realp: scratchOutRe, imagp: scratchOutIm)
            vDSP_ztoc(&split, 1, cPtr, 2, len)
        }
        outR.update(from: timeBuf.advanced(by: blockSize), count: blockSize)

        guard commit else { return }
        fdlHead += 1
        if fdlHead >= numPartitions { fdlHead = 0 }
    }

    // MARK: - Precomputation & DSP Setup

    private func precomputeIRSpectra(prepared: PreparedBRIR) {
        var scale = Float(1.0 / (4.0 * Double(fftSize)))
        let len = vDSP_Length(halfFFT)

        for speaker in 0..<Self.speakerCount {
            guard activeSpeakers[speaker] else { continue }
            for ear in 0..<2 {
                let ir = prepared.speakerIRs[speaker * 2 + ear]
                for part in 0..<numPartitions {
                    timeBuf.update(repeating: 0, count: fftSize)
                    let start = part * blockSize
                    let end = min(ir.count, start + blockSize)
                    if start < end {
                        for i in 0..<(end - start) {
                            timeBuf[i] = ir[start + i]
                        }
                    }

                    timeBuf.withMemoryRebound(to: DSPComplex.self, capacity: halfFFT) { cPtr in
                        var split = DSPSplitComplex(realp: scratchInRe, imagp: scratchInIm)
                        vDSP_ctoz(cPtr, 2, &split, 1, len)
                    }

                    let offset = ((ear * Self.speakerCount + speaker) * numPartitions + part) * halfFFT
                    let dstRe = irRe.advanced(by: offset)
                    let dstIm = irIm.advanced(by: offset)
                    vDSP_DFT_Execute(dftFwd, scratchInRe, scratchInIm, dstRe, dstIm)
                    vDSP_vsmul(dstRe, 1, &scale, dstRe, 1, len)
                    vDSP_vsmul(dstIm, 1, &scale, dstIm, 1, len)
                }
            }
        }
    }

    private func configureDSP(sampleRate: Double, lfeDelaySamples: Int) {
        let sr = max(8_000.0, sampleRate)
        gainSmoothCoeff = 1.0 - Float(exp(-1.0 / (Self.gainSmoothTauSeconds * sr)))

        bassCrossL.configure(cutoffHz: Self.bassCrossoverHz, sampleRate: sr)
        bassCrossR.configure(cutoffHz: Self.bassCrossoverHz, sampleRate: sr)
        sideDelayL.configure(delaySamples: Int(sr * 0.0012))
        sideDelayR.configure(delaySamples: Int(sr * 0.0018))
        rearDelayL.configure(delaySamples: Int(sr * 0.0032))
        rearDelayR.configure(delaySamples: Int(sr * 0.0042))
        lfeDelay.configure(delaySamples: lfeDelaySamples)

        // 120 Hz 2nd-order Butterworth LPF for discrete Atmos LFE
        let w0 = 2.0 * .pi * Self.lfeCutoffHz / sr
        let cosw0 = cos(w0)
        let alphaB = sin(w0) / sqrt(2.0)
        let a0 = 1.0 + alphaB
        lfeB0 = Float(((1.0 - cosw0) / 2.0) / a0)
        lfeB1 = Float((1.0 - cosw0) / a0)
        lfeB2 = Float(((1.0 - cosw0) / 2.0) / a0)
        lfeA1 = Float((-2.0 * cosw0) / a0)
        lfeA2 = Float((1.0 - alphaB) / a0)
    }
}
