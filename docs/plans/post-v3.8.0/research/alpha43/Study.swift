import AudioToolbox
import Foundation

// Pure latency, no EQ, no gain change. The real renderer still invokes the AU pull
// callback and resets its transient state on the first fully parked buffer.
final class Latency: AUTransientOwner {
    var data: [SIMD2<Float>], index = 0, resets = 0
    init(_ n: Int) { data = Array(repeating:.zero,count:n) }
    @MainActor func resetRenderHistory() {
        for i in data.indices { data[i] = .zero }
        index = 0; resets += 1
    }
    func block() -> AURenderBlock {
        { [self] flags,t,n,b,abl,pull in
            guard let pull, pull(flags,t,n,b,abl) == noErr else { return -1 }
            let buffers = UnsafeMutableAudioBufferListPointer(abl)
            let l = buffers[0].mData!.assumingMemoryBound(to:Float.self)
            let r = buffers[1].mData!.assumingMemoryBound(to:Float.self)
            for i in 0..<Int(n) {
                let old = data[index]; data[index] = SIMD2(l[i],r[i]); index = (index+1)%data.count
                l[i] = old.x; r[i] = old.y
            }
            return noErr
        }
    }
}
func fmt(_ v: Double) -> String { String(format:"%.6f",v) }
@MainActor func transfer(rate: Int, mode: Int, au: Int, hz: Int, kind: String, offset: Int = 0) {
    let r = Rig(rate,channels:2), delay = Int((0.002*Double(rate)).rounded())-1+au
    let fx = Latency(au)
    if au > 0 { r.rt.gate.close(); r.rt.setAURenderBlock(fx.block(),owner:fx); r.rt.gate.open() }
    r.rt.studyMode = mode; r.rt.knownDelay = delay+offset
    let center = Double(rate)*0.0175 + (mode >= 4 && kind == "in" ? Double(delay+offset) : 0)
    let blocks = Int(ceil(Double(rate)*0.13/Double(r.n)))
    var low = 1.0, under = 0, longest = 0, jump = 0.0, mid = 0.0, count = 0
    var last = SIMD2<Double>.zero, peak = 0.0
    for k in -blocks..<blocks {
        if k == (kind == "in" ? -blocks : 0) { r.rt.isBypassed = true }
        if k == 0 && kind == "in" { r.rt.isBypassed = false }
        if kind == "reverse" && [3,5,7,9].contains(k) { r.rt.isBypassed.toggle() }
        for i in 0..<r.n {
            let t = Double(k*r.n+i)/Double(rate)
            let phase = 2*Double.pi*(hz == 0 ? 1500*t+34000*t*t : Double(hz)*t)
            r.input[2*i] = Float(0.25*sin(phase)); r.input[2*i+1] = Float(0.25*cos(phase))
        }
        r.render(); r.rt.finishParkedReset()
        precondition(!r.rt.hasAUOutputFault && r.bad == 0)
        for i in 0..<r.n {
            let y = SIMD2(Double(r.output[2*i]),Double(r.output[2*i+1]))
            if k >= 0 {
                let amp = hypot(y.x,y.y)*4
                peak = max(peak,amp); low = min(low,amp)
                jump = max(jump,abs(y.x-last.x),abs(y.y-last.y))
                under = amp < 0.5 ? under+1 : 0; longest = max(longest,under)
                if abs(Double(k*r.n+i)-center) < Double(rate)*0.002 {
                    mid += amp*amp; count += 1
                }
            }
            last = y
        }
    }
    precondition(peak < 1.0001 && (au == 0 || fx.resets == 1))
    if mode == 4 && offset == 0 { precondition(low > 0.9999) }
    print(offset == 0 ? "tone":"offset",rate,mode,au,hz,kind,fmt(10*log10(max(1e-15,mid/Double(count)))),fmt(low),fmt(1000*Double(longest)/Double(rate)),fmt(jump),offset)
}

// Sweep individual source impulses across a transition. Summing the nonnegative
// output here measures missed/duplicated sample weight, not perceived loudness.
@MainActor func impulses(_ mode: Int,_ au: Int,_ dryFirst: Bool) {
    let r = Rig(96000,channels:2,dry:dryFirst), fx = Latency(au)
    r.rt.studyMode = mode; r.rt.knownDelay = 191+au
    if au > 0 { r.rt.gate.close(); r.rt.setAURenderBlock(fx.block(),owner:fx); r.rt.gate.open() }
    r.warm(30)
    var minimum = Double.infinity, maximum = 0.0, missed = 0, split = 0
    for t in stride(from:-4608,through:5120,by:32) {
        r.rt.isBypassed = dryFirst
        var weight = 0.0, hits = 0
        for k in -28..<24 {
            if k == 0 { r.rt.isBypassed = !dryFirst }
            let i = t-k*r.n
            if (0..<r.n).contains(i) { r.input[i*2] = 0.25 }
            r.render(); r.rt.finishParkedReset()
            if (0..<r.n).contains(i) { r.input[i*2] = 0 }
            for j in 0..<r.n {
                let gain = Double(r.output[j*2])*4
                if gain > 0.001 { hits += 1 }
                weight += gain
            }
        }
        if hits == 0 { missed += 1 }; if hits > 1 { split += 1 }
        minimum = min(minimum,weight); maximum = max(maximum,weight)
    }
    print("pulse",mode,au,dryFirst ? "in":"out",fmt(minimum),fmt(maximum),missed,split)
}

@MainActor final class Clock: RateChangeIO {
    var value = 192000.0, pending = 0.0, ms = 0, lockAt = 0
    var isLocked: Bool { ms >= lockAt }
    func startListening() {}
    func stopListening() {}
    func uid() throws -> String { "fake" }
    func rate() throws -> Double { value }
    func write(_ rate: Double) throws { pending = rate; if isLocked { value = rate } }
    func wait(_ duration: Duration) async throws {
        ms += Int(duration.components.attoseconds/1_000_000_000_000_000)
        if isLocked { value = pending }
    }
}
@MainActor func reclock(target: Int, dry: Bool, path: String, lock: Int) async throws {
    let a = Rig(192000,channels:2,dry:dry), rt = a.rt, hal = FakeHAL(), clock = Clock()
    let p = AudioPipelineCoordinator(renderEngine:rt,hardware:hal)
    let mode = PipelineStartMode.running(.allSystem(excludedProcessIDs: []))
    func device(_ rate: Double) -> OutputDeviceInfo {
        OutputDeviceInfo(id:101,uid:"fake",name:"offline",sampleRate:rate,availableSampleRates:[44100,88200,192000])
    }
    let old = device(192000)
    precondition(p.start(mode:mode,explicitOutputDevice:old) == .running(old))
    a.fill(0.125,2); a.warm(60); clock.lockAt = lock
    var ticks = 0, steps = 0, last = a.output[1022], jump: Float = 0, held = false, muted = false
    var actual = 0.0, valid = false, readback = false
    p.tick = {
        ticks += 1
        while steps < ticks*960/512 {
            if path == "stop0" || (path == "stop4" && steps >= 4) || (path == "stop14" && steps >= 14) { break }
            if path == "cut0" || (path == "cut4" && steps >= 4) || (path == "cut13" && steps >= 13) { a.fill(0,2) }
            let empty = path == "empty0" || (path == "empty4" && steps >= 4) || (path == "hole" && steps == 4)
            a.render(empty:empty); steps += 1
            for i in 0..<512 { let y = a.output[2*i]; jump = max(jump,abs(y-last)); last = y }
        }
    }
    let plan = RoutePlan(request:.init(rate:Double(target)),device:old,enabled:true,desired:mode,pipeline:p)
    precondition(plan.reuse && plan.reconnect && plan.hardwareRate == Double(target))
    let finished = await p.transition(preserveTap:plan.reuse,prepare:{
        precondition(p.canConfigureWhileStopped && !hal.registered)
        held = rt.isMasterFadedOut; muted = rt.isMasterMutedZero
        do {
            actual = try await SampleRateController().switchSampleRate(device:old,to:plan.hardwareRate!,transport:clock)
            readback = true
        } catch { preconditionFailure("fake clock error") }
    },finish:{
        let next = device(actual)
        valid = p.start(mode:mode,explicitOutputDevice:next,preserveTapIfPossible:true,waitForSignalOnFadeIn:true) == .running(next)
    })
    precondition(finished && valid && readback && actual == (lock > 815 ? 192000 : Double(target)))
    p.tick = {}
    a.fill(0,2); a.warm(2); a.fill(0.125,2)
    var onset = -1, half = -1, tenMS: Float = 0
    for k in 0..<22 {
        a.render()
        for i in 0..<512 {
            if k*512+i == Int(actual*0.010) { tenMS = a.output[2*i] }
            if onset < 0 && a.output[2*i] > 1e-7 { onset = k*512+i }
            if half < 0 && a.output[2*i] >= 0.0625 { half = k*512+i }
        }
    }
    precondition(half >= 0 && p.stop())
    print("route",target,dry ? "dry":"wet",path,lock,ticks*5,steps,muted,held,fmt(Double(last)),fmt(Double(jump)),clock.ms,Int(actual),onset,half,fmt(Double(tenMS)*8))
}

// Independent check: worst edge at the actual source cut, not the adjacent
// sample differences of the rest of a sinusoid. No hardware or clock writes.
func leadStudy(_ dry: Bool, _ lead: Int) {
    let r = Rig(192000,channels:2,dry:dry)
    var jumps = [Double]()
    for phase in 0..<16 {
        r.rt.gate.close(); r.rt.setSampleRate(192000); r.rt.gate.open()
        var previous: Float = 0
        let arrival = dry ? 0 : 383
        // The earliest fade request must follow a *complete* 45 ms fade-in.
        for k in -48...0 {
            if k == -lead {
                let previousFrame = k*512-1-arrival
                let expected = 0.125*cos(2*Double.pi*(997*Double(previousFrame)/192000+Double(phase)/16))
                precondition(abs(Double(previous)-expected) < 1e-6)
                r.rt.requestMasterFadeOut()
            }
            for i in 0..<512 {
                let t = Double(k*512+i)/192000
                r.input[2*i] = k < 0 ? Float(0.125*cos(2*Double.pi*(997*t+Double(phase)/16))) : 0
            }
            r.render()
            if k == 0 {
                if arrival > 0 { previous = r.output[2*(arrival-1)] }
                jumps.append(Double(abs(previous-r.output[2*arrival])))
            }
            previous = r.output[1022]
        }
    }
    jumps.sort()
    print("lead",dry ? "dry":"wet",lead,fmt(Double(lead)*512/192),fmt((jumps[7]+jumps[8])/2),fmt(jumps.last!))
}

@main struct Study {
    @MainActor static func main() async throws {
        for mode in 0...5 {
            for rate in [44100,48000,88200,96000,176400,192000] {
                for kind in ["out","in"] { transfer(rate:rate,mode:mode,au:0,hz:250,kind:kind) }
            }
            for au in [0,64,1024,4096] {
                for hz in [0,125,250,500,1000,4000,8000] {
                    for kind in ["out","in","reverse"] { transfer(rate:96000,mode:mode,au:au,hz:hz,kind:kind) }
                }
                if au != 64 { for dry in [false,true] { impulses(mode,au,dry) } }
            }
        }
        for error in [-192,-48,1,48,192] { for hz in [250,1000,8000] {
            transfer(rate:96000,mode:4,au:1024,hz:hz,kind:"in",offset:error)
        } }
        for dry in [false,true] { for lead in [0,1,4,8,12,13,14] { leadStudy(dry,lead) } }
        for target in [44100,88200] { for dry in [false,true] {
            for path in ["full","stop0","stop4","stop14","cut0","cut4","cut13","empty0","empty4","hole"] {
                try await reclock(target:target,dry:dry,path:path,lock:20)
            }
            for lock in [0,200,900] { try await reclock(target:target,dry:dry,path:"full",lock:lock) }
        }}
    }
}
