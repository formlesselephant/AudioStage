import AudioToolbox
import Foundation
import Testing
import Synchronization
@testable import AudioStage

@Suite("Render ownership and quiescence")
struct RenderLifetimeTests {
    final class Token {}
    final class WeakToken {
        weak var value: Token?
        init(_ token: Token?) { value = token }
    }

    @MainActor final class FakeHAL: PipelineHardware {
        var registered = false
        var hasAggregate = false
        var currentTarget: TapTarget?
        var calls: [String] = []
        var fail: String?
        func step(_ label: String) throws {
            calls.append(label)
            if label == fail { throw CoreAudioError.osStatus(-1, label) }
        }
        func prepare(target: TapTarget, deviceUID: String, reuseTap: Bool, renderer: RealtimeRenderEngine) throws {
            #expect(renderer.gate.drained)
            try step("prepare")
            if !reuseTap || currentTarget != target { try step("createTap") }
            currentTarget = target
            try step("createAggregate")
            hasAggregate = true
            try step("register")
            registered = true
        }
        func start() throws { try step("start") }
        func pause() throws { try step("pause") }
        func unregister() throws { try step("unregister"); registered = false }
        func destroyAggregate() throws { try step("aggregate"); hasAggregate = false }
        func destroyTap() throws { try step("tap"); currentTarget = nil }
    }

    private let device = OutputDeviceInfo(id: 101, uid: "fake", name: "offline", sampleRate: 96000, availableSampleRates: [])
    private let mode = PipelineStartMode.running(.allSystem(excludedProcessIDs: []))

    private static func render(_ renderer: RealtimeRenderEngine, session: UInt64) -> Float {
        let data = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
        defer { data.deallocate() }
        data.initialize(repeating: 0.25, count: 1024)
        var input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 2048, mData: data))
        var output = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 2048, mData: data + 512))
        var timestamp = AudioTimeStamp()
        _ = renderer.processIO(inNow: &timestamp, inInputData: &input, outOutputData: &output, session: session)
        return data[1023]
    }

    // Construct the fake block outside MainActor, just like the real IOProc. Only the
    // isolated test double waits; no locks or test hooks are installed in production.
    private final class StalledUnit: Sendable {
        let release = DispatchSemaphore(value: 0)
        let entered = Atomic<Bool>(false)
        let reentered = Atomic<Bool>(false)
        func makeBlock() -> AURenderBlock {
            { [self] flags, time, count, bus, data, pull in
                // A slow sanitizer run must not silently release the reader before
                // the assertions. Only the test releases it (also via defer on throw).
                if entered.exchange(true, ordering: .acquiringAndReleasing) {
                    reentered.store(true, ordering: .releasing)
                    return -1
                }
                release.wait()
                return pull?(flags, time, count, bus, data) ?? -1
            }
        }
    }

    @MainActor @Test func stalledFakeAUKeepsItsBlockAndBuffersAliveUntilCallbackExit() async throws {
        let rt = RealtimeRenderEngine(), hal = FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: rt, hardware: hal)
        let unit = StalledUnit()
        defer { unit.release.signal() }
        let finished = Atomic<Bool>(false)
        pipeline.setAURenderBlockWhileStopped(unit.makeBlock())
        #expect(pipeline.start(mode: mode, explicitOutputDevice: device) == .running(device))
        let session = rt.gate.session
        DispatchQueue.global().async {
            _ = Self.render(rt, session: session)
            finished.store(true, ordering: .releasing)
        }
        for _ in 0..<500 {
            if unit.entered.load(ordering: .acquiring) { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        let didEnter = unit.entered.load(ordering: .acquiring)
        try #require(didEnter)
        #expect(Self.render(rt, session: session) == 0)
        #expect(!pipeline.stopForConfiguration(preserveTap: true, keepBRIRs: true))
        pipeline.setAURenderBlockWhileStopped(nil)
        #expect(!pipeline.isAUDetached)
        let reentered = unit.reentered.load(ordering: .acquiring)
        let exitedBeforeRelease = finished.load(ordering: .acquiring)
        #expect(!reentered)
        #expect(!exitedBeforeRelease)
        unit.release.signal()
        for _ in 0..<500 {
            if finished.load(ordering: .acquiring) { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        let didFinish = finished.load(ordering: .acquiring)
        try #require(didFinish)
        #expect(pipeline.stop())
        #expect(pipeline.detachAU())
        #expect(pipeline.start(mode: mode, explicitOutputDevice: device) == .running(device))
        #expect(Self.render(rt, session: session) == 0)
        #expect(Self.render(rt, session: rt.gate.session) > 0)
        #expect(pipeline.stop())
    }

    @MainActor @Test func coalescedEventsReachMainWithoutPolling() async throws {
        let events = RenderEvents()
        let bits = Atomic<UInt32>(0)
        events.listen(.clipGuard) { bits.bitwiseOr(1, ordering: .releasing) }
        events.listen(.multichannel) { bits.bitwiseOr(2, ordering: .releasing) }
        for _ in 0..<100 { events.post(.clipGuard); events.post(.multichannel) }
        for _ in 0..<500 {
            if bits.load(ordering: .acquiring) == 3 { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(bits.load(ordering: .acquiring) == 3)
        withExtendedLifetime(events) {}
    }

    @MainActor @Test func externalRateChangeRequiresActualDrainEvenWithReusableTap() async throws {
        let rt = RealtimeRenderEngine(), hal = FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: rt, hardware: hal)
        pipeline.setAURenderBlockWhileStopped { _, _, _, _, _, _ in 0 }
        #expect(pipeline.start(mode: mode, explicitOutputDevice: device) == .running(device))
        let oldSession = rt.gate.session
        try #require(rt.gate.enter(oldSession))
        pipeline.setAURenderBlockWhileStopped(nil)
        #expect(!pipeline.isAUDetached)
        let swapped = await pipeline.setAURenderBlockSmooth(nil)
        #expect(!swapped)
        #expect(!pipeline.isAUDetached)
        #expect(!pipeline.stopForConfiguration(preserveTap: true, keepBRIRs: true))
        #expect(!pipeline.canConfigureWhileStopped)
        #expect(!pipeline.detachAU())
        #expect(hal.registered)
        rt.gate.leave()
        #expect(pipeline.stopForConfiguration(preserveTap: true, keepBRIRs: true))
        #expect(pipeline.canConfigureWhileStopped)
        #expect(hal.currentTarget != nil)
        pipeline.setAURenderBlockWhileStopped(nil)
        #expect(pipeline.isAUDetached)
        #expect(pipeline.start(mode: mode, explicitOutputDevice: device, preserveTapIfPossible: true) == .running(device))
        #expect(!rt.gate.enter(oldSession))
        #expect(pipeline.stop())
        #expect(hal.currentTarget == nil)
    }

    @MainActor @Test(arguments: ["pause", "unregister", "aggregate", "tap"])
    func failureCannotStartANewGraphUntilTeardownSucceeds(_ step: String) {
        let rt = RealtimeRenderEngine(), hal = FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: rt, hardware: hal)
        #expect(pipeline.start(mode: mode, explicitOutputDevice: device) == .running(device))
        let session = rt.gate.session
        hal.fail = step
        hal.calls = []
        #expect(!pipeline.stop())
        #expect(hal.calls.last == step)
        #expect(!rt.gate.enter(session))
        _ = pipeline.start(mode: mode, explicitOutputDevice: device)
        #expect(!hal.calls.contains("prepare"))
        hal.fail = nil
        #expect(pipeline.stop())
        #expect(!hal.registered)
        #expect(hal.currentTarget == nil)
    }

    @MainActor @Test func staleSuspensionCannotClearNewSessionsBlock() async throws {
        let rt = RealtimeRenderEngine(), hal = FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: rt, hardware: hal)
        #expect(pipeline.start(mode: mode, explicitOutputDevice: device) == .running(device))
        let job = Task { @MainActor in await pipeline.setAURenderBlockSmooth(nil) }
        // The simulated HAL does not deliver a fade acknowledgement.
        try await Task.sleep(for: .milliseconds(12))
        #expect(pipeline.stop())
        pipeline.setAURenderBlockWhileStopped { _, _, _, _, _, _ in 0 }
        #expect(pipeline.start(mode: mode, explicitOutputDevice: device) == .running(device))
        let committed = await job.value
        #expect(!committed)
        #expect(!pipeline.isAUDetached)
        #expect(pipeline.stop())
    }

    @MainActor @Test func cancellationBeforeStopDoesNotConsumeTapOrDetachAU() async {
        let rt = RealtimeRenderEngine(), hal = FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: rt, hardware: hal)
        pipeline.setAURenderBlockWhileStopped { _, _, _, _, _, _ in -1 }
        #expect(pipeline.start(mode: mode, explicitOutputDevice: device) == .running(device))
        let first = rt.gate.session
        let operation = Task { @MainActor in await pipeline.transition(preserveTap: true, finish: {}) }
        operation.cancel()
        let stopped = await operation.value
        #expect(!stopped)
        #expect(pipeline.isIOProcRunning)
        #expect(!pipeline.isAUDetached)
        #expect(rt.gate.session == first)
        #expect(pipeline.stop())
    }

    @MainActor @Test func oneThousandOfflineSessionChangesRejectLateCallbacks() throws {
        let rt = RealtimeRenderEngine(), hal = FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: rt, hardware: hal)
        for i in 0..<1000 {
            let old = rt.gate.session
            let output = OutputDeviceInfo(id: device.id, uid: device.uid, name: device.name,
                                          sampleRate: i.isMultiple(of: 2) ? 48000 : 96000, availableSampleRates: [])
            let result = pipeline.start(mode: mode, explicitOutputDevice: output, preserveTapIfPossible: true)
            guard case .running = result, Self.render(rt, session: old) == 0,
                  Self.render(rt, session: rt.gate.session) > 0 else {
                Issue.record("wrong session at iteration \(i)")
                return
            }
        }
        #expect(pipeline.stop())
        #expect(!hal.registered)
        #expect(hal.currentTarget == nil)
        #expect(hal.calls.filter { $0 == "start" }.count == 1000)
    }

    @MainActor @Test func startupFailureUnwindsInOrder() {
        let hal = FakeHAL()
        let pipeline = AudioPipelineCoordinator(hardware: hal)
        hal.fail = "start"
        let result = pipeline.start(mode: mode, explicitOutputDevice: device)
        guard case .error = result else { Issue.record("expected failed start"); return }
        #expect(Array(hal.calls.suffix(4)) == ["pause", "unregister", "aggregate", "tap"])
        #expect(pipeline.canConfigureWhileStopped)
        #expect(hal.currentTarget == nil)
    }

    @Test func closeDoesNotAcknowledgeAReaderOrAllowOverlappingEntry() {
        let gate = RenderGate()
        let session = gate.session
        #expect(gate.enter(session))
        #expect(!gate.enter(session))
        gate.close()
        #expect(!gate.drained)
        #expect(!gate.enter(session))
        gate.leave()
        #expect(gate.drained)
        gate.advanceSession()
        gate.open()
        #expect(!gate.enter(session))
        #expect(gate.enter(gate.session))
        gate.leave()
    }

    @Test func retirementCannotBeFakedByTimeoutOrAnUnrelatedCallback() async throws {
        let gate = RenderGate()
        let slot = RenderSlot<Token>()
        var first: Token? = Token()
        let weakFirst = WeakToken(first)
        slot.replaceWhileDrained(first)
        first = nil
        #expect(gate.enter(gate.session))
        #expect(slot.active.load(ordering: .acquiring) != 0)
        let next = Token()
        slot.begin(next)
        #expect(slot.publish(next, gate: gate))
        try await Task.sleep(for: .milliseconds(110))
        #expect(!gate.enter(gate.session))
        #expect(!slot.collect(gate: gate))
        #expect(!slot.publish(Token(), gate: gate))
        #expect(weakFirst.value != nil)
        gate.leave()
        #expect(gate.enter(gate.session)) // a later reader is not using the retired slot
        #expect(slot.collect(gate: gate))
        #expect(weakFirst.value == nil)
        gate.leave()
    }

    @Test func repeatedTransitionsDrainAndClearPendingOnStop() {
        let gate = RenderGate()
        let slot = RenderSlot<Token>()
        slot.replaceWhileDrained(Token())
        for _ in 0..<1000 {
            let old = WeakToken(slot.current)
            guard gate.enter(gate.session) else { Issue.record("admission failed"); return }
            let next = Token()
            slot.begin(next)
            guard slot.publish(next, gate: gate), old.value != nil else { Issue.record("early release"); return }
            gate.leave()
            guard slot.collect(gate: gate), old.value == nil else { Issue.record("resource not retired"); return }
        }
        gate.close()
        let final = WeakToken(slot.current)
        slot.begin(Token())
        slot.replaceWhileDrained(nil)
        #expect(final.value == nil)
        #expect(slot.active.load(ordering: .acquiring) == 0)
        #expect(slot.incoming.load(ordering: .acquiring) == 0)
    }
}
