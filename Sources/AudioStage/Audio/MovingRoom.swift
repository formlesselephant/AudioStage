import Foundation
import Synchronization
import CryptoKit
import MovableDSP

struct MovingPoint: Sendable, Equatable {
    var azimuth: Double, elevation: Double, rms: Float
}

enum MovingRoom {
    static let reference = 0.8472610190781418
    /// The clocks that MovableDSP is built for.
    static let rates: Set<Double> = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x",$0) }.joined()
    }
    static func gain(_ url: URL) -> Float? {
        guard (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == 2112058 else { return nil }
        // Stopped-device setup can enter synchronously from the main actor.
        // Only the one candidate file size needs hashing. Never run SHA on that actor.
        if Thread.isMainThread {
            let result = DispatchSemaphore(value: 0)
            let box = GainResult()
            DispatchQueue.global(qos: .userInitiated).async {
                box.value = identify(url); result.signal()
            }
            result.wait()
            return box.value
        }
        return identify(url)
    }
    private final class GainResult: @unchecked Sendable { var value: Float? }
    private static func identify(_ url:URL) -> Float? {
        guard let data = try? Data(contentsOf:url, options:.mappedIfSafe) else { return nil }
        switch digest(data) {
        case "670215380486d2197e740286928245cc50d99bdf742228068b877b3a4e9254b9": return 1
        case "39c01b9c5a528401b0ef2605a5f3e19bbc62af895a7de9f39448a8289098c6b5": return Float(0.8652710606279097/reference)
        case "cba2237a8f38539d3400c24c4f45e9c6dcff09f47f583263d701590880fa10fd": return Float(0.8082955733694545/reference)
        default: return nil
        }
    }
    static func bundled() -> [Float]? {
        Bundle.main.url(forResource:"Ideal",withExtension:"f32",subdirectory:"MovableDSP").flatMap(load)
    }
    static func load(_ url: URL) -> [Float]? {
        guard let data = try? Data(contentsOf:url),
              digest(data) == "e6bbaa6fbac5de5b7b0fa0e3132846ecfb51f87af3ca7608ae67e1dda8f8464a" else { return nil }
        var h = data.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
        let base = (891+29)*3
        func ear(_ c: Int) -> [Float] {
            let offset = base + (c/2)*1400 + c%2
            return (0..<700).map { h[offset+$0*2] }
        }
        let center = BRIRLibrary.calibrateCenterChannel(flToL:ear(0),flToR:ear(1),frToL:ear(2),frToR:ear(3),cToL:ear(4),cToR:ear(5),sampleRate:48000)
        for i in 0..<700 { h[base+2800+2*i] = center.cToL[i]; h[base+2801+2*i] = center.cToR[i] }
        return h
    }
}

final class MovingDelay {
    private let ring = UnsafeMutablePointer<SIMD2<Float>>.allocate(capacity:16384)
    private var cursor = 0, valid = 0
    private var offset = 0
    private var mix: Float = 0
    var compensating: Bool { mix > 0 }
    // Retain the shorter path's history during steady playback. Engage compensation
    // before the router fades, then release it after the handoff, not mid-fade.
    func route(_ l:UnsafeMutablePointer<Float>,_ r:UnsafeMutablePointer<Float>,frames:Int,
               extra:Int,step:Float) -> Bool {
        if extra>0 { offset=extra }
        for i in 0..<frames {
            let x=SIMD2(l[i],r[i])
            if extra>0 && valid>=extra { mix=min(1,mix+step) }
            else if extra==0 { mix=max(0,mix-step) }
            let y=push(x,offset)
            if mix>0 {
                let gain=mix*mix*(3-2*mix)
                l[i]=x.x*(1-gain)+y.x*gain;r[i]=x.y*(1-gain)+y.y*gain
            }
        }
        return extra==0 || mix==1
    }
    func aligned(_ x: SIMD2<Float>, delay:Int, amount:Float) -> SIMD2<Float> {
        let d = push(x,delay)
        return amount == 1 ? d : x*(1-amount)+d*amount
    }
    init() { ring.initialize(repeating:.zero,count:16384) }
    deinit { ring.deallocate() }
    func clear() { cursor=0;valid=0;offset=0;mix=0 }
    @inline(__always) func push(_ x: SIMD2<Float>,_ delay:Int) -> SIMD2<Float> {
        let y = delay == 0 ? x : valid >= delay ? ring[(cursor-delay)&16383] : .zero
        ring[cursor]=x;cursor=(cursor+1)&16383;valid=min(16384,valid+1)
        return y
    }
}

// Published as a unit. Only the admitted callback mutates histories. The UI reads
// the module's atomic meter and the retirement acknowledgement, never the histories.
final class MovingBank: @unchecked Sendable {
    let music: MovingPath, atmos: MovingPath
    let dry = MovingDelay(), front = MovingDelay()
    let musicRoute = MovingDelay(), atmosRoute = MovingDelay()
    let retiring = Atomic<Bool>(false)
    let idle = Atomic<Bool>(true)
    init?(rate: Double, head: [Float]) {
        guard let music = MovingPath(rate: rate, head: head), !Task.isCancelled,
              let atmos = MovingPath(rate: rate, head: head) else { return nil }
        self.music = music; self.atmos = atmos
    }
}

// Two preallocated room histories follow active and incoming identities through commit.
final class MovingPath {
    private let dsp: OpaquePointer
    let latency: Int
    let input: UnsafeMutablePointer<Float>
    private let delta: UnsafeMutablePointer<Float>, blend: UnsafeMutablePointer<Float>
    private let correction = MovingDelay()
    private let first = MovingDelay(), second = MovingDelay()
    private var firstRoom: ObjectIdentifier?, secondRoom: ObjectIdentifier?
    private var lastWasFirst = false
    private let step: Float
    private var progress: Float = 0
    func amount(_ i:Int) -> Float { blend[i] }
    var aligned: Bool { !running || progress == 1 }
    private var warm = 0
    var draining = false
    private(set) var running = false
    private(set) var calls = 0
    private var lastRead = [MovingPoint]()
    private var remaining = [Float](repeating:0,count:11)
    init?(rate:Double, head:[Float]) {
        guard let p = ASMovableCreate(Int32(rate),head,head.count*4,MovingRoom.reference) else { return nil }
        dsp=p; ASMovableStage(p,true); latency=Int(ASMovableLatency(p)); step=Float(1/(0.02*rate))
        let n=RealtimeRenderEngine.maxFrames
        input = .allocate(capacity:11*n);delta = .allocate(capacity:2*n);blend = .allocate(capacity:n)
        input.initialize(repeating:0,count:11*n);delta.initialize(repeating:0,count:2*n);blend.initialize(repeating:0,count:n)
    }
    deinit { ASMovableDestroy(dsp);input.deallocate();delta.deallocate();blend.deallocate() }
    func stop() {
        guard running else { return }
        ASMovableStop(dsp);running=false;progress=0;draining=false;correction.clear()
        firstRoom=nil;secondRoom=nil
    }
    func copy(_ src: UnsafePointer<Float>,_ c:Int,_ n:Int) {
        for i in 0..<n { input[11*i+c]=src[i] }
    }
    func copy(_ bus: SurroundBus?,_ n:Int) {
        guard let bus else { input.update(repeating:0,count:n*11);return }
        for c in 0..<11 {
            let src=bus.samples+c*bus.capacity
            if bus.fullyWet { copy(src,c,n) }
            else { for i in 0..<n { input[11*i+c]=src[i]*bus.mix[i] } }
        }
    }
    func prepare(_ frames:Int, graph:Int, enabled:Bool, monitor:Bool, cold:Bool = false) {
        if !running {
            ASMovableStart(dsp);running=true;warm=cold ? 0 : latency+graph;progress=cold ? 1 : 0
        }
        ASMovableMonitor(dsp,monitor);ASMovableProcess(dsp,draining ? nil : input,delta,nil,frames);calls+=1
        for i in 0..<frames {
            if warm>0 { warm-=1 } else { progress=min(1,max(0,progress+(enabled ? step : -step))) }
            blend[i]=progress*progress*(3-2*progress)
            let v=correction.push(.init(delta[2*i],delta[2*i+1]),graph)
            delta[2*i]=v.x;delta[2*i+1]=v.y
        }
    }
    func apply(_ room:MIMOConvolverEngine,_ l:UnsafeMutablePointer<Float>,_ r:UnsafeMutablePointer<Float>,_ frames:Int) {
        guard let gain=room.movingGain else { return }
        let key = ObjectIdentifier(room)
        if key == firstRoom { lastWasFirst = true }
        else if key == secondRoom { lastWasFirst = false }
        else {
            lastWasFirst.toggle()
            if lastWasFirst { firstRoom = key } else { secondRoom = key }
            room.movingNeedsReset = true
        }
        let line = lastWasFirst ? first : second
        if room.movingNeedsReset { line.clear(); room.movingNeedsReset = false }
        for i in 0..<frames {
            let x=SIMD2(l[i],r[i]), y=line.push(x,latency)+SIMD2(delta[2*i],delta[2*i+1])*gain
            let v=blend[i]==1 ? y : x*(1-blend[i])+y*blend[i]
            l[i]=v.x;r[i]=v.y
        }
    }
    func finish(_ enabled:Bool) { if !enabled && progress==0 { stop() } }
    // Read only from the UI. Never expose half of a snapshot.
    func read(_ rms:inout [Float]) -> [MovingPoint] {
        var zones=[ASRegion](repeating:ASRegion(),count:29)
        if ASMovableRead(dsp,&zones,&remaining) {
            lastRead=zones.map { MovingPoint(azimuth: -Double($0.azimuth),elevation:Double($0.elevation),rms:$0.rms) }
        }
        if !lastRead.isEmpty { for c in 0..<11 { rms[c<3 ? c : c+1]=remaining[c] } }
        return lastRead
    }
}
