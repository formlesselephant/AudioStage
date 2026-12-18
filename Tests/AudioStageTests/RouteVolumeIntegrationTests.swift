import AudioToolbox
import Testing
@testable import AudioStage

@MainActor @Suite("Route and volume interlocks")
struct RouteVolumeIntegrationTests {
    private let device = OutputDeviceInfo(id: 7, uid: "fake", name: "fake", sampleRate: 96000, availableSampleRates: [])
    private let mode = PipelineStartMode.running(.allSystem(excludedProcessIDs: []))

    // Only synthetic PCM and the real renderer. Withhold the main actor until multiple
    // callbacks have returned, just like a busy control thread during a device change.
    private func render(_ rt: RealtimeRenderEngine, session: UInt64, valid: Bool = true) -> Float {
        let data = UnsafeMutablePointer<Float>.allocate(capacity: 2048)
        data.initialize(repeating: 0.125, count: 2048)
        defer { data.deallocate() }
        var input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: valid ? 4096 : 2048, mData: data))
        var output = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 4096, mData: data + 1024))
        var stamp = AudioTimeStamp()
        _ = rt.processIO(inNow: &stamp, inInputData: &input, outOutputData: &output, session: session)
        return UnsafeBufferPointer(start: data + 1024, count: 1024).map { abs($0) }.max()!
    }

    @Test func invalidLayoutRevokesPendingFirstSignalBeforeControlDelivery() async {
        let rt = RealtimeRenderEngine(), hal = RenderLifetimeTests.FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: rt, hardware: hal)
        var checks: [UInt64] = [], faults = 0
        pipeline.onFirstSignal { checks.append($0) }
        pipeline.onInvalidLayout { faults += 1 }
        pipeline.armVolumeCheck(2)
        _ = pipeline.start(mode: mode, explicitOutputDevice: device)
        let session = rt.gate.session
        #expect(render(rt, session: session) == 0)
        #expect(render(rt, session: session, valid: false) == 0)
        #expect(!pipeline.authorizeVolume(2))
        #expect(render(rt, session: session) == 0)
        for _ in 0..<200 where faults == 0 { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(faults == 1 && checks.isEmpty)
        #expect(!hal.registered)
    }

    @Test func malformedCycleStaysSilentUntilGraphIsReplaced() {
        let rt = RealtimeRenderEngine(), hal = RenderLifetimeTests.FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: rt, hardware: hal)
        _ = pipeline.start(mode: mode, explicitOutputDevice: device)
        let old = rt.gate.session
        for _ in 0..<12 { _ = render(rt, session: old) }
        #expect(render(rt, session: old) > 0)
        #expect(render(rt, session: old, valid: false) == 0)
        #expect(render(rt, session: old) == 0)
        _ = pipeline.start(mode: mode, explicitOutputDevice: device)
        #expect(render(rt, session: old) == 0)
        #expect(render(rt, session: rt.gate.session) > 0)
        _ = pipeline.stop()
    }

    @Test func onlyTapSignalCanTriggerFirstVolumeCheck() throws {
        let rt = RealtimeRenderEngine()
        rt.gate.close()
        rt.configureInput(try #require(TapInputLayout(aggregate: [8, 16], physical: [8], channels: 16, planar: false)))
        rt.setAtmosBRIREngine(try offlineImpulse())
        rt.setDiscreteAtmosMode(active: true, builtInEngine: nil)
        rt.isActive = true
        rt.armVolumeCheck(2)
        rt.gate.open()
        let data = UnsafeMutablePointer<Float>.allocate(capacity: 26 * 256)
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        defer { data.deallocate(); list.unsafeMutablePointer.deallocate() }
        data.initialize(repeating: 0, count: 26 * 256)
        list.unsafeMutablePointer.pointee.mNumberBuffers = 2
        list[0] = AudioBuffer(mNumberChannels: 8, mDataByteSize: 8192, mData: data)
        list[1] = AudioBuffer(mNumberChannels: 16, mDataByteSize: 16384, mData: data + 2048)
        var output = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 2048, mData: data + 6144))
        var time = AudioTimeStamp()
        data[0] = 0.5
        _ = rt.processIO(inNow: &time, inInputData: list.unsafeMutablePointer, outOutputData: &output)
        #expect(!rt.authorizeVolume(2))
        data[2048 + 11] = 0.125 // only a height channel in the verified Tap
        _ = rt.processIO(inNow: &time, inInputData: list.unsafeMutablePointer, outOutputData: &output)
        #expect(UnsafeBufferPointer(start: data + 6144, count: 512).allSatisfy { $0 == 0 })
        #expect(rt.authorizeVolume(2))
    }

    @Test func replacedConnectionCannotConsumeRetiredSignalOrConsent() async {
        let rt = RealtimeRenderEngine(), hal = RenderLifetimeTests.FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: rt, hardware: hal)
        var checks: [UInt64] = []
        pipeline.onFirstSignal { checks.append($0) }
        pipeline.armVolumeCheck(2)
        _ = pipeline.start(mode: mode, explicitOutputDevice: device)
        let old = rt.gate.session
        #expect(render(rt, session: old) == 0)
        pipeline.armVolumeCheck(4)
        _ = pipeline.start(mode: mode, explicitOutputDevice: device)
        #expect(render(rt, session: old) == 0)
        #expect(!pipeline.authorizeVolume(2) && !pipeline.authorizeVolume(4))
        #expect(render(rt, session: rt.gate.session) == 0)
        for _ in 0..<200 where checks.isEmpty { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(checks == [4])
        #expect(!pipeline.authorizeVolume(2))
        #expect(pipeline.authorizeVolume(4))
        #expect(render(rt, session: rt.gate.session) > 0)
        // Reconfiguring the same authorized route does not create another physical connection.
        _ = pipeline.start(mode: mode, explicitOutputDevice: device, preserveTapIfPossible: true)
        #expect(render(rt, session: rt.gate.session) > 0)
        _ = pipeline.stop()
    }
}
