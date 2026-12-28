import AppKit
import Testing
@testable import AudioStage

@Suite("Sound field and gain reset")
@MainActor
struct SoundFieldTests {
    @Test("The flat shape leans toward what plays and stays inside the speakers")
    func shape() {
        func rim(_ azimuths: [Double]) -> [Double] { TopScene.rim(azimuths.map { ($0, 1) }, reach: 0.84) }
        for azimuths: [Double] in [[95], [95, 142], [0, -38, 38, -95, 95, -142, 142]] {
            #expect(rim(azimuths).allSatisfy { $0 <= 0.84 + 1e-9 })
        }
        let right = rim([90])
        #expect(right[18] > 0.8 && right[54] < 0.3) // 90° and 270°
    }

    @Test("Silence leaves no shape, and bass grows from the centre inside it")
    func silenceAndBass() {
        func layers(_ level: Double, bass: Double) -> (bed: [Double], overhead: [Double], bass: [Double]) {
            TopScene.layers(bed: [(-90, level), (90, level)], overhead: [], bass: bass)
        }
        #expect(layers(0, bass: 0).bed.allSatisfy { $0 == 0 } && layers(0, bass: 0).bass.isEmpty)
        #expect(layers(0.01, bass: 0).bed.max()! < 0.02)
        let alone = layers(0, bass: 0.8)
        #expect(Set(alone.bed).count == 1 && alone.bed[0] > 0.3)
        for shape in [alone, layers(0.7, bass: 1)] {
            #expect(!shape.bass.isEmpty && zip(shape.bass, shape.bed).allSatisfy { $0 <= $1 && $0 > 0 })
        }
    }

    @Test("Quiet music shows, loud music stays short of the limit, and a level rises fast and falls slowly")
    func loudness() {
        func level(_ decibels: Float) -> Double { SoundFieldView.Loudness.level(rms: powf(10, decibels / 20)) }
        #expect(level(-70) == 0 && level(-40) > 0.3 && level(-12) < 0.9 && level(0) == 1)
        func after(_ seconds: Double, from: Double, to: Double, rate: Int) -> Double {
            (0..<Int((seconds * Double(rate)).rounded())).reduce(from) { value, _ in
                SoundFieldView.Loudness.follow(value, toward: to, dt: 1 / Double(rate))
            }
        }
        #expect(after(0.1, from: 0, to: 1, rate: 30) > 0.85)
        #expect(after(0.1, from: 1, to: 0, rate: 30) > 0.85)
        for (from, to) in [(0.0, 1.0), (1.0, 0.0)] {
            #expect(abs(after(0.2, from: from, to: to, rate: 30) - after(0.2, from: from, to: to, rate: 120)) < 0.01)
        }
    }

    @Test("The view comes to rest in silence and wakes with sound")
    func rest() {
        let view = SoundFieldView(frame: NSRect(x: 0, y: 0, width: 340, height: 284))
        func step(_ rms: Float, _ peak: Float) {
            view.update(isRunning: true, isMultichannel: true, roomMask: nil,
                        channelRMS: Array(repeating: rms, count: 12), peakL: peak, peakR: peak)
        }
        #expect(view.isSettled)
        step(0.3, 0.5)
        #expect(!view.isSettled && view.level(of: 0) > 0)
        // The engine's levels only ever decay; they never reach zero.
        for _ in 0..<150 { step(1e-9, 1e-9) }
        #expect(view.isSettled && view.level(of: 0) == 0)
    }

    @Test("Each mode has its own speakers, and the picture fits any window shape")
    func layout() {
        let atmos = SoundFieldView.speakers(isMultichannel: true, roomMask: nil)
        #expect(atmos.count == 11 && atmos.filter(\.isOverhead).map(\.channel) == [8, 9, 10, 11])
        let direct = SoundFieldView.speakers(isMultichannel: false, roomMask: nil)
        #expect(direct.map(\.position.x) == [-1, 1] && direct.allSatisfy { $0.position.z == 0 })
        for size in [CGSize(width: 340, height: 284), CGSize(width: 1600, height: 400), CGSize(width: 340, height: 1000)] {
            let stage = SoundFieldView.stage(in: size)
            let room = RoomGeometry(stage: stage), top = TopGeometry(stage: stage)
            for speaker in atmos {
                #expect(stage.contains(room.project(speaker.position).point))
                #expect(stage.contains(top.point(azimuth: speaker.azimuth, reach: speaker.isOverhead ? 0.5 : 1)))
            }
        }
    }

    @Test("The chosen view is remembered")
    func rememberedView() {
        let values = MemoryTestValues()
        #expect(!PreferencesStore(values: values).showsMonitorTopView)
        PreferencesStore(values: values).showsMonitorTopView = true
        #expect(PreferencesStore(values: values).showsMonitorTopView)
    }

    @Test("Stage Off puts left and right beside the listener; a room keeps its own speakers")
    func stageOff() {
        let direct = SoundFieldView.speakers(isMultichannel: false, roomMask: nil)
        #expect(direct.map(\.label) == ["L", "R"] && direct.map(\.azimuth) == [-90, 90])
        let near = SignalMonitorWindowController.roomMask(for: .nearfield)
        #expect(SoundFieldView.speakers(isMultichannel: false, roomMask: near).map(\.azimuth) == [-38, 38])
        let wide = SignalMonitorWindowController.roomMask(for: .surround6)
        #expect(SoundFieldView.speakers(isMultichannel: false, roomMask: wide).map(\.label) == ["L", "R", "Ls", "Rs", "Lb", "Rb"])
        #expect(SignalMonitorWindowController.roomMask(for: .off, hasCenter: true, engine: 0b11) == nil)
        // Center Focus shows the center, in silence too. While sound passes the engine decides.
        let center = SignalMonitorWindowController.roomMask(for: .nearfield, hasCenter: true)
        #expect(SoundFieldView.speakers(isMultichannel: false, roomMask: center).map(\.label) == ["C", "L", "R"])
        #expect(SignalMonitorWindowController.roomMask(for: .surround6, engine: 0b111) == 0b111)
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

    @Test("A knob change saves in half decibels, an untouched knob keeps its exact value")
    func gainSave() throws {
        let gain = GainSlider(range: PreferencesStore.outputGainRange, label: "Output Gain")
        var sent: [(Float, Bool)] = []
        gain.onChange = { sent.append(($0, $1)) }
        let slider = try #require(gain.subviews.compactMap { $0 as? NSSlider }.first)
        gain.show(-3.3)
        _ = slider.sendAction(slider.action, to: slider.target)
        #expect(sent.last?.0 == -3.3 && sent.last?.1 == true)
        slider.floatValue = -4.2
        _ = slider.sendAction(slider.action, to: slider.target)
        #expect(sent.last?.0 == -4 && sent.last?.1 == true)
    }

    @Test("Bass sinks between fast beats and holds a long note")
    func bassFollowsBeats() {
        var beat = SoundFieldView.BassBeat()
        let dt = 1.0 / 30
        var hit: [Double] = []
        // Eighth notes at 140 bpm, each released over 120 ms as the engine does.
        for frame in 0..<60 {
            let since = (Double(frame) * dt).truncatingRemainder(dividingBy: 60 / 140.0 / 2)
            hit.append(beat.level(rms: 0.25 * Float(exp(-since / 0.12)), dt: dt))
        }
        #expect(hit[20...].min()! < 0.45 * hit[20...].max()!)
        #expect(hit[20...].max()! > 0.7)
        var held = SoundFieldView.BassBeat()
        let long = (0..<60).map { _ in held.level(rms: 0.1, dt: dt) }
        #expect(long.min()! == long.max()!)
        #expect(held.level(rms: 0, dt: dt) == 0)
    }
}
