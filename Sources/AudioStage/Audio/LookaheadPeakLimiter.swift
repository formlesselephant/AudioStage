import Foundation

/// Zero-overshoot, stereo-linked, 2.0 ms lookahead transparent peak limiter (strictly RT-safe:
/// zero heap allocations, zero locks, zero Objective-C dispatch inside `process`).
///
/// Engineering properties:
/// - **Ceiling**: `-1.0 dBFS` (`0.8912509`) leaving 1.0 dB DAC reconstruction inter-sample peak (ISP) headroom.
/// - **Bit-Perfect Transparency**: When stereo peaks remain `<= ceiling` and gain reduction has fully released
///   (`1.0`), delayed samples pass through with zero multiplication (`unityPassThrough`).
/// - **Zero Overshoot**: Uses an exact O(1)-amortized monotonic deque over the `N`-sample lookahead window
///   followed by an `N`-sample moving-average attack smoother paired with an `(N - 1)`-sample audio delay line,
///   guaranteeing `smoothGain <= ceiling / peak` at the exact sample any transient exits the delay line.
/// - **Adaptive Release**: Fast `50 ms` release for isolated transients, smoothly extending up to `180 ms`
///   under sustained limiting to prevent audible pumping.
/// - **Final Backstop**: Stereo-linked correction to the configured sample ceiling for
///   numerical outliers. Only backstop hits set `clipped = true`.
final class LookaheadPeakLimiter: @unchecked Sendable {
    static let lookaheadSeconds: Double = 0.002
    /// `-1.0 dBFS` sample peak, not a true-peak guarantee.
    static let defaultCeilingLinear: Float = 0.8912509
    /// Maximum configurable sample ceiling, not a second limiting stage.
    static let backstopCeilingLinear: Float = 0.9885531
    private static let fastReleaseSeconds: Double = 0.050
    private static let slowReleaseSeconds: Double = 0.180
    private static let sustainTauSeconds: Double = 0.150
    private static let maxWindowCapacity: Int = 1024 // > 2.0 ms @ 384 kHz (768 frames)

    let ceiling: Float
    private(set) var sampleRate: Double = 48_000.0
    private(set) var lookaheadFrames: Int = 96

    // Pre-allocated audio delay line of length `delayLength = max(1, lookaheadFrames - 1)`.
    private let delayL: UnsafeMutablePointer<Float>
    private let delayR: UnsafeMutablePointer<Float>
    private var delayLength: Int = 95
    var latencyFrames: Int { delayLength }
    /// RT reader only. A shared Dry envelope must not be charged to Wet gain.
    var hasReleased: Bool { unityStreak == lookaheadFrames }
    private var delayIndex: Int = 0

    // Pre-allocated monotonic deque for exact O(1) sliding-window minimum gain over `lookaheadFrames`.
    private let dequePos: UnsafeMutablePointer<Int64>
    private let dequeGain: UnsafeMutablePointer<Float>
    private var dequeHead: Int = 0
    private var dequeTail: Int = 0
    private var sampleCounter: Int64 = 0

    // Pre-allocated moving-average buffer of length `lookaheadFrames` for smooth linear attack ramp.
    private let maBuffer: UnsafeMutablePointer<Float>
    private var maIndex: Int = 0
    private var maSum: Double = 96.0
    private var unityStreak: Int = 96

    // Adaptive release & sustain state (Double avoids Float32 ULP stalling near 1.0 at high sample rates).
    private var releaseGain: Double = 1.0
    private var sustainLoad: Double = 0.0
    private var fastReleaseCoeff: Double = 0.000416
    private var slowReleaseCoeff: Double = 0.000116
    private var sustainAlpha: Double = 0.000139

    init(ceiling: Float = LookaheadPeakLimiter.defaultCeilingLinear, sampleRate: Double = 48_000.0) {
        self.ceiling = max(0.1, min(ceiling, Self.backstopCeilingLinear))
        let cap = Self.maxWindowCapacity
        delayL = .allocate(capacity: cap); delayL.initialize(repeating: 0, count: cap)
        delayR = .allocate(capacity: cap); delayR.initialize(repeating: 0, count: cap)
        dequePos = .allocate(capacity: cap); dequePos.initialize(repeating: 0, count: cap)
        dequeGain = .allocate(capacity: cap); dequeGain.initialize(repeating: 1.0, count: cap)
        maBuffer = .allocate(capacity: cap); maBuffer.initialize(repeating: 1.0, count: cap)
        configure(sampleRate: sampleRate)
    }

    deinit {
        let cap = Self.maxWindowCapacity
        delayL.deinitialize(count: cap); delayL.deallocate()
        delayR.deinitialize(count: cap); delayR.deallocate()
        dequePos.deinitialize(count: cap); dequePos.deallocate()
        dequeGain.deinitialize(count: cap); dequeGain.deallocate()
        maBuffer.deinitialize(count: cap); maBuffer.deallocate()
    }

    /// Reconfigures lookahead window and adaptive release constants for a new sample rate (call while stopped/suspended).
    func configure(sampleRate: Double) {
        let sr = max(8_000.0, sampleRate)
        self.sampleRate = sr
        let n = max(4, min(Self.maxWindowCapacity - 1, Int((Self.lookaheadSeconds * sr).rounded())))
        self.lookaheadFrames = n
        self.delayLength = max(1, n - 1)
        self.fastReleaseCoeff = 1.0 - exp(-1.0 / (Self.fastReleaseSeconds * sr))
        self.slowReleaseCoeff = 1.0 - exp(-1.0 / (Self.slowReleaseSeconds * sr))
        self.sustainAlpha = 1.0 - exp(-1.0 / (Self.sustainTauSeconds * sr))
        reset()
    }

    /// Clears delay lines and envelopes (RT-safe: zero allocations, zero locks).
    func reset() {
        let cap = Self.maxWindowCapacity
        delayL.update(repeating: 0, count: cap)
        delayR.update(repeating: 0, count: cap)
        maBuffer.update(repeating: 1.0, count: cap)
        delayIndex = 0
        dequeHead = 0
        dequeTail = 0
        sampleCounter = 0
        maIndex = 0
        maSum = Double(lookaheadFrames)
        unityStreak = lookaheadFrames
        releaseGain = 1.0
        sustainLoad = 0.0
    }

    /// Processes a single stereo sample pair through the 2.0 ms lookahead stereo-linked limiter.
    /// Updates `minGainApplied` (minimum linear gain applied in this callback) and `clipped` (backstop hit).
    @inline(__always)
    func processSample(
        inLeft: Float,
        inRight: Float,
        outLeft: inout Float,
        outRight: inout Float,
        minGainApplied: inout Float,
        clipped: inout Bool
    ) {
        let safeL = inLeft.isFinite ? inLeft : 0.0
        let safeR = inRight.isFinite ? inRight : 0.0
        let pk = max(abs(safeL), abs(safeR))
        let targetGain: Float = (pk > ceiling) ? (ceiling / pk) : 1.0

        // 1. Update monotonic increasing deque (front always holds minimum targetGain over last `lookaheadFrames`).
        let cap = Self.maxWindowCapacity
        let now = sampleCounter
        sampleCounter &+= 1
        let minValidPos = now - Int64(lookaheadFrames) + 1

        while dequeHead != dequeTail && dequePos[dequeHead] < minValidPos {
            dequeHead += 1
            if dequeHead == cap { dequeHead = 0 }
        }
        while dequeHead != dequeTail {
            let lastIdx = (dequeTail == 0) ? (cap - 1) : (dequeTail - 1)
            if dequeGain[lastIdx] >= targetGain {
                dequeTail = lastIdx
            } else {
                break
            }
        }
        dequePos[dequeTail] = now
        dequeGain[dequeTail] = targetGain
        dequeTail += 1
        if dequeTail == cap { dequeTail = 0 }

        let windowMinGain = Double(dequeGain[dequeHead])

        // 2. Adaptive release envelope (instant attack to windowMinGain, 50..180 ms adaptive release).
        if windowMinGain <= releaseGain {
            releaseGain = windowMinGain
        } else {
            let loadFactor = min(1.0, sustainLoad * 4.0)
            let relCoeff = fastReleaseCoeff + (slowReleaseCoeff - fastReleaseCoeff) * loadFactor
            releaseGain += relCoeff * (windowMinGain - releaseGain)
            if releaseGain > 0.99995 && windowMinGain >= 1.0 {
                releaseGain = 1.0
            }
        }

        let heldGainD = min(windowMinGain, releaseGain)
        sustainLoad += sustainAlpha * ((1.0 - heldGainD) - sustainLoad)
        if sustainLoad < 1e-6 && heldGainD >= 1.0 {
            sustainLoad = 0.0
        }
        let heldGain = Float(heldGainD)

        // 3. Exact N-sample moving average smoother (guarantees smooth 2.0 ms linear attack with zero overshoot).
        let n = lookaheadFrames
        let oldMA = maBuffer[maIndex]
        maBuffer[maIndex] = heldGain
        maIndex += 1
        if maIndex == n { maIndex = 0 }

        let smoothGain: Float
        if heldGain >= 1.0 {
            if unityStreak < n {
                unityStreak += 1
            }
            if unityStreak >= n {
                maSum = Double(n)
                smoothGain = 1.0
            } else {
                maSum += Double(heldGain) - Double(oldMA)
                smoothGain = min(1.0, Float(maSum / Double(n)))
            }
        } else {
            unityStreak = 0
            maSum += Double(heldGain) - Double(oldMA)
            let avg = Float(maSum / Double(n))
            smoothGain = max(0.0, min(1.0, avg))
        }

        // 4. Read delayed stereo sample (aligned exactly with end of lookahead ramp) and write incoming sample.
        let delayedL = delayL[delayIndex]
        let delayedR = delayR[delayIndex]
        delayL[delayIndex] = safeL
        delayR[delayIndex] = safeR
        delayIndex += 1
        if delayIndex == delayLength { delayIndex = 0 }

        // 5. Apply stereo-linked gain (bit-perfect bypass when smoothGain == 1.0).
        var yL: Float
        var yR: Float
        if smoothGain == 1.0 {
            yL = delayedL
            yR = delayedR
        } else {
            yL = delayedL * smoothGain
            yR = delayedR * smoothGain
            if smoothGain < minGainApplied {
                minGainApplied = smoothGain
            }
        }

        // 6. Extreme finite spikes can lose precision in the moving sum. Correct only
        // outliers beyond Float rounding noise, preserving the channel ratio.
        let outPk = max(abs(yL), abs(yR))
        if outPk > ceiling + 1e-6 {
            clipped = true
            let backstopScale = ceiling / outPk
            yL *= backstopScale
            yR *= backstopScale
        }

        outLeft = yL
        outRight = yR
    }
}
