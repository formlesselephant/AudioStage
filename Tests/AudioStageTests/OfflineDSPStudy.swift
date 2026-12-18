import AudioToolbox
import Foundation
import Testing
@testable import AudioStage

/// S4.0: memory-only measurements. Never open an output device or write audio files.
/// Assertions apply to the reference experiments, not to the continued existence of bugs.
@Suite("Synthetic DSP reference studies") struct OfflineDSPStudy {
    private func stereo(_ engine: MIMOConvolverEngine, _ input: [Float]) -> [Float] {
        var l = Array(repeating: Float.zero, count: input.count), r = l
        engine.renderStereo(inLeft: input, inRight: input, frames: input.count,
            modeRaw: SpatialMode.nearfield.rawIndex, wideEnvelopment: false, centerFocus: false,
            destLeft: &l, destRight: &r)
        return l
    }

    @Test func fifoAndFixedDelayReference() throws {
        // A test-only scheduler feeds *real* exact-block convolution, then consumes a
        // single FIFO at the original callback cadence. Never used in the realtime path.
        for (rate, sizes) in [(48000, [256]), (48000, [300]), (48000, [480]), (96000, [256]),
                              (96000, [512]), (192000, [512]), (96000, [128, 300, 480, 256, 512, 64])] {
            let block = rate == 48000 ? 256 : 512
            let engine = try offlineImpulse(rate: Double(rate))
            var gaps = [Int]()
            for _ in 0..<6 {
                let input = Array(repeating: Float(0.25), count: sizes[0])
                let actual = stereo(engine, input)
                let finite = actual.allSatisfy(\.isFinite)
                #expect(finite)
                gaps.append(actual.filter { abs($0) < 1e-6 }.count)
            }
            // If every callback is a multiple of g and g divides P, the unprocessed
            // remainder cannot exceed P-g. With no guaranteed quantum use g = 1.
            var quantum = block
            for n in sizes {
                var b = n
                while b != 0 { (quantum, b) = (b, quantum % b) }
            }
            let delay = block - quantum
            let probe = try offlineImpulse(rate: Double(rate), delay: 17)
            var pending = [Float](), ready = Array(repeating: Float.zero, count: delay)
            var source = [Float](), observed = [Float]()
            for i in 0..<80 {
                let size = sizes[i % sizes.count]
                let chunk: [Float] = (0..<size).map { j in
                    i >= 68 ? 0 : Float((source.count + j) % 113 - 56) / 256
                }
                source += chunk
                pending += chunk
                while pending.count >= block {
                    ready += stereo(probe, Array(pending.prefix(block)))
                    pending.removeFirst(block)
                }
                try #require(ready.count >= size)
                observed += ready.prefix(size)
                ready.removeFirst(size)
            }
            var worst = 0.0
            for i in observed.indices {
                let j = i - delay - 17
                let expected = j < 0 ? 0.0 : Double(source[j])
                worst = max(worst, abs(Double(observed[i]) - expected))
            }
            #expect(observed.allSatisfy(\.isFinite) && worst < 0.00001)
            print("STUDY FIFO", rate, sizes, "current first-size zeros", gaps, "candidate latency", delay, "max error", worst)
        }
    }

    @Test func lfeAndMainOnset() throws {
        for n in [256, 512] {
            let engine = try offlineImpulse(rate: 96000)
            let z = Array(repeating: Float.zero, count: n)
            var l = z, r = z, impulse = z
            impulse[0] = 1
            var left = [Float](), right = [Float]()
            for i in 0..<4 {
                let x = i == 0 ? impulse : z
                engine.renderAtmos714(chL: x, chR: z, chC: z, chLFE: x, chLs: z, chRs: z, chLb: z,
                    chRb: z, chTfl: z, chTfr: z, chTrl: z, chTrr: z, frames: n, destLeft: &l, destRight: &r)
                left += l; right += r
            }
            // LFE is common to both ears; L−R leaves only the FL unit response.
            let main = try #require(left.indices.first { abs(left[$0] - right[$0]) > 0.01 })
            let lfe = try #require(right.firstIndex { abs($0) > 1e-8 })
            print("STUDY 96k frames", n, "main onset", main, "LFE onset", lfe)
        }
    }

    @Test func bypassHistoryAndFold() throws {
        let frames = 256
        let data = UnsafeMutablePointer<Float>.allocate(capacity: frames * 18)
        data.initialize(repeating: 0, count: frames * 18)
        defer { data.deallocate() }
        let out = data + frames * 16
        func render(_ rt: RealtimeRenderEngine, _ channels: Int) -> Float {
            var time = AudioTimeStamp()
            var input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(frames * channels * 4), mData: data))
            var output = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(frames * 8), mData: out))
            _ = rt.processIO(inNow: &time, inInputData: &input, outOutputData: &output)
            return UnsafeBufferPointer(start: out, count: frames * 2).map { abs($0) }.max() ?? 0
        }
        for discard in [false, true] {
            let rt = RealtimeRenderEngine()
            let engine = try offlineImpulse(delay: 4096)
            rt.spatialMode = .nearfield
            rt.setSampleRate(48000)
            rt.setMusicBRIREngine(engine)
            rt.isActive = true
            for _ in 0..<20 { _ = render(rt, 2) }
            data[0] = 0.5
            _ = render(rt, 2)
            data[0] = 0
            rt.isBypassed = true
            for _ in 0..<500 { _ = render(rt, 2) }
            if discard { engine.resetState() } // Between calls in this single-threaded fixture only.
            rt.isBypassed = false
            var peak: Float = 0
            for _ in 0..<40 { peak = max(peak, render(rt, 2)) }
            if discard { #expect(peak < 1e-6) }
            print("STUDY bypass reset", discard, "replayed peak", peak)
        }
        let rt = RealtimeRenderEngine()
        rt.gate.close()
        rt.configureInput(try #require(TapInputLayout(aggregate: [16], physical: [], channels: 16, planar: false)))
        rt.isBypassed = true
        rt.setSampleRate(48000)
        rt.setAtmosBRIREngine(try offlineImpulse())
        rt.setDiscreteAtmosMode(active: true, builtInEngine: nil)
        rt.isActive = true
        rt.gate.open()
        for active in [8,12] {
            for i in 0..<frames { for ch in 0..<active { data[i*16+ch] = 1 } }
            var peak: Float = 0
            for _ in 0..<20 { peak = max(peak, render(rt, 16)) }
            #expect(peak.isFinite)
            print("STUDY folded channels", active, "peak", peak)
            for rate in [48000,96000,192000] {
                let limiter = LookaheadPeakLimiter(sampleRate: Double(rate))
                var l: Float = 0, r: Float = 0, gain: Float = 1, clipped = false
                var first = -1, limited: Float = 0
                for i in 0..<2048 {
                    let x: Float = i < 1024 ? peak : 0
                    limiter.processSample(inLeft: x, inRight: x, outLeft: &l, outRight: &r, minGainApplied: &gain, clipped: &clipped)
                    if first < 0 && l != 0 { first = i }
                    limited = max(limited, abs(l), abs(r))
                }
                #expect(first >= 0 && limited <= 0.89126)
                print("STUDY isolated final limiter", rate, "delay", first, "peak", limited)
            }
        }
    }

    @Test func centerAndResamplerBoundaries() throws {
        for position in [0, 120, 960] {
            var x = Array(repeating: Float.zero, count: 4800)
            x[position] = 1
            let (l, r) = BRIRLibrary.calibrateCenterChannel(flToL: x, flToR: x, frToL: x,
                frToR: x, cToL: x, cToR: x, sampleRate: 48000)
            #expect(l.allSatisfy(\.isFinite) && r.allSatisfy(\.isFinite))
            print("STUDY aligned center", position, "left peaks", l.indices.filter { abs(l[$0]) > 0.2 })
            for rate in [44100,96000] {
                var sums = [Double]()
                for pad in [0, 320] {
                    let y = try BRIRLibrary.resampleAndTrim(Array(repeating: Float.zero, count: pad) + x,
                        from: 48000, to: Double(rate), maxFrames: 12000, fadeOutFrames: 100)
                    sums.append(y.reduce(0.0) { $0 + Double($1) })
                    if pad > 0 {
                        let shift = pad * rate / 48000
                        sums.append(y.dropFirst(shift).reduce(0.0) { $0 + Double($1) })
                    }
                }
                let finite = sums.allSatisfy(\.isFinite)
                #expect(finite)
                print("STUDY SRC", rate, position, "integral original / padded / cropped", sums)
            }
        }
    }
}
