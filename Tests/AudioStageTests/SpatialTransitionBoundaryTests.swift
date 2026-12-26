import Foundation
import Testing
@testable import AudioStage

@Suite(.serialized)
struct SpatialTransitionBoundaryTests {
    private typealias PCM = [[Float]]
    private let warmFrames = 16384

    // Direct fronts, shared center, distinct side and rear weights, optional reflection.
    private func engine(_ rate: Double, mode: UInt8, center: Bool = false, channels: Int = 14,
                        active: UInt16 = 0x7f, delay: Int = 0, echo: Int = 0) throws -> MIMOConvolverEngine {
        let format = try #require(BRIRChannelFormat(channelCount: channels))
        let preset = BRIRPreset(filename: "unit", displayName: "Unit", url: URL(string: "memory:unit")!,
            channelCount: channels, format: format, sourceSampleRate: rate, durationSeconds: Double(echo + 1) / rate)
        let taps: [Float] = [1,0, 0,1, 0.25,0.25, 0.5,0, 0,0.5, 0.75,0, 0,0.75]
        let enabled = (0..<11).map { active & (1 << $0) != 0 }
        var ir = PCM(repeating: [], count: 22)
        for i in taps.indices where enabled[i / 2] {
            ir[i] = [Float](repeating: 0, count: echo + 1)
            ir[i][0] = taps[i]
            if echo > 0 { ir[i][echo] = taps[i] * 0.5 }
        }
        let room = PreparedBRIR(preset: preset, sampleRate: rate, roomTail: .full,
            autoLevelApplied: false, appliedAutoGainDB: 0, directPeakDelaySamples: 0,
            format: format, speakerIRs: ir, activeSpeakers: enabled, maxIRLength: echo + 1)
        let e = try #require(MIMOConvolverEngine(prepared: room, maxFrames: 8192))
        e.configureSchedulingDelay(delay)
        _ = render(e, mode, [Float](repeating: 0, count: warmFrames), center: center)
        return e
    }

    private func render(_ e: MIMOConvolverEngine, _ mode: UInt8, _ x: [Float], mono: Bool = false,
                        center: Bool = false, sizes: [Int] = [8192]) -> PCM {
        var pcm: PCM = [[], []]
        var start = 0, block = 0
        while start < x.count {
            let n = min(sizes[block % sizes.count], x.count - start)
            let left = Array(x[start..<(start + n)])
            let right = mono ? left : left.map { -$0 }
            var l = [Float](repeating: .nan, count: n), r = l
            e.renderStereo(inLeft: left, inRight: right, frames: n, modeRaw: mode,
                wideEnvelopment: false, centerFocus: center, destLeft: &l, destRight: &r, measureSpeakers: true)
            pcm[0] += l; pcm[1] += r
            start += n; block += 1
        }
        return pcm
    }

    private func check(_ actual: PCM, _ expected: PCM, _ name: String, tolerance: Float = 2e-6) {
        for ear in 0...1 {
            let a = actual[ear], b = expected[ear]
            guard a.count == b.count else {
                Issue.record("\(name) ear=\(ear) length \(a.count) vs \(b.count)")
                continue
            }
            if let i = a.indices.first(where: { !(abs(a[$0] - b[$0]) <= tolerance) }) {
                Issue.record("\(name) ear=\(ear) first mismatch at \(i): \(a[i]) vs \(b[i])")
            }
        }
    }

    // Independent scalar reference: anti-phase isolates Side, mono isolates Center.
    // Index the full high-band history, not a circular buffer or an FFT partition.
    private func reference(_ x: [Float], side: Float, rear: Float, mono: Bool = false,
                           rate: Double = 48000, returnAt: Int = .max) -> PCM {
        let pole = exp(-400 * Double.pi / rate)
        let step = 1 - Float(exp(-1.0 / (0.012 * rate)))
        let offsets = [delays(rate, 3, 0), delays(rate, 3, 1)]
        func envelope(_ on: Float, off: Float = 0) -> [Double] {
            var gain = off
            for _ in 0..<warmFrames { gain += (on - gain) * step }
            return x.indices.map { i in
                gain += ((i < returnAt ? off : on) - gain) * step
                if i < returnAt && abs(gain - off) < 1e-5 { gain = off }
                return Double(gain)
            }
        }
        let s = envelope(side), r = envelope(rear)
        let mid = envelope(0.945, off: 1), center = envelope(0.117)
        var low = 0.0, high = [Double](), pcm: PCM = [[], []]
        for (i, sample) in x.enumerated() {
            low += (Double(sample) - low) * (1 - pole)
            high.append(Double(sample) - low)
            for ear in 0...1 {
                if mono {
                    let gain = mid[i] + 0.25 * sqrt(2.0) * center[i]
                    pcm[ear].append(Float(low + high[i] * gain))
                } else {
                    let j = i - offsets[ear][0], k = i - offsets[ear][1]
                    let front = low + high[i] * sqrt(1 - s[i] * s[i] - r[i] * r[i])
                    let sides = j < 0 ? 0 : high[j] * 0.5 * s[i]
                    let rears = k < 0 ? 0 : high[k] * 0.75 * r[i]
                    pcm[ear].append(Float(front + sides + rears) * (ear == 0 ? 1 : -1))
                }
            }
        }
        return pcm
    }

    @Test func nearfieldFadePreservesEveryFrame() throws {
        let x: [Float] = (0..<8192).map { Float(($0 * 17) % 32 * 2 - 31) / 64 }
        let direct = [x, x.map { -$0 }]
        let front = try engine(48000, mode: 1)
        check(render(front, 1, x), direct, "front")
        let mono = try engine(48000, mode: 2)
        check(render(mono, 2, x, mono: true), [x, x], "mono without Center Focus")
        let open = try engine(48000, mode: 2)
        check(render(open, 2, x), reference(x, side: 0, rear: 0.5, returnAt: 0), "open")

        // Known complete pairs, including a missing member on the unused pair.
        let cases: [(Int, UInt16, UInt8, Float, Float, Bool)] = [
            (14, 0x7f, 2, 0, 0.5, false), (14, 0x7f, 3, 0.42, 0.36, false),
            (7, 0x3f, 3, 0.42, 0, false), (22, 0x6f, 3, 0, 0.36, false),
            (14, 0x07, 1, 0, 0, true), (4, 0x03, 3, 0, 0, false)
        ]
        for (channels, mask, mode, side, rear, mono) in cases {
            let expected = reference(x, side: side, rear: rear, mono: mono)
            for (sizes, delay) in [([8192], 0), ([512], 0), ([1, 257, 480, 769], 0), ([311, 513], 113)] {
                let e = try engine(48000, mode: mode, center: mono, channels: channels, active: mask, delay: delay)
                let input = x + [Float](repeating: 0, count: delay)
                let actual = render(e, 1, input, mono: mono, sizes: sizes)
                #expect(e.lastStereoActiveMask == 3) // meter reports the target, not the fading routes
                // Zero delay is the identity; avoid appending to Swift's shared empty storage.
                let shifted = delay == 0 ? expected : expected.map { [Float](repeating: 0, count: delay) + $0 }
                check(actual, shifted, "channels=\(channels) mask=\(mask) mode=\(mode) sizes=\(sizes) delay=\(delay)")
            }
        }
    }

    @Test func lateReflectionSurvivesRouteDeactivation() throws {
        let echo = 2049 // eight full partitions plus one sample
        var x = [Float](repeating: 0, count: 8192)
        x[4800] = 0.5
        let dry = reference(x, side: 0, rear: 0.5)
        var expected = dry
        for ear in 0...1 {
            for i in echo..<x.count { expected[ear][i] += 0.5 * dry[ear][i - echo] }
            let arrival = 4800 + [153, 201][ear] + echo
            #expect(abs(expected[ear][arrival]) > 1e-5)
        }
        for sizes in [[8192], [512], [311, 1, 513]] {
            let e = try engine(48000, mode: 2, echo: echo)
            check(render(e, 1, x, sizes: sizes), expected, "late reflection sizes=\(sizes)")
        }
    }

    private func delays(_ rate: Double, _ mode: UInt8, _ ear: Int) -> [Int] {
        let side = rate == 48000 ? [57, 86] : [115, 172]
        let rear = rate == 48000 ? [153, 201] : [307, 403]
        return mode == 2 ? [rear[ear]] : [side[ear], rear[ear]]
    }

    private func shortReturn(_ rate: Double, _ mode: UInt8, ear: Int, delay: Int, age: Int, idle: Bool) throws {
        // In the idle case the long callback crosses the cutoff; the split callbacks
        // begin the marker on the direct path. Both must retain exactly the same history.
        let count = idle ? (rate == 48000 ? 8192 : 16384) : age
        var x = [Float](repeating: 0, count: count)
        x[count - age] = 0.5
        var y = [Float](repeating: 0, count: 1024)
        y[9] = -0.25
        let name = "rate=\(rate) mode=\(mode) ear=\(ear) d=\(delay) age=\(age) idle=\(idle)"
        let expected = reference(x + y, side: mode == 3 ? 0.42 : 0, rear: mode == 3 ? 0.36 : 0.5,
                                 rate: rate, returnAt: count)
        let whole = try engine(rate, mode: mode)
        let before = render(whole, 1, x)
        let after = render(whole, mode, y)
        check([before[0] + after[0], before[1] + after[1]], expected, name)
        let split = try engine(rate, mode: mode)
        let sizes = idle ? [count / 2 - age, count / 2, 1, age - 1] : [1, age - 1]
        check(render(split, 1, x, sizes: sizes), before, "split before \(name)")
        check(render(split, mode, y, sizes: [61, 513, 127]), after, "split after \(name)")
        let sign: Float = ear == 0 ? 1 : -1
        #expect(sign * after[ear][9 + delay] < -0.002, "fresh \(name)")
        if age <= delay {
            let tap = sign * after[ear][delay - age]
            #expect(tap > (idle ? 0.00005 : 0.04), "tail \(name)")
        } else if !idle {
            #expect(sign * before[ear][count - 1] > 0.04, "prior tap \(name)")
        }
    }

    @Test(arguments: [48000.0, 96000.0], [UInt8(2), UInt8(3)])
    func shortReturnKeepsNaturalTailOnTheInputClock(_ rate: Double, _ mode: UInt8) throws {
        for ear in 0...1 {
            for d in delays(rate, mode, ear) {
                for age in (d - 1)...(d + 1) {
                    try shortReturn(rate, mode, ear: ear, delay: d, age: age, idle: false)
                    try shortReturn(rate, mode, ear: ear, delay: d, age: age, idle: true)
                }
            }
        }
    }

    @Test func dormantDelaysCannotReplayMarkers() throws {
        for rate: Double in [48000, 96000] {
            for mode: UInt8 in [2, 3] {
                let quiet = [Float](repeating: 0, count: 1024)
                let gap = [Float](repeating: 0, count: 20493)
                for probe in ["blank", "reset", "fresh", "expired"] {
                    let name = "rate=\(rate) mode=\(mode) \(probe)"
                    let e = try engine(rate, mode: mode)
                    var x = [Float](repeating: 0, count: rate == 48000 ? 8192 : 16384)
                    if probe == "expired" || probe == "reset" { x[x.count - 1] = 0.5 }
                    let sent = render(e, 1, x)
                    check(sent, [x, x.map { -$0 }], "sent \(name)")
                    check(render(e, 1, gap, sizes: [512, 301, 1024]), [gap, gap], "gap \(name)", tolerance: 1e-6)
                    if probe == "reset" { e.resetState() }
                    var y = quiet
                    if probe == "fresh" { y[0] = -0.25 }
                    let pcm = render(e, mode, y, sizes: [127, 513, 257])
                    if probe == "fresh" {
                        for ear in 0...1 {
                            let sign: Float = ear == 0 ? 1 : -1
                            #expect(sign * pcm[ear][0] < -0.24)
                            for d in delays(rate, mode, ear) {
                                #expect(sign * pcm[ear][d] < -0.002, "\(name) ear=\(ear) d=\(d)")
                                #expect(abs(pcm[ear][d - 1]) < 0.001)
                            }
                        }
                    } else {
                        check(pcm, [quiet, quiet], name, tolerance: 1e-6)
                    }
                }
            }
        }
    }
}
