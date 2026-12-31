import AppKit
import Metal

/// The room view and its level bars with Metal: one list of triangles in painter's order.

/// Matches `Corner` in the shader. A pixel belongs to the shape when it lies within `shape.y` pixels
/// of a segment of half length `shape.x`: a circle has no length, a line measures only across.
struct RoomVertex {
    var position: SIMD2<Float>
    var local: SIMD2<Float>
    var shape: SIMD2<Float>
    var color: SIMD4<UInt8>
}

/// Writes the shapes of one frame into a vertex buffer. Points and widths are in view points.
struct RoomCanvas {
    let vertices: UnsafeMutableBufferPointer<RoomVertex>
    /// Pixels per point.
    let scale: Float
    private(set) var count = 0

    /// Everything is inside: for plain triangles, whose edges multisampling softens.
    private static let solid = SIMD2<Float>(0, 10_000)

    private static func ink(_ color: Vector) -> SIMD4<UInt8> {
        SIMD4(UInt8(share(color.x) * 255 + 0.5), UInt8(share(color.y) * 255 + 0.5),
              UInt8(share(color.z) * 255 + 0.5), 255)
    }

    private static func point(_ p: CGPoint) -> SIMD2<Float> { SIMD2(Float(p.x), Float(p.y)) }

    private mutating func triangle(_ a: RoomVertex, _ b: RoomVertex, _ c: RoomVertex) {
        guard count + 3 <= vertices.count else { return }
        vertices[count] = a
        vertices[count + 1] = b
        vertices[count + 2] = c
        count += 3
    }

    /// Corners in order around the shape.
    private mutating func quad(_ a: RoomVertex, _ b: RoomVertex, _ c: RoomVertex, _ d: RoomVertex) {
        triangle(a, b, c)
        triangle(a, c, d)
    }

    private func flat(_ p: SIMD2<Float>, _ color: SIMD4<UInt8>) -> RoomVertex {
        RoomVertex(position: p, local: .zero, shape: Self.solid, color: color)
    }

    /// The two sides of a line at `p`, `offset` wide enough for one more pixel of soft edge.
    private func sides(_ p: SIMD2<Float>, _ offset: SIMD2<Float>, half: Float, _ color: SIMD4<UInt8>)
        -> (RoomVertex, RoomVertex) {
        let shape = SIMD2(0, half * scale), edge = half * scale + 1
        return (RoomVertex(position: p + offset, local: SIMD2(0, edge), shape: shape, color: color),
                RoomVertex(position: p - offset, local: SIMD2(0, -edge), shape: shape, color: color))
    }

    /// A straight line with square ends, its colour running to `to` if given.
    mutating func line(_ a: CGPoint, _ b: CGPoint, width: Double, color: Vector, to: Vector? = nil,
                       extend: Double = 0) {
        let start = Self.point(a), end = Self.point(b)
        let delta = end - start
        let length = (delta * delta).sum().squareRoot()
        guard length > 0 else { return }
        let along = delta / length, half = Float(width) / 2
        let offset = SIMD2(-along.y, along.x) * (half + 1 / scale)
        let first = sides(start - along * Float(extend), offset, half: half, Self.ink(color))
        let last = sides(end + along * Float(extend), offset, half: half, Self.ink(to ?? color))
        quad(first.0, last.0, last.1, first.1)
    }

    /// Convex polygons only.
    mutating func polygon(_ points: [CGPoint], color: Vector) {
        let ink = Self.ink(color)
        for i in 1..<(points.count - 1) {
            triangle(flat(Self.point(points[0]), ink), flat(Self.point(points[i]), ink),
                     flat(Self.point(points[i + 1]), ink))
        }
    }

    /// A rectangle whose shorter ends are round.
    mutating func capsule(_ rect: CGRect, color: Vector) {
        let center = SIMD2(Float(rect.midX), Float(rect.midY))
        let radius = Float(rect.height) / 2, half = max(0, Float(rect.width) / 2 - radius)
        let pad = radius + 1 / scale
        let shape = SIMD2(half, radius) * scale, ink = Self.ink(color)
        func corner(_ x: Float, _ y: Float) -> RoomVertex {
            RoomVertex(position: center + SIMD2(x, y), local: SIMD2(x, y) * scale, shape: shape, color: ink)
        }
        quad(corner(-half - pad, -pad), corner(half + pad, -pad), corner(half + pad, pad), corner(-half - pad, pad))
    }

    mutating func circle(_ center: CGPoint, _ radius: Double, color: Vector) {
        capsule(CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2),
                color: color)
    }

    /// One floor wave: the ground below the line covers what is behind it, then the line itself,
    /// as bright as `strengths` and gone toward its ends.
    mutating func wave(_ row: [CGPoint], strengths: [Double], width: Double, colors: SoundFieldColors) {
        let steps = row.count - 1
        let left = row[0], right = row[steps]
        let slope = right.x > left.x ? (right.y - left.y) / (right.x - left.x) : 0
        func base(_ p: CGPoint) -> SIMD2<Float> { SIMD2(Float(p.x), Float(left.y + 1 + (p.x - left.x) * slope)) }
        let ground = Self.ink(colors.background)
        for k in 0..<steps {
            quad(flat(Self.point(row[k]), ground), flat(Self.point(row[k + 1]), ground),
                 flat(base(row[k + 1]), ground), flat(base(row[k]), ground))
        }

        // One strip with mitred joints, so that the pieces neither gap nor overlap.
        func normal(_ k: Int) -> SIMD2<Float> {
            let d = Self.point(row[k + 1]) - Self.point(row[k])
            let length = (d * d).sum().squareRoot()
            return length > 0 ? SIMD2(-d.y, d.x) / length : SIMD2(0, 1)
        }
        func strength(at position: Double, _ value: Double) -> Double {
            share(min(position, Double(steps) - position) / Double(steps) / 0.16) * share(value * 1.05)
        }
        let half = Float(width) / 2
        var before = normal(0)
        var last: (RoomVertex, RoomVertex)?
        for k in 0...steps {
            let after = k < steps ? normal(k) : before
            var miter = before + after
            let length = (miter * miter).sum().squareRoot()
            miter = length > 0 ? miter / length : after
            let offset = miter * ((half + 1 / scale) / max(0.5, (miter * after).sum()))
            before = after
            // A twelfth is the faintest a line gets; a piece weaker than half of that is left out,
            // or it would paint the lines behind over with the ground colour.
            let color = mix(colors.background, colors.bed, max(strength(at: Double(k), strengths[k]), 1.0 / 12))
            let next = sides(Self.point(row[k]), offset, half: half, Self.ink(color))
            if let last, strength(at: Double(k) - 0.5, (strengths[k - 1] + strengths[k]) / 2) >= 1.0 / 24 {
                quad(last.0, next.0, next.1, last.1)
            }
            last = next
        }
    }
}

@MainActor
final class SoundFieldRenderer {
    // Independent cabinets, each with up to three visible faces and a front disc.
    private static let capacity = 40_000 + 29 * 512
    private static let samples = 4
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Corner { float2 position; float2 local; float2 shape; uchar4 color; };
    struct Varying { float4 position [[position]]; float2 local; float2 shape [[flat]]; float4 color; };
    vertex Varying corner(const device Corner *corners [[buffer(0)]], constant float2 &size [[buffer(1)]],
                          uint id [[vertex_id]]) {
        Corner c = corners[id];
        float2 place = c.position / size * 2 - 1;
        return { float4(place.x, -place.y, 0, 1), c.local, c.shape, float4(c.color) / 255 };
    }
    fragment float4 shade(Varying v [[stage_in]]) {
        float distance = length(float2(max(abs(v.local.x) - v.shape.x, 0.0f), v.local.y)) - v.shape.y;
        return float4(v.color.rgb, v.color.a * saturate(0.5f - distance));
    }
    """

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    /// Used in turn, so that the next frame is not written over one the GPU still reads.
    private let buffers: [MTLBuffer]
    private var sent: [MTLCommandBuffer?] = [nil, nil, nil]
    private var next = 0
    private var multisample: MTLTexture?

    init?() {
        let length = Self.capacity * MemoryLayout<RoomVertex>.stride
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            NSLog("Sound field: no Metal device")
            return nil
        }
        let buffers = (0..<3).compactMap { _ in device.makeBuffer(length: length, options: .storageModeShared) }
        do {
            let library = try device.makeLibrary(source: Self.shader, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "corner")
            descriptor.fragmentFunction = library.makeFunction(name: "shade")
            descriptor.rasterSampleCount = Self.samples
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .sourceAlpha
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.sourceAlphaBlendFactor = .one
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("Sound field: Metal cannot start: %@", "\(error)")
            return nil
        }
        guard buffers.count == 3 else { return nil }
        self.device = device
        self.queue = queue
        self.buffers = buffers
    }

    /// The GPU has not finished with the buffer the next frame would use.
    var isBusy: Bool {
        sent[next].map { $0.status.rawValue < MTLCommandBufferStatus.completed.rawValue } ?? false
    }

    /// Writes and encodes one frame; the caller commits it. `build` returns where the triangles
    /// begin that `field` does not clip.
    func encode(into target: MTLTexture, size: CGSize, scale: CGFloat, background: Vector, field: CGRect,
                build: (inout RoomCanvas) -> Int) -> MTLCommandBuffer? {
        sent[next]?.waitUntilCompleted()
        guard let samples = samplesTexture(width: target.width, height: target.height),
              let commands = queue.makeCommandBuffer() else { return nil }
        let buffer = buffers[next]
        var canvas = RoomCanvas(vertices: UnsafeMutableBufferPointer(
            start: buffer.contents().bindMemory(to: RoomVertex.self, capacity: Self.capacity),
            count: Self.capacity), scale: Float(scale))
        let clipped = build(&canvas)

        let pass = MTLRenderPassDescriptor()
        let color = pass.colorAttachments[0]!
        color.texture = samples
        color.resolveTexture = target
        color.loadAction = .clear
        color.storeAction = .multisampleResolve
        color.clearColor = MTLClearColor(red: background.x, green: background.y, blue: background.z, alpha: 1)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        var points = SIMD2<Float>(Float(size.width), Float(size.height))
        encoder.setVertexBytes(&points, length: MemoryLayout<SIMD2<Float>>.size, index: 1)
        let top = max(0, min(target.height, Int((field.minY * scale).rounded())))
        let bottom = max(top, min(target.height, Int((field.maxY * scale).rounded())))
        if clipped > 0 && bottom > top {
            encoder.setScissorRect(MTLScissorRect(x: 0, y: top, width: target.width, height: bottom - top))
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: clipped)
        }
        if canvas.count > clipped {
            encoder.setScissorRect(MTLScissorRect(x: 0, y: 0, width: target.width, height: target.height))
            encoder.drawPrimitives(type: .triangle, vertexStart: clipped, vertexCount: canvas.count - clipped)
        }
        encoder.endEncoding()
        sent[next] = commands
        next = (next + 1) % buffers.count
        return commands
    }

    private func samplesTexture(width: Int, height: Int) -> MTLTexture? {
        if let multisample, multisample.width == width, multisample.height == height { return multisample }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width,
                                                                  height: height, mipmapped: false)
        descriptor.textureType = .type2DMultisample
        descriptor.sampleCount = Self.samples
        descriptor.usage = .renderTarget
        descriptor.storageMode = .memoryless
        multisample = device.makeTexture(descriptor: descriptor)
        return multisample
    }

    /// The same frame read back as a picture.
    func image(size: CGSize, scale: CGFloat, background: Vector, field: CGRect,
               build: (inout RoomCanvas) -> Int) -> CGImage? {
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width,
                                                                  height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        guard width > 0, height > 0, let target = device.makeTexture(descriptor: descriptor),
              let commands = encode(into: target, size: size, scale: scale, background: background,
                                    field: field, build: build) else { return nil }
        commands.commit()
        commands.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let data = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: Brush.space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                                                | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// Holds the Metal layer. It draws only when told to.
final class SoundFieldMetalView: NSView {
    private let renderer: SoundFieldRenderer
    private let metal = CAMetalLayer()

    init(renderer: SoundFieldRenderer) {
        self.renderer = renderer
        super.init(frame: .zero)
        metal.device = renderer.device
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = Brush.space
        metal.isOpaque = true
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func makeBackingLayer() -> CALayer { metal }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// False when the frame has to be tried again.
    func render(scale: CGFloat, synchronized: Bool, background: Vector, field: CGRect,
                build: (inout RoomCanvas) -> Int) -> Bool {
        let pixels = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        guard pixels.width >= 1, pixels.height >= 1, synchronized || !renderer.isBusy else { return false }
        metal.contentsScale = scale
        if metal.drawableSize != pixels { metal.drawableSize = pixels }
        metal.presentsWithTransaction = synchronized
        guard let drawable = metal.nextDrawable(),
              let commands = renderer.encode(into: drawable.texture, size: bounds.size, scale: scale,
                                             background: background, field: field, build: build)
        else { return false }
        if synchronized {
            commands.commit()
            commands.waitUntilScheduled()
            drawable.present()
        } else {
            commands.present(drawable)
            commands.commit()
        }
        return true
    }
}
