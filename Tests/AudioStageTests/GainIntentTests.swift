import AudioToolbox
import Foundation
import Testing
@testable import AudioStage

@MainActor @Suite(.serialized)
struct GainIntentTests {
    @MainActor private final class Graph: PipelineHardware {
        let rt = RealtimeRenderEngine()
        let device = OutputDeviceInfo(id: 7, uid: "A", name: "Offline", sampleRate: 96_000, availableSampleRates: [])
        var currentTarget: TapTarget?
        var registered = false
        func prepare(target: TapTarget, deviceUID: String, reuseTap: Bool, renderer: RealtimeRenderEngine) throws {
            try #require(renderer === rt && deviceUID == device.uid && !reuseTap)
            renderer.configureInput(try #require(TapInputLayout(aggregate: [2], physical: [], channels: 2, planar: false)))
            renderer.configureSchedule(fixedFrames: 512)
            currentTarget = target
            registered = true
        }
        func start() {}
        func pause() {}
        func unregister() { registered = false }
        func destroyAggregate() {}
        func destroyTap() { currentTarget = nil }

        func render(_ value: Float = 0.125, blocks: Int = 1) throws {
            var input = [Float](repeating: value, count: 1024), output = [Float](repeating: .nan, count: 1024)
            try input.withUnsafeMutableBytes { src in
                try output.withUnsafeMutableBytes { dst in
                    func list(_ bytes: UnsafeMutableRawBufferPointer) -> AudioBufferList {
                        .init(mNumberBuffers: 1, mBuffers: .init(mNumberChannels: 2, mDataByteSize: 4096, mData: bytes.baseAddress))
                    }
                    var source = list(src), sink = list(dst), now = AudioTimeStamp()
                    for _ in 0..<blocks {
                        let status = rt.processIO(inNow: &now, inInputData: &source, outOutputData: &sink, session: rt.gate.session)
                        try #require(status == noErr)
                    }
                }
            }
            try #require(output.allSatisfy { $0.isFinite })
        }
    }

    private func withGraph(_ check: (Graph, AudioPipelineCoordinator) throws -> Void) throws {
        let g = Graph()
        let pipeline = AudioPipelineCoordinator(offlineDryRenderer: g.rt, hardware: g)
        defer {
            #expect(pipeline.stop())
            #expect(g.rt.gate.drained && !g.registered && g.currentTarget == nil)
        }
        pipeline.setOutputGainLinear(2)
        pipeline.armVolumeCheck(2)
        let state = pipeline.start(mode: .running(.selectedProcesses(includedProcessIDs: [42])), explicitOutputDevice: g.device)
        try #require(state == .running(g.device))
        try g.render()
        try #require(target(pipeline) == nil)
        try #require(pipeline.authorizeVolume(2))
        try g.render(blocks: 16)
        try #require(target(pipeline) != nil)
        try check(g, pipeline)
    }

    private func target(_ p: AudioPipelineCoordinator, uid: String? = "A", session: UInt64 = 2,
                        db: Float = 6) -> AudioPipelineCoordinator.GainTarget? {
        p.gainTarget(profileUID: uid, session: session, gainDB: db)
    }

    @Test func reauthorizationCannotInheritPublishedGain() throws {
        try withGraph { g, p in
            g.rt.beginLoudnessMatchMeasurement()
            try g.render(0.75)
            let old = try #require(g.rt.pendingAutoClipTicket)
            p.armVolumeCheck(4)
            try g.render()
            try #require(p.authorizeVolume(4))
            #expect(g.rt.finishLoudnessMatchMeasurement() == nil)
            #expect(g.rt.consumePendingAutoClipTrimDB(for: old) == 0)
            #expect(target(p) == nil && target(p, session: 4) != nil)
        }
    }

    @Test func oldWakeCannotCloseReplacementOrWriteTwice() throws {
        try withGraph { g, p in
            let current = try #require(target(p))
            let old = p.beginMatch(for: current)
            try g.render(0.25)
            let fresh = p.beginMatch(for: current)
            try g.render(0.125, blocks: 16)
            #expect(p.finishMatch(old, current: current) == nil)
            #expect(p.matchWindow === fresh)
            // 2x Wet, including the limiter's 191 delayed samples from the prior block.
            let db = try #require(p.finishMatch(fresh, current: current))
            #expect(db == -0.3)
            #expect(p.matchWindow == nil && p.finishMatch(fresh, current: current) == nil)
        }
    }

    @Test func onlyLiveMatchingProfileCanCommit() throws {
        try withGraph { g, p in
            let start = try #require(target(p))
            #expect(target(p, uid: nil) == nil && target(p, uid: "B") == nil && target(p, session: 4) == nil)
            for current in [target(p, uid: nil), target(p, uid: "B"), target(p, session: 4), target(p, db: 4)] {
                let window = p.beginMatch(for: start)
                try g.render()
                #expect(p.finishMatch(window, current: current) == nil)
            }
            let window = p.beginMatch(for: start)
            try g.render()
            #expect(p.finishMatch(window, current: target(p)) == 0)
        }
    }

    @Test func sameValueManualBypassAndReconnectRetireTheWindow() throws {
        try withGraph { g, p in
            let initial = try #require(target(p))
            let manual = p.beginMatch(for: initial)
            try g.render()
            p.setOutputGainLinear(2)
            #expect(p.matchWindow == nil && p.finishMatch(manual, current: initial) == nil)
            let bypass = p.beginMatch(for: initial)
            try g.render()
            p.isBypassed = true
            #expect(target(p) == nil)
            p.isBypassed = false
            #expect(p.matchWindow == nil && p.finishMatch(bypass, current: target(p)) == nil)
            let reconnect = p.beginMatch(for: initial)
            try g.render()
            let state = p.start(mode: .running(.selectedProcesses(includedProcessIDs: [42])), explicitOutputDevice: g.device)
            try #require(state == .running(g.device))
            let restarted = try #require(target(p))
            #expect(restarted != initial && p.matchWindow == nil)
            #expect(p.finishMatch(reconnect, current: restarted) == nil)
        }
    }

    @Test func invalidatedPluginCannotLeaveACommitAfterRecovery() throws {
        try withGraph { g, p in
            let window = p.beginMatch(for: try #require(target(p)))
            try g.render(0.75)
            let ticket = try #require(g.rt.pendingAutoClipTicket)
            p.requireAU(true) // Same boundary as handlePluginInvalidated; no unit installed.
            try g.render()
            p.requireAU(false)
            #expect(p.matchWindow == nil && p.finishMatch(window, current: target(p)) == nil)
            #expect(p.guardedGainDB(for: ticket, current: target(p)) == nil)
        }
    }

    @Test func guardRetiresMatchAndPreservesCooldown() throws {
        try withGraph { g, p in
            let current = try #require(target(p))
            let window = p.beginMatch(for: current)
            try g.render(0.75)
            let ticket = try #require(g.rt.pendingAutoClipTicket)
            let db = try #require(p.guardedGainDB(for: ticket, current: current))
            #expect(db == 4 && p.guardedGainDB(for: ticket, current: current) == nil)
            p.setOutputGainLinear(PreferencesStore.linearGain(fromDB: db))
            #expect(p.matchWindow == nil && p.finishMatch(window, current: current) == nil)
            try g.render(0.9, blocks: 112)
            #expect(g.rt.pendingAutoClipTicket == nil)
            try g.render(0.9)
            let next = try #require(g.rt.pendingAutoClipTicket)
            #expect(p.guardedGainDB(for: ticket, current: current) == nil)
            #expect(p.guardedGainDB(for: next, current: target(p, db: db)) == 2)
        }
    }

    @Test func staleAndTransitionGuardsCannotFollowReenable() throws {
        try withGraph { g, p in
            try g.render(0.75)
            let old = try #require(g.rt.pendingAutoClipTicket)
            p.gainTransition = UUID()
            #expect(target(p) == nil)
            try g.render(0.75, blocks: 113)
            let transition = try #require(g.rt.pendingAutoClipTicket)
            p.gainTransition = nil
            try #require(target(p) != nil)
            #expect(p.guardedGainDB(for: old, current: target(p)) == nil)
            #expect(p.guardedGainDB(for: transition, current: target(p)) == nil)
            try g.render(0.75, blocks: 113)
            let invalid = try #require(g.rt.pendingAutoClipTicket)
            #expect(p.guardedGainDB(for: invalid, current: target(p, uid: nil)) == nil)
            #expect(p.guardedGainDB(for: invalid, current: target(p)) == nil)
            try g.render(0.75, blocks: 113)
            let fresh = try #require(g.rt.pendingAutoClipTicket)
            #expect(p.guardedGainDB(for: fresh, current: target(p)) == 4)
        }
    }
}
