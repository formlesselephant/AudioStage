import AudioToolbox
import Testing
@testable import AudioStage

@Suite("Offline aggregate layout")
struct InputLayoutTests {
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
