import AudioToolbox
import Testing
@testable import AudioStage

@MainActor @Suite(.serialized)
struct StandbyProtectionTests {
    @MainActor private final class Graph: PipelineHardware {
        enum Fault: Error { case pause }
        let device = OutputDeviceInfo(id: 7, uid: "fixture", name: "Offline", sampleRate: 96000, availableSampleRates: [])
        let target = TapTarget.selectedProcesses(includedProcessIDs: [42])
        let rt = RealtimeRenderEngine()
        var currentTarget: TapTarget?
        var registered = false
        var failPause = false
        var events: [String] = []

        func prepare(target: TapTarget, deviceUID: String, reuseTap: Bool, renderer: RealtimeRenderEngine) throws {
            try #require(renderer === rt && rt.gate.drained && !reuseTap && deviceUID == device.uid)
            renderer.configureInput(try #require(TapInputLayout(aggregate: [2], physical: [], channels: 2, planar: false)))
            renderer.configureSchedule(fixedFrames: 512)
            currentTarget = target
            registered = true
        }
        func start() {}
        func pause() throws {
            events.append("pause")
            #expect(rt.gate.drained && !rt.isActive)
            if failPause { throw Fault.pause }
        }
        func unregister() { events.append("unregister"); registered = false }
        func destroyAggregate() { events.append("aggregate") }
        func destroyTap() { events.append("tap"); currentTarget = nil }

        func signal() throws -> Bool {
            let input = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
            let output = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
            input.initialize(repeating: 0.125, count: 1024)
            output.initialize(repeating: .nan, count: 1024)
            defer {
                input.deinitialize(count: 1024); input.deallocate()
                output.deinitialize(count: 1024); output.deallocate()
            }
            func list(_ data: UnsafeMutablePointer<Float>) -> AudioBufferList {
                AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 4096, mData: data))
            }
            var source = list(input), sink = list(output), stamp = AudioTimeStamp()
            let status = rt.processIO(inNow: &stamp, inInputData: &source, outOutputData: &sink, session: rt.gate.session)
            let samples = UnsafeBufferPointer(start: output, count: 1024)
            try #require(status == noErr && samples.allSatisfy { $0.isFinite })
            return samples.contains { $0 != 0 }
        }
    }

    enum Scenario: CaseIterable, Sendable {
        case beforeSignal, warningNotAllowed, authorized, oldSession, rearmed, activeAgain, cancelled, staleRoute, pauseFailure
    }

    @Test(arguments: Scenario.allCases)
    func deadline(_ scenario: Scenario) async throws {
        let g = Graph()
        let pipeline = AudioPipelineCoordinator(offlineDryRenderer: g.rt, hardware: g)
        let session: UInt64 = 4
        pipeline.armVolumeCheck(session)
        defer {
            g.failPause = false
            #expect(pipeline.stop())
            #expect(g.rt.gate.drained && !g.registered && g.currentTarget == nil)
        }
        let state = pipeline.start(mode: .running(g.target), explicitOutputDevice: g.device)
        try #require(state == .running(g.device) && pipeline.isIOProcRunning)
        try #require(!pipeline.authorizeVolume(session))
        if scenario != .beforeSignal {
            let first = try g.signal()
            try #require(!first && !pipeline.authorizeVolume(session - 2))
            // Dismissing or declining the warning never authorizes the pending render ticket.
            if scenario != .warningNotAllowed { try #require(pipeline.authorizeVolume(session)) }
        }
        g.events.removeAll()
        g.failPause = scenario == .pauseFailure
        let revision = pipeline.routeRevision
        var probes = 0
        let finished = await pipeline.transitionToStandby(
            expectedRevision: scenario == .staleRoute ? revision - 1 : revision,
            volumeSession: scenario == .oldSession ? session - 2 : session,
            ifEligible: {
                probes += 1
                if probes == 2 { // Last synchronous check after fade, before closing the gate.
                    if scenario == .rearmed { pipeline.armVolumeCheck(session + 2) }
                    if scenario == .activeAgain { return false }
                    if scenario == .cancelled { withUnsafeCurrentTask { $0?.cancel() } }
                }
                return true
            }, finish: { g.events.append("finish") })

        switch scenario {
        case .authorized:
            #expect(finished && pipeline.state == .paused(g.device) && g.rt.gate.drained)
            #expect(g.events == ["pause", "unregister", "aggregate", "tap", "finish"])
            #expect(!g.registered && g.currentTarget == nil && pipeline.routeRevision == revision + 1)
        case .pauseFailure:
            guard case .error = pipeline.state else { Issue.record("Missing stop failure"); return }
            #expect(!finished && g.events == ["pause"] && g.rt.gate.drained && g.registered && g.currentTarget == g.target)
        default:
            try #require(!finished && g.events.isEmpty, "Unexpected teardown: \(g.events)")
            try #require(pipeline.routeRevision == revision && pipeline.state == state && pipeline.isIOProcRunning)
            try #require(!g.rt.gate.drained && pipeline.currentTapTarget == g.target)
            if scenario == .activeAgain || scenario == .cancelled || scenario == .rearmed { try #require(probes == 2) }
            if scenario == .beforeSignal || scenario == .warningNotAllowed || scenario == .rearmed {
                let muted = try g.signal()
                try #require(!muted)
                try #require(pipeline.authorizeVolume(scenario == .rearmed ? session + 2 : session))
            }
            var resumed = false
            for _ in 0..<12 { if try g.signal() { resumed = true } }
            #expect(resumed, "Aborted standby left the authorized graph faded out")
        }
    }
}
