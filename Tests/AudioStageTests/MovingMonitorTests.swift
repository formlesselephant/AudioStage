import AppKit
import Testing
@testable import AudioStage

@Suite("Moving speakers in Monitor")
@MainActor
struct MovingMonitorTests {
    enum Projection: String, Sendable { case room = "3d", top }
    enum Look: String, Sendable {
        case light, dark
        var name: NSAppearance.Name { self == .dark ? .darkAqua : .aqua }
    }

    private static func point(_ azimuth: Double, _ elevation: Double = 0, db: Float = -18) -> MovingPoint {
        // MovingPoint is already in Monitor coordinates (right positive).
        MovingPoint(azimuth: azimuth, elevation: elevation, rms: powf(10, db / 20))
    }

    private static let examples = [point(-59, 6, db: -15), point(48, 12, db: -19),
                                   point(-23, 63, db: -21), point(130, 33, db: -24)]
    private static let original: [Float] = [0.12, 0.10, 0.14, 0.075, 0.08, 0.07, 0.06, 0.05,
                                            0.05, 0.06, 0.045, 0.04]
    private static let residual: [Float] = [0.075, 0.052, 0.12, 0.075, 0.048, 0.04, 0.052, 0.044,
                                            0.036, 0.036, 0.041, 0.026]
    private static let scale = 2

    private func makeView(_ projection: Projection = .room, _ look: Look = .dark) throws -> SoundFieldView {
        let view = SoundFieldView(frame: NSRect(x: 0, y: 0, width: 720, height: 480))
        view.appearance = try #require(NSAppearance(named: look.name))
        // A detached view switches projection without reading the system motion preference.
        view.showsTopView = projection == .top
        view.layoutSubtreeIfNeeded()
        return view
    }

    private func advance(_ view: SoundFieldView, _ movers: [MovingPoint], frames: Int = 12,
                         reduce: Bool = true, rms: [Float] = Self.original) {
        for _ in 0..<frames {
            view.update(isRunning: true, isMultichannel: true, roomMask: nil, channelRMS: rms,
                        peakL: 0.36, peakR: 0.28, dt: 1.0 / 30, reducesMotion: reduce, moving: movers)
        }
    }

    private func countLabel(_ view: SoundFieldView) -> NSTextField? {
        view.subviews.compactMap { $0 as? NSTextField }.first { !$0.isHidden }
    }

    private func capture(_ view: SoundFieldView, includeCount: Bool = true) throws -> CGImage {
        let rect = view.bounds
        let bitmap = try #require(CGContext(data: nil, width: Int(rect.width) * Self.scale,
                                            height: Int(rect.height) * Self.scale, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: Brush.space,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.scaleBy(x: CGFloat(Self.scale), y: CGFloat(Self.scale))
        if !view.showsTopView {
            // A layer-backed Metal view is not captured by AppKit's view bitmap cache.
            let room = try #require(view.renderOffscreen(scale: CGFloat(Self.scale)))
            bitmap.draw(room, in: rect)
        }

        // AppKit draws the top projection and the actual count label in flipped view coordinates.
        // The same label is composited over the Metal readback; no test-only caption is added.
        bitmap.translateBy(x: 0, y: rect.height)
        bitmap.scaleBy(x: 1, y: -1)
        let label = includeCount ? countLabel(view) : nil
        let cell = try label.map { try #require($0.cell) }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            if view.showsTopView { view.draw(rect) }
            if let label, let cell { cell.draw(withFrame: label.frame, in: view) }
        }
        return try #require(bitmap.makeImage())
    }

    private func pixels(_ image: CGImage) throws -> Data {
        try #require(image.dataProvider?.data) as Data
    }

    @Test("Offscreen Monitor in both projections and appearances",
          arguments: [Projection.room, .top], [Look.light, .dark])
    func snapshots(_ projection: Projection, _ look: Look) throws {
        let untouched = try makeView(projection, look)
        let toggled = try makeView(projection, look)
        advance(untouched, [])
        advance(toggled, Self.examples, rms: Self.residual)
        #expect(toggled.movers.count == 4)
        #expect(countLabel(toggled)?.stringValue.hasSuffix("4 moving speakers") == true)
        let active = try capture(toggled)

        // Match the signal and let all level/history envelopes settle. Deactivation must leave
        // exactly the same pixels as a fresh view that never received moving telemetry.
        advance(toggled, [], frames: 60)
        advance(untouched, [], frames: 60)
        #expect(toggled.movers.isEmpty && countLabel(toggled) == nil)
        let inactive = try capture(toggled)
        let control = try capture(untouched)
        let inactivePixels = try pixels(inactive)
        let freshPixels = try pixels(control)
        let activePixels = try pixels(active)
        #expect(inactivePixels == freshPixels)
        #expect(inactivePixels != activePixels)

        // The isolated runner supplies this root. No fallback to the real HOME or system tmp.
        guard let root = ProcessInfo.processInfo.environment["AUDIOSTAGE_TEST_TMP"] else { return }
        try #require(root.hasPrefix("/"))
        let output = URL(fileURLWithPath: root, isDirectory: true)
        for (state, image) in [("off", inactive), ("on", active)] {
            let name = "monitor-\(projection.rawValue)-\(look.rawValue)-\(state).png"
            let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try data.write(to: output.appendingPathComponent(name), options: .atomic)
        }
    }

    @Test("The count makes way for the readings, which stand in the same place")
    func countAndReadings() throws {
        let view = try makeView()
        advance(view, Self.examples)
        let label = try #require(countLabel(view))
        NSAnimationContext.runAnimationGroup { $0.duration = 0; view.showsFooter = true }
        #expect(label.alphaValue == 0)
        NSAnimationContext.runAnimationGroup { $0.duration = 0; view.showsFooter = false }
        #expect(label.alphaValue == 1)
    }

    @Test("Silent moving-speaker telemetry lets Monitor return to its idle refresh rate")
    func silentTelemetrySettles() throws {
        let view = try makeView()
        let silent = (0..<29).map { index in
            MovingPoint(azimuth: Double(index) * (360.0 / 29), elevation: 0, rms: 0)
        }
        for _ in 0..<12 {
            view.update(isRunning: true, isMultichannel: true, roomMask: nil,
                        channelRMS: Array(repeating: 0, count: 12), peakL: 0, peakR: 0,
                        reducesMotion: true, moving: silent)
        }
        #expect(view.movers.isEmpty)
        #expect(view.isSettled)
    }

    @Test("The same left, right and high directions project on the correct side in both views")
    func directions() throws {
        let view = try makeView()
        advance(view, [Self.point(-45), Self.point(45), Self.point(-45, 65)])
        try #require(view.movers.count == 3)
        let (left, right, high) = (view.movers[0], view.movers[1], view.movers[2])
        let stage = SoundFieldView.stage(in: view.bounds.size)
        let room = RoomGeometry(stage: stage), top = TopGeometry(stage: stage)
        let roomLeft = room.project(left.position).point, roomRight = room.project(right.position).point
        let roomHigh = room.project(high.position).point
        #expect(roomLeft.x < room.centerX && roomRight.x > room.centerX)
        #expect(roomHigh.x < room.centerX && roomHigh.y < roomLeft.y)
        #expect(abs(left.position.y - RoomGeometry.ear) < 1e-9 && high.position.y < RoomGeometry.height)
        let topLeft = left.top(top), topRight = right.top(top), topHigh = high.top(top)
        #expect(topLeft.x < top.center.x && topRight.x > top.center.x && topHigh.x < top.center.x)
        #expect(hypot(topHigh.x - top.center.x, topHigh.y - top.center.y)
                < hypot(topLeft.x - top.center.x, topLeft.y - top.center.y))
        #expect(left.hint == "Moving speaker · 45° left, 0° up · −18 dB")
        #expect(right.hint == "Moving speaker · 45° right, 0° up · −18 dB")
        let cabinet = Cabinet(moving: high, geometry: room)
        let toSeat = Vector(0, RoomGeometry.seat, 0) - cabinet.mid
        #expect((toSeat * cabinet.facing).sum() / (toSeat * toSeat).sum().squareRoot() > 0.999999)
    }

    @Test("Appearance and disappearance use separate levels, dwell times and fades")
    func hysteresis() {
        var mover = MovingDisplay()
        func tick(_ db: Float, _ dt: Double, count: Int = 1) {
            for _ in 0..<count { mover.update(Self.point(-24, 29, db: db), dt: dt, reduce: false) }
        }
        tick(-43, 0.05, count: 10)
        #expect(mover.alpha == 0)
        tick(-41, 0.025, count: 4) // 100 ms is not enough.
        #expect(mover.alpha == 0)
        tick(-43, 0.01) // Dropping under the entry threshold resets the dwell.
        tick(-41, 0.025, count: 4)
        #expect(mover.alpha == 0)
        tick(-41, 0.025)
        #expect(mover.alpha > 0 && mover.alpha < 0.15)
        tick(-41, 0.05, count: 4)
        #expect(mover.alpha > 0.85 && mover.alpha < 1)
        tick(-41, 0.03)
        #expect(mover.alpha == 1)
        tick(-45, 0.05, count: 10)
        #expect(mover.alpha == 1, "the band between the thresholds keeps a visible speaker visible")
        tick(-49, 0.05, count: 13)
        tick(-49, 0.04) // 690 ms is not enough.
        #expect(mover.alpha == 1)
        tick(-49, 0.02)
        #expect(mover.alpha > 0.85 && mover.alpha < 1)
        tick(-49, 0.05, count: 10)
        #expect(mover.alpha > 0 && mover.alpha < 0.2)
        tick(-49, 0.05, count: 2)
        #expect(mover.alpha == 0)
    }

    @Test("Movement takes the short arc and large jumps fade at the old position first")
    func movement() {
        var mover = MovingDisplay()
        for _ in 0..<9 { mover.update(Self.point(179), dt: 0.05, reduce: false) }
        #expect(mover.alpha == 1)
        mover.update(Self.point(-179), dt: 0.05, reduce: false)
        #expect(mover.azimuth > 179 && mover.azimuth < 180)
        for _ in 0..<10 { mover.update(Self.point(-179), dt: 0.05, reduce: false) }
        #expect(abs(mover.azimuth + 179) < 0.1)
        // It covers 90% of a turn in about a third of a second.
        for _ in 0..<12 { mover.update(Self.point(-159), dt: 1.0 / 30, reduce: false) }
        #expect(mover.azimuth > -161 && mover.azimuth < -159)
        for _ in 0..<2 { mover.update(Self.point(-60), dt: 0.05, reduce: false) }
        let old = mover.azimuth
        #expect(mover.alpha > 0 && mover.alpha < 1)
        mover.update(Self.point(-60), dt: 0.05, reduce: false)
        #expect(mover.azimuth == old && mover.alpha > 0 && mover.alpha < 1)
        for _ in 0..<8 { mover.update(Self.point(-60), dt: 0.05, reduce: false) }
        #expect(abs(mover.azimuth + 60) < 1e-6 && mover.alpha > 0)
    }

    @Test("Reduced motion keeps the dwell but skips fades and directional interpolation")
    func reducedMotion() throws {
        let view = try makeView()
        advance(view, [Self.point(-24, 29)], frames: 3)
        #expect(view.movers.isEmpty)
        advance(view, [Self.point(-24, 29)], frames: 1)
        let first = try #require(view.movers.first)
        #expect(first.alpha == 1 && first.azimuth == -24 && first.elevation == 29)
        #expect(countLabel(view)?.stringValue.hasSuffix("1 moving speaker") == true)
        advance(view, [Self.point(65, 53)], frames: 1)
        let jumped = try #require(view.movers.first)
        #expect(jumped.alpha == 1 && jumped.azimuth == 65 && jumped.elevation == 53)
        advance(view, [Self.point(65, 53, db: -51)], frames: 20)
        #expect(view.movers.first?.alpha == 1)
        advance(view, [Self.point(65, 53, db: -51)], frames: 2)
        #expect(view.movers.isEmpty && countLabel(view) == nil)
    }

    @Test("Twenty-nine moving speakers render together, even with the sound field hidden",
          arguments: [Projection.room, .top])
    func maximumCount(_ projection: Projection) throws {
        let view = try makeView(projection)
        view.showsField = false
        let first28 = (0..<28).map { index in
            Self.point(Double(index) * (360.0 / 28) - 180, Double(index % 4) * 19)
        }
        let inputs = first28 + [Self.point(0, 84)]
        advance(view, first28)
        let previous = try pixels(capture(view, includeCount: false))
        advance(view, inputs)
        #expect(view.movers.count == 29)
        #expect(view.movers.map(\.azimuth) == inputs.map(\.azimuth))
        #expect(view.movers.map(\.elevation) == inputs.map(\.elevation))
        #expect(view.movers.allSatisfy { $0.alpha == 1 })
        #expect(countLabel(view)?.stringValue.hasSuffix("29 moving speakers") == true)
        // Compare 28 and 29 with the field hidden. Exclude the label so the last mover must
        // change the rendered stage itself, rather than just incrementing the caption.
        let active = try pixels(capture(view, includeCount: false))
        #expect(active != previous)
    }
}
