import Foundation
import Testing
@testable import AudioStage

/// Synthetic IRs only. Levels are measured on the engines' own output.
@Suite("LFE calibration") struct LFECalibrationTests {
    private static let delay = 64
    private static let length = 16_384
    private static let preset = BRIRPreset(filename: "synthetic.wav", displayName: "Synthetic",
        url: URL(fileURLWithPath: "/dev/null"), channelCount: 14, format: .hesuvi14ch,
        sourceSampleRate: 48_000, durationSeconds: 0.34)

    private static func delta(_ amplitude: Float = 0.5) -> [Float] {
        var x = [Float](repeating: 0, count: length)
        x[delay] = amplitude
        return x
    }

    private static func biquad(_ x: [Float], _ b: [Double], _ a: [Double]) -> [Float] {
        var z1 = 0.0, z2 = 0.0
        return x.map {
            let v = Double($0), y = b[0] * v + z1
            z1 = b[1] * v - a[1] * y + z2
            z2 = b[2] * v - a[2] * y
            return Float(y)
        }
    }

    /// Low shelf of about +10 dB below 100 Hz: the input plus twice its low-passed copy.
    private static func raisedBass(_ x: [Float]) -> [Float] {
        let p = LFEChannel.LowPass(sampleRate: 48_000)
        return zip(x, biquad(x, [p.b0, p.b1, p.b2], [1, p.a1, p.a2])).map { $0 + 2 * $1 }
    }

    private static func dipAt50(_ x: [Float]) -> [Float] {
        let w = 2 * Double.pi * 50 / 48_000, alpha = sin(w) / (2 * 4.0)
        let a0 = 1 + alpha
        return biquad(x, [1 / a0, -2 * cos(w) / a0, 1 / a0], [1, -2 * cos(w) / a0, (1 - alpha) / a0])
    }

    /// Front L/R/C with the same response in the near ear (L, R) or both ears (C).
    private static func prepare(_ ir: [Float], rate: Double = 48_000, autoLevel: Bool) throws -> PreparedBRIR {
        let zero = [Float](repeating: 0, count: ir.count)
        var raw = [[Float]](repeating: zero, count: 22)
        raw[0] = ir
        raw[3] = ir
        raw[4] = ir
        raw[5] = ir
        return try BRIRLibrary.prepareDecodedChannels(raw, preset: preset, format: .atmos714_22ch,
            sourceSampleRate: 48_000, targetSampleRate: rate, roomTail: .full, autoLevel: autoLevel, usage: nil)
    }

    private static func impulseResponse(_ engine: MIMOConvolverEngine, channel: Int) -> ([Float], [Float]) {
        engine.resetState()
        var left = [Float](), right = [Float]()
        let n = 512
        let z = [Float](repeating: 0, count: n)
        for block in 0..<96 {
            var x = z
            if block == 0 { x[0] = 1 }
            var l = z, r = z
            engine.renderAtmos714(chL: channel == 0 ? x : z, chR: channel == 1 ? x : z, chC: channel == 2 ? x : z,
                chLFE: channel == 3 ? x : z,
                chLs: z, chRs: z, chLb: z, chRb: z, chTfl: z, chTfr: z, chTrl: z, chTrr: z,
                frames: n, destLeft: &l, destRight: &r)
            left += l
            right += r
        }
        return (left, right)
    }

    /// Mean of both ears over 40-80 Hz, equal weight per octave.
    private static func bandPower(_ y: ([Float], [Float]), rate: Double) -> Double {
        var sum = 0.0
        for i in 0..<16 {
            let w = 2 * Double.pi * 40 * pow(2, (Double(i) + 0.5) / 16) / rate
            for ear in [y.0, y.1] {
                var re = 0.0, im = 0.0
                for (n, v) in ear.enumerated() where v != 0 {
                    re += Double(v) * cos(w * Double(n))
                    im -= Double(v) * sin(w * Double(n))
                }
                sum += re * re + im * im
            }
        }
        return sum / 32
    }

    private static func lfeOverFrontDB(_ prepared: PreparedBRIR) throws -> Double {
        let engine = try #require(MIMOConvolverEngine(prepared: prepared))
        let lfe = bandPower(impulseResponse(engine, channel: 3), rate: prepared.sampleRate)
        // The mean over L, R and C per ear, taken from the IRs the engine convolves.
        var front = 0.0
        for speaker in 0..<3 {
            front += bandPower((prepared.speakerIRs[speaker * 2], prepared.speakerIRs[speaker * 2 + 1]),
                               rate: prepared.sampleRate)
        }
        return 10 * log10(lfe / (front / 3))
    }

    @Test func lfeIsTenDecibelsAboveTheFrontSpeakers() throws {
        let rooms: [(String, [Float])] = [("flat", Self.delta()), ("raised", Self.raisedBass(Self.delta(0.25))),
                                          ("dip", Self.dipAt50(Self.delta()))]
        for (name, ir) in rooms {
            let db = try Self.lfeOverFrontDB(try Self.prepare(ir, autoLevel: false))
            #expect(abs(db - 10) < 1, "\(name) \(db)")
        }
    }

    @Test func autoLevelAndSampleRateKeepTheRatio() throws {
        for rate in [44_100.0, 48_000, 96_000] {
            for autoLevel in [false, true] {
                let prepared = try Self.prepare(Self.delta(0.6), rate: rate, autoLevel: autoLevel)
                #expect(prepared.autoLevelApplied == autoLevel)
                let db = try Self.lfeOverFrontDB(prepared)
                #expect(abs(db - 10) < 0.5, "\(rate) \(autoLevel) \(db)")
            }
        }
    }

    @Test func polarityFollowsTheFrontSpeakers() throws {
        let normal = try Self.prepare(Self.delta(0.5), autoLevel: false)
        #expect(normal.lfeGain > 0)
        var irs = normal.speakerIRs
        for i in 0..<6 { irs[i] = irs[i].map { -$0 } }
        let gain = LFEChannel.gain(speakerIRs: irs, activeSpeakers: normal.activeSpeakers,
                                   sampleRate: 48_000, delaySamples: normal.directPeakDelaySamples)
        #expect(abs(gain + normal.lfeGain) < 1e-4)
    }

    @Test func gainIsClampedAndFallsBack() {
        func gain(_ ir: [Float], _ active: [Bool]) -> Float {
            var irs = [[Float]](repeating: [], count: 22)
            irs[0] = ir
            irs[3] = ir
            return LFEChannel.gain(speakerIRs: irs, activeSpeakers: active, sampleRate: 48_000, delaySamples: Self.delay)
        }
        let front = (0..<11).map { $0 < 2 }
        #expect(abs(abs(gain(Self.delta(10), front)) - Float(pow(10, 8.0 / 20))) < 1e-4)
        #expect(abs(abs(gain(Self.delta(0.001), front)) - Float(pow(10, -6.0 / 20))) < 1e-4)
        #expect(gain(Self.delta(1e-7), front) == LFEChannel.fallbackGain)
        #expect(gain(Self.delta(.nan), front) == LFEChannel.fallbackGain)
        #expect(gain(Self.delta(1), [Bool](repeating: false, count: 11)) == LFEChannel.fallbackGain)
    }

    @Test func builtInLFEIsTenDecibelsAboveItsCentre() throws {
        for rate in [48_000.0, 96_000] {
            let engine = try Discrete71HRTFEngine(sampleRate: rate)
            let db = 10 * log10(Self.bandPower(Self.impulseResponse(engine, channel: 3), rate: rate)
                / Self.bandPower(Self.impulseResponse(engine, channel: 2), rate: rate))
            #expect(abs(db - 10) < 0.5, "\(rate) \(db)")
        }
    }

    /// Pink-weighted power of L plus R into one ear, 150 Hz - 6 kHz, mean of both ears.
    private static func frontLevelDB(rate: Double, _ render: (_ channel: Int) -> ([Float], [Float])) -> Double {
        let responses = [render(0), render(1)]
        var sum = 0.0
        let count = 96
        for i in 0..<count {
            let w = 2 * Double.pi * 150 * pow(40, (Double(i) + 0.5) / Double(count)) / rate
            for response in responses {
                for ear in [response.0, response.1] {
                    var re = 0.0, im = 0.0
                    for (n, v) in ear.enumerated() where v != 0 {
                        re += Double(v) * cos(w * Double(n))
                        im -= Double(v) * sin(w * Double(n))
                    }
                    sum += 0.5 * (re * re + im * im)
                }
            }
        }
        return 10 * log10(sum / Double(count))
    }

    private static func impulseResponse(_ engine: Discrete71HRTFEngine, channel: Int) -> ([Float], [Float]) {
        engine.resetState()
        var left = [Float](), right = [Float]()
        let n = 512
        let z = [Float](repeating: 0, count: n)
        for block in 0..<48 {
            var x = z
            if block == 0 { x[0] = 1 }
            var l = z, r = z
            engine.render(chL: channel == 0 ? x : z, chR: channel == 1 ? x : z, chC: channel == 2 ? x : z,
                chLFE: channel == 3 ? x : z, chLs: z, chRs: z, chLb: z, chRb: z,
                chTfl: z, chTfr: z, chTrl: z, chTrr: z, frames: n, destLeft: &l, destRight: &r)
            left += l
            right += r
        }
        return (left, right)
    }

    @Test func builtInMatchesANormalisedRoom() throws {
        for rate in [44_100.0, 48_000, 96_000] {
            let engine = try Discrete71HRTFEngine(sampleRate: rate)
            let builtIn = Self.frontLevelDB(rate: rate) { Self.impulseResponse(engine, channel: $0) }
            let room = try #require(MIMOConvolverEngine(
                prepared: try Self.prepare(Self.delta(0.8), rate: rate, autoLevel: true)))
            let level = Self.frontLevelDB(rate: rate) { Self.impulseResponse(room, channel: $0) }
            #expect(abs(builtIn - level) < 0.3, "\(rate) \(builtIn) \(level)")
            #expect(abs(builtIn + 3.5) < 0.3, "\(rate) \(builtIn)")
        }
    }

    @Test func builtInTrimIsAboutMinusTwoAndAHalfDecibels() throws {
        for rate in [44_100.0, 48_000, 96_000] {
            let db = 20 * log10(Double(try Discrete71HRTFEngine(sampleRate: rate).outputTrim))
            #expect(abs(db + 2.47) < 0.1, "\(rate) \(db)")
        }
    }

    @Test func stereoOutputDoesNotDependOnLFEGain() throws {
        var prepared = try Self.prepare(Self.delta(), autoLevel: true)
        func render(_ gain: Float) throws -> [Float] {
            prepared.lfeGain = gain
            let engine = try #require(MIMOConvolverEngine(prepared: prepared))
            let n = 512
            let left = (0..<n).map { 0.4 * sinf(Float($0) * 0.01) }
            let right = (0..<n).map { 0.3 * sinf(Float($0) * 0.037) }
            var output = [Float]()
            let bus = SurroundBus(rate: prepared.sampleRate, capacity: n)
            for _ in 0..<8 {
                var l = [Float](repeating: 0, count: n), r = l
                engine.renderStereo(inLeft: left, inRight: right, frames: n,
                    modeRaw: SpatialMode.surround714.rawIndex,
                    bus: bus.prepare(left, right, count: n, enabled: true, focused: true), centerFocus: true,
                    destLeft: &l, destRight: &r)
                output += l + r
            }
            return output
        }
        let small = try render(0.5), large = try render(-2.5)
        #expect(small == large)
        #expect(small.contains { $0 != 0 })
    }

    /// Match Dry Level and the Gain Delta readout must not react to how much LFE a track has.
    @Test func levelMatchCountsTheLFEOnBothSides() throws {
        func delta(lfe: Float) throws -> Float {
            let r = BypassHistoryTests.Rig(atmos: true, rate: 48_000)
            r.rt.setDiscreteAtmosMode(active: true, builtInEngine: try Discrete71HRTFEngine(sampleRate: 48_000))
            r.rt.configureSchedule(fixedFrames: 512)
            r.rt.isTelemetryEnabled = true
            r.rt.gate.open()
            for i in 0..<512 {      // Whole periods per block: 937.5 Hz and 93.75 Hz.
                r.x[16 * i + 2] = 0.05 * sinf(2 * .pi * 10 * Float(i) / 512)
                r.x[16 * i + 3] = lfe * sinf(2 * .pi * Float(i) / 512)
            }
            r.run(700)
            return try #require(r.rt.readTelemetrySnapshot().gainDeltaDB)
        }
        let without = try delta(lfe: 0), with = try delta(lfe: 0.1)
        #expect(abs(without + 2.5) < 0.2, "\(without)")
        #expect(abs(with - without) < 0.5, "\(with) \(without)")
    }

    /// Built-in stereo: 2.5 dB down like the rooms, untouched with Spatial Off, no step between the two.
    @Test func builtInStereoIsTrimmedOnlyWhileSpatial() throws {
        let r = BypassHistoryTests.Rig(rate: 48_000)
        r.rt.configureSchedule(fixedFrames: 512)
        for i in 0..<512 {
            r.x[2 * i] = 0.2 * sinf(2 * .pi * 4 * Float(i) / 512)
            r.x[2 * i + 1] = r.x[2 * i]
        }
        r.rt.gate.open()
        r.run(60)
        #expect(abs(20 * log10f(r.run(4) / 0.2) + 2.5) < 0.1)
        r.rt.spatialMode = .off
        r.run(20)
        r.run()
        // The final limiter delays by its lookahead; the tone repeats in every block.
        let delay = r.rt.readTelemetrySnapshot().limiterLookaheadFrames
        #expect((0..<512).allSatisfy { r.y[2 * $0] == r.x[2 * (($0 - delay + 512) % 512)] })
        // Across the change the envelope of a steady tone only moves between the two levels.
        r.rt.spatialMode = .nearfield
        var last: Float = 0.2
        for _ in 0..<12 {
            let peak = r.run()
            #expect(peak <= last + 1e-4)
            last = peak
        }
        #expect(abs(20 * log10f(last / 0.2) + 2.5) < 0.1)
    }
}
