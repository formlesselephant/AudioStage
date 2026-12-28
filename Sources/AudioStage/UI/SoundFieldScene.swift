import AppKit

/// The two pictures of the sound field: the room seen from behind the listening point, and the
/// flat view from above. The room is made of triangles for Metal, the flat view goes straight into
/// the view's flipped context. Both use view points.

typealias Vector = SIMD3<Double>

private func dot3(_ a: Vector, _ b: Vector) -> Double { (a * b).sum() }
private func cross3(_ a: Vector, _ b: Vector) -> Vector {
    Vector(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
private func unit(_ a: Vector) -> Vector {
    let length = dot3(a, a).squareRoot()
    return length > 0 ? a / length : a
}
func share(_ value: Double) -> Double { max(0, min(1, value)) }
func mix(_ a: Vector, _ b: Vector, _ amount: Double) -> Vector { a + (b - a) * amount }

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

    /// A pin that shows, and for each speaker that can reach it which entry of `powered` counts how much.
    private struct Standing { let seed: Seed, links: Range<Int> }
    private struct Link { let key: Int, weight: Double }

    private var items: [(depth: Double, item: Item)] = []
    private var heads: [(point: CGPoint, radius: Double, color: Vector)] = []
    private var corners = [CGPoint](repeating: .zero, count: 4)
    private var disc = [CGPoint](repeating: .zero, count: 24)
    private var row = [CGPoint](repeating: .zero, count: 57)
    private var strengths = [Double](repeating: 0, count: 57)
    private var standing: [Standing] = []
    private var links: [Link] = []
    /// What `standing` was built for.
    private var builtFor: (speakers: [(channel: Int, position: Vector)], xScale: Double) = ([], 0)
    /// Levels raised to the power pins use, by lag × 16 + channel.
    private var powered = [Double](repeating: 0, count: 12 * 16)

    /// `past[i]` holds the levels of i × 30 ms ago, which is how far the sound has travelled.
    /// `phase` moves the floor waves.
    func draw(_ canvas: inout RoomCanvas, geometry g: RoomGeometry, colors: SoundFieldColors,
              speakers: [SoundFieldView.Speaker], levels: SIMD16<Double>, past: [SIMD16<Double>],
              phase: Double, showsField: Bool) {
        drawEdges(&canvas, g, colors)
        if showsField { drawFloor(&canvas, g, colors, past: past, phase: phase) }

        items.removeAll(keepingCapacity: true)
        if showsField { addPins(g, speakers: speakers, past: past) }
        for (index, speaker) in speakers.enumerated() {
            items.append((speaker.position.z - 0.3, .speaker(index)))
        }
        items.append((0, .seat))
        items.sort { $0.depth > $1.depth }

        let stemWidth = 0.0065 * g.project(.zero).scale
        for (_, item) in items {
            switch item {
            case let .pin(base, tip, value, fade):
                let a = g.project(base), b = g.project(tip)
                let air = share(0.92 - 0.16 * tip.z) * fade
                let stem = share((0.12 + 0.2 * value) * air / 0.32) * 0.32
                canvas.line(a.point, b.point, width: stemWidth, color: mix(colors.background, colors.bed, stem))
                heads.append((b.point, 0.17 * 0.19 * value.squareRoot() * b.scale,
                              mix(colors.background, colors.bed, share((0.25 + 0.75 * value) * air))))
            case let .speaker(index):
                drawHeads(&canvas)
                drawSpeaker(&canvas, g, colors, speakers[index], level: levels[speakers[index].channel])
            case .seat:
                drawHeads(&canvas)
                let seat = g.project(Vector(0, RoomGeometry.seat, 0))
                canvas.circle(seat.point, 0.028 * seat.scale, color: colors.point)
            }
        }
        drawHeads(&canvas)
    }

    /// The heads lie over all the stems since the last speaker, which covers what is behind it.
    private func drawHeads(_ canvas: inout RoomCanvas) {
        for head in heads { canvas.circle(head.point, head.radius, color: head.color) }
        heads.removeAll(keepingCapacity: true)
    }

    private func drawEdges(_ canvas: inout RoomCanvas, _ g: RoomGeometry, _ colors: SoundFieldColors) {
        let wall: [(Double, Double)] = [(-1, 0), (1, 0), (1, RoomGeometry.height), (-1, RoomGeometry.height)]
        for (i, c) in wall.enumerated() { corners[i] = g.project(Vector(c.0, c.1, 1)).point }
        for (i, c) in wall.enumerated() {
            // Longer by half the width, so that the corners close.
            canvas.line(corners[i], corners[(i + 1) % 4], width: 0.9, color: colors.line, extend: 0.45)
            // The edges toward the listener fade out as they come closer.
            canvas.line(corners[i], g.project(Vector(c.0, c.1, -1)).point, width: 0.9,
                        color: colors.line, to: colors.background)
        }
    }

    /// Bass as raised fine lines spreading over the floor. Each line hides the ones behind it.
    private func drawFloor(_ canvas: inout RoomCanvas, _ g: RoomGeometry, _ colors: SoundFieldColors,
                           past: [SIMD16<Double>], phase: Double) {
        guard past.contains(where: { $0[3] >= 0.02 }) else { return }
        let lines = 22, steps = row.count - 1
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
                strengths[k] = share(level * envelope * 1.5)
                row[k] = g.project(Vector(x * span, max(0, y), z)).point
            }
            canvas.wave(row, strengths: strengths, width: 0.0085 * g.project(Vector(0, 0, z)).scale, colors: colors)
        }
    }

    private func addPins(_ g: RoomGeometry, speakers: [SoundFieldView.Speaker], past: [SIMD16<Double>]) {
        if builtFor.xScale != g.xScale || !builtFor.speakers.elementsEqual(speakers, by: {
            $0.channel == $1.channel && $0.position == $1.position }) {
            place(g, speakers: speakers)
        }
        for lag in 0..<12 {
            for speaker in speakers {
                let level = past[lag][speaker.channel]
                powered[lag * 16 + speaker.channel] = level > 0 ? pow(level, 0.8) : 0
            }
        }
        // With all four overhead speakers loud, the far ceiling pins step back so they do not crowd.
        var overhead = 0, quietest = Double.infinity
        for speaker in speakers where speaker.isOverhead {
            overhead += 1
            quietest = min(quietest, past[0][speaker.channel])
        }
        let crowd = overhead == 4 ? share((quietest - 0.5) / 0.3) : 0

        for pin in standing {
            var sum = 0.0
            for link in links[pin.links] {
                let part = powered[link.key] * link.weight
                sum += part * part
            }
            let value = pow(share((sum.squareRoot() - 0.16) / 0.8), 1.35)
            if value < 0.02 { continue }
            let seed = pin.seed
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

    /// Which pins stand clear of the cabinets and how much each speaker moves them. Only the
    /// speakers and the width of the room change this.
    private func place(_ g: RoomGeometry, speakers: [SoundFieldView.Speaker]) {
        builtFor = (speakers.map { ($0.channel, $0.position) }, g.xScale)
        standing.removeAll(keepingCapacity: true)
        links.removeAll(keepingCapacity: true)
        let ear = Vector(0, RoomGeometry.ear, 0)
        let directions = speakers.map { unit($0.position - ear) }
        let stretch = Vector(g.xScale, 1, 1)
        for seed in Self.seeds {
            let hidden = speakers.contains {
                let gap = (seed.base - $0.position) * stretch
                return dot3(gap, gap) < 0.165 * 0.165
            }
            if hidden { continue }
            let first = links.count
            for (speaker, direction) in zip(speakers, directions) {
                let cosine = dot3(seed.direction, direction)
                if cosine < -0.1 { continue }
                let angle = acos(min(1, cosine)) * 180 / .pi
                links.append(Link(key: min(11, Int(angle / 60 * 0.2 / 0.03)) * 16 + speaker.channel,
                                  weight: exp(-(angle * angle) / (27 * 27))))
            }
            standing.append(Standing(seed: seed, links: first..<links.count))
        }
    }

    /// A small cabinet fixed to its wall and turned toward the listening point, the rear ones only
    /// partly. Its sizes are measured in the room, so it keeps its shape when the room is stretched.
    private func drawSpeaker(_ canvas: inout RoomCanvas, _ g: RoomGeometry, _ colors: SoundFieldColors,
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
        canvas.line(root.point, back.point, width: 0.018 * back.scale, color: colors.rest)

        typealias Corner = (Double, Double, Double)
        func face(_ normal: Vector, _ c0: Corner, _ c1: Corner, _ c2: Corner, _ c3: Corner, front: Bool = false) {
            let p0 = at(c0.0, c0.1, c0.2), p2 = at(c2.0, c2.1, c2.2)
            guard dot3(normal, g.eyePosition - (p0 + p2) / 2) > 0 else { return }
            let lit = front ? 0.95 : 0.62 + 0.2 * normal.y - 0.08 * abs(normal.x)
            let shade = mix(colors.background, colors.rest, lit * colors.cabinet)
            let color = mix(shade, colors.bed, (front ? 0.1 : 0.04) + 0.42 * level * (front ? 0.5 : 1))
            corners[0] = project(p0).point
            corners[1] = project(at(c1.0, c1.1, c1.2)).point
            corners[2] = project(p2).point
            corners[3] = project(at(c3.0, c3.1, c3.2)).point
            canvas.polygon(corners, color: color)
            // The loudness circle lies on the front face.
            guard front, level > 0.01 else { return }
            let radius = 0.056 * size * level.squareRoot()
            for k in 0..<disc.count {
                let angle = Double(k) * 2 * .pi / Double(disc.count)
                disc[k] = project(at(cos(angle) * radius, sin(angle) * radius, d)).point
            }
            canvas.polygon(disc, color: colors.hot)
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
