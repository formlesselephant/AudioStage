import AppKit

/// Flat colours of the sound field, one set for each appearance.
@MainActor
enum SoundFieldPalette {
    static let background = color(dark: 0x1E282A, light: 0xF3F7F6)
    static let trough = color(dark: 0x35454A, light: 0xD6E1DF)
    static let accent = color(dark: 0x8ABFB6, light: 0x4F9C90)
    static let field = color(dark: 0x3C5F5C, light: 0xBCDDD7)
    static let sky = color(dark: 0xDDF1ED, light: 0x23645B)
    static let text = color(dark: 0xB9CCC9, light: 0x4A605D)

    private static func color(dark: Int, light: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255,
                           blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        }
    }
}

/// The room seen from above, with the listener in the middle. Speakers are dots that grow with
/// their level, and one soft shape leans toward wherever the sound comes from. Everything is laid
/// out on a 340 × 284 canvas that is scaled to the window and centred.
@MainActor
final class SoundFieldView: NSView {
    private struct Speaker {
        let channel: Int
        let label: String
        /// Degrees clockwise from the front.
        let azimuth: CGFloat
        let stereoBit: UInt8
    }

    private static let bed = [
        Speaker(channel: 2, label: "C", azimuth: 0, stereoBit: 1 << 2),
        Speaker(channel: 0, label: "L", azimuth: -38, stereoBit: 1 << 0),
        Speaker(channel: 1, label: "R", azimuth: 38, stereoBit: 1 << 1),
        Speaker(channel: 4, label: "Ls", azimuth: -95, stereoBit: 1 << 3),
        Speaker(channel: 5, label: "Rs", azimuth: 95, stereoBit: 1 << 4),
        Speaker(channel: 6, label: "Lb", azimuth: -142, stereoBit: 1 << 5),
        Speaker(channel: 7, label: "Rb", azimuth: 142, stereoBit: 1 << 6)
    ]
    private static let sky: [(channel: Int, label: String, x: CGFloat, y: CGFloat)] = [
        (8, "Tfl", -48, -30), (9, "Tfr", 48, -30), (10, "Trl", -48, 30), (11, "Trr", 48, 30)
    ]
    private static let canvas = NSSize(width: 340, height: 284)
    private static let center = NSPoint(x: 170, y: 118)
    private static let radii = NSSize(width: 132, height: 76)

    private struct Picture: Equatable {
        var isRunning = false
        var isMultichannel = false
        /// Stereo speakers with something to show, as in `RenderTelemetrySnapshot.stereoSpeakerMask`.
        var stereoMask: UInt8 = 0b11
        var levels = [CGFloat](repeating: 0, count: 12)
        var peaks: [Float] = [0, 0]
        var holds: [Float] = [0, 0]
        var reducesMotion = false
    }

    private var picture = Picture()
    private var holdTicks = [0, 0]
    private let names = NamesView()
    /// Placed under the speakers, wherever the canvas lands.
    var footer: NSView? {
        didSet {
            if let footer { addSubview(footer) }
            needsLayout = true
        }
    }
    var showsField = true {
        didSet { if showsField != oldValue { needsDisplay = true } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        names.owner = self
        names.alphaValue = 0
        addSubview(names)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    var showsNames: Bool = false {
        didSet {
            guard showsNames != oldValue else { return }
            names.animator().alphaValue = showsNames ? 1 : 0
        }
    }

    /// Called 30 times a second. Levels rise in 85 ms and fall in 280 ms.
    func update(isRunning: Bool, isMultichannel: Bool, stereoMask: UInt8, channelRMS: [Float],
                peakL: Float, peakR: Float, dt: CGFloat = 1.0 / 30.0) {
        var next = picture
        next.isRunning = isRunning
        next.isMultichannel = isMultichannel
        next.stereoMask = stereoMask
        next.reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for i in 0..<12 {
            let rms = isRunning && i < channelRMS.count ? channelRMS[i] : 0
            let target = rms > 1e-5 ? max(0, min(1, (CGFloat(20 * log10f(rms)) + 54) / 48)) : 0
            let previous = next.levels[i]
            let level = previous + (target - previous) * (1 - exp(-dt / (target >= previous ? 0.085 : 0.280)))
            // Close enough is there, so that a still picture stops being drawn.
            next.levels[i] = abs(target - level) < 0.002 ? target : level
        }
        next.peaks = isRunning ? [peakL, peakR] : [0, 0]
        for i in 0..<2 {
            if !isRunning {
                next.holds[i] = 0
                holdTicks[i] = 0
            } else if next.peaks[i] >= next.holds[i] {
                next.holds[i] = next.peaks[i]
                holdTicks[i] = 45 // 1.5 s
            } else if holdTicks[i] > 0 {
                holdTicks[i] -= 1
            } else {
                next.holds[i] *= 0.92
                if next.holds[i] < 1e-4 { next.holds[i] = 0 }
            }
        }
        guard next != picture else { return }
        if (next.isMultichannel, next.stereoMask) != (picture.isMultichannel, picture.stereoMask) {
            names.needsDisplay = true
        }
        picture = next
        needsDisplay = true
    }

    func reset() {
        picture = Picture()
        holdTicks = [0, 0]
        needsDisplay = true
        names.needsDisplay = true
    }

    /// The edge of the sound field as shares of the speaker ellipse, `x` to the right and `y` to
    /// the front. Each speaker pulls 44° around itself; a little rounding turns the result into a
    /// pebble that keeps the character of what plays.
    nonisolated static func fieldOutline(sources: [(azimuth: CGFloat, level: CGFloat)], lfe: CGFloat) -> [CGPoint] {
        let pull = (0..<96).map { step in
            min(1, sources.reduce(CGFloat(0)) { total, source in
                let delta = (CGFloat(step) * 3.75 - source.azimuth).remainder(dividingBy: 360) / 44
                let part = source.level * exp(-delta * delta)
                return total + part * part
            }.squareRoot())
        }
        let loudness = min(1, sources.reduce(0) { $0 + $1.level * $1.level }.squareRoot())
        let base = 0.20 + 0.06 * lfe + 0.10 * loudness
        return (0..<96).map { step in
            let rounded = (0..<96).reduce(CGFloat(0)) { $0 + weights[$1] * pull[(step + $1) % 96] }
            let reach = base + (0.86 - base) * rounded
            let angle = CGFloat(step) * 2 * .pi / 96
            return CGPoint(x: reach * sin(angle), y: reach * cos(angle))
        }
    }

    /// Gaussian weights 8° wide, around the ring of 96 directions.
    nonisolated private static let weights: [CGFloat] = {
        let raw = (0..<96).map { step -> CGFloat in
            let degrees = CGFloat(min(step, 96 - step)) * 3.75
            return exp(-degrees * degrees / (2 * 8 * 8))
        }
        let total = raw.reduce(0, +)
        return raw.map { $0 / total }
    }()

    private var scale: CGFloat { min(bounds.width / Self.canvas.width, bounds.height / Self.canvas.height) }
    private var origin: NSPoint {
        NSPoint(x: (bounds.width - Self.canvas.width * scale) / 2, y: (bounds.height - Self.canvas.height * scale) / 2)
    }

    override func layout() {
        super.layout()
        names.frame = bounds
        names.needsDisplay = true
        footer?.frame = NSRect(x: 9, y: (origin.y + 203 * scale).rounded(), width: max(0, bounds.width - 14), height: 45)
    }

    private func transformToCanvas() {
        let transform = NSAffineTransform()
        transform.translateX(by: origin.x, yBy: origin.y)
        transform.scale(by: scale)
        transform.concat()
    }

    private static func point(azimuth: CGFloat) -> NSPoint {
        let radians = azimuth * .pi / 180
        return NSPoint(x: center.x + radii.width * sin(radians), y: center.y - radii.height * cos(radians))
    }

    private var visibleBed: [Speaker] {
        picture.isMultichannel ? Self.bed : Self.bed.filter { picture.stereoMask & $0.stereoBit != 0 }
    }

    private func dot(_ center: NSPoint, _ radius: CGFloat, _ color: NSColor) {
        guard radius > 0.3 else { return }
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius,
                                    width: radius * 2, height: radius * 2)).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        SoundFieldPalette.background.setFill()
        bounds.fill()
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        transformToCanvas()

        let levels = picture.levels
        let lfe = picture.isMultichannel ? levels[3] : 0

        if showsField && picture.isRunning {
            let still = picture.reducesMotion
            let sources = still ? [] : visibleBed.map { (azimuth: $0.azimuth, level: levels[$0.channel]) }
            let path = NSBezierPath()
            let outline = Self.fieldOutline(sources: sources, lfe: still ? 0 : lfe)
            for (step, edge) in outline.enumerated() {
                let point = NSPoint(x: Self.center.x + Self.radii.width * edge.x,
                                    y: Self.center.y - Self.radii.height * edge.y)
                if step == 0 { path.move(to: point) } else { path.line(to: point) }
            }
            path.close()
            SoundFieldPalette.field.setFill()
            path.fill()
        }

        for speaker in visibleBed {
            let point = Self.point(azimuth: speaker.azimuth)
            dot(point, 7, SoundFieldPalette.trough)
            dot(point, 7 * levels[speaker.channel].squareRoot(), SoundFieldPalette.accent)
        }
        if picture.isMultichannel {
            for speaker in Self.sky {
                let point = NSPoint(x: Self.center.x + speaker.x, y: Self.center.y + speaker.y)
                dot(point, 8, SoundFieldPalette.trough)
                dot(point, 8 * levels[speaker.channel].squareRoot(), SoundFieldPalette.sky)
            }
            dot(Self.center, 8 + 8 * lfe, SoundFieldPalette.accent)
            dot(Self.center, 3.5, SoundFieldPalette.background)
        } else {
            dot(Self.center, 3.5, SoundFieldPalette.text)
        }

        for i in 0..<2 {
            drawBar(y: 259 + CGFloat(i) * 11, peak: picture.peaks[i], hold: picture.holds[i])
        }
    }

    /// Left and right output, -48 to 0 dBFS, with the held peak as a dot.
    private func drawBar(y: CGFloat, peak: Float, hold: Float) {
        func position(_ linear: Float) -> CGFloat {
            linear > 1e-5 ? max(0, min(1, (CGFloat(20 * log10f(linear)) + 48) / 48)) : 0
        }
        let track = NSRect(x: 16, y: y, width: Self.canvas.width - 32, height: 5)
        SoundFieldPalette.trough.setFill()
        NSBezierPath(roundedRect: track, xRadius: 2.5, yRadius: 2.5).fill()
        if position(peak) > 0.005 {
            // Red above -0.5 dBFS, orange above -6 dBFS.
            (peak >= 0.94 ? NSColor.systemRed : peak >= 0.50 ? .systemOrange : SoundFieldPalette.accent).setFill()
            let fill = NSRect(x: track.minX, y: y, width: max(5, track.width * position(peak)), height: 5)
            NSBezierPath(roundedRect: fill, xRadius: 2.5, yRadius: 2.5).fill()
        }
        if position(hold) > 0.01 {
            let x = track.minX + min(track.width - 2.5, max(2.5, track.width * position(hold)))
            dot(NSPoint(x: x, y: track.midY), 2.5, hold >= 0.94 ? .systemRed : SoundFieldPalette.text)
        }
    }

    /// Channel names, kept apart so that they can fade on their own.
    private final class NamesView: NSView {
        weak var owner: SoundFieldView?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            guard let owner else { return }
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            owner.transformToCanvas()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 9, weight: .medium), .foregroundColor: SoundFieldPalette.text
            ]
            func name(_ text: String, x: CGFloat, top: CGFloat) {
                let size = (text as NSString).size(withAttributes: attributes)
                (text as NSString).draw(at: NSPoint(x: x - size.width / 2, y: top), withAttributes: attributes)
            }
            for speaker in owner.visibleBed {
                let point = SoundFieldView.point(azimuth: speaker.azimuth)
                name(speaker.label, x: point.x, top: speaker.azimuth == 0 ? point.y - 20 : point.y + 8)
            }
            guard owner.picture.isMultichannel else { return }
            for speaker in SoundFieldView.sky {
                name(speaker.label, x: SoundFieldView.center.x + speaker.x, top: SoundFieldView.center.y + speaker.y + 9)
            }
            name("LFE", x: SoundFieldView.center.x, top: SoundFieldView.center.y + 17)
        }
    }
}
