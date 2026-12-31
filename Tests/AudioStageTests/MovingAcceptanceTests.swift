import Accelerate
import Foundation
import MovableDSP
import Testing
import UpmixDSP
@testable import AudioStage

private let acceptanceRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
private let acceptanceReference = acceptanceRoot.appendingPathComponent(".build/reference-app")

struct MovingAcceptanceTests {
    private static let rate = 48_000.0
    private static let taps = 700
    private static let speakers = 11
    private static let graphDelay = 255 // 256-frame partitions, arbitrary callback lengths
    private static let movingDelay = 1280 // 1024 analysis samples + one 256-frame staging hop
    private static let tailFrames = 2048 // Beyond both the 699-frame IR tail and finite overlap-add
    private static let blockSizes = [128, 511, 73, 256, 509]

    @Test(.enabled(if: FileManager.default.fileExists(atPath: acceptanceReference.path),
                   "Requires the local calibrated synthetic .build/reference-app fixtures"),
          arguments: ["mix", "steps", "single"])
    func calibratedAtmos(_ clip: String) throws {
        let head = try Self.calibratedHead()
        let ir = try Self.speakerIRs(Self.read("speakers"), offset: 0)
        let input = try Self.read("\(clip)-in")
        let expected = try Self.read("\(clip)-out")
        let frames = input.count / Self.speakers
        try #require(frames == 288_000 && input.count == frames * Self.speakers && expected.count == 2 * frames)

        let wet = try Self.renderAtmos(input, ir: ir, head: head, moving: true)
        let limit = clip == "single" ? -100.0 : -60.0
        Self.expectResidual(wet.prefix(expected.count), expected[...], limit: limit, "Atmos \(clip), full fixture")
        Self.expectResidual(wet.prefix(expected.count).suffix(2048), expected.suffix(2048), limit: limit,
                            "Atmos \(clip), final 1024 fixture frames")

        // Frozen *-direct/out end at the clip boundary. Compute the room's linear
        // convolution tail separately; don't extend the standalone module's `direct`
        // output into that region, where it intentionally has no valid direct samples.
        let end = frames + Self.tailFrames
        let roomTail = Self.convolve(input, ir: ir, output: frames..<end)
        if clip == "single" {
            let dry = try Self.renderAtmos(input, ir: ir, head: head, moving: false)
            Self.expectResidual(wet[...], dry[...], limit: -100, "Atmos single, enabled vs disabled")
            Self.expectResidual(wet.suffix(roomTail.count), roomTail[...], limit: -100, "Atmos single, room tail")
        } else {
            let correction = try Self.standaloneCorrection(input, head: head, finiteEnd: frames, outputFrames: end)
            let tail = zip(roomTail, correction.suffix(roomTail.count)).map { $0.0 + $0.1 }
            Self.expectResidual(wet.suffix(tail.count), tail[...], limit: -60, "Atmos \(clip), post-clip tail")
        }
        #expect(wet.suffix(1024).allSatisfy { abs($0) <= 1e-7 })
    }

    @Test(arguments: [SurroundSound.focused, .spacious])
    func calibratedUpmix(_ sound: SurroundSound) throws {
        let head = try Self.calibratedHead()
        // First 11 directions in the bundled 891-direction, 29-region head data.
        let ir = try Self.speakerIRs(head, offset: (891 + 29) * 3)
        let rt = try Self.renderer(ir: ir, head: head, moving: true, sound: sound)
        let signalStart = 4096 // Settle the upmix blend using silence, without discarding output.
        let signalEnd = signalStart + 16_387
        let finiteEnd = signalEnd + 16_384 // Include the FIR and decorrelator ring-down before null-input drain.
        let outputFrames = finiteEnd + Self.tailFrames
        let delay = Self.graphDelay + Self.movingDelay
        let total = outputFrames + delay
        var left = [Float](repeating: 0, count: total), right = left
        for i in signalStart..<signalEnd {
            let t = Float(i - signalStart) / Float(Self.rate)
            let common = 0.12 * sinf(2 * .pi * 2340 * t) + 0.04 * sinf(2 * .pi * 4120 * t)
            let side = 0.06 * sinf(2 * .pi * 3310 * t)
            left[i] = common + side
            right[i] = 0.78 * common - side + 0.04 * sinf(2 * .pi * 5590 * t)
        }

        let (actual, bus) = try left.withUnsafeBufferPointer { l in
            try right.withUnsafeBufferPointer { r in
                let l = l.baseAddress!, r = r.baseAddress!
                let actual = Self.render(total, finiteEnd: finiteEnd) { offset, n, dstL, dstR in
                    if offset == finiteEnd { rt.drainMoving(true) }
                    _ = rt.renderStereoChain(srcLeft: l + offset, srcRight: r + offset, frames: n,
                                             modeRaw: SpatialMode.surround714.rawIndex, targetNearfield: 1,
                                             destLeft: dstL, destRight: dstR)
                }
                let bus = try Self.upmix(l, r, frames: outputFrames, focused: sound == .focused)
                return (actual, bus)
            }
        }
        let room = Self.convolve(bus, ir: ir, output: 0..<outputFrames)
        let correction = try Self.standaloneCorrection(bus, head: head, finiteEnd: finiteEnd, outputFrames: outputFrames)
        let expected = zip(room, correction).map { $0.0 + $0.1 }
        let residual = Self.residualDB(room[...], expected[...])
        try #require(residual.isFinite && residual > -50,
                     "The stimulus must distinguish convolution alone from convolution plus correction; got \(residual) dB")
        #expect(actual.prefix(delay * 2).allSatisfy { $0 == 0 })
        let aligned = actual.dropFirst(delay * 2)
        Self.expectResidual(aligned, expected[...], limit: -60, "Surround 7.1.4 \(sound.rawValue), all frames")
        let ringDown = (2 * signalEnd)..<(2 * (signalEnd + 2048))
        // Rebase the slice of `actual` by its fixed graph + moving delay only;
        // upmix latency is present on both sides and is not removed.
        let delayedRingDown = (ringDown.lowerBound + delay * 2)..<(ringDown.upperBound + delay * 2)
        Self.expectResidual(actual[delayedRingDown], expected[ringDown], limit: -60,
                            "Surround 7.1.4 \(sound.rawValue), source ring-down")
        #expect(aligned.suffix(1024).allSatisfy { abs($0) <= 1e-7 })
    }

    private static func calibratedHead() throws -> [Float] {
        try #require(MovingRoom.load(acceptanceRoot.appendingPathComponent("Resources/MovableDSP/Ideal.f32")))
    }

    private static func read(_ name: String) throws -> [Float] {
        let data = try Data(contentsOf: acceptanceReference.appendingPathComponent("\(name).f32"))
        try #require(!data.isEmpty && data.count.isMultiple(of: MemoryLayout<Float>.stride))
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    private static func speakerIRs(_ values: [Float], offset: Int) throws -> [[Float]] {
        try #require(values.count >= offset + speakers * 2 * taps)
        return (0..<(speakers * 2)).map { channel in
            let start = offset + (channel / 2) * 2 * taps + channel % 2
            return (0..<taps).map { values[start + 2 * $0] }
        }
    }

    private static func renderer(ir: [[Float]], head: [Float], moving: Bool,
                                 sound: SurroundSound? = nil) throws -> RealtimeRenderEngine {
        let format = BRIRChannelFormat.atmos714_22ch
        let preset = BRIRPreset(filename: "Direct.f32", displayName: "Direct", url: URL(fileURLWithPath: "/dev/null"),
                                channelCount: 22, format: format, sourceSampleRate: rate, durationSeconds: Double(taps) / rate)
        let prepared = PreparedBRIR(preset: preset, sampleRate: rate, roomTail: .control, autoLevelApplied: false,
                                    appliedAutoGainDB: 0, directPeakDelaySamples: 0, format: format, speakerIRs: ir,
                                    activeSpeakers: [Bool](repeating: true, count: speakers), maxIRLength: taps, movingGain: 1)
        let room = try #require(MIMOConvolverEngine(prepared: prepared))
        let rt = RealtimeRenderEngine()
        rt.gate.close() // Configure a drained graph; call the chains directly, without an IOProc.
        if let sound {
            rt.spatialMode = .surround714
            rt.surroundSound = sound
            rt.setMusicBRIREngine(room)
        } else {
            rt.movingAtmosAllowed = true
            rt.setAtmosBRIREngine(room)
        }
        rt.configureSchedule(fixedFrames: nil)
        try #require(room.schedulingDelay == graphDelay)
        rt.configureMoving(head)
        rt.movingSpeakers = moving
        return rt
    }

    private static func renderAtmos(_ input: [Float], ir: [[Float]], head: [Float], moving: Bool) throws -> [Float] {
        let rt = try renderer(ir: ir, head: head, moving: moving)
        let frames = input.count / speakers
        let delay = graphDelay + (moving ? movingDelay : 0)
        let zeros = [Float](repeating: 0, count: speakers * 512)
        let rendered = input.withUnsafeBufferPointer { src in
            zeros.withUnsafeBufferPointer { zeros in
                render(frames + delay + tailFrames, finiteEnd: frames) { offset, n, l, r in
                    if offset == frames && moving { rt.drainMoving(true) }
                    let block = offset < frames ? src.baseAddress! + speakers * offset : zeros.baseAddress!
                    rt.loadMovingInput(block, frames: n)
                    _ = rt.renderMultichannelChain(frames: n, destLeft: l, destRight: r)
                }
            }
        }
        #expect(rendered.prefix(delay * 2).allSatisfy { $0 == 0 })
        return Array(rendered.dropFirst(delay * 2))
    }

    private static func forBlocks(_ frames: Int, finiteEnd: Int, _ body: (Int, Int) -> Void) {
        var offset = 0, block = 0
        for end in [finiteEnd, frames] {
            while offset < end {
                let n = min(blockSizes[block % blockSizes.count], end - offset)
                body(offset, n)
                offset += n
                block += 1
            }
        }
    }

    private static func render(_ frames: Int, finiteEnd: Int,
                               _ body: (Int, Int, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>) -> Void) -> [Float] {
        var output = [Float](repeating: 0, count: frames * 2)
        var left = [Float](repeating: 0, count: 512), right = left
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                forBlocks(frames, finiteEnd: finiteEnd) { offset, n in
                    body(offset, n, l.baseAddress!, r.baseAddress!)
                    for i in 0..<n {
                        output[2 * (offset + i)] = l[i]
                        output[2 * (offset + i) + 1] = r[i]
                    }
                }
            }
        }
        return output
    }

    private static func upmix(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>,
                              frames: Int, focused: Bool) throws -> [Float] {
        let capacity = 512
        let upmixer = try #require(ASUpmixCreate(rate, Int32(capacity)))
        defer { ASUpmixDestroy(upmixer) }
        var plane = [Float](repeating: 0, count: speakers * capacity)
        var result = [Float](repeating: 0, count: speakers * frames)
        forBlocks(frames, finiteEnd: frames) { offset, n in
            ASUpmixRender(upmixer, left + offset, right + offset, Int32(n), focused, &plane)
            for i in 0..<n {
                for s in 0..<speakers { result[(offset + i) * speakers + s] = plane[s * capacity + i] }
            }
        }
        return result
    }

    private static func standaloneCorrection(_ input: [Float], head: [Float], finiteEnd: Int,
                                             outputFrames: Int) throws -> ArraySlice<Float> {
        // Deliberately use the original, non-staged module and only its correction output.
        let dsp = try #require(ASMovableCreate(Int32(rate), head, head.count * MemoryLayout<Float>.stride,
                                               0.8472610190781418))
        defer { ASMovableDestroy(dsp) }
        ASMovableStart(dsp)
        let latency = Int(ASMovableLatency(dsp))
        try #require(latency == 1024)
        let frames = outputFrames + latency
        var correction = [Float](repeating: 0, count: 2 * frames)
        input.withUnsafeBufferPointer { src in
            correction.withUnsafeMutableBufferPointer { dst in
                forBlocks(frames, finiteEnd: finiteEnd) { offset, n in
                    let block = offset < finiteEnd ? src.baseAddress! + offset * speakers : nil
                    ASMovableProcess(dsp, block, dst.baseAddress! + 2 * offset, nil, n)
                }
            }
        }
        return correction.dropFirst(2 * latency)
    }

    private static func convolve(_ input: [Float], ir: [[Float]], output: Range<Int>) -> [Float] {
        // Independent time-domain room reference, with zero extension on both ends.
        let inputFrames = input.count / speakers
        let first = output.lowerBound - (taps - 1)
        var stereo = [Float](repeating: 0, count: output.count * 2)
        var mono = [Float](repeating: 0, count: output.count + taps - 1 + 4)
        var filtered = [Float](repeating: 0, count: output.count)
        for s in 0..<speakers {
            for frame in max(0, first)..<min(inputFrames, output.upperBound) {
                mono[frame - first] = input[frame * speakers + s]
            }
            for ear in 0..<2 {
                let reversed = Array(ir[s * 2 + ear].reversed())
                vDSP_conv(mono, 1, reversed, 1, &filtered, 1, vDSP_Length(output.count), vDSP_Length(taps))
                for i in filtered.indices { stereo[i * 2 + ear] += filtered[i] }
            }
        }
        return stereo
    }

    private static func residualDB(_ actual: ArraySlice<Float>, _ expected: ArraySlice<Float>) -> Double {
        guard actual.count == expected.count else { return .nan }
        var error = 0.0, energy = 0.0
        for (a, b) in zip(actual, expected) {
            let sample = Double(b), delta = Double(a) - sample
            error += delta * delta
            energy += sample * sample
        }
        guard energy > 0 && energy.isFinite && error.isFinite else { return .nan }
        return 10 * log10(error / energy)
    }

    private static func expectResidual(_ actual: ArraySlice<Float>, _ expected: ArraySlice<Float>,
                                       limit: Double, _ label: String) {
        let db = residualDB(actual, expected)
        print("MOVING ACCEPTANCE \(label): \(db) dB (limit \(limit) dB)")
        #expect(db <= limit, "\(label): \(db) dB exceeds \(limit) dB or the comparison is invalid")
    }
}
