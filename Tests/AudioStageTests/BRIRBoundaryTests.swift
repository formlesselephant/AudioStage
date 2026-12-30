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
}
