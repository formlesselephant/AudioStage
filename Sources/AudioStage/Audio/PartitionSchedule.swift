/// One immutable latency per graph. The aggregate's I/O buffer size is a planning
/// hint, never an assertion about the next callback or a request to change hardware.
struct PartitionSchedule: Equatable {
    let delay: Int

    static func partition(rate: Double) -> Int { rate >= 88_200 ? 512 : 256 }

    init(rate: Double, fixedFrames: Int?) {
        let p = Self.partition(rate: rate)
        guard let frames = fixedFrames, (1...RealtimeRenderEngine.maxFrames).contains(frames) else {
            delay = p - 1
            return
        }
        // Any cumulative residue modulo P is a multiple of gcd(P, frames).
        var a = p, b = frames
        while b != 0 { (a,b) = (b,a % b) }
        delay = p - a
    }
}

/// A bounded, allocation-free stereo alignment leg. Buffers are owned by the renderer.
struct AlignmentDelay: ~Copyable {
    private let samples = UnsafeMutablePointer<SIMD2<Float>>.allocate(capacity: 512)
    private var position = 0
    private var valid = 0

    init() { samples.initialize(repeating: .zero, count: 512) }
    deinit { samples.deallocate() }
    mutating func clear() { position = 0; valid = 0 }

    @inline(__always) mutating func push(_ l: Float, _ r: Float, delay: Int) -> SIMD2<Float> {
        let pair = SIMD2(l,r)
        guard delay > 0 else { return pair }
        let result = valid == delay ? samples[position] : .zero
        samples[position] = pair
        if valid < delay { valid += 1 }
        position += 1
        if position == delay { position = 0 }
        return result
    }

    @inline(__always) mutating func align(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>,
                                         frames: Int, delay: Int) {
        guard delay > 0 else { return }
        for i in 0..<frames {
            let pair = push(l[i], r[i], delay: delay)
            l[i] = pair.x; r[i] = pair.y
        }
    }
}
