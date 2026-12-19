import Foundation
import Testing
@testable import AudioStage

@Suite("Partition timeline") struct PartitionTimelineTests {
    private func render(_ engine: MIMOConvolverEngine, sizes: [Int], input: [Float], sub: Bool = false) -> ([Float], [Float]) {
        var left = [Float](), right = [Float](), block = 0
        while left.count < input.count {
            let n = min(sizes[block % sizes.count], input.count-left.count)
            let x = Array(input[left.count..<(left.count+n)])
            let z = [Float](repeating: 0, count: n)
            var l = z, r = z
            engine.renderAtmos714(chL: x, chR: z, chC: z, chLFE: sub ? x : z, chLs: z, chRs: z,
                chLb: z, chRb: z, chTfl: z, chTfr: z, chTrl: z, chTrr: z, frames: n, destLeft: &l, destRight: &r)
            left += l; right += r; block += 1
        }
        return (left, right)
    }

    @Test func rateToleranceCannotChangePartitionSize() throws {
        let e = try offlineImpulse(rate: 88199.9)
        #expect(!e.matchesTimeline(rate: 88200))
        #expect(e.matchesTimeline(rate: 88199.8))
    }

    @Test func policyIsFixedForOneGraph() {
        for (rate,n,d) in [(48000,256,0),(44100,512,0),(96000,512,0),(96000,1024,0),
                           (192000,512,0),(96000,256,256),(96000,300,508),(96000,480,480),
                           (96000,0,511),(48000,8193,255)] {
            #expect(PartitionSchedule(rate: Double(rate), fixedFrames: n).delay == d)
        }
        #expect(PartitionSchedule(rate: 96000, fixedFrames: nil).delay == 511)
    }

    @Test(arguments: [44100,48000,88200,96000,176400,192000])
    func declaredLatencySurvivesUnexpectedSizesAndReset(_ rate: Int) throws {
        let e = try offlineImpulse(rate: Double(rate), delay: 1025)
        var seed: UInt64 = 41
        let sizes = (0..<100).map { _ -> Int in
            seed = seed &* 2862933555777941757 &+ 3037000493
            return Int(seed >> 54) + 1
        }
        let input = (0..<60000).map { i -> Float in
            if i >= 57000 || (16000..<22000).contains(i) { return 0 }
            return Float((i*107)%509-254)/512
        }
        for n in [512,256,300,480,1] {
            let d = PartitionSchedule(rate: Double(rate), fixedFrames: n).delay
            e.configureSchedulingDelay(d); e.resetState()
            let (l,r) = render(e, sizes: [n,8192,1,512,64] + sizes, input: input)
            var error: Float = 0
            for i in l.indices {
                let t = i-1025-d
                let expected: Float = t >= 0 ? input[t] : 0
                error = max(error, abs(l[i]-expected), abs(r[i]))
            }
            #expect(error < 0.000002)
            #expect(l.allSatisfy(\.isFinite) && r.allSatisfy(\.isFinite))
        }
    }

    @Test func longDirectArrivalAndSchedulingDelayDoNotSaturateLFEDelay() throws {
        for offset in [0,137,12287,13000] {
            let e = try offlineImpulse(rate: 96000, delay: offset)
            for d in [256,511,0] {
                e.configureSchedulingDelay(d)
                var x = [Float](repeating: 0, count: offset+2048); x[0] = 1
                let (l,r) = render(e, sizes: [256,300,1,1024,480], input: x, sub: true)
                #expect(l.indices.first { abs(l[$0]-r[$0]) > 0.1 } == offset+d)
                #expect(r.firstIndex { abs($0) > 1e-9 } == offset+d)
            }
        }
    }

    @Test func alignedStartThenUnexpectedFramesKeepEverySample() throws {
        let engine = try offlineImpulse(rate: 96000, delay: 513)
        let input = (0..<24000).map { Float($0 % 97)/128 }
        let (left, _) = render(engine, sizes: [512,512,1,511,300,480,64,1024,257,255], input: input)
        let expected = Array(repeating: Float.zero, count: 513) + input
        let error = zip(left,expected).map { abs($0-$1) }.max()!
        #expect(error < 0.000002)
    }

    @Test func discardedPartialBlockMatchesCleanHistoryAcrossWraps() throws {
        for d in [0,256,511] {
            let old = try offlineImpulse(rate: 96000, delay: 4096)
            let fresh = try offlineImpulse(rate: 96000, delay: 4096)
            old.configureSchedulingDelay(d); fresh.configureSchedulingDelay(d)
            _ = render(old, sizes: [300], input: [Float](repeating: 0.25, count: 5100), sub: true)
            old.enterPartitionEpoch(1)
            var signal = [Float](repeating: 0, count: 24000); signal[17] = 0.125
            let sizes = [1,128,256,300,512,1024,480]
            let a = render(old, sizes: sizes, input: signal, sub: true)
            let b = render(fresh, sizes: sizes, input: signal, sub: true)
            #expect(a.0 == b.0 && a.1 == b.1)
        }
    }

    @Test func mainAndSubOnsetRemainAligned() throws {
        for n in [256,300,480] {
            let e = try offlineImpulse(rate: 96000, delay: 137)
            var x = [Float](repeating: 0, count: 2048); x[0] = 1
            let (l,r) = render(e, sizes: [n], input: x, sub: true)
            let main = l.indices.first { abs(l[$0]-r[$0]) > 0.1 }
            let sub = r.firstIndex { abs($0) > 1e-9 }
            #expect(main == 137 && sub == main)
        }
    }
}
