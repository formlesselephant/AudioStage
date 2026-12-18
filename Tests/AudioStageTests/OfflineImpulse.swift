import Foundation
import Testing
@testable import AudioStage

func offlineImpulse(rate: Double = 48000, delay: Int = 0) throws -> MIMOConvolverEngine {
    let n = max(1024, delay + 1)
    let preset = BRIRPreset(filename: "synthetic.wav", displayName: "Synthetic", url: URL(fileURLWithPath: "/dev/null"),
                            channelCount: 4, format: .stereo4ch, sourceSampleRate: rate, durationSeconds: Double(n) / rate)
    var ir = Array(repeating: Array(repeating: Float.zero, count: n), count: 22)
    ir[0][delay] = 1
    ir[3][delay] = 1
    let prepared = PreparedBRIR(preset: preset, sampleRate: rate, roomTail: .control, autoLevelApplied: false,
        appliedAutoGainDB: 0, directPeakDelaySamples: delay, format: .stereo4ch, speakerIRs: ir,
        activeSpeakers: (0..<11).map { $0 < 2 }, maxIRLength: n)
    return try #require(MIMOConvolverEngine(prepared: prepared))
}
