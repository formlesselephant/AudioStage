import AppKit

/// Flat colours of the sound field, one set for each appearance.
@MainActor
enum SoundFieldPalette {
    static let text = color(dark: 0xB9CCC9, light: 0x4A605D)

    private static func color(dark: Int, light: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255,
                           blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        }
    }
}

/// The sound around the listener, either as a room seen from behind the listening point or flat
/// from above. The picture fills the window; text keeps its size in points.
@MainActor
final class SoundFieldView: NSView {
    struct Speaker {
        let channel: Int
        let label: String
        /// Degrees clockwise from the front, as the top view places it.
        let azimuth: Double
        /// Where its cabinet hangs in the room view.
        let position: Vector
        var stereoBit: UInt16 = 0
        var isOverhead: Bool { position.y >= RoomGeometry.height }
    }

    /// How levels become the 0…1 the picture draws. To be tuned by ear with real music: `floor`
    /// and `ceiling` are block RMS in dBFS, so quiet music near -40 dB is plainly visible and loud
    /// music near -12 dB stays short of the limit. The engine already attacks at once and releases
    /// within about 120 ms; the view only softens the rise and limits how fast a level may fall.
    enum Loudness {
        static let floor = -60.0
        static let ceiling = -3.0
        static let riseSeconds = 0.05
        /// Of the whole range, per second.
        static let fallPerSecond = 1.1

        static func level(rms: Float) -> Double {
            guard rms > 1e-6 else { return 0 }
            return max(0, min(1, (20 * log10(Double(rms)) - floor) / (ceiling - floor)))
        }

        static func follow(_ level: Double, toward target: Double, dt: Double) -> Double {
            let next = target > level ? level + (target - level) * (1 - exp(-dt / riseSeconds))
                : max(target, level - fallPerSecond * dt)
            // Close enough is there, so that a still picture stops being drawn.
            return abs(target - next) < 0.002 ? target : next
        }
    }

    /// The output bars, in dBFS. The engine's peak jumps up at once and falls by about 79 dB a second,
    /// which flickers on every beat. The bar eases both ways; the dot keeps the true peak.
    enum LevelBar {
        static let floor = -48.0
        static let riseSeconds = 0.03
        static let fallPerSecond = 20.0

        static func follow(_ level: Double, toward peak: Float, dt: Double) -> Double {
            let target = peak > 0.004 ? max(floor, min(0, 20 * log10(Double(peak)))) : floor
            let next = target > level ? level + (target - level) * (1 - exp(-dt / riseSeconds))
                : max(target, level - fallPerSecond * dt)
            return abs(target - next) < 0.1 ? target : next
        }
    }

    /// Bass has to show every beat. On the decibel scale a drum hit hardly sinks before the next one,
    /// so the recent peak sets the size of the picture and the plain amplitude below it draws the beat.
    /// A held note stays up, because it stays at its peak.
    struct BassBeat {
        /// How long a loud passage keeps the scale, in seconds.
        static let memory = 1.5
        /// Higher falls faster between two beats.
        static let punch = 0.8
        private var peak = 0.0

        mutating func level(rms: Float, dt: Double) -> Double {
            peak = max(Double(rms), peak * exp(-dt / Self.memory))
            guard rms > 1e-6, peak > 1e-6 else { return 0 }
            let level = Loudness.level(rms: Float(peak)) * pow(Double(rms) / peak, Self.punch)
            return level < 0.005 ? 0 : level
        }
    }

    private static let ear = RoomGeometry.ear
    private static let bed = [
        Speaker(channel: 2, label: "C", azimuth: 0, position: Vector(0, ear, 1), stereoBit: 1 << 2),
        Speaker(channel: 0, label: "L", azimuth: -38, position: Vector(-0.76, ear, 1), stereoBit: 1 << 0),
        Speaker(channel: 1, label: "R", azimuth: 38, position: Vector(0.76, ear, 1), stereoBit: 1 << 1),
        Speaker(channel: 4, label: "Ls", azimuth: -95, position: Vector(-1, ear, -0.02), stereoBit: 1 << 3),
        Speaker(channel: 5, label: "Rs", azimuth: 95, position: Vector(1, ear, -0.02), stereoBit: 1 << 4),
        Speaker(channel: 6, label: "Lb", azimuth: -142, position: Vector(-1, ear, -0.74), stereoBit: 1 << 5),
        Speaker(channel: 7, label: "Rb", azimuth: 142, position: Vector(1, ear, -0.74), stereoBit: 1 << 6)
    ]
    private static let overhead = [
        Speaker(channel: 8, label: "Tfl", azimuth: -42, position: Vector(-0.56, RoomGeometry.height, 0.55), stereoBit: 1 << 7),
        Speaker(channel: 9, label: "Tfr", azimuth: 42, position: Vector(0.56, RoomGeometry.height, 0.55), stereoBit: 1 << 8),
        Speaker(channel: 10, label: "Trl", azimuth: -138, position: Vector(-0.56, RoomGeometry.height, -0.5), stereoBit: 1 << 9),
        Speaker(channel: 11, label: "Trr", azimuth: 138, position: Vector(0.56, RoomGeometry.height, -0.5), stereoBit: 1 << 10)
    ]
    /// Without a room, stereo is two earphones: straight left and straight right.
    private static let direct = [
        Speaker(channel: 0, label: "L", azimuth: -90, position: Vector(-1, ear, 0), stereoBit: 1 << 0),
        Speaker(channel: 1, label: "R", azimuth: 90, position: Vector(1, ear, 0), stereoBit: 1 << 1)
    ]

    /// `roomMask` is nil while Stage is off.
    static func speakers(isMultichannel: Bool, roomMask: UInt16?) -> [Speaker] {
        if isMultichannel { return bed + overhead }
        guard let roomMask else { return direct }
        return (bed + overhead).filter { roomMask & $0.stereoBit != 0 }
    }

    private struct Picture: Equatable {
        var isRunning = false
        var isMultichannel = false
        /// The room's stereo speakers, in the bits of `RenderTelemetrySnapshot.stereoSpeakerMask`.
        var roomMask: UInt16?
        var levels = SIMD16<Double>()
        var bars = SIMD2<Double>(repeating: LevelBar.floor)
        var holds = SIMD2<Float>()
        var reducesMotion = false
    }

    /// Room kept at the bottom for the meters, and above them for the chain and readings, so that
    /// hovering moves nothing.
    private static let footerHeight: CGFloat = 72
    private static let topMargin: CGFloat = 26
    private static let margin: CGFloat = 16

    private var picture = Picture()
    private var tracks = [MovingDisplay](repeating:MovingDisplay(),count:29)
    private(set) var movers = [MovingDisplay]()
    private let countLabel = NSTextField(labelWithString: "")
    private var movingTips = [(tag:NSView.ToolTipTag, center:CGPoint)]()
    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag,
                    point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        guard let i = movingTips.firstIndex(where: { $0.tag == tag }), movers.indices.contains(i) else { return "" }
        return movers[i].hint
    }
    private func updateMovers() {
        while movingTips.count > movers.count { removeToolTip(movingTips.removeLast().tag) }
        countLabel.isHidden = movers.isEmpty
        guard !movers.isEmpty else { return }
        let title = "●  \(movers.count) moving speaker" + (movers.count == 1 ? "" : "s")
        if countLabel.stringValue != title {
            countLabel.stringValue = title
            countLabel.sizeToFit()
        }
        countLabel.setFrameOrigin(.init(x:20,y:bounds.height-46))
        let stage = Self.stage(in:bounds.size)
        for (i,m) in movers.enumerated() {
            let center = showsTopView ? m.top(TopGeometry(stage:stage)) : RoomGeometry(stage:stage).project(m.position).point
            if i < movingTips.count {
                let old = movingTips[i]
                if hypot(old.center.x-center.x,old.center.y-center.y) < 3 { continue }
                removeToolTip(old.tag)
            }
            let rect = CGRect(x:center.x-10,y:center.y-10,width:20,height:20)
            let entry = (addToolTip(rect,owner:self,userData:nil),center)
            if i < movingTips.count { movingTips[i] = entry } else { movingTips.append(entry) }
        }
    }
    private var bassBeat = BassBeat()
    private var holdSeconds = SIMD2<Double>()
    /// Past levels, so that pins and floor waves can lag behind their speakers.
    private var history = [(time: Double, levels: SIMD16<Double>)](repeating: (-.infinity, SIMD16()), count: 64)
    private var newest = 0
    private var clock = 0.0
    private var past = [SIMD16<Double>](repeating: SIMD16(), count: 12)
    /// Silent, and everything has come to rest.
    private var tracksActive = false
    private(set) var isSettled = true
    private let room = RoomScene()
    private let names = NamesView()
    private let footer = FooterView()
    /// Nil when Metal cannot start: the room then stays empty, with its names and bars.
    private lazy var renderer = SoundFieldRenderer()
    private var metalView: SoundFieldMetalView?
    /// The GPU was behind, so the last change is still to be shown.
    private var framePending = false

    var showsField = true {
        didSet { if showsField != oldValue { redraw() } }
    }
    var showsTopView = false {
        didSet {
            guard showsTopView != oldValue else { return }
            if window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.25
                layer?.add(fade, forKey: "view")
            }
            redraw(synchronized: true)
            names.needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        names.owner = self
        names.alphaValue = 0
        addSubview(names)
        footer.alphaValue = 0
        footer.setAccessibilityElement(true)
        footer.setAccessibilityRole(.staticText)
        addSubview(footer)
        countLabel.font = .systemFont(ofSize:11);countLabel.textColor = .secondaryLabelColor
        countLabel.isHidden = true;addSubview(countLabel)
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

    var showsFooter: Bool = false {
        didSet {
            guard showsFooter != oldValue else { return }
            footer.animator().alphaValue = showsFooter ? 1 : 0
            // The count stands where the readings appear.
            countLabel.animator().alphaValue = showsFooter ? 0 : 1
        }
    }

    /// The width of the chain and the readings, the same as the level bars.
    var footerWidth: CGFloat { max(0, bounds.width - 2 * Self.margin) }
    static var footerFont: NSFont { .monospacedDigitSystemFont(ofSize: 10, weight: .regular) }

    /// The part of the window the room or the flat view is drawn in.
    static func stage(in size: CGSize) -> CGRect {
        CGRect(x: 0, y: topMargin, width: size.width, height: max(1, size.height - topMargin - footerHeight))
    }

    /// `chain` is already broken into at most two lines.
    func showText(chain: [String], readings: [String], fullChain: String) {
        guard chain != footer.chain || readings != footer.readings else { return }
        footer.chain = chain
        footer.readings = readings
        footer.setAccessibilityLabel(([fullChain] + readings).joined(separator: ", "))
        footer.needsDisplay = true
    }

    /// Returns whether the picture changed and was drawn anew.
    @discardableResult
    func update(isRunning: Bool, isMultichannel: Bool, roomMask: UInt16?, channelRMS: [Float],
                peakL: Float, peakR: Float, dt: Double = 1.0 / 30.0,
                reducesMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                moving: [MovingPoint] = []) -> Bool {
        var next = picture
        next.isRunning = isRunning
        next.isMultichannel = isMultichannel
        next.roomMask = roomMask
        next.reducesMotion = reducesMotion
        for i in 0..<12 {
            let target = isRunning && i < channelRMS.count ? Loudness.level(rms: channelRMS[i]) : 0
            next.levels[i] = Loudness.follow(next.levels[i], toward: target, dt: dt)
        }
        next.levels[3] = bassBeat.level(rms: isRunning && channelRMS.count > 3 ? channelRMS[3] : 0, dt: dt)
        for i in 0..<2 {
            // Below the bars' -48 dB nothing shows.
            let output = i == 0 ? peakL : peakR
            let peak = isRunning && output > 0.004 ? output : 0
            next.bars[i] = LevelBar.follow(next.bars[i], toward: peak, dt: dt)
            if !isRunning {
                next.holds[i] = 0
                holdSeconds[i] = 0
            } else if peak >= next.holds[i] {
                next.holds[i] = peak
                holdSeconds[i] = 1.5
            } else if holdSeconds[i] > 0 {
                holdSeconds[i] -= dt
            } else {
                next.holds[i] *= Float(pow(0.92, dt * 30))
                if next.holds[i] < 0.004 { next.holds[i] = 0 }
            }
        }

        clock += dt
        newest = (newest + 1) % history.count
        history[newest] = (clock, next.levels)
        var changed = next != picture
        if !moving.isEmpty || !movers.isEmpty || tracksActive {
            let previous=movers
            tracksActive = isRunning && !moving.isEmpty && (!movers.isEmpty || moving.contains { $0.rms > MovingDisplay.onsetRMS })
            for i in tracks.indices {
                if tracksActive && i<moving.count { tracks[i].update(moving[i],dt:dt,reduce:reducesMotion) }
                else { tracks[i]=MovingDisplay() }
            }
            movers=tracks.filter { $0.alpha>0 }
            if movers != previous { changed=true;updateMovers() }
        }
        for i in 0..<past.count {
            // The newest entry that is at least this old.
            var back = 0
            while back < history.count - 1,
                  clock - history[(newest - back + history.count) % history.count].time < Double(i) * 0.03 - 0.001 {
                back += 1
            }
            var levels = history[(newest - back + history.count) % history.count].levels
            if reducesMotion || history[(newest - back + history.count) % history.count].time < 0 { levels = next.levels }
            if levels != past[i] {
                past[i] = levels
                changed = true
            }
        }
        // The floor waves keep travelling while there is bass, in the room view only.
        if !reducesMotion && showsField && !showsTopView && past.contains(where: { $0[3] >= 0.02 }) {
            changed = true
        }
        isSettled = !tracksActive && next.levels == SIMD16() && next.bars == SIMD2(repeating: LevelBar.floor) && next.holds == SIMD2()
            && past.allSatisfy { $0 == SIMD16() }

        if (next.isMultichannel, next.roomMask) != (picture.isMultichannel, picture.roomMask) {
            names.needsDisplay = true
        }
        picture = next
        if changed || framePending { redraw() }
        return changed
    }

    func reset() {
        picture = Picture()
        tracks = .init(repeating:MovingDisplay(),count:29);movers=[];tracksActive=false;updateMovers()
        bassBeat = BassBeat()
        holdSeconds = SIMD2()
        history = history.map { _ in (-.infinity, SIMD16()) }
        past = past.map { _ in SIMD16() }
        isSettled = true
        redraw(synchronized: true)
        names.needsDisplay = true
    }

    /// The left output bar, in dBFS, and the peak its dot holds, as drawn.
    var outputBar: (level: Double, hold: Float) { (picture.bars[0], picture.holds[0]) }

    /// The smoothed level of a channel, as drawn.
    func level(of channel: Int) -> Double { picture.levels[channel] }

    override func layout() {
        super.layout()
        names.frame = bounds
        names.needsDisplay = true
        footer.frame = bounds
        footer.needsDisplay = true
        redraw(synchronized: true)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        redraw(synchronized: true)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw(synchronized: true)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redraw(synchronized: true)
    }

    /// Shows the changed picture: the room with Metal right here, the flat view through `draw`.
    /// `synchronized` puts the frame on screen together with the other changes of this moment, so
    /// that a resized or newly shown window never holds an old one.
    private func redraw(synchronized: Bool = false) {
        framePending = false
        if synchronized && !movers.isEmpty { updateMovers() }
        guard !showsTopView, let window, let renderer else {
            metalView?.isHidden = showsTopView
            needsDisplay = true
            return
        }
        let room = metalView ?? SoundFieldMetalView(renderer: renderer)
        if metalView == nil {
            metalView = room
            addSubview(room, positioned: .below, relativeTo: names)
            needsDisplay = true
        }
        // The ground under Metal changes only with these.
        if synchronized { needsDisplay = true }
        room.isHidden = false
        room.frame = bounds
        framePending = !room.render(scale: window.backingScaleFactor, synchronized: synchronized,
                                    background: colors.background, field: fieldClip) { buildRoom(&$0) }
    }

    /// The room and the level bars as one frame, off screen, for tests.
    func renderOffscreen(scale: CGFloat) -> CGImage? {
        renderer?.image(size: bounds.size, scale: scale, background: colors.background, field: fieldClip) {
            buildRoom(&$0)
        }
    }

    private var colors: SoundFieldColors { .named(effectiveAppearance) }

    /// The picture never runs into the badge or the text.
    private var fieldClip: CGRect {
        let stage = Self.stage(in: bounds.size)
        return CGRect(x: 0, y: stage.minY - 2, width: bounds.width, height: stage.height + 6)
    }

    /// Returns where the level bars begin, which are not clipped.
    private func buildRoom(_ canvas: inout RoomCanvas) -> Int {
        room.draw(&canvas, geometry: RoomGeometry(stage: Self.stage(in: bounds.size)), colors: colors,
                  speakers: visibleSpeakers, levels: picture.levels, past: past,
                  phase: picture.reducesMotion ? 0 : clock, showsField: showsField && picture.isRunning, moving:movers)
        let bars = canvas.count
        for bar in levelBars { canvas.capsule(bar.rect, color: bar.color) }
        return bars
    }

    private var visibleSpeakers: [Speaker] {
        Self.speakers(isMultichannel: picture.isMultichannel, roomMask: picture.roomMask)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let colors = colors
        context.saveGState()
        defer { context.restoreGState() }
        var brush = Brush(context)
        brush.fill(colors.background)
        context.fill(bounds)
        // In the room view Metal draws everything else, over this ground.
        guard showsTopView || renderer == nil else { return }

        if showsTopView {
            context.saveGState()
            context.clip(to: fieldClip)
            TopScene.draw(&brush, geometry: TopGeometry(stage: Self.stage(in: bounds.size)), colors: colors,
                          speakers: visibleSpeakers, levels: picture.levels, bass: picture.levels[3],
                          showsField: showsField && picture.isRunning, moving:movers)
            let g = TopGeometry(stage:Self.stage(in:bounds.size))
            for m in movers {
                let p=m.top(g)
                context.saveGState();context.translateBy(x:p.x,y:p.y)
                context.rotate(by:atan2(g.center.x-p.x,p.y-g.center.y))
                brush.fill(mix(colors.background,colors.moving,0.75),m.alpha)
                context.addPath(CGPath(roundedRect:CGRect(x:-5.5,y:-5.5,width:11,height:11),cornerWidth:2,cornerHeight:2,transform:nil))
                context.fillPath();brush.fill(mix(colors.moving,Vector(repeating:1),0.55),m.alpha)
                brush.circle(.zero,4*sqrt(m.level));context.restoreGState()
            }
            context.restoreGState()
            // The restored state forgot the colour space.
            brush = Brush(context)
        }
        for (rect, color) in levelBars {
            brush.fill(color)
            if rect.width == rect.height {
                brush.circle(CGPoint(x: rect.midX, y: rect.midY), rect.height / 2)
            } else {
                context.addPath(CGPath(roundedRect: rect, cornerWidth: rect.height / 2,
                                       cornerHeight: rect.height / 2, transform: nil))
                context.fillPath()
            }
        }
    }

    /// Left and right output, -48 to 0 dBFS, with the held peak as a dot: shapes with round ends,
    /// from back to front.
    private var levelBars: [(rect: CGRect, color: Vector)] {
        func position(_ dB: Double) -> CGFloat { max(0, min(1, CGFloat(1 - dB / LevelBar.floor))) }
        let colors = colors, width = footerWidth
        let red = Vector(1, 0.27, 0.23), orange = Vector(1, 0.62, 0.04)
        var shapes: [(rect: CGRect, color: Vector)] = []
        for i in 0..<2 {
            let y = bounds.height - 24 + CGFloat(i) * 11
            let level = picture.bars[i], hold = picture.holds[i]
            let held = hold > 0 ? position(20 * log10(Double(hold))) : 0
            shapes.append((CGRect(x: Self.margin, y: y, width: width, height: 4), colors.bar))
            if position(level) > 0.005 {
                // Red above -0.5 dBFS, orange above -6 dBFS.
                shapes.append((CGRect(x: Self.margin, y: y, width: max(4, width * position(level)), height: 4),
                               level >= -0.5 ? red : level >= -6 ? orange : colors.bed))
            }
            if held > 0.01 {
                let x = Self.margin + min(width - 2, max(2, width * held))
                shapes.append((CGRect(x: x - 2, y: y, width: 4, height: 4), hold >= 0.94 ? red : colors.text))
            }
        }
        return shapes
    }

    /// The chain and the readings, just above the level bars.
    private final class FooterView: NSView {
        var chain: [String] = []
        var readings: [String] = []
        /// Each holds the longest value it is likely to show, so a changing number never moves the others.
        private static let widths = ["176.4 kHz", "88.8 ms", "Load 88%", "Peak -88.8 dB", "Delta -88.8 dB"].map {
            ($0 as NSString).size(withAttributes: [.font: SoundFieldView.footerFont]).width.rounded(.up)
        }
        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: SoundFieldView.footerFont, .foregroundColor: SoundFieldPalette.text
            ]
            let margin = SoundFieldView.margin
            let line = bounds.height - 42
            for (index, text) in chain.enumerated() {
                (text as NSString).draw(at: NSPoint(x: margin, y: line - CGFloat(chain.count - index) * 13),
                                        withAttributes: attributes)
            }
            let width = bounds.width - 2 * margin
            let gap = (width - Self.widths.reduce(0, +)) / CGFloat(Self.widths.count - 1)
            var left = margin
            for (index, (text, column)) in zip(readings, Self.widths).enumerated() {
                let used = (text as NSString).size(withAttributes: attributes).width
                // The first column keeps the left edge, the last one the right edge.
                let x = index == 0 ? left : index == Self.widths.count - 1 ? left + column - used : left + (column - used) / 2
                (text as NSString).draw(at: NSPoint(x: x, y: line), withAttributes: attributes)
                left += column + gap
            }
        }
    }

    /// Channel names, kept apart so that they can fade on their own.
    private final class NamesView: NSView {
        weak var owner: SoundFieldView?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            guard let owner, let context = NSGraphicsContext.current?.cgContext else { return }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: SoundFieldPalette.text
            ]
            let colors = SoundFieldColors.named(effectiveAppearance)
            /// Centred on `x` with its baseline at `y`, on a backing that keeps it apart from the pins.
            func name(_ text: String, _ x: CGFloat, _ y: CGFloat) {
                let size = (text as NSString).size(withAttributes: attributes)
                var brush = Brush(context)
                brush.fill(colors.background, 0.8)
                context.fill(CGRect(x: x - size.width / 2 - 2, y: y - 10, width: size.width + 4, height: 13))
                (text as NSString).draw(at: NSPoint(x: x - size.width / 2, y: y - 10), withAttributes: attributes)
            }
            let stage = SoundFieldView.stage(in: owner.bounds.size)
            if owner.showsTopView {
                let g = TopGeometry(stage: stage)
                for speaker in owner.visibleSpeakers {
                    let point = g.point(azimuth: speaker.azimuth, reach: speaker.isOverhead ? 0.5 : 1)
                    name(speaker.label, point.x, point.y + 20)
                }
                if owner.picture.isMultichannel { name("LFE", g.center.x, g.center.y + 18) }
            } else {
                let g = RoomGeometry(stage: stage)
                for speaker in owner.visibleSpeakers {
                    let (point, scale) = g.project(speaker.position)
                    let y = speaker.label == "C" ? point.y - 0.1 * scale - 8
                        : point.y + 0.1 * scale + (speaker.isOverhead ? 24 : 14)
                    name(speaker.label, point.x, y)
                }
                if owner.picture.isMultichannel {
                    let floor = g.project(Vector(0, 0, -0.45)).point
                    name("LFE", floor.x, floor.y)
                }
            }
        }
    }
}
