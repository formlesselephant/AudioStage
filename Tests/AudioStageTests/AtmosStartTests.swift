import CoreAudio
import Testing
@testable import AudioStage

/// The whole start path with a 16-channel tap, not just the renderer.
@MainActor @Suite struct AtmosStartTests {
    private final class Graph: PipelineHardware {
        let rt = RealtimeRenderEngine()
        var currentTarget: TapTarget?
        var registered = false
        func prepare(target: TapTarget, deviceUID: String, reuseTap: Bool, renderer: RealtimeRenderEngine) throws {
            var channels = 2
            if case .multichannelDevice = target { channels = 16 }
            renderer.configureInput(try #require(TapInputLayout(aggregate: [UInt32(channels)], physical: [], channels: channels, planar: false)))
            renderer.configureSchedule(fixedFrames: 512)
            currentTarget = target; registered = true
        }
        func start() {}
        func pause() {}
        func unregister() { registered = false }
        func destroyAggregate() {}
        func destroyTap() { currentTarget = nil }

        func peak(channels: Int, active: [Int]) -> Float {
            var x = [Float](repeating: 0, count: 512 * channels), y = [Float](repeating: 0, count: 1024)
            var peak: Float = 0, stamp = AudioTimeStamp()
            for block in 0..<60 {
                for i in 0..<512 { for c in active { x[i * channels + c] = Float(sin(Double(block * 512 + i) * 0.05)) * 0.1 } }
                x.withUnsafeMutableBytes { input in y.withUnsafeMutableBytes { output in
                    var a = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(input.count), mData: input.baseAddress))
                    var b = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(output.count), mData: output.baseAddress))
                    _ = rt.processIO(inNow: &stamp, inInputData: &a, outOutputData: &b, session: rt.gate.session)
                } }
                peak = max(peak, y.map(abs).max()!)
            }
            return peak
        }
    }

    @Test(arguments: SpatialMode.allCases, [false, true])
    func stereoAndAtmosPlayAfterEveryStart(_ mode: SpatialMode, _ room: Bool) throws {
        let graph = Graph(), pipeline = AudioPipelineCoordinator(renderEngine: graph.rt, hardware: graph)
        var layoutErrors = 0
        pipeline.onInvalidLayout { layoutErrors += 1 }
        // 16 and 24 kHz: a headset in call mode. A kept tap is what a rate switch uses.
        for (rate, keepTap) in [(48000.0, false), (96000, true), (24000, true), (16000, false), (32000, true), (44100, false)] {
            let dac = OutputDeviceInfo(id: 7, uid: "dac", name: "Offline", sampleRate: rate, availableSampleRates: [])
            let receiver = VirtualReceiverDevice(id: 8, uid: "receiver", name: "Offline", inputChannels: 16, outputChannels: 16)
            #expect(pipeline.stopForConfiguration(preserveTap: keepTap, keepBRIRs: false))
            if room {
                pipeline.setMusicBRIREngineWhileStopped(try UpmixTests.room(rate: rate))
                pipeline.setAtmosBRIREngineWhileStopped(try UpmixTests.room(rate: rate))
            }
            pipeline.setSpatialMode(mode)
            // Atmos, then stereo capture, then Atmos again: nothing may leak between them.
            for atmos in [true, false, true] {
                let state = pipeline.start(mode: atmos ? .runningAtmos714(physicalOutput: dac, virtualDevice: receiver)
                    : .running(.allSystem(excludedProcessIDs: [])), explicitOutputDevice: dac)
                guard case .running = state else { Issue.record("did not start: \(state)"); return }
                let channels = atmos ? 16 : 2
                let stereo = graph.peak(channels: channels, active: [0, 1])
                #expect(stereo > 0.01, "stereo is silent, atmos mode \(atmos)")
                #expect((graph.rt.upmix.renderCount > 0) == (room && mode == .surround714))
                if atmos {
                    let bed = graph.peak(channels: channels, active: [2, 4, 5])
                    #expect(bed > 0.01, "multichannel is silent")
                }
            }
        }
        RunLoop.main.run(until: .now + 0.05)
        #expect(layoutErrors == 0)
        pipeline.stop()
    }
}
