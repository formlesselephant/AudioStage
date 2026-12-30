import AppKit
import AudioToolbox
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

    @Test("The output bars ease up and down while the dot keeps the true peak", arguments: [30.0, 60.0])
    func outputBars(rate: Double) {
        let view = SoundFieldView(frame: NSRect(x: 0, y: 0, width: 340, height: 284))
        func run(_ seconds: Double, _ peak: Float, running: Bool = true) -> [Double] {
            (0..<Int((seconds * rate).rounded())).map { _ in
                view.update(isRunning: running, isMultichannel: false, roomMask: nil,
                            channelRMS: Array(repeating: 0, count: 12), peakL: peak, peakR: peak, dt: 1 / rate)
                return view.outputBar.level
            }
        }
        let rise = run(0.2, 0.5) // -6 dBFS
        #expect(rise[0] < -12 && rise.last! > -6.2 && rise == rise.sorted())
        #expect(view.outputBar.hold == 0.5, "the dot is there at once")
        // A tenth of a second between two hits loses 2 dB, not the whole bar.
        let gap = run(0.1, 0)
        #expect(abs(gap.last! - rise.last! + 2) < 0.01 && view.outputBar.hold == 0.5)
        // Stopping lets the bar run out instead of dropping it.
        let stop = run(0.5, 0, running: false)
        #expect(abs(stop.last! - gap.last! + 10) < 0.01 && view.outputBar.hold == 0 && !view.isSettled)
        _ = run(2, 0, running: false)
        #expect(view.outputBar.level == -48 && view.isSettled)
    }

    @Test("The monitor returns to its last place without the tiling it had")
    func monitorFrame() throws {
        let suite = "monitor-frame-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func window() -> NSWindow {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 284),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            return window
        }
        let screen = try #require(NSScreen.main).visibleFrame
        let place = NSRect(x: screen.minX + 40, y: screen.minY + 60, width: 420, height: 380)
        let first = window(), second = window(), third = window()
        first.setFrame(place, display: false)
        SignalMonitorWindowController.saveFrame(of: first, in: defaults)
        SignalMonitorWindowController.restoreFrame(of: second, in: defaults)
        #expect(second.frame == place)

        // As AppKit's autosave left it for a tiled window.
        let saved = try #require(defaults.string(forKey: SignalMonitorWindowController.frameKey))
        defaults.set(saved + #"{"tilingState":{"tilingPosition":9,"normalizedSize":1}}"#,
                     forKey: SignalMonitorWindowController.frameKey)
        SignalMonitorWindowController.restoreFrame(of: third, in: defaults)
        #expect(third.frame == place && !third.frameDescriptor.contains("tilingState"))
    }

    @Test("The room is drawn with its sound, and nothing is drawn anew while nothing changes")
    func roomFrame() throws {
        let view = SoundFieldView(frame: NSRect(x: 0, y: 0, width: 340, height: 284))
        func step(_ rms: Float) -> Bool {
            view.update(isRunning: true, isMultichannel: true, roomMask: nil,
                        channelRMS: Array(repeating: rms, count: 12), peakL: 0, peakR: 0)
        }
        func frame() throws -> Data {
            try #require(view.renderOffscreen(scale: 1)?.dataProvider?.data) as Data
        }
        #expect(step(0))
        let silent = try frame()
        #expect(Set(silent).count > 8) // edges and cabinets, not only the ground
        #expect(!step(0) && !step(0))
        #expect(step(0.3))
        #expect(try frame() != silent)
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

    @Test("A cabinet covers what hangs on the wall beside it, not what reaches out in front of it")
    func occlusion() throws {
        let geometry = RoomGeometry(stage: SoundFieldView.stage(in: CGSize(width: 900, height: 560)))
        let speakers = SoundFieldView.speakers(isMultichannel: true, roomMask: nil)
        let side = try #require(speakers.first { $0.label == "Ls" })
        let box = Cabinet(side, geometry: geometry)
        // A stem from the wall level with the box and behind it: hidden at the wall, clear at its far end.
        let wall = Vector(-geometry.xScale, side.position.y, side.position.z + 0.17)
        let part = box.uncovered(from: wall, to: wall + Vector(0.36, 0, 0))
        #expect(part.head == 0 && part.tail > 0 && part.tail < 1)
        // In front of the box, nearer the eye, all of it shows.
        let near = wall + Vector(0, 0, -0.34)
        let clear = box.uncovered(from: near, to: near + Vector(0.36, 0, 0))
        #expect(clear.head >= clear.tail)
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
        let wide = SignalMonitorWindowController.roomMask(for: .surround714)
        #expect(SoundFieldView.speakers(isMultichannel: false, roomMask: wide).map(\.label) == ["C", "L", "R", "Ls", "Rs", "Lb", "Rb", "Tfl", "Tfr", "Trl", "Trr"])
        #expect(SignalMonitorWindowController.roomMask(for: .off, hasCenter: true, engine: 0b11) == nil)
        // Center Focus shows the center, in silence too. While sound passes the engine decides.
        let center = SignalMonitorWindowController.roomMask(for: .nearfield, hasCenter: true)
        #expect(SoundFieldView.speakers(isMultichannel: false, roomMask: center).map(\.label) == ["C", "L", "R"])
        #expect(SignalMonitorWindowController.roomMask(for: .surround714, engine: 0b111) == 0b111)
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

    @Test("Past either end of the track the gain is that end, whatever the slider says")
    func gainPinned() {
        let range = -6.0...10.0
        func pinned(_ value: Double, _ x: CGFloat) -> Double { GainSlider.pinned(value, pointer: x, width: 200, range: range) }
        #expect(pinned(-6, 260) == 10) // Flipped past the right edge.
        #expect(pinned(10, -40) == -6)
        #expect(pinned(3, 0) == 3 && pinned(3, 100) == 3 && pinned(3, 200) == 3)
    }

    @Test("Levels go silent once render callbacks stop, and return with them")
    func staleTelemetry() {
        var watch = CallbackWatch()
        let readings: [(UInt64, Double)] = [(5, 0), (6, 0.03), (6, 0.2), (6, 0.4), (7, 5)]
        let stale = readings.map { watch.isStale(count: $0.0, now: $0.1) }
        #expect(stale == [true, false, false, true, false])
        var t = RenderTelemetrySnapshot()
        t.channelRMS[0] = 0.5
        t.outPeakL = 0.5
        t.limiterGRdB = -2
        t.dspPeakLoadPercent = 40
        let silent = CallbackWatch.silenced(t)
        #expect(silent.channelRMS == Array(repeating: 0, count: 12))
        #expect(silent.outPeakL == 0 && silent.limiterGRdB == 0 && silent.dspPeakLoadPercent == 0)
    }

    /// Plays 20 blocks of a sine on both channels, or opposite on the two, and returns what came out and was measured.
    private func play(_ frequency: Double, telemetry: Bool, opposite: Bool = false, stage: SpatialMode = .off)
        -> (output: [Float], bass: Float) {
        let rt = RealtimeRenderEngine()
        let frames = 512
        let input = UnsafeMutablePointer<Float>.allocate(capacity: frames * 2)
        let output = UnsafeMutablePointer<Float>.allocate(capacity: frames * 2)
        input.initialize(repeating: 0, count: frames * 2)
        output.initialize(repeating: 0, count: frames * 2)
        defer { input.deallocate(); output.deallocate() }
        rt.gate.close()
        rt.configureInput(TapInputLayout(aggregate: [2], physical: [], channels: 2, planar: false)!)
        rt.spatialMode = stage
        rt.setSampleRate(48_000)
        rt.isTelemetryEnabled = telemetry
        rt.isActive = true
        rt.gate.open()
        defer { rt.gate.close() }
        var played: [Float] = []
        var time = AudioTimeStamp()
        for block in 0..<20 {
            for i in 0..<frames {
                let value = Float(0.25 * sin(2 * .pi * frequency * Double(block * frames + i) / 48_000))
                input[i * 2] = value
                input[i * 2 + 1] = opposite ? -value : value
            }
            var source = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 2, mDataByteSize: UInt32(frames * 8), mData: input))
            var sink = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 2, mDataByteSize: UInt32(frames * 8), mData: output))
            _ = rt.processIO(inNow: &time, inInputData: &source, outOutputData: &sink)
            played += UnsafeBufferPointer(start: output, count: frames * 2)
        }
        return (played, rt.readTelemetrySnapshot().channelRMS[3])
    }

    @Test("Stereo publishes the lows of the mix for the monitor and leaves the audio as it was",
          arguments: [SpatialMode.off, .nearfield])
    func stereoBass(stage: SpatialMode) {
        let low = play(60, telemetry: true, stage: stage)
        // A 0.25 sine has an RMS of 0.177, and 60 Hz sits an octave under the 120 Hz corner.
        #expect(low.bass > 0.15 && low.bass < 0.2)
        #expect(play(2_000, telemetry: true, stage: stage).bass < 0.002)
        #expect(play(60, telemetry: true, opposite: true, stage: stage).bass == 0)
        #expect(low.output.contains { $0 != 0 })
        #expect(low.output == play(60, telemetry: false, stage: stage).output)
    }

    @Test("Stereo shows bass and comes to rest in silence")
    func stereoBassView() {
        let view = SoundFieldView(frame: NSRect(x: 0, y: 0, width: 340, height: 284))
        func step(_ bass: Float) {
            var rms = [Float](repeating: 0, count: 12)
            rms[3] = bass
            view.update(isRunning: true, isMultichannel: false, roomMask: nil, channelRMS: rms, peakL: 0, peakR: 0)
        }
        step(0.2)
        #expect(!view.isSettled && view.level(of: 3) > 0.5)
        for _ in 0..<60 { step(0) }
        #expect(view.isSettled && view.level(of: 3) == 0)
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
