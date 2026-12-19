import Foundation
import Testing
@testable import AudioStage

struct BRIRBoundaryTests {
    private func calibrate(_ front: [Float], _ left: [Float], _ right: [Float], _ rate: Double) -> ([Float], [Float]) {
        BRIRLibrary.calibrateCenterChannel(flToL: front, flToR: front, frToL: front, frToR: front,
            cToL: left, cToR: right, sampleRate: rate)
    }

    @Test(arguments: [44100, 48000, 88200, 96000, 176400, 192000, 384000])
    func directPairStraddlesWindow(_ hz: Int) {
        let rate = Double(hz), edge = min(4096, Int((rate * 0.015).rounded()))
        let zero = [Float](repeating: 0, count: hz / 16)
        for j in [0, edge - 1, hz / 50] {
            var x = zero, y = zero
            x[j] = 1; y[j + 2 * (hz / 8000) + 1] = 1
            let (l, r) = calibrate(x, x, y, rate)
            #expect(abs(l[j] - 1) < 0.01 && abs(r[j] - 1) < 0.01)
            #expect(l.filter { abs($0) > 0.2 }.count == 1)
            #expect(r.filter { abs($0) > 0.2 }.count == 1)
        }
    }

    @Test func invalidReferenceNeverCommitsPartialAlignment() {
        let z = [Float](repeating: 0, count: 4096)
        var l = z, r = z
        l[1100] = 1; r[1111] = 1
        let (a, b) = calibrate(z, l, r, 48000)
        let unchanged = a == l && b == r
        #expect(unchanged)
        let (c, d) = calibrate(l, l, z, 48000)
        let missing = c == l && d == z
        #expect(missing)
    }

    @Test func lateReflectionCannotWrapIntoFirstFrames() {
        for n in [4096, 131072, 131073, 153600] {
            var x = [Float](repeating: 0, count: n), f = x
            f[204] = 1; x[192] = 1; x[n - 3] = 0.5
            let (l, r) = calibrate(f, x, x, 192000)
            #expect(abs(l[204] - 1) < 1e-5 && abs(r[204] - 1) < 1e-5)
            #expect(abs(l[9]) < 1e-5 && abs(r[9]) < 1e-5)
        }
    }

    @Test func fractionalShiftKeepsLateEnergyOutOfDirectWindow() {
        for n in [4096, 153600] {
            var l = [Float](repeating: 0, count: n), r = l, f = l
            f[204] = 1; l[192] = 1; r[193] = 1
            let ref = calibrate(f, l, r, 192000)
            l[n - 3] = 0.5; r[n - 3] = 0.5
            let (a, b) = calibrate(f, l, r, 192000)
            let leak = zip(a.prefix(32), ref.0).map { abs($0 - $1) }.max()!
            #expect(leak < 0.002)
            #expect(abs(a[204] - 1) < 0.01 && abs(b[204] - 1) < 0.01)
        }
    }

    @Test(arguments: [-11, 11])
    func oddIntegerShiftIsLinear(_ shift: Int) {
        var x = [Float](repeating: 0, count: 4096), f = x
        f[192 + shift] = 1; x[192] = 1
        let (l, r) = calibrate(f, x, x, 192000)
        let residual = zip(l, f).map { abs($0 - $1) }.max()!
        #expect(residual < 1e-6 && l == r)
    }

    @Test func autoLevelIncludesLongReflection() {
        for hz in [48000, 96000, 192000] {
            var x = [Float](repeating: 0, count: hz), z = x
            x[0] = 1; x[3 * hz / 4] = 1
            let gain = BRIRLibrary.computeFrontBroadbandAutoLevelGain(flToL: x, flToR: z,
                frToL: z, frToR: x, sampleRate: Double(hz))
            // Equal-energy, widely separated reflections: about 3 dB below a single impulse.
            #expect(abs(20 * log10f(gain) + 6.51) < 0.03)
        }
    }

    @Test func surroundRequiresBothMembersOfEachRequestedPair() throws {
        let preset = BRIRPreset(filename: "test.wav", displayName: "Test", url: URL(fileURLWithPath: "/dev/null"),
            channelCount: 14, format: .hesuvi14ch, sourceSampleRate: 96000, durationSeconds: 512.0 / 96000)
        let l = (0..<512).map { Float(sin(Double($0) * 0.5) * 0.2) }, r = l.map { -$0 }
        for mask in 0..<16 {
            var active = [Bool](repeating: false, count: 11)
            active[0] = true; active[1] = true
            for i in 0..<4 { active[3 + i] = mask & (1 << i) != 0 }
            var ir = [[Float]](repeating: [Float](repeating: 0, count: 512), count: 22)
            for i in 0..<7 where active[i] { ir[i * 2 + ([1,4,6].contains(i) ? 1 : 0)][0] = 1 }
            let p = PreparedBRIR(preset: preset, sampleRate: 96000, roomTail: .control, autoLevelApplied: false,
                appliedAutoGainDB: 0, directPeakDelaySamples: 0, format: preset.format, speakerIRs: ir,
                activeSpeakers: active, maxIRLength: 512)
            let e = try #require(MIMOConvolverEngine(prepared: p))
            var a = l, b = r
            for mode: UInt8 in [3, 2, 3, 1] {
                let side = mode == 3 && mask & 3 == 3, rear = mode != 1 && mask & 12 == 12
                for _ in 0..<32 {
                    e.renderStereo(inLeft: l, inRight: r, frames: 512, modeRaw: mode, wideEnvelopment: true,
                        destLeft: &a, destRight: &b, measureSpeakers: true)
                }
                let expected: UInt8 = 3 | (side ? 24 : 0) | (rear ? 96 : 0)
                #expect(e.lastStereoActiveMask == expected)
                if !side && !rear {
                    let residual = zip(a,l).map { abs($0 - $1) }.max()!
                    #expect(residual < 1e-6)
                }
            }
        }
    }
}
