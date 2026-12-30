import Foundation
import Testing
@testable import AudioStage

@MainActor struct RoomHostTests {
    @Test func canonicalNameOnlyReplacesAnAbsentLegacyFile() {
        let old = "Music - Dry Reference.wav", new = "Reference - Dry.wav"
        #expect(BRIRLibrary.resolvedName(old) { $0 == new } == new)
        #expect(BRIRLibrary.resolvedName(old) { _ in true } == old)
        #expect(BRIRLibrary.resolvedName(old) { _ in false } == old)
    }

    private func engine(_ name: String) throws -> MIMOConvolverEngine {
        let preset = BRIRPreset(filename: name, displayName: name, url: URL(string: "memory:room")!,
            channelCount: 4, format: .stereo4ch, sourceSampleRate: 48000, durationSeconds: 0.001)
        let info = try BRIRLibrary.prepareDecodedChannels([[1], [0], [0], [1]], preset: preset,
            format: .stereo4ch, sourceSampleRate: 48000, targetSampleRate: 48000, roomTail: .dry,
            autoLevel: false, usage: .music)
        return try #require(MIMOConvolverEngine(prepared: info))
    }

    @Test func captureScopeRebuildRetainsCompatibleRoomUntilReplacement() async throws {
        let hal = RenderLifetimeTests.FakeHAL()
        let host = AudioPipelineCoordinator(renderEngine: RealtimeRenderEngine(), hardware: hal)
        let dac = OutputDeviceInfo(id: 7, uid: "offline", name: "Fake", sampleRate: 48000, availableSampleRates: [48000])
        let a = try engine("A")
        host.setMusicBRIREngineWhileStopped(a)
        let mode = PipelineStartMode.running(.allSystem(excludedProcessIDs: []))
        try #require(host.start(mode: mode, explicitOutputDevice: dac) == .running(dac))
        let completed = await host.transition(preserveTap: false, finish: {
            #expect(hal.currentTarget == nil)
            #expect(host.activeMusicBRIRPreset?.filename == "A")
            for rate in [48000.0, 96000.0] {
                let request = RoomRequest(rate: rate, autoLevel: false, music: "B", atmos: nil,
                    musicTail: .dry, atmosTail: .dry, updateMusic: true, updateAtmos: false)
                #expect(host.canKeepRooms(for: request, mode: .nearfield) == (rate == 48000))
                #expect(!host.canKeepRooms(for: request, mode: .surround714))
            }
        })
        #expect(completed)
        #expect(host.stop())
        #expect(host.activeMusicBRIRPreset == nil)
    }

    @Test func stoppedPairPublishesBothAndSingleReversalKeepsTheOtherChain() async throws {
        let host = AudioPipelineCoordinator(renderEngine: RealtimeRenderEngine(), hardware: RenderLifetimeTests.FakeHAL())
        let a = try engine("A"), b = try engine("B"), c = try engine("C")
        host.setMusicBRIREngineWhileStopped(a)
        await host.setBRIREnginesBatchSmooth(music: b, updateMusic: true, atmos: c, updateAtmos: true)
        #expect(host.activeMusicBRIRPreset?.filename == "B")
        #expect(host.activeAtmosBRIRPreset?.filename == "C")
        await host.setMusicBRIREngineSmooth(a)
        #expect(host.activeMusicBRIRPreset?.filename == "A")
        #expect(host.activeAtmosBRIRPreset?.filename == "C")
        #expect(host.stop())
    }
}
