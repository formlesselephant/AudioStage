import AudioToolbox
import Testing
@testable import AudioStage

@Suite("Offline aggregate layout")
struct InputLayoutTests {
    @Test func mixedAggregateBypassReadsOnlyTap() throws {
        for widths: [UInt32] in [[8, 16], [16, 8]] {
            let layout = try #require(TapInputLayout(aggregate: widths, physical: [8], channels: 16, planar: false))
            let rt = RealtimeRenderEngine()
            rt.gate.close()
            rt.configureInput(layout)
            rt.isBypassed = true
            rt.setSampleRate(48000)
            rt.setAtmosBRIREngine(try offlineImpulse())
            rt.setDiscreteAtmosMode(active: true, builtInEngine: nil)
            rt.isActive = true
            rt.gate.open()
            let input = AudioBufferList.allocate(maximumBuffers: 2)
            input.unsafeMutablePointer.pointee.mNumberBuffers = 2
            let data = UnsafeMutablePointer<Float>.allocate(capacity: 4096 + 8 + 512)
            defer { data.deallocate(); input.unsafeMutablePointer.deallocate() }
            data.initialize(repeating: 0, count: 4096 + 8 + 512)
            for i in 0..<256 { data[i * 16] = 0.1 }
            data[4096] = 0.3
            let index = widths[0] == 16 ? 0 : 1
            input[index] = AudioBuffer(mNumberChannels: 16, mDataByteSize: 16384, mData: data)
            input[1-index] = AudioBuffer(mNumberChannels: 8, mDataByteSize: 32, mData: data + 4096)
            var output = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 2048, mData: data + 4104))
            var time = AudioTimeStamp()
            for _ in 0..<20 { _ = rt.processIO(inNow: &time, inInputData: input.unsafeMutablePointer, outOutputData: &output) }
            #expect(abs(data[4104 + 510] - 0.1) < 0.00001)
            input[index].mData = nil
            _ = rt.processIO(inNow: &time, inInputData: input.unsafeMutablePointer, outOutputData: &output)
            #expect(data[4104 + 510] == 0)
        }
    }

    @Test func ambiguousOrIncompleteLayoutsAreRejected() throws {
        #expect(TapInputLayout(aggregate: [16,16], physical: [16], channels: 16, planar: false) == nil)
        #expect(TapInputLayout(aggregate: [2,2], physical: [2], channels: 2, planar: false) == nil)
        #expect(TapInputLayout(aggregate: [8], physical: [], channels: 16, planar: false) == nil)
        let widths = Array(repeating: UInt32(1), count: 16)
        let layout = try #require(TapInputLayout(aggregate: widths, physical: [], channels: 16, planar: true))
        let input = AudioBufferList.allocate(maximumBuffers: 16)
        defer { input.unsafeMutablePointer.deallocate() }
        let data = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer { data.deallocate() }
        input.unsafeMutablePointer.pointee.mNumberBuffers = 16
        for i in 0..<16 { input[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 2048, mData: data) }
        #expect(layout.frames(input) == 512)
        input[3].mDataByteSize = 512
        #expect(layout.frames(input) < 0)
        input[3].mDataByteSize = 2048
        input[6].mData = nil
        #expect(layout.frames(input) < 0)
        input.unsafeMutablePointer.pointee.mNumberBuffers = 15
        #expect(layout.frames(input) < 0)
    }

    @MainActor @Test func inconsistentFramesMuteAndRetireOnce() async {
        let hal = RenderLifetimeTests.FakeHAL()
        let rt = RealtimeRenderEngine()
        let pipeline = AudioPipelineCoordinator(renderEngine: rt, hardware: hal)
        let output = OutputDeviceInfo(id: 3, uid: "fake", name: "fake", sampleRate: 48000, availableSampleRates: [])
        var recovered = 0
        pipeline.onInvalidLayout { recovered += 1 }
        _ = pipeline.start(mode: .running(.allSystem(excludedProcessIDs: [])), explicitOutputDevice: output)
        let samples = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
        defer { samples.deallocate() }
        samples.initialize(repeating: 0.25, count: 1024)
        var input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 1024, mData: samples))
        var dest = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 2048, mData: samples + 512))
        var time = AudioTimeStamp()
        for _ in 0..<8 { _ = rt.processIO(inNow: &time, inInputData: &input, outOutputData: &dest, session: rt.gate.session) }
        let silent = UnsafeBufferPointer(start: samples + 512, count: 512).allSatisfy { $0 == 0 }
        #expect(silent)
        for _ in 0..<200 where recovered == 0 { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(recovered == 1 && !hal.registered && hal.currentTarget == nil)
    }

    @MainActor @Test func firstSignalCannotPassOnTimeoutOrStaleConsent() {
        let rt = RealtimeRenderEngine()
        rt.isActive = true
        rt.isBypassed = true
        rt.prepareForFadeIn(waitForSignal: true)
        let samples = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
        samples.initialize(repeating: 0, count: 1024)
        defer { samples.deallocate() }
        var input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 2048, mData: samples))
        var output = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 2048, mData: samples + 512))
        var time = AudioTimeStamp()
        func render() -> Float {
            (samples + 512).update(repeating: 0.9, count: 512)
            _ = rt.processIO(inNow: &time, inInputData: &input, outOutputData: &output)
            return UnsafeBufferPointer(start: samples + 512, count: 512).map { abs($0) }.max()!
        }
        rt.armVolumeCheck(2)
        for _ in 0..<400 { #expect(render() == 0) }
        #expect(!rt.authorizeVolume(2))
        samples.update(repeating: 0.1, count: 512)
        for _ in 0..<400 { #expect(render() == 0) }
        rt.armVolumeCheck(4)
        #expect(!rt.authorizeVolume(2))
        #expect(render() == 0)
        #expect(rt.authorizeVolume(4))
        #expect(!rt.authorizeVolume(4))
        for _ in 0..<30 { _ = render() }
        #expect(render() > 0.09)
    }

    @Test func unequalPlanarOutputNeverWritesPastDeclaredLength() {
        let rt = RealtimeRenderEngine()
        rt.isActive = true
        let samples = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
        samples.initialize(repeating: 0.3, count: 1024)
        defer { samples.deallocate() }
        var input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 2048, mData: samples))
        let output = AudioBufferList.allocate(maximumBuffers: 2)
        defer { output.unsafeMutablePointer.deallocate() }
        output.unsafeMutablePointer.pointee.mNumberBuffers = 2
        output[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 1024, mData: samples + 512)
        output[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 512, mData: samples + 768)
        // Backing storage is larger than advertised so the old bug hits only a canary.
        samples[896] = 0.875
        var time = AudioTimeStamp()
        _ = rt.processIO(inNow: &time, inInputData: &input, outOutputData: output.unsafeMutablePointer)
        #expect(samples[896] == 0.875)
        #expect(samples[767] == 0)
    }
}
