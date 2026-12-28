import AppKit

/// The two pictures of the sound field: the room seen from behind the listening point, and the
/// flat view from above. Both are drawn straight into the view's flipped context.

typealias Vector = SIMD3<Double>

private func dot3(_ a: Vector, _ b: Vector) -> Double { (a * b).sum() }
private func cross3(_ a: Vector, _ b: Vector) -> Vector {
    Vector(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
private func unit(_ a: Vector) -> Vector {
    let length = dot3(a, a).squareRoot()
    return length > 0 ? a / length : a
}
private func share(_ value: Double) -> Double { max(0, min(1, value)) }
private func mix(_ a: Vector, _ b: Vector, _ amount: Double) -> Vector { a + (b - a) * amount }

/// Room coordinates: x to the right (the side walls are at ±1), y up, z to the front (the front
/// wall is at 1). Distances across are stretched by `xScale`, so that a wider window widens the room.
struct RoomGeometry {
    static let height = 1.36
    static let ear = 0.5
    /// The listening point.
    static let seat = 0.42
    static let eye = 0.68
    private static let depth = 2.7

    let focal: Double
    let xScale: Double
    let centerX: Double
    let centerY: Double

    /// `stage` is the part of the window that belongs to the picture.
    init(stage: CGRect) {
        // The room is as wide as the window. In a very tall window it stops growing and stays in the
        // middle, or the speakers would crowd each other.
        let width = max(1, Double(stage.width) - 28)
        let height = max(1, min(Double(stage.height), width / 1.05))
        let top = Double(stage.minY) + (Double(stage.height) - height) / 2
        focal = height / Self.height * (Self.depth - 1)
        xScale = width / 2 * (Self.depth - 1) / focal
        centerX = Double(stage.midX)
        centerY = top + (Self.height - Self.eye) * focal / (Self.depth - 1)
    }

    /// The point on screen, and the size there of one unit of height.
    func project(_ p: Vector) -> (point: CGPoint, scale: Double) {
        let scale = focal / (p.z + Self.depth)
        return (CGPoint(x: centerX + p.x * xScale * scale, y: centerY - (p.y - Self.eye) * scale), scale)
    }

    fileprivate var eyePosition: Vector { Vector(0, Self.eye, -Self.depth) }
}

/// The flat view: the speakers on an ellipse around the listening point, the overhead ones at half
/// its size.
struct TopGeometry {
    let center: CGPoint
    let radii: CGSize

    init(stage: CGRect) {
        let across = max(1, Double(stage.width)) * 0.4
        let up = max(1, min(Double(stage.height) / 2 - 22, across * 1.1))
        center = CGPoint(x: stage.midX, y: stage.midY - 6)
        radii = CGSize(width: up * min(1.25, across / up), height: up)
    }

    func point(azimuth: Double, reach: Double) -> CGPoint {
        let radians = azimuth * .pi / 180
        return CGPoint(x: center.x + sin(radians) * reach * radii.width,
                       y: center.y - cos(radians) * reach * radii.height)
    }
}

/// The monitor's own colours, as sRGB shares.
struct SoundFieldColors {
    let background, line, rest, bed, point, hot, text, bar: Vector
    /// How much the faces of a cabinet stand out from the background.
    let cabinet: Double

    static let dark = SoundFieldColors(
        background: rgb(0x1B2426), line: rgb(0x3A4C51), rest: rgb(0x38494E), bed: rgb(0x8AC4BA),
        point: rgb(0xE8F2F0), hot: mix(rgb(0x8AC4BA), rgb(0xFFFFFF), 0.45), text: rgb(0xB9CCC9),
        bar: rgb(0x344348), cabinet: 1.15)
    static let light = SoundFieldColors(
        background: rgb(0xF5F8F7), line: rgb(0xCDD9D6), rest: rgb(0xD0DCDA), bed: rgb(0x348C7F),
        point: rgb(0x264843), hot: mix(rgb(0x348C7F), rgb(0x0A3C34), 0.45), text: rgb(0x4A605D),
        bar: rgb(0xD6E1DF), cabinet: 1.5)

    private static func rgb(_ value: Int) -> Vector {
        Vector(Double(value >> 16), Double(value >> 8 & 0xFF), Double(value & 0xFF)) / 255
    }

    static func named(_ appearance: NSAppearance) -> SoundFieldColors {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
    }

    static let windowBackground = NSColor(name: nil) { appearance in
        let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark.background : light.background
        return NSColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1)
    }
}

/// Small drawing helpers. One colour buffer serves every shape, so a frame makes no colour objects.
@MainActor
struct Brush {
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context: CGContext
    private var components: [CGFloat] = [0, 0, 0, 1]

    init(_ context: CGContext) {
        self.context = context
        context.setFillColorSpace(Self.space)
        context.setStrokeColorSpace(Self.space)
    }

    private mutating func load(_ color: Vector, _ alpha: Double) {
        components[0] = share(color.x)
        components[1] = share(color.y)
        components[2] = share(color.z)
        components[3] = share(alpha)
    }

    mutating func fill(_ color: Vector, _ alpha: Double = 1) {
        load(color, alpha)
        components.withUnsafeBufferPointer { context.setFillColor($0.baseAddress!) }
    }

    mutating func stroke(_ color: Vector, width: Double, alpha: Double = 1) {
        load(color, alpha)
        components.withUnsafeBufferPointer { context.setStrokeColor($0.baseAddress!) }
        context.setLineWidth(width)
    }

    func line(_ a: CGPoint, _ b: CGPoint) {
        context.move(to: a)
        context.addLine(to: b)
        context.strokePath()
    }

    func circle(_ center: CGPoint, _ radius: Double) {
        context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                       width: radius * 2, height: radius * 2))
    }

    func polygon(_ points: [CGPoint]) {
        context.addLines(between: points)
        context.closePath()
        context.fillPath()
    }
}

// MARK: - Room view

/// The room. It keeps its buffers from frame to frame.
@MainActor
final class RoomScene {
    private enum Wall { case front, side, ceiling }

    private struct Seed {
        let wall: Wall
        let base: Vector
        let direction: Vector
    }

    /// Pins stand on a fixed square lattice on the front wall, the side walls and the ceiling.
    private static let seeds: [Seed] = {
        let columns = 12, rows = 8
        let across = (0..<columns).map { -1 + (Double($0) + 0.5) * 2 / Double(columns) }
        let up = (0..<rows).map { (Double($0) + 0.5) * RoomGeometry.height / Double(rows) }
        var all: [Seed] = []
        func add(_ wall: Wall, _ base: Vector) {
            all.append(Seed(wall: wall, base: base, direction: unit(base - Vector(0, RoomGeometry.ear, 0))))
        }
        for x in across {
            for y in up {
                add(.front, Vector(x, y, 1))
                add(.side, Vector(-1, y, x))
                add(.side, Vector(1, y, x))
            }
        }
        for x in across {
            for z in across { add(.ceiling, Vector(x, RoomGeometry.height, z)) }
        }
        return all
    }()

    private enum Item {
        case pin(base: Vector, tip: Vector, value: Double, fade: Double)
        case speaker(Int)
        case seat
    }

    private var items: [(depth: Double, item: Item)] = []
    private var corners = [CGPoint](repeating: .zero, count: 4)
    private var disc = [CGPoint](repeating: .zero, count: 24)
    private var row = [CGPoint](repeating: .zero, count: 57)

    /// Shapes waiting to be drawn, sorted by strength. One path per shade costs far less than one per shape.
    private static let shades = 12
    private var stems = [[CGPoint]](repeating: [], count: shades)
    private var tips = [[CGRect]](repeating: [], count: shades)
    private static func shade(_ strength: Double) -> Int { min(shades - 1, Int(share(strength) * Double(shades))) }
    private static func strength(_ shade: Int) -> Double { (Double(shade) + 0.5) / Double(shades) }

    /// `past[i]` holds the levels of i × 30 ms ago, which is how far the sound has travelled.
    /// `phase` moves the floor waves.
    func draw(_ brush: inout Brush, geometry g: RoomGeometry, colors: SoundFieldColors,
              speakers: [SoundFieldView.Speaker], levels: SIMD16<Double>, past: [SIMD16<Double>],
              bass: Bool, phase: Double, showsField: Bool) {
        drawEdges(&brush, g, colors)
        if showsField && bass { drawFloor(&brush, g, colors, past: past, phase: phase) }

        items.removeAll(keepingCapacity: true)
        if showsField { addPins(g, speakers: speakers, past: past) }
        for (index, speaker) in speakers.enumerated() {
            items.append((speaker.position.z - 0.3, .speaker(index)))
        }
        items.append((0, .seat))
        items.sort { $0.depth > $1.depth }

        for (_, item) in items {
            switch item {
            case let .pin(base, tip, value, fade):
                let a = g.project(base), b = g.project(tip)
                let air = share(0.92 - 0.16 * tip.z) * fade
                let radius = 0.17 * 0.19 * value.squareRoot() * b.scale
                stems[Self.shade((0.12 + 0.2 * value) * air / 0.32)] += [a.point, b.point]
                tips[Self.shade((0.25 + 0.75 * value) * air)].append(
                    CGRect(x: b.point.x - radius, y: b.point.y - radius, width: radius * 2, height: radius * 2))
            case let .speaker(index):
                flushPins(&brush, g, colors)
                drawSpeaker(&brush, g, colors, speakers[index], level: levels[speakers[index].channel])
            case .seat:
                flushPins(&brush, g, colors)
                let seat = g.project(Vector(0, RoomGeometry.seat, 0))
                brush.fill(colors.point)
                brush.circle(seat.point, 0.028 * seat.scale)
            }
        }
        flushPins(&brush, g, colors)
    }

    /// Draws the pins collected since the last speaker, so that speakers still cover what is behind them.
    private func flushPins(_ brush: inout Brush, _ g: RoomGeometry, _ colors: SoundFieldColors) {
        let width = 0.0065 * g.project(.zero).scale
        for i in 0..<Self.shades where !stems[i].isEmpty {
            brush.stroke(mix(colors.background, colors.bed, Self.strength(i) * 0.32), width: width)
            brush.context.strokeLineSegments(between: stems[i])
            stems[i].removeAll(keepingCapacity: true)
        }
        for i in 0..<Self.shades where !tips[i].isEmpty {
            brush.fill(mix(colors.background, colors.bed, Self.strength(i)))
            for rect in tips[i] { brush.context.addEllipse(in: rect) }
            brush.context.fillPath()
            tips[i].removeAll(keepingCapacity: true)
        }
    }

    private func drawEdges(_ brush: inout Brush, _ g: RoomGeometry, _ colors: SoundFieldColors) {
        let wall: [(Double, Double)] = [(-1, 0), (1, 0), (1, RoomGeometry.height), (-1, RoomGeometry.height)]
        for (i, c) in wall.enumerated() { corners[i] = g.project(Vector(c.0, c.1, 1)).point }
        brush.stroke(colors.line, width: 0.9)
        brush.context.addLines(between: corners)
        brush.context.closePath()
        brush.context.strokePath()

        // The edges toward the listener fade out as they come closer.
        let pieces = 16
        for (i, corner) in wall.enumerated() {
            let far = corners[i], near = g.project(Vector(corner.0, corner.1, -1)).point
            func along(_ share: Double) -> CGPoint {
                CGPoint(x: far.x + (near.x - far.x) * share, y: far.y + (near.y - far.y) * share)
            }
            for k in 0..<pieces {
                let from = Double(k) / Double(pieces), to = Double(k + 1) / Double(pieces)
                brush.stroke(mix(colors.line, colors.background, (from + to) / 2), width: 0.9)
                brush.line(along(from), along(to))
            }
        }
    }

    /// Bass as raised fine lines spreading over the floor. Each line hides the ones behind it.
    private func drawFloor(_ brush: inout Brush, _ g: RoomGeometry, _ colors: SoundFieldColors,
                           past: [SIMD16<Double>], phase: Double) {
        guard past.contains(where: { $0[3] >= 0.02 }) else { return }
        let lines = 22, steps = row.count - 1
        var values = [Double](repeating: 0, count: row.count)
        // The waves are round on the floor, but a very wide room still gets a broad patch of them.
        let span = min(1.2, max(0.6, 1.25 / g.xScale))
        for i in 0..<lines {
            let z = 0.86 - Double(i) * 1.72 / Double(lines - 1)
            let half = max(0, 0.8 - z * z).squareRoot()
            guard half >= 0.1 else { continue }
            for k in 0...steps {
                let x = (Double(k) / Double(steps) * 2 - 1) * half
                let r = hypot(x, z)
                // Each beat leaves the center as one ring. Between two samples of the past it is blended.
                let age = min(10.999, r * 0.36 / 0.03), whole = Int(age)
                let level = past[whole][3] + (past[whole + 1][3] - past[whole][3]) * (age - Double(whole))
                let envelope = exp(-r * r * 2.6)
                let y = level * envelope * (0.13 + 0.04 * cos(r * 15 - phase * 8))
                values[k] = share(level * envelope * 1.5)
                row[k] = g.project(Vector(x * span, max(0, y), z)).point
            }
            let left = row[0], right = row[steps]
            brush.context.addLines(between: row)
            brush.context.addLine(to: CGPoint(x: right.x, y: right.y + 1))
            brush.context.addLine(to: CGPoint(x: left.x, y: left.y + 1))
            brush.fill(colors.background)
            brush.context.fillPath()

            // Neighbouring pieces of nearly the same strength share one stroke.
            func strength(_ k: Int) -> Int {
                let middle = Double(k) + 0.5
                let edge = share(min(middle, Double(steps) - middle) / Double(steps) / 0.16)
                return Int((edge * share((values[k] + values[k + 1]) / 2 * 1.05) * 12).rounded())
            }
            let width = 0.0085 * g.project(Vector(0, 0, z)).scale
            var start = 0
            for k in 1...steps where k == steps || strength(k) != strength(start) {
                let level = strength(start)
                if level > 0 {
                    brush.stroke(mix(colors.background, colors.bed, Double(level) / 12), width: width)
                    brush.context.addLines(between: Array(row[start...k]))
                    brush.context.strokePath()
                }
                start = k
            }
        }
    }

    private func addPins(_ g: RoomGeometry, speakers: [SoundFieldView.Speaker], past: [SIMD16<Double>]) {
        let ear = Vector(0, RoomGeometry.ear, 0)
        let directions = speakers.map { unit($0.position - ear) }
        // With all four overhead speakers loud, the far ceiling pins step back so they do not crowd.
        let overhead = speakers.filter(\.isOverhead)
        let crowd = overhead.count == 4 ? share((overhead.map { past[0][$0.channel] }.min()! - 0.5) / 0.3) : 0
        let stretch = Vector(g.xScale, 1, 1)

        for seed in Self.seeds {
            var sum = 0.0
            var hidden = false
            for (index, speaker) in speakers.enumerated() {
                let gap = (seed.base - speaker.position) * stretch
                if dot3(gap, gap) < 0.165 * 0.165 { hidden = true; break }
                let cosine = dot3(seed.direction, directions[index])
                if cosine < -0.1 { continue }
                let angle = acos(min(1, cosine)) * 180 / .pi
                let level = past[min(11, Int(angle / 60 * 0.2 / 0.03))][speaker.channel]
                guard level > 0 else { continue }
                let part = pow(level, 0.8) * exp(-(angle * angle) / (27 * 27))
                sum += part * part
            }
            if hidden { continue }
            let value = pow(share((sum.squareRoot() - 0.16) / 0.8), 1.35)
            if value < 0.02 { continue }
            let back = seed.wall == .ceiling ? crowd * share((seed.base.z + 0.2) / 1.2) : 0
            let length = (seed.wall == .ceiling ? 0.19 : 0.24) * value * (1 - 0.45 * back)
            var tip = seed.base
            switch seed.wall {
            case .front: tip.z -= length
            case .side: tip.x -= (tip.x < 0 ? -1 : 1) * length / g.xScale
            case .ceiling: tip.y -= length
            }
            items.append((tip.z, .pin(base: seed.base, tip: tip, value: value, fade: 1 - 0.45 * back)))
        }
    }

    /// A small cabinet fixed to its wall and turned toward the listening point, the rear ones only
    /// partly. Its sizes are measured in the room, so it keeps its shape when the room is stretched.
    private func drawSpeaker(_ brush: inout Brush, _ g: RoomGeometry, _ colors: SoundFieldColors,
                             _ speaker: SoundFieldView.Speaker, level: Double) {
        let place = speaker.position * Vector(g.xScale, 1, 1)
        let wall: Vector = speaker.isOverhead ? Vector(0, -1, 0)
            : abs(speaker.position.x) >= 1 ? Vector(place.x < 0 ? 1 : -1, 0, 0) : Vector(0, 0, -1)
        // In a narrow room the cabinets shrink a little, or neighbours would cover each other.
        let size = min(1, g.xScale)
        let mid = place + wall * (0.115 * size)
        let toSeat = unit(Vector(-mid.x, RoomGeometry.seat - mid.y, -mid.z))
        let facing = unit(Vector(toSeat.x, toSeat.y, min(toSeat.z, 0.12)))
        let right = unit(cross3(speaker.isOverhead ? Vector(0, 0, 1) : Vector(0, 1, 0), facing))
        let up = cross3(facing, right)
        let a = 0.068 * size, b = (speaker.isOverhead ? 0.068 : 0.092) * size, d = 0.058 * size
        func at(_ u: Double, _ v: Double, _ k: Double) -> Vector { mid + right * u + up * v + facing * k }
        func project(_ p: Vector) -> (point: CGPoint, scale: Double) {
            g.project(Vector(p.x / g.xScale, p.y, p.z))
        }

        let root = project(place), back = project(at(0, 0, -d))
        brush.stroke(colors.rest, width: 0.018 * back.scale)
        brush.line(root.point, back.point)

        typealias Corner = (Double, Double, Double)
        func face(_ normal: Vector, _ c0: Corner, _ c1: Corner, _ c2: Corner, _ c3: Corner, front: Bool = false) {
            let p0 = at(c0.0, c0.1, c0.2), p2 = at(c2.0, c2.1, c2.2)
            guard dot3(normal, g.eyePosition - (p0 + p2) / 2) > 0 else { return }
            let lit = front ? 0.95 : 0.62 + 0.2 * normal.y - 0.08 * abs(normal.x)
            let shade = mix(colors.background, colors.rest, lit * colors.cabinet)
            brush.fill(mix(shade, colors.bed, (front ? 0.1 : 0.04) + 0.42 * level * (front ? 0.5 : 1)))
            corners[0] = project(p0).point
            corners[1] = project(at(c1.0, c1.1, c1.2)).point
            corners[2] = project(p2).point
            corners[3] = project(at(c3.0, c3.1, c3.2)).point
            brush.polygon(corners)
            // The loudness circle lies on the front face.
            guard front, level > 0.01 else { return }
            let radius = 0.056 * size * level.squareRoot()
            for k in 0..<disc.count {
                let angle = Double(k) * 2 * .pi / Double(disc.count)
                disc[k] = project(at(cos(angle) * radius, sin(angle) * radius, d)).point
            }
            brush.fill(colors.hot)
            brush.polygon(disc)
        }
        face(facing, (-a, -b, d), (a, -b, d), (a, b, d), (-a, b, d), front: true)
        face(-facing, (-a, -b, -d), (a, -b, -d), (a, b, -d), (-a, b, -d))
        face(right, (a, -b, -d), (a, b, -d), (a, b, d), (a, -b, d))
        face(-right, (-a, -b, -d), (-a, b, -d), (-a, b, d), (-a, -b, d))
        face(up, (-a, b, -d), (a, b, -d), (a, b, d), (-a, b, d))
        face(-up, (-a, -b, -d), (a, -b, -d), (a, -b, d), (-a, -b, d))
    }
}

// MARK: - Top view

enum TopScene {
    /// The edge of one layer of the flat shape in 72 steps clockwise from the front, as shares of
    /// the speaker ellipse. `reach` is as far as this layer can go. Silence has no shape.
    static func rim(_ sources: [(azimuth: Double, level: Double)], reach: Double) -> [Double] {
        let loud = min(1, sources.reduce(0) { $0 + $1.level * $1.level }.squareRoot())
        let base = 0.3 * reach * min(1, loud * 2)
        return (0..<72).map { step in
            var sum = 0.0
            for source in sources {
                let z = (Double(step) * 5 - source.azimuth).remainder(dividingBy: 360) / 44
                let part = source.level * exp(-z * z)
                sum += part * part
            }
            return (base + (reach - base) * min(1, sum.squareRoot())) * min(1, loud * 3)
        }
    }

    /// The ear-level shape, the overhead shape inside it, and the bass as a firmer tone growing
    /// from the centre of the same shape, small enough to leave the overhead one in sight. Bass alone grows the shape from the centre.
    static func layers(bed: [(azimuth: Double, level: Double)], overhead: [(azimuth: Double, level: Double)],
                       bass: Double) -> (bed: [Double], overhead: [Double], bass: [Double]) {
        let k = bass.squareRoot()
        let outer = rim(bed, reach: 0.84).map { max($0 * (1 + 0.07 * bass), 0.36 * k) }
        let inner = overhead.isEmpty ? [] : zip(rim(overhead, reach: 0.5), outer).map { min($0, $1) }
        let core = k > 0.05 ? outer.map { min($0, (0.1 + 0.26 * $0) * k) } : []
        return (outer, inner, core)
    }

    @MainActor
    static func draw(_ brush: inout Brush, geometry g: TopGeometry, colors: SoundFieldColors,
                     speakers: [SoundFieldView.Speaker], levels: SIMD16<Double>, bass: Double, showsField: Bool) {
        if showsField {
            func sources(overhead: Bool) -> [(azimuth: Double, level: Double)] {
                speakers.filter { $0.isOverhead == overhead }.map { ($0.azimuth, levels[$0.channel]) }
            }
            let shape = layers(bed: sources(overhead: false), overhead: sources(overhead: true), bass: bass)
            for (radii, tone) in [(shape.bed, 0.36), (shape.overhead, 0.56), (shape.bass, 0.82)] {
                guard radii.contains(where: { $0 > 0 }) else { continue }
                brush.fill(mix(colors.background, colors.bed, tone))
                brush.polygon(radii.enumerated().map { g.point(azimuth: Double($0.offset) * 5, reach: $0.element) })
            }
        }
        for speaker in speakers {
            let point = g.point(azimuth: speaker.azimuth, reach: speaker.isOverhead ? 0.5 : 1)
            let level = levels[speaker.channel]
            brush.fill(colors.rest)
            brush.circle(point, 7)
            if level > 0.01 {
                brush.fill(colors.bed)
                brush.circle(point, 7 * level.squareRoot())
            }
        }
        brush.fill(colors.point)
        brush.circle(g.center, 3.5)
    }
}
