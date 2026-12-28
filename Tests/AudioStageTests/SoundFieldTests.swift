import AppKit
import Testing
@testable import AudioStage

@Suite("Sound field and gain reset")
@MainActor
struct SoundFieldTests {
    @Test("The sound field leans toward what plays and stays inside the speakers")
    func shape() {
        func outline(_ azimuths: [CGFloat]) -> [CGPoint] {
            SoundFieldView.fieldOutline(sources: azimuths.map { ($0, 1) }, lfe: 0)
        }
        for azimuths: [CGFloat] in [[95], [95, 142], [-95, 95], [0, -38, 38, -95, 95, -142, 142]] {
            #expect(outline(azimuths).allSatisfy { hypot($0.x, $0.y) < 0.87 })
        }
        let right = outline([90])
        #expect(right.map(\.x).max()! > 0.8)
        #expect(right.map(\.x).min()! > -0.35)
        #expect(outline([]).allSatisfy { abs(hypot($0.x, $0.y) - 0.20) < 0.001 })
    }

    @Test("The chain breaks only between names, in two lines at most")
    func chain() {
        let width = { (text: String) in CGFloat(text.count) }
        let lines = SignalMonitorWindowController.chainLines("7.1.4 → Room → Equalizer → DAC", width: 18, measure: width)
        #expect(lines == ["7.1.4 → Room →", "Equalizer → DAC"])
        let long = SignalMonitorWindowController.chainLines("7.1.4 → A Very Long Plugin Name Indeed → DAC", width: 16, measure: width)
        #expect(long.count == 2 && long.allSatisfy { $0.count <= 16 } && long[0].hasPrefix("7.1.4") && long[1].hasSuffix("DAC"))
    }

    @Test("Reset saves 0 dB the way letting go of the knob does")
    func gainReset() {
        let gain = GainSlider(range: PreferencesStore.outputGainRange, label: "Output Gain")
        var sent: [(Float, Bool)] = []
        gain.onChange = { sent.append(($0, $1)) }
        gain.show(-3)
        #expect(!gain.resetButton.isHidden)
        gain.resetButton.performClick(nil)
        #expect(sent.count == 1 && sent.first?.0 == 0 && sent.first?.1 == true)
        #expect(gain.resetButton.isHidden)
    }
}
