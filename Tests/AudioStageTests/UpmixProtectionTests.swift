import Foundation
import Testing
@testable import AudioStage

/// Protections the earlier surround modes had, restated for Surround 7.1.4.
struct UpmixProtectionTests {
    private func room(_ format: BRIRChannelFormat, missing: Set<Int> = [], echo: Int = 0) throws -> MIMOConvolverEngine {
        let n = format == .atmos714_22ch ? 11 : 7
        let preset = BRIRPreset(filename: "t.wav", displayName: "T", url: URL(fileURLWithPath: "/dev/null"),
            channelCount: format == .hesuvi7ch ? 7 : n * 2, format: format, sourceSampleRate: 48000, durationSeconds: 0.1)
        var ir = [[Float]](repeating: [], count: 22)
        for i in 0..<n where !missing.contains(i) {
            for ear in 0...1 {
                ir[i * 2 + ear] = [Float](repeating: 0, count: 1024 + echo)
                ir[i * 2 + ear][echo] = 0.1
            }
        }
        return try #require(MIMOConvolverEngine(prepared: PreparedBRIR(preset: preset, sampleRate: 48000,
            roomTail: .full, autoLevelApplied: false, appliedAutoGainDB: 0, directPeakDelaySamples: 0, format: format,
            speakerIRs: ir, activeSpeakers: (0..<11).map { $0 < n && !missing.contains($0) }, maxIRLength: 1024 + echo)))
    }

    /// Left and right carry different tones, so a lost side or a swap would show.
    private func tone(_ n: Int, _ step: Float) -> [Float] { (0..<n).map { 0.2 * sinf(Float($0) * step) } }

    private func play(_ e: MIMOConvolverEngine, _ bus: SurroundBus, _ l: [Float], _ r: [Float],
                      sizes: [Int], surround: (Int) -> Bool) -> [Float] {
        var out = [Float](), i = 0, b = 0
        while i < l.count {
            // Mode changes land on the same frame for every block size.
            let edge = (i / 4096 + 1) * 4096
            let n = min(sizes[b % sizes.count], l.count - i, edge - i)
            var x = [Float](repeating: .nan, count: n), y = x
            let on = surround(i)
            l.withUnsafeBufferPointer { l in r.withUnsafeBufferPointer { r in
                let shared = bus.prepare(l.baseAddress! + i, r.baseAddress! + i, count: n, enabled: on, focused: true)
                e.renderStereo(inLeft: l.baseAddress! + i, inRight: r.baseAddress! + i, frames: n, modeRaw: on ? 2 : 1,
                               bus: shared, destLeft: &x, destRight: &y)
            } }
            out += x; i += n; b += 1
        }
        return out
    }

    @Test(arguments: [BRIRChannelFormat.hesuvi7ch, .hesuvi14ch, .atmos714_22ch])
    func incompleteRoomPlaysAsNearfield(_ format: BRIRChannelFormat) throws {
        let full = try room(format)
        #expect(full.supportsSurround)
        let l = tone(24576, 0.11), r = tone(24576, 0.17)
        for missing in 2..<(format == .atmos714_22ch ? 11 : 7) {
            let partial = try room(format, missing: [missing])
            #expect(!partial.supportsSurround)
            let a = play(try room(format, missing: [missing]), SurroundBus(rate: 48000), l, r, sizes: [512]) { _ in true }
            let b = play(try room(format, missing: [missing]), SurroundBus(rate: 48000), l, r, sizes: [512]) { _ in false }
            #expect(a == b)
        }
    }

    /// The echo of the last surround sound must still arrive after the layout changed.
    @Test func roomTailSurvivesLeavingSurround() throws {
        let echo = 12289, l = tone(8192, 0.11) + [Float](repeating: 0, count: 24576)
        let r = tone(8192, 0.17) + [Float](repeating: 0, count: 24576)
        func run(_ sizes: [Int], _ stay: Bool) throws -> [Float] {
            play(try room(.atmos714_22ch, echo: echo), SurroundBus(rate: 48000), l, r, sizes: sizes) { stay || $0 < 12288 }
        }
        let stay = try run([512], true)
        for sizes in [[512], [8192], [311, 1, 513], [128]] {
            let left = try run(sizes, false)
            let finite = left.allSatisfy { $0.isFinite }
            #expect(finite)
            let error = zip(left, stay).map { abs($0 - $1) }.max()!
            #expect(error < 2e-6)
        }
        let tail = stay[(echo + 1024)..<(echo + 8192)].map { abs($0) }.max()!
        let end = stay[24576...].map { abs($0) }.max()!
        // The direct sound of the same room is the yardstick: the echo is the only tap.
        let direct = play(try room(.atmos714_22ch), SurroundBus(rate: 48000), l, r, sizes: [512]) { _ in true }
        let level = direct[1024..<8192].map { abs($0) }.max()!
        print("TAIL", tail, level)
        #expect(level > 0.01 && abs(tail - level) < 1e-5)
        #expect(end < 1e-5)
    }

    @Test func changingLayoutIsIndependentOfBlockSize() throws {
        let l = tone(49152, 0.11), r = tone(49152, 0.17)
        func run(_ sizes: [Int]) throws -> [Float] {
            play(try room(.atmos714_22ch, echo: 2049), SurroundBus(rate: 48000), l, r, sizes: sizes) { ($0 / 8192) % 2 == 1 }
        }
        let expected = try run([512])
        for sizes in [[4096], [311, 1, 513], [128], [480]] {
            let error = zip(try run(sizes), expected).map { abs($0 - $1) }.max()!
            #expect(error < 2e-6)
        }
    }

    @Test func returningOrResettingNeverReplaysOldSound() throws {
        for reset in [false, true] {
            let bus = SurroundBus(rate: 48000)
            func peak(_ v: Float, _ on: Bool, _ blocks: Int) -> Float {
                let x = [Float](repeating: v, count: 512)
                return (0..<blocks).map { _ in
                    guard let b = bus.prepare(x, x, count: 512, enabled: on, focused: true) else { return Float(0) }
                    return (0..<11).flatMap { k in (0..<512).map { abs(b.samples[k * b.capacity + $0]) } }.max()!
                }.max()!
            }
            #expect(peak(0.4, true, 12) > 0.1)
            if reset { bus.reset() } else { _ = peak(0.4, false, 12) }
            #expect(peak(0, true, 12) == 0)
            #expect(peak(0.4, true, 12) > 0.1)
        }
    }
}
