import Foundation

/// The Atmos LFE: its low-pass, and the level and polarity it is added with.
enum LFEChannel {
    static let cutoffHz: Double = 120.0
    /// Used when no level can be derived from the main speakers.
    static let fallbackGain: Float = 0.70710678
    /// +10 dB in band relative to one main speaker (ITU-R BS.775 Annex 7).
    private static let targetPowerRatio = 10.0
    /// Per-ear power gain that puts the LFE 10 dB above the centre of the Dry mix (0.7071 per ear).
    static let dryPower = 0.5 * targetPowerRatio
    private static let gainRange = pow(10.0, -6.0 / 20.0)...pow(10.0, 8.0 / 20.0)
    private static let levelBand = logSpaced(from: 40.0, to: 80.0, count: 16)
    private static let polarityBand = logSpaced(from: 40.0, to: 100.0, count: 24)

    /// 2nd-order Butterworth low-pass, normalised to `a0 = 1`.
    struct LowPass {
        let b0, b1, b2, a1, a2: Double

        init(sampleRate: Double) {
            let w0 = 2.0 * .pi * LFEChannel.cutoffHz / sampleRate
            let cosw0 = cos(w0)
            let alpha = sin(w0) / sqrt(2.0)
            let a0 = 1.0 + alpha
            b0 = ((1.0 - cosw0) / 2.0) / a0
            b1 = (1.0 - cosw0) / a0
            b2 = ((1.0 - cosw0) / 2.0) / a0
            a1 = (-2.0 * cosw0) / a0
            a2 = (1.0 - alpha) / a0
        }

        func response(_ hz: Double, sampleRate: Double) -> (re: Double, im: Double) {
            let w = 2.0 * .pi * hz / sampleRate
            let nRe = b0 + b1 * cos(w) + b2 * cos(2 * w), nIm = -b1 * sin(w) - b2 * sin(2 * w)
            let dRe = 1.0 + a1 * cos(w) + a2 * cos(2 * w), dIm = -a1 * sin(w) - a2 * sin(2 * w)
            let d = dRe * dRe + dIm * dIm
            return ((nRe * dRe + nIm * dIm) / d, (nIm * dRe - nRe * dIm) / d)
        }
    }

    /// Signed linear gain applied after the low-pass, derived from the prepared front speakers
    /// (`[speaker * 2 + ear]`, L, R, C first). `delaySamples` is the delay the engine gives the LFE.
    static func gain(speakerIRs: [[Float]], activeSpeakers: [Bool], sampleRate: Double, delaySamples: Int) -> Float {
        let front = (0..<3).filter { activeSpeakers[$0] }
        guard !front.isEmpty else { return fallbackGain }

        var reference = 0.0
        for speaker in front {
            for ear in 0..<2 {
                for hz in levelBand {
                    let h = spectrum(speakerIRs[speaker * 2 + ear], hz, sampleRate: sampleRate)
                    reference += h.re * h.re + h.im * h.im
                }
            }
        }
        reference /= Double(front.count * 2 * levelBand.count)
        guard let magnitude = magnitude(referencePower: reference, sampleRate: sampleRate) else { return fallbackGain }

        // Invert only when that clearly adds more bass to what the front speakers play.
        let lowPass = LowPass(sampleRate: sampleRate)
        var normal = 0.0, inverted = 0.0
        for hz in polarityBand {
            let h = lowPass.response(hz, sampleRate: sampleRate)
            let angle = -2.0 * .pi * hz * Double(delaySamples) / sampleRate
            let lfeRe = magnitude * (h.re * cos(angle) - h.im * sin(angle))
            let lfeIm = magnitude * (h.re * sin(angle) + h.im * cos(angle))
            for ear in 0..<2 {
                var re = 0.0, im = 0.0
                for speaker in front {
                    let s = spectrum(speakerIRs[speaker * 2 + ear], hz, sampleRate: sampleRate)
                    re += s.re
                    im += s.im
                }
                normal += (re + lfeRe) * (re + lfeRe) + (im + lfeIm) * (im + lfeIm)
                inverted += (re - lfeRe) * (re - lfeRe) + (im - lfeIm) * (im - lfeIm)
            }
        }
        return Float(inverted >= normal * pow(10.0, 0.1) ? -magnitude : magnitude)
    }

    /// Gain magnitude for a main speaker of the given in-band power per ear; `nil` without a usable reference.
    static func magnitude(referencePower: Double, sampleRate: Double) -> Double? {
        guard referencePower.isFinite, referencePower > 1e-12 else { return nil }
        let lowPass = LowPass(sampleRate: sampleRate)
        let lowPassPower = levelBand.reduce(0.0) {
            let h = lowPass.response($1, sampleRate: sampleRate)
            return $0 + h.re * h.re + h.im * h.im
        } / Double(levelBand.count)
        let gain = sqrt(targetPowerRatio * referencePower / lowPassPower)
        guard gain.isFinite else { return nil }
        return min(max(gain, gainRange.lowerBound), gainRange.upperBound)
    }

    /// Equal weight per octave.
    private static func logSpaced(from low: Double, to high: Double, count: Int) -> [Double] {
        (0..<count).map { low * pow(high / low, (Double($0) + 0.5) / Double(count)) }
    }

    private static func spectrum(_ ir: [Float], _ hz: Double, sampleRate: Double) -> (re: Double, im: Double) {
        let w = 2.0 * .pi * hz / sampleRate
        let c = cos(w), s = sin(w)
        var pRe = 1.0, pIm = 0.0, re = 0.0, im = 0.0
        for sample in ir {
            let x = Double(sample)
            re += x * pRe
            im += x * pIm
            (pRe, pIm) = (pRe * c + pIm * s, pIm * c - pRe * s)
        }
        return (re, im)
    }
}
