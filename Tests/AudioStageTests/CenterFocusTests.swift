import Foundation
import Testing
@testable import AudioStage

@Suite struct CenterFocusTests {
    @MainActor @Test func absentIsOffButExplicitPreferencesAndProfilesSurvive() throws {
        let name = "FocusTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PreferencesStore(defaults: defaults)
        #expect(!store.isCenterFocusEnabled)
        #expect(!store.currentSettingsProfile(selectedPluginID: nil).isCenterFocusEnabled)
        #expect(defaults.object(forKey: "AudioStage.centerFocusEnabled") == nil)
        let renderer = RealtimeRenderEngine()
        let menu = MenuBarViewModel()
        #expect(!renderer.isCenterFocusEnabled)
        #expect(!menu.isCenterFocusEnabled)
        for enabled in [true, false] {
            defaults.set(enabled, forKey: "AudioStage.centerFocusEnabled")
            let saved = store.currentSettingsProfile(selectedPluginID: nil)
            #expect(saved.isCenterFocusEnabled == enabled)
            store.saveDeviceProfile(saved, for: "device-\(enabled)")
        }
        let restored = PreferencesStore(defaults: defaults)
        for enabled in [true, false] {
            let saved = try #require(restored.deviceProfile(for: "device-\(enabled)"))
            restored.applyDeviceProfileToActivePreferences(saved)
            #expect(restored.isCenterFocusEnabled == enabled)
            #expect(defaults.object(forKey: "AudioStage.centerFocusEnabled") as? Bool == enabled)
        }
    }

    @Test(arguments: [44100.0, 48000, 88200, 96000, 176400, 192000])
    func quarterStrengthSeparatesFrontAndCenter(rate: Double) throws {
        // Isolate FL in the left ear, C in the right. A ratio alone cannot detect common gain errors.
        let preset = BRIRPreset(filename: "probe.wav", displayName: "Probe", url: URL(fileURLWithPath: "/dev/null"),
            channelCount: 14, format: .hesuvi14ch, sourceSampleRate: rate, durationSeconds: 1024/rate)
        var ir = [[Float]](repeating: [Float](repeating: 0, count: 1024), count: 22)
        ir[0][0] = 1; ir[5][0] = 1
        let prepared = PreparedBRIR(preset: preset, sampleRate: rate, roomTail: .control, autoLevelApplied: false,
            appliedAutoGainDB: 0, directPeakDelaySamples: 0, format: preset.format, speakerIRs: ir,
            activeSpeakers: (0..<11).map { $0 < 3 }, maxIRLength: 1024)
        let e = try #require(MIMOConvolverEngine(prepared: prepared))
        var input = [Float](repeating: 0, count: 512), l = input, r = input
        for enabled in [false, true, false] {
            for k in 0...100 {
                input[0] = k == 100 ? 1 : 0
                e.renderStereo(inLeft: input, inRight: input, frames: 512, modeRaw: 1,
                    wideEnvelopment: false, centerFocus: enabled, destLeft: &l, destRight: &r)
            }
            let high = Float(exp(-2 * Double.pi * 200 / rate))
            let fl: Float = enabled ? 1 - high * 0.055 : 1
            let c: Float = enabled ? high * 0.117 * sqrtf(2) : 0
            #expect(abs(l[0] - fl) < 0.0001)
            #expect(abs(r[0] - c) < 0.0001)
        }
    }
}
