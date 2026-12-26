import AudioToolbox
import AVFAudio
import Darwin
import Testing
@testable import AudioStage

@Suite(.serialized) struct MatchPublicationTests {
    // Synchronous fake at the real render boundary, after admission but before
    // statistics, validity and clipping decisions. No installed AU or listener.
    private final class Block {
        enum Action { case none, begin, cancel, restart, fail, restartAndFail, toggleGuard }
        var action = Action.none
        var wet: Float = 0.125
        var calls = 0

        func render(_ rt: RealtimeRenderEngine) -> AURenderBlock {
            { [self, unowned rt] _, _, count, _, output, _ in
                guard count == 512 else { return -50 }
                calls += 1
                switch action {
                case .none: break
                case .begin: rt.beginLoudnessMatchMeasurement()
                case .cancel: rt.cancelLoudnessMatchMeasurement()
                case .restart, .restartAndFail:
                    rt.cancelLoudnessMatchMeasurement()
                    rt.beginLoudnessMatchMeasurement()
                case .fail: return -50
                case .toggleGuard:
                    rt.isAutoClipGuardEnabled = false
                    rt.isAutoClipGuardEnabled = true
                }
                if action == .restartAndFail { return -50 }
                for buffer in UnsafeMutableAudioBufferListPointer(output) {
                    buffer.mData!.assumingMemoryBound(to: Float.self).update(repeating: wet, count: Int(count))
                }
                return noErr
            }
        }
    }

    private final class Rig {
        let rt = RealtimeRenderEngine(), block = Block()
        let input = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
        let output = UnsafeMutablePointer<Float>.allocate(capacity: 1024)

        init(gain: Float = 1) throws {
            input.initialize(repeating: 0, count: 1024)
            output.initialize(repeating: 0, count: 1024)
            rt.gate.close()
            rt.setOutputGainLinear(gain)
            rt.setSampleRate(96_000)
            rt.setAURenderBlock(block.render(rt))
            rt.isActive = true
            rt.gate.open()
            for _ in 0..<16 { try run() }
            try #require(samples.allSatisfy { $0 == 0.125 * gain })
        }

        deinit {
            rt.gate.close()
            #expect(rt.gate.drained)
            input.deallocate(); output.deallocate()
        }

        var samples: UnsafeBufferPointer<Float> { .init(start: output, count: 1024) }

        func run(dry: Float = 0.125, wet: Float = 0.125, action: Block.Action = .none) throws {
            let calls = block.calls
            block.action = action
            block.wet = wet
            input.update(repeating: dry, count: 1024)
            output.update(repeating: .nan, count: 1024)
            var now = AudioTimeStamp()
            var src = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 4096, mData: input))
            var dst = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 4096, mData: output))
            let status = rt.processIO(inNow: &now, inInputData: &src, outOutputData: &dst)
            try #require(status == noErr && block.calls == calls + 1)
            try #require(rt.hasAUOutputFault == (action == .fail || action == .restartAndFail))
            try #require(samples.allSatisfy { $0.isFinite })
        }
    }

    @Test func integratedWindowUsesOneCompletePublication() throws {
        let r = try Rig()
        r.rt.beginLoudnessMatchMeasurement()
        try r.run(dry: 0.0625)
        try r.run(dry: 0.23, wet: 0.375)
        // 96 kHz limiter delay is 191 samples. Below threshold it passes PCM unchanged.
        let wetPower = (703.0 * 0.125 * 0.125 + 321.0 * 0.375 * 0.375) / 1024.0
        let dryPower = (0.0625 * 0.0625 + 0.23 * 0.23) / 2.0
        let integrated = 10 * log10(wetPower / dryPower)
        let torn = 10 * log10(wetPower / (0.0625 * 0.0625)) // first Dry + second Wet
        #expect(abs(integrated - 2.9) < 0.05 && abs(torn - 11.5) < 0.05)
        let result = try #require(r.rt.finishLoudnessMatchMeasurement())
        #expect(abs(Double(result.gainDeltaDB) - integrated) < 0.0001)
        #expect(abs(Double(result.rawWetPeakDB) - 20 * log10(0.375)) < 0.0001)
        #expect(r.rt.finishLoudnessMatchMeasurement() == nil)
    }

    @Test func noPublicationAfterCancelOrMidBlockBegin() throws {
        for action in [Block.Action.cancel, .begin, .restart] {
            let r = try Rig()
            if action != .begin { r.rt.beginLoudnessMatchMeasurement() }
            try r.run(action: action)
            #expect(r.rt.finishLoudnessMatchMeasurement() == nil, "old callback: \(action)")
        }
    }

    @Test func oldBlockCannotPolluteOrCancelFreshMeasurement() throws {
        for action in [Block.Action.restart, .restartAndFail] {
            let r = try Rig()
            r.rt.beginLoudnessMatchMeasurement()
            try r.run(dry: 0.5)
            try r.run(dry: 0.5, wet: 0.375, action: action)
            try r.run(dry: 0.0625)
            // Use only the new block's actual post-delay PCM (includes AU recovery fade).
            let power = r.samples.reduce(0.0) { $0 + Double($1) * Double($1) } / 1024
            let result = try #require(r.rt.finishLoudnessMatchMeasurement())
            #expect(abs(Double(result.gainDeltaDB) - 10 * log10(power / (0.0625 * 0.0625))) < 0.0001)
            #expect(abs(Double(result.rawWetPeakDB) - 20 * log10(0.125)) < 0.0001)
        }
    }

    @Test func invalidWetAndSilenceCannotCommit() throws {
        let r = try Rig()
        r.rt.beginLoudnessMatchMeasurement()
        try r.run()
        try r.run(action: .fail)
        #expect(r.rt.finishLoudnessMatchMeasurement() == nil)
        r.rt.beginLoudnessMatchMeasurement()
        try r.run(dry: 0)
        #expect(r.rt.finishLoudnessMatchMeasurement() == nil)
    }

    @Test func finishDuringUpdateRejectsPartialAndLateCommit() throws {
        let match = MatchPublication()
        match.begin()
        let firstTicket = match.capture()
        let first = try #require(firstTicket)
        let reservedFirst = match.reserve(first)
        try #require(reservedFirst)
        match.publish(first, dryRMS: 0.0625, wetRMS: 0.125, rawPeak: 0.125)
        let secondTicket = match.capture()
        let second = try #require(secondTicket)
        let reservedSecond = match.reserve(second)
        try #require(reservedSecond)
        // The production reservation covers every prefix of the three stores.
        #expect(match.finish() == nil)
        match.begin()
        match.publish(second, dryRMS: 0.17, wetRMS: 0.23, rawPeak: 0.375)
        let freshTicket = match.capture()
        let fresh = try #require(freshTicket)
        let reservedFresh = match.reserve(fresh)
        try #require(fresh.firstBlock && reservedFresh)
        match.publish(fresh, dryRMS: 0.25, wetRMS: 0.5, rawPeak: 0.75)
        let complete = match.finish()
        let value = try #require(complete)
        #expect(value.dry == 0.25 && value.wet == 0.5 && value.peak == 0.75)
        let replay = match.reserve(fresh)
        #expect(!replay)
    }

    @Test func staleGuardCannotTrimOrStartCooldown() throws {
        let r = try Rig(gain: 2)
        try r.run(wet: 0.75, action: .toggleGuard)
        #expect(r.rt.consumePendingAutoClipTrimDB() == 0)
        try r.run(wet: 0.75)
        #expect(r.rt.consumePendingAutoClipTrimDB() > 0)
        #expect(r.rt.consumePendingAutoClipTrimDB() == 0)
    }

    @Test func delayedGuardTicketCannotConsumeNewIdenticalTrim() throws {
        let r = try Rig(gain: 2)
        r.rt.beginLoudnessMatchMeasurement()
        try r.run(wet: 0.75)
        let old = try #require(r.rt.pendingAutoClipTicket)
        r.rt.invalidateGainIntent()
        #expect(r.rt.finishLoudnessMatchMeasurement() == nil)
        #expect(r.rt.pendingAutoClipTicket == nil)
        for _ in 0..<113 { try r.run(wet: 0.75) }
        let current = try #require(r.rt.pendingAutoClipTicket)
        #expect(UInt32(truncatingIfNeeded: old) == UInt32(truncatingIfNeeded: current))
        #expect(r.rt.consumePendingAutoClipTrimDB(for: old) == 0)
        #expect(r.rt.pendingAutoClipTicket == current)
        #expect(r.rt.consumePendingAutoClipTrimDB(for: current) > 0)
        #expect(r.rt.consumePendingAutoClipTrimDB(for: current) == 0)
        r.rt.setOutputGainLinear(1.75) // host applies Guard; cooldown is still 600 ms
        for _ in 0..<112 { try r.run(wet: 0.75) }
        #expect(r.rt.pendingAutoClipTicket == nil)
        try r.run(wet: 0.75)
        #expect(r.rt.consumePendingAutoClipTrimDB() > 0)
    }
}
