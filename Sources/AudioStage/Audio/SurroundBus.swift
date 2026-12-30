import UpmixDSP

/// One planar block per stereo clock, upstream of both room slots. The renderer
/// owns this for the entire IO session; both voices always share FIR history.
final class SurroundBus {
    let capacity: Int
    let samples: UnsafeMutablePointer<Float>
    let mix: UnsafeMutablePointer<Float>
    private let engine: OpaquePointer
    let latency: Int
    private let step: Float
    private var progress: Float = 0
    private var priming: Int
    private var running = false
    private(set) var renderCount: UInt64 = 0
    private(set) var fullyWet = false

    init(rate: Double, capacity: Int = RealtimeRenderEngine.maxFrames) {
        self.capacity = capacity
        engine = ASUpmixCreate(rate, Int32(capacity))!
        latency = Int(ASUpmixLatency(engine))
        priming = latency
        step = 1 / Float(rate * 0.04)
        samples = .allocate(capacity: 11 * capacity)
        mix = .allocate(capacity: capacity)
        samples.initialize(repeating: 0, count: 11 * capacity)
        mix.initialize(repeating: 0, count: capacity)
    }

    deinit {
        ASUpmixDestroy(engine)
        samples.deallocate()
        mix.deallocate()
    }

    func reset() {
        guard running else { return }
        ASUpmixReset(engine)
        running = false
        progress = 0
        priming = latency
        fullyWet = false
    }

    func prepare(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, count: Int,
                 enabled: Bool, focused: Bool) -> SurroundBus? {
        if !enabled && progress == 0 { reset(); return nil }
        running = true
        renderCount &+= 1
        ASUpmixRender(engine, l, r, Int32(count), focused, samples)
        fullyWet = enabled && progress == 1
        if !fullyWet {
            for i in 0..<count {
                if priming > 0 { priming -= 1 }
                else { progress = min(1, max(0, progress + (enabled ? step : -step))) }
                mix[i] = progress * progress * (3 - 2 * progress)
            }
        }
        return self
    }
}
