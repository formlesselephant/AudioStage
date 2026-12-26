import Foundation
import Testing
@testable import AudioStage

@MainActor @Suite("Atmos entry rate and Stereo preferences") struct AtmosRateTests {
    @Test func autoRateIsStereoOnly() {
        let values = MemoryTestValues()
        let prefs = PreferencesStore(values: values)
        #expect(!prefs.isAutoSampleRateEnabled)
        values.set(true, forKey: "AudioStage.autoSampleRateEnabled")
        #expect(prefs.isAutoSampleRateEnabled)
        prefs.sourceMode = .atmos714
        #expect(!prefs.isAutoSampleRateEnabled)
        prefs.isAutoSampleRateEnabled = false // delayed menu action
        prefs.sourceMode = .selectedApps
        #expect(prefs.isAutoSampleRateEnabled)
        prefs.isAutoSampleRateEnabled = false
        prefs.sourceMode = .atmos714
        prefs.isAutoSampleRateEnabled = true
        prefs.sourceMode = .allSystemAudio
        #expect(!prefs.isAutoSampleRateEnabled)
    }

    @Test func staleStereoHintCannotReclockAtmos() {
        let pipeline = AudioPipelineCoordinator(renderEngine: RealtimeRenderEngine(), hardware: RenderLifetimeTests.FakeHAL())
        let dac = OutputDeviceInfo(id: 11, uid: "dac", name: "fake", sampleRate: 96000, availableSampleRates: [44100,48000,96000,192000])
        let bh = VirtualReceiverDevice(id: 12, uid: "bh", name: "virtual", inputChannels: 16, outputChannels: 16)
        for rate in [44100.0,48000,192000] {
            let plan = RoutePlan(request: .init(rate: rate), device: dac, enabled: true,
                                 desired: .runningAtmos714(physicalOutput: dac, virtualDevice: bh), pipeline: pipeline)
            #expect(plan.hardwareRate == nil)
        }
    }
}
