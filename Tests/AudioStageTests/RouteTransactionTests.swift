import Foundation
import Testing
@testable import AudioStage

@Suite("Offline route transactions") @MainActor
struct RouteTransactionTests {
    let output = OutputDeviceInfo(id: 7, uid: "fake-dac", name: "fake", sampleRate: 48000, availableSampleRates: [48000,96000])
    let mode = PipelineStartMode.running(.allSystem(excludedProcessIDs: []))

    @Test func stoppedWithPreservedTapNeverClaimsRunning() {
        let hal = RenderLifetimeTests.FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: RealtimeRenderEngine(), hardware: hal)
        #expect(pipeline.start(mode: mode, explicitOutputDevice: output) == .running(output))
        #expect(pipeline.stopForConfiguration(preserveTap: true, keepBRIRs: true))
        #expect(!pipeline.isIOProcRunning && hal.currentTarget != nil)
        #expect(pipeline.state == .paused(output))
        #expect(pipeline.stop())
    }

    @Test func cancellationAfterDestructionCannotStrandTap() async {
        let hal = RenderLifetimeTests.FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: RealtimeRenderEngine(), hardware: hal)
        _ = pipeline.start(mode: mode, explicitOutputDevice: output)
        var finishes = 0
        let finished = await pipeline.transition(preserveTap: true, prepare: {
            #expect(!hal.registered && hal.currentTarget != nil)
            withUnsafeCurrentTask { $0?.cancel() }
        }, finish: { finishes += 1 })
        #expect(finished && finishes == 1)
        #expect(!hal.registered && hal.currentTarget == nil)
    }

    @Test func synchronousRestartOwnsCleanup() async {
        let hal = RenderLifetimeTests.FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: RealtimeRenderEngine(), hardware: hal)
        _ = pipeline.start(mode: mode, explicitOutputDevice: output)
        let finished = await pipeline.transition(preserveTap: true, prepare: {
            _ = pipeline.start(mode: mode, explicitOutputDevice: output)
        }, finish: { Issue.record("stale finish") })
        #expect(!finished && pipeline.isIOProcRunning)
        #expect(pipeline.stop())
    }

    @Test func pendingIntentsMergeWithoutLosingScope() async {
        let queue = RouteTransactions()
        var observed: [Double] = []
        queue.submit(.init(rate: 96000)) { current in
            observed.append(current.rate ?? -1)
            if observed.count == 1 {
                for i in 0..<10000 {
                    queue.submit(.init(rate: i.isMultiple(of: 2) ? 192000 : 48000, force: i == 2, reuse: i != 3)) { _ in
                        Issue.record("multiple workers")
                    }
                }
            } else { #expect(current.force && !current.reuse) }
        }
        await queue.drain()
        #expect(observed == [96000, 48000])
    }

    @Test func captureScopeIsIndependentOfRateAndDeviceConsent() {
        let hal = RenderLifetimeTests.FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: RealtimeRenderEngine(), hardware: hal)
        _ = pipeline.start(mode: mode, explicitOutputDevice: output)
        let changed = RoutePlan(request: .init(rate: 48000), device: output, enabled: true,
                                desired: .running(.allSystem(excludedProcessIDs: [100])), pipeline: pipeline)
        #expect(changed.reconnect && !changed.reuse && changed.hardwareRate == nil)
        let denied = RoutePlan(request: .init(rate: 96000), device: output, enabled: false, desired: .paused, pipeline: pipeline)
        #expect(denied.reconnect && denied.hardwareRate == nil)
        let unchanged = RoutePlan(request: .init(rate: 48000), device: output, enabled: true, desired: mode, pipeline: pipeline)
        #expect(!unchanged.reconnect)
        #expect(pipeline.stop())
    }

    @Test func waitingPausedAndStandbyAreDistinctEvenWithoutATap() {
        let hal = RenderLifetimeTests.FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: RealtimeRenderEngine(), hardware: hal)
        _ = pipeline.start(mode: .standby, explicitOutputDevice: output)
        for next: PipelineStartMode in [.waitingForAudio, .paused, .standby] {
            let plan = RoutePlan(request: .init(rate: 48000), device: output, enabled: true, desired: next, pipeline: pipeline)
            #expect(plan.reconnect == (next != .standby))
        }
    }

    @Test func oldStandbyDeadlineCannotStopRestartedRoute() async {
        let hal = RenderLifetimeTests.FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: RealtimeRenderEngine(), hardware: hal)
        _ = pipeline.start(mode: mode, explicitOutputDevice: output)
        let deadline = pipeline.routeRevision
        _ = pipeline.start(mode: mode, explicitOutputDevice: output)
        hal.calls.removeAll()
        let stopped = await pipeline.transition(preserveTap: false, expectedRevision: deadline, finish: {
            Issue.record("expired standby committed")
        })
        #expect(!stopped && pipeline.isIOProcRunning && hal.calls.isEmpty)
        #expect(pipeline.stop())
    }

    @Test func wakeAfterStopSupersedesStandby() async {
        let hal = RenderLifetimeTests.FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: RealtimeRenderEngine(), hardware: hal)
        _ = pipeline.start(mode: mode, explicitOutputDevice: output)
        var playing = false
        let finished = await pipeline.transition(preserveTap: false, expectedRevision: pipeline.routeRevision, prepare: {
            playing = true
        }, finish: {
            _ = pipeline.start(mode: playing ? mode : .standby, explicitOutputDevice: output)
        })
        #expect(finished && pipeline.isIOProcRunning)
        #expect(pipeline.stop())
    }

    @Test func everyStartFailureUnwindsPartialResources() {
        for step in ["createTap", "createAggregate", "register", "start"] {
            let hal = RenderLifetimeTests.FakeHAL()
            let pipeline = AudioPipelineCoordinator(renderEngine: RealtimeRenderEngine(), hardware: hal)
            hal.fail = step
            let state = pipeline.start(mode: mode, explicitOutputDevice: output)
            guard case .error = state else { Issue.record("missing error: \(step)"); continue }
            #expect(!hal.registered && !hal.hasAggregate && hal.currentTarget == nil)
            hal.fail = nil
            #expect(pipeline.start(mode: mode, explicitOutputDevice: output) == .running(output))
            #expect(pipeline.stop())
        }
    }
}
