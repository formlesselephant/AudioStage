import Foundation
import Testing
@testable import AudioStage

struct RequiredIRTests {
    private let rate = 8_000.0

    private func impulses(channelCount: Int, activeChannels: [Int], frames: Int = 16) -> [[Float]] {
        var raw = [[Float]](repeating: [Float](repeating: 0, count: frames), count: channelCount)
        for channel in activeChannels { raw[channel][0] = -1 }
        return raw
    }

    private func prepare(_ raw: [[Float]], usage: BRIRUsage? = nil) throws -> PreparedBRIR {
        let format = try #require(BRIRChannelFormat(channelCount: raw.count))
        let preset = BRIRPreset(filename: "synthetic.wav", displayName: "Synthetic",
            url: URL(fileURLWithPath: "/synthetic.wav"), channelCount: raw.count, format: format,
            sourceSampleRate: rate, durationSeconds: Double(raw[0].count) / rate)
        return try BRIRLibrary.prepareDecodedChannels(raw, preset: preset, format: format,
            sourceSampleRate: rate, targetSampleRate: rate, roomTail: .dry, autoLevel: false, usage: usage)
    }

    @Test func eachFrontSpeakerIsRequiredEvenWhenTheRestAreActive() {
        for (speaker, name) in [(0, "L"), (1, "R")] {
            let channels = (0..<11).filter { $0 != speaker }.map { $0 * 2 }
            let raw = impulses(channelCount: 22, activeChannels: channels)
            for usage in [BRIRUsage.music, .atmos] {
                #expect(throws: BRIRLibraryError.missingRequiredIRs(usage: usage, speakers: [name])) {
                    try prepare(raw, usage: usage)
                }
            }
        }
    }

    @Test func musicAcceptsSparseSpeakersButAnAtmosCacheHitMustRevalidate() throws {
        // FR->L, FL->R and Ls->L only: Music can skip Center and incomplete surround pairs.
        let raw = impulses(channelCount: 14, activeChannels: [1, 2, 8])
        let music = try prepare(raw, usage: .music)
        #expect(music.activeSpeakers == [true, true, false, true, false, false, false, false, false, false, false])
        #expect(music.speakerIRs[0].first == 0 && music.speakerIRs[1].first == -1)
        #expect(music.speakerIRs[2].first == -1 && music.speakerIRs[3].first == 0)

        let expected = BRIRLibraryError.missingRequiredIRs(usage: .atmos, speakers: ["C", "Rs", "Rls", "Rrs"])
        #expect(throws: expected) { try prepare(raw, usage: .atmos) }
        #expect(throws: expected) {
            try BRIRLibrary.validateRequiredIRs(format: music.format, activeSpeakers: music.activeSpeakers, usage: .atmos)
        }
    }

    @Test func atmosRetainsAllSupportedFormatsWithOneEarPerSpeaker() throws {
        // Raw channel indices: 4ch downmix, mirrored 7ch (Center duplicated), 14ch bed and 22ch discrete.
        let fixtures = [(4, [1, 2], 2), (7, [1, 3, 5, 6], 7), (14, [1, 2, 5, 6, 8, 9, 12], 7),
            (22, (0..<11).map { $0 * 2 + $0 % 2 }, 11)]
        for (channels, input, required) in fixtures {
            let raw = impulses(channelCount: channels, activeChannels: input)
            let atmos = try prepare(raw, usage: .atmos)
            #expect(atmos.activeSpeakers == (0..<11).map { $0 < required })
            #expect(atmos.format == BRIRChannelFormat(channelCount: channels))
        }
    }

    @Test func atmosRejectsMissingFoldDestinationsAndDiscreteHeights() throws {
        let missingSides = impulses(channelCount: 7, activeChannels: [1, 5, 6])
        #expect(throws: BRIRLibraryError.missingRequiredIRs(usage: .atmos, speakers: ["Ls", "Rs"])) {
            try prepare(missingSides, usage: .atmos)
        }

        let bedOnly = impulses(channelCount: 22, activeChannels: (0..<7).map { $0 * 2 })
        _ = try prepare(bedOnly, usage: .music)
        #expect(throws: BRIRLibraryError.missingRequiredIRs(usage: .atmos, speakers: ["Vhl", "Vhr", "Ltr", "Rtr"])) {
            try prepare(bedOnly, usage: .atmos)
        }
    }

    @Test func onlyEnergyRetainedByTheSelectedTailCounts() throws {
        var raw = impulses(channelCount: 4, activeChannels: [0], frames: 300)
        let cutoff: Float = 1e-8
        raw[2][0] = cutoff
        raw[3][280] = 1 // Outside the 256-frame tail at 8 kHz.
        #expect(throws: BRIRLibraryError.missingRequiredIRs(usage: .music, speakers: ["R"])) {
            try prepare(raw, usage: .music)
        }
        raw[2][0] = cutoff.nextUp
        let music = try prepare(raw, usage: .music)
        #expect(music.speakerIRs[2].first == cutoff.nextUp)
    }

    @Test func omittedUsagePreservesTheLegacyAnySpeakerCheck() throws {
        let centerOnly = impulses(channelCount: 14, activeChannels: [6])
        let legacy = try prepare(centerOnly)
        #expect(legacy.activeSpeakers == (0..<11).map { $0 == 2 })
        let silent = impulses(channelCount: 14, activeChannels: [])
        #expect(throws: BRIRLibraryError.unreadableFile("BRIR contains only silence")) {
            try prepare(silent)
        }
        #expect(throws: BRIRLibraryError.missingRequiredIRs(usage: .music, speakers: ["L", "R"])) {
            try prepare(silent, usage: .music)
        }
    }
}
