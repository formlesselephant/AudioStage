import AppKit

/// The two pictures of the sound field: the room seen from behind the listening point, and the
/// flat view from above. The room is made of triangles for Metal, the flat view goes straight into
/// the view's flipped context. Both use view points.

typealias Vector = SIMD3<Double>

private func dot3(_ a: Vector, _ b: Vector) -> Double { (a * b).sum() }
private func cross3(_ a: Vector, _ b: Vector) -> Vector {
    Vector(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
func unit(_ a: Vector) -> Vector {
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

    var moving: Vector { Self.rgb(cabinet == 1.15 ? 0xB2C8E6 : 0x7A98C2) }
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

/// A speaker's box in the stretched room, where one unit is the same length in every direction.
/// It is fixed to its wall and turned toward the listening point, the rear ones only partly.
struct Cabinet {
    let mid, right, up, facing: Vector
    let a, b, d: Double
    /// The planes of the faces the eye can see: normal and offset. Unused ones are never exceeded.
    private var seen = (SIMD4<Double>(0, 0, 0, .infinity), SIMD4<Double>(0, 0, 0, .infinity),
                        SIMD4<Double>(0, 0, 0, .infinity))

    init(moving: MovingDisplay, geometry g: RoomGeometry) {
        mid = moving.position * Vector(g.xScale,1,1)
        facing = unit(Vector(-mid.x,RoomGeometry.seat-mid.y,-mid.z))
        right = unit(cross3(abs(facing.y)>0.999 ? Vector(0,0,1) : Vector(0,1,0),facing))
        up = cross3(facing,right)
        let size = 0.72*min(1,g.xScale)
        // A cube, so that it is not taken for a fixed speaker.
        a=0.072*size;b=a;d=a
    }

    init(_ speaker: SoundFieldView.Speaker, geometry g: RoomGeometry) {
        let place = speaker.position * Vector(g.xScale, 1, 1)
        let wall: Vector = speaker.isOverhead ? Vector(0, -1, 0)
            : abs(speaker.position.x) >= 1 ? Vector(place.x < 0 ? 1 : -1, 0, 0) : Vector(0, 0, -1)
        // In a narrow room the cabinets shrink a little, or neighbours would cover each other.
        let size = min(1, g.xScale)
        mid = place + wall * (0.115 * size)
        let toSeat = unit(Vector(-mid.x, RoomGeometry.seat - mid.y, -mid.z))
        facing = unit(Vector(toSeat.x, toSeat.y, min(toSeat.z, 0.12)))
        right = unit(cross3(speaker.isOverhead ? Vector(0, 0, 1) : Vector(0, 1, 0), facing))
        up = cross3(facing, right)
        a = 0.068 * size
        b = (speaker.isOverhead ? 0.068 : 0.092) * size
        d = 0.058 * size
        var count = 0
        for (axis, half) in [(facing, d), (right, a), (up, b)] {
            for normal in [axis, -axis] where dot3(normal, g.eyePosition - mid) > half {
                let plane = SIMD4(normal.x, normal.y, normal.z, dot3(normal, mid) + half)
                if count == 0 { seen.0 = plane } else if count == 1 { seen.1 = plane } else { seen.2 = plane }
                count += 1
            }
        }
    }

    func at(_ u: Double, _ v: Double, _ k: Double) -> Vector { mid + right * u + up * v + facing * k }

    /// Which parts of the line from `start` to `end` the box cannot cover, because they lie on the
    /// eye's side of a face: from the start up to `head`, and from `tail` to the end, as shares of
    /// the line. All of it when `head >= tail`.
    func uncovered(from start: Vector, to end: Vector) -> (head: Double, tail: Double) {
        var head = 0.0, tail = 1.0
        func cut(_ plane: SIMD4<Double>) {
            let normal = Vector(plane.x, plane.y, plane.z)
            let first = dot3(normal, start) - plane.w, last = dot3(normal, end) - plane.w
            if first > 0 && last > 0 { head = 1 }
            else if first > 0 { head = max(head, first / (first - last)) }
            else if last > 0 { tail = min(tail, first / (first - last)) }
        }
        cut(seen.0)
        cut(seen.1)
        cut(seen.2)
        return (head, tail)
    }
}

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
        case stem(Vector, Vector, color: Vector)
        case head(Vector, radius: Double, color: Vector)
        case speaker(Int)
        case moving(Int)
        case seat
    }

    /// A pin that shows, for each speaker that can reach it which entry of `powered` counts how much,
    /// and in `near` the speakers whose cabinet it can meet on screen.
    private struct Standing { let seed: Seed, links: Range<Int>, near: UInt16 }
    private struct Link { let key: Int, weight: Double }

    /// Drawn by layer, and by depth within one. A speaker or the seat closes its layer.
    private var items: [(layer: Int, depth: Double, item: Item)] = []
    private var cabinets: [Cabinet] = []
    /// The depth of each speaker and of the seat, far to near: their layers.
    private var barriers: [Double] = []
    private var layers: [Int] = []
    private var seatLayer = 0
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
              phase: Double, showsField: Bool, moving: [MovingDisplay] = []) {
        drawEdges(&canvas, g, colors)
        if showsField { drawFloor(&canvas, g, colors, past: past, phase: phase) }

        if builtFor.xScale != g.xScale || !builtFor.speakers.elementsEqual(speakers, by: {
            $0.channel == $1.channel && $0.position == $1.position }) {
            place(g, speakers: speakers)
        }
        items.removeAll(keepingCapacity: true)
        if showsField { addPins(g, colors, speakers: speakers, past: past, moving: moving) }
        for (i,m) in moving.enumerated() {
            let z=m.position.z
            let layer=speakers.filter { $0.position.z > z }.count + (z<0 ? 1 : 0)
            items.append((layer,z,.moving(i)))
        }
        for index in speakers.indices { items.append((layers[index], -.infinity, .speaker(index))) }
        items.append((seatLayer, -.infinity, .seat))
        items.sort { $0.layer != $1.layer ? $0.layer < $1.layer : $0.depth > $1.depth }

        let stemWidth = 0.0065 * g.project(.zero).scale
        for (_, _, item) in items {
            switch item {
            case let .stem(start, end, color):
                canvas.line(g.project(start).point, g.project(end).point, width: stemWidth, color: color)
            case let .head(tip, radius, color):
                let p = g.project(tip)
                heads.append((p.point, radius * p.scale, color))
            case let .moving(index):
                drawHeads(&canvas)
                let m = moving[index]
                drawSpeaker(&canvas,g,colors,nil,Cabinet(moving:m,geometry:g),level:m.level,alpha:m.alpha)
            case let .speaker(index):
                drawHeads(&canvas)
                drawSpeaker(&canvas, g, colors, speakers[index], cabinets[index], level: levels[speakers[index].channel])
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

    private func addPins(_ g: RoomGeometry, _ colors: SoundFieldColors, speakers: [SoundFieldView.Speaker],
                         past: [SIMD16<Double>], moving: [MovingDisplay]) {
        let directions = moving.map { (unit($0.position-Vector(0,RoomGeometry.seat,0)), $0.level*$0.alpha) }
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
            var blue = 0.0
            if !directions.isEmpty {
                let ray=unit(pin.seed.base-Vector(0,RoomGeometry.seat,0))
                for (direction,level) in directions {
                    let part=share((dot3(ray,direction)-0.84)/0.16)*level
                    blue=max(blue,part);sum+=part*part
                }
            }
            let tint = blue>0 ? mix(colors.bed,colors.moving,share(blue*3)) : colors.bed
            let value = pow(share((sum.squareRoot() - 0.16) / 0.8), 1.35)
            if value < 0.02 { continue }
            let seed = pin.seed
            let back = seed.wall == .ceiling ? crowd * share((seed.base.z + 0.2) / 1.2) : 0
            let length = (seed.wall == .ceiling ? 0.28 : 0.36) * value * (1 - 0.45 * back)
            let tip = Self.tip(seed, length: length, g)
            let air = share(0.92 - 0.16 * tip.z) * (1 - 0.45 * back)
            let stem = share((0.12 + 0.2 * value) * air / 0.32) * 0.32
            add(pin, tip: tip, g, stem: mix(colors.background, tint, stem),
                radius: Self.headRadius * value.squareRoot(),
                head: mix(colors.background, tint, share((0.25 + 0.75 * value) * air)))
        }
    }

    private static let headRadius = 0.17 * 0.19

    private static func tip(_ seed: Seed, length: Double, _ g: RoomGeometry) -> Vector {
        var tip = seed.base
        switch seed.wall {
        case .front: tip.z -= length
        case .side: tip.x -= (tip.x < 0 ? -1 : 1) * length / g.xScale
        case .ceiling: tip.y -= length
        }
        return tip
    }

    /// Puts a pin's stem and head before or after each cabinet they can meet. A stem that starts
    /// behind one and reaches out in front of it is drawn whole before it and its front part again after.
    private func add(_ pin: Standing, tip: Vector, _ g: RoomGeometry, stem: Vector, radius: Double,
                     head: Vector) {
        let base = pin.seed.base, stretch = Vector(g.xScale, 1, 1)
        var byDepth = 0
        while byDepth < barriers.count && barriers[byDepth] > tip.z { byDepth += 1 }
        var stemMin = 0, stemMax = barriers.count, headMin = 0, headMax = barriers.count
        var near = pin.near
        while near != 0 {
            let index = near.trailingZeroBitCount
            near &= near - 1
            let layer = layers[index]
            let part = cabinets[index].uncovered(from: base * stretch, to: tip * stretch)
            if part.head >= 1 || part.tail < 1 { headMin = max(headMin, layer + 1) }
            else { headMax = min(headMax, layer) }
            if part.head >= part.tail {
                stemMin = max(stemMin, layer + 1)
                continue
            }
            stemMax = min(stemMax, layer)
            if part.head > 0 {
                items.append((layer + 1, tip.z, .stem(base, mix(base, tip, part.head), color: stem)))
            }
            if part.tail < 1 {
                items.append((layer + 1, tip.z, .stem(mix(base, tip, part.tail), tip, color: stem)))
            }
        }
        items.append((max(stemMin, min(stemMax, byDepth)), tip.z, .stem(base, tip, color: stem)))
        items.append((max(headMin, min(headMax, byDepth)), tip.z, .head(tip, radius: radius, color: head)))
    }

    /// Which pins stand clear of the cabinets and how much each speaker moves them. Only the
    /// speakers and the width of the room change this.
    private func place(_ g: RoomGeometry, speakers: [SoundFieldView.Speaker]) {
        builtFor = (speakers.map { ($0.channel, $0.position) }, g.xScale)
        standing.removeAll(keepingCapacity: true)
        links.removeAll(keepingCapacity: true)
        cabinets = speakers.map { Cabinet($0, geometry: g) }
        let depths = speakers.map { $0.position.z - 0.3 } + [0]
        let order = depths.indices.sorted { depths[$0] > depths[$1] }
        barriers = order.map { depths[$0] }
        layers = speakers.indices.map { order.firstIndex(of: $0)! }
        seatLayer = order.firstIndex(of: speakers.count)!
        // What each cabinet covers on screen, as the bounds of its corners.
        func screen(_ p: Vector) -> SIMD2<Double> {
            let q = g.project(Vector(p.x / g.xScale, p.y, p.z))
            return SIMD2(Double(q.point.x), Double(q.point.y))
        }
        let outlines = cabinets.map { box in
            var low = SIMD2(repeating: Double.infinity), high = -low
            for corner in 0..<8 {
                let p = screen(box.at(corner & 1 == 0 ? -box.a : box.a, corner & 2 == 0 ? -box.b : box.b,
                                      corner & 4 == 0 ? -box.d : box.d))
                low = pointwiseMin(low, p)
                high = pointwiseMax(high, p)
            }
            return (low: low, high: high)
        }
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
            // The longest the pin gets, and its head around the end.
            let tip = Self.tip(seed, length: seed.wall == .ceiling ? 0.28 : 0.36, g)
            let from = screen(seed.base * stretch), to = screen(tip * stretch)
            let margin = Self.headRadius * g.project(tip).scale
            let low = pointwiseMin(from, to) - margin, high = pointwiseMax(from, to) + margin
            var near: UInt16 = 0
            for (index, box) in outlines.enumerated()
            where all(low .<= box.high) && all(high .>= box.low) {
                near |= 1 << index
            }
            standing.append(Standing(seed: seed, links: first..<links.count, near: near))
        }
    }

    /// A small cabinet on its stub. Its sizes are measured in the room, so it keeps its shape when the
    /// room is stretched.
    private func drawSpeaker(_ canvas: inout RoomCanvas, _ g: RoomGeometry, _ colors: SoundFieldColors,
                             _ speaker: SoundFieldView.Speaker?, _ box: Cabinet, level: Double, alpha:Double = 1) {
        let place = (speaker?.position ?? .zero) * Vector(g.xScale, 1, 1)
        let size = min(1, g.xScale) * (speaker == nil ? 0.72 : 1)
        let (facing, right, up, a, b, d) = (box.facing, box.right, box.up, box.a, box.b, box.d)
        func at(_ u: Double, _ v: Double, _ k: Double) -> Vector { box.at(u, v, k) }
        func project(_ p: Vector) -> (point: CGPoint, scale: Double) {
            g.project(Vector(p.x / g.xScale, p.y, p.z))
        }

        let root = project(place), back = project(at(0, 0, -d))
        if speaker != nil { canvas.line(root.point, back.point, width: 0.018 * back.scale, color: colors.rest) }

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
            canvas.polygon(corners, color: speaker == nil ? mix(colors.background,colors.moving,alpha*lit) : color)
            // The loudness circle lies on the front face.
            guard front, level > 0.01 else { return }
            let radius = 0.056 * size * level.squareRoot()
            for k in 0..<disc.count {
                let angle = Double(k) * 2 * .pi / Double(disc.count)
                disc[k] = project(at(cos(angle) * radius, sin(angle) * radius, d)).point
            }
            canvas.polygon(disc, color: speaker == nil ? mix(colors.background,mix(colors.moving,Vector(repeating:1),0.55),alpha) : colors.hot)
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
                     speakers: [SoundFieldView.Speaker], levels: SIMD16<Double>, bass: Double, showsField: Bool, moving:[MovingDisplay] = []) {
        if showsField {
            func sources(overhead: Bool) -> [(azimuth: Double, level: Double)] {
                speakers.filter { $0.isOverhead == overhead }.map { ($0.azimuth, levels[$0.channel]) }
                    + moving.filter { ($0.elevation>=25) == overhead }.map { ($0.azimuth,$0.level*$0.alpha) }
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
