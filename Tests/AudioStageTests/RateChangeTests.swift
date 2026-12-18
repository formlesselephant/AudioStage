import Foundation
import Testing
@testable import AudioStage

@MainActor @Suite("Offline clock and device identity") struct RateChangeTests {
    final class Clock: RateChangeIO {
        var identity = "dac"
        var confirmed = 48000.0
        var written: [Double] = []
        var ticks = 0
        var listening = false
        var isLocked = false
        var onTick: ((Clock) -> Void)?
        func uid() throws -> String { identity }
        func rate() throws -> Double { confirmed }
        func write(_ rate: Double) throws { written.append(rate) }
        func startListening() { listening = true }
        func stopListening() { listening = false }
        func wait(_ duration: Duration) async throws {
            if duration == .milliseconds(5) { ticks += 1 }
            onTick?(self)
        }
    }
    let device = OutputDeviceInfo(id: 11, uid: "dac", name: "fake", sampleRate: 48000, availableSampleRates: [48000,96000])
    @Test func identityBeforeAndAfterWrite() async {
        for late in [false,true] {
            let clock = Clock()
            if late { clock.onTick = { $0.identity = "other"; $0.isLocked = true } }
            else { clock.identity = "other" }
            do {
                _ = try await SampleRateController().switchSampleRate(device: device, to: 96000, transport: clock)
                Issue.record("accepted changed device")
            } catch { #expect(error is CoreAudioError) }
            #expect(!clock.listening && clock.written.count == (late ? 1 : 0))
        }
    }
    @Test func timeoutIsNotConfirmation() async throws {
        let clock = Clock()
        let actual = try await SampleRateController().switchSampleRate(device: device, to: 96000, transport: clock)
        #expect(actual == 48000 && clock.ticks == 160 && !clock.listening)
    }
    @Test func changeBackDuringWriteDoesNotLeaveMutedTap() async {
        let queue = RouteTransactions(), clock = Clock(), hal = RenderLifetimeTests.FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: RealtimeRenderEngine(), hardware: hal)
        let mode = PipelineStartMode.running(.allSystem(excludedProcessIDs: []))
        _ = pipeline.start(mode: mode, explicitOutputDevice: device)
        clock.onTick = { io in
            if io.ticks == 1 { queue.submit(.init(rate: 48000)) { _ in Issue.record("extra worker") } }
            if io.ticks.isMultiple(of: 3) { io.confirmed = io.written.last! }
        }
        queue.submit(.init(rate: 96000)) { request in
            guard let target = request.rate else { return }
            await pipeline.transition(preserveTap: true, prepare: {
                #expect(!hal.registered && hal.currentTarget != nil)
                _ = try? await SampleRateController().switchSampleRate(device: device, to: target, transport: clock)
            }, finish: {
                let updated = OutputDeviceInfo(id: 11, uid: "dac", name: "fake", sampleRate: clock.confirmed, availableSampleRates: device.availableSampleRates)
                _ = pipeline.start(mode: mode, explicitOutputDevice: updated, preserveTapIfPossible: true)
            })
        }
        await queue.drain()
        #expect(clock.written == [96000,48000])
        #expect(pipeline.currentOutputDevice?.sampleRate == 48000 && pipeline.isIOProcRunning)
        #expect(pipeline.stop())
        #expect(!hal.registered && !hal.hasAggregate && hal.currentTarget == nil && !clock.listening)
    }
}
