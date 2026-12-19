import Foundation

typealias Engine = MIMOConvolverEngine
let taps = [0,1,17,255,256,511,512,513,1023,1537,2048]
func coefficient(_ i: Int, _ ear: Int) -> Float {
    Float((i*7+ear*3)%11-5)/32
}
func make(_ rate: Int, _ d: Int, _ p: Int, length: Int = 2049, echo: Bool = false) -> Engine {
    let sr = Double(rate)
    let preset = BRIRPreset(filename:"fixture",displayName:"fixture",url:URL(fileURLWithPath:"/dev/null"),channelCount:22,format:.atmos714_22ch,sourceSampleRate:sr,durationSeconds:Double(length)/sr)
    var ir = [[Float]](repeating:[Float](repeating:0,count:length),count:22)
    for k in 0..<22 {
        if echo { ir[k][length-1] = k == 0 ? 1 : 0 }
        else { for (i,t) in taps.enumerated() { ir[k][t] = coefficient(i,k) } }
    }
    let prep = PreparedBRIR(preset:preset,sampleRate:sr,roomTail:.control,autoLevelApplied:false,appliedAutoGainDB:0,directPeakDelaySamples:0,format:.atmos714_22ch,speakerIRs:ir,activeSpeakers:Array(repeating:true,count:11),maxIRLength:length)
    Engine.experimentBlock = p
    let e = Engine(prepared:prep)!
    if d >= 0 { e.start(d) }
    return e
}
final class Buffer {
    let x = UnsafeMutablePointer<Float>.allocate(capacity:8192)
    var z: UnsafeMutablePointer<Float> { x+2048 }
    var l: UnsafeMutablePointer<Float> { x+4096 }
    var r: UnsafeMutablePointer<Float> { x+6144 }
    init() { x.initialize(repeating:0,count:8192) }
    deinit { x.deallocate() }
    func render(_ e: Engine,_ n: Int, lfe: Bool = false) {
        e.renderAtmos714(chL:x,chR:z,chC:z,chLFE:lfe ? x:z,chLs:z,chRs:z,chLb:z,chRb:z,chTfl:z,chTfr:z,chTrl:z,chTrr:z,frames:n,destLeft:l,destRight:r)
    }
}
func check(_ rate: Int, _ sizes: [Int], _ d: Int, _ p: Int, _ name: String) {
    let e = make(rate,d,p), b = Buffer()
    var seed: UInt64 = 71, input = [Float](), err = 0.0, wrong = 0
    for j in 0..<100 {
        let n = sizes[j%sizes.count], start = input.count
        for i in 0..<n {
            seed = seed &* 6364136223846793005 &+ 1
            let silent = (34..<46).contains(j) || j >= 80
            b.x[i] = silent ? 0 : (i == 0 || i == n-1 ? 0.5 : Float(Int(seed>>48)-32768)/65536)
            input.append(b.x[i])
        }
        b.render(e,n)
        for i in 0..<n { for ear in 0...1 {
            var ref = 0.0
            for (h,t) in taps.enumerated() {
                let a = start+i-max(0,d)-t
                if a >= 0 { ref += Double(input[a])*Double(coefficient(h,ear)) }
            }
            let delta = abs(ref-Double(ear == 0 ? b.l[i]:b.r[i]))
            precondition(delta.isFinite)
            err = max(err,delta); if delta > 0.000002 { wrong += 1 }
        }}
    }
    print("ref",rate,name,p,d,e.previews,wrong,err)
    if d >= 0 { precondition(wrong == 0) }
}
func onset(_ rate: Int,_ n: Int,_ d: Int,_ acoustic: Int = 0) {
    let e = make(rate,d,0,length:1+acoustic,echo:true), b = Buffer()
    if acoustic > 0 { e.setStudyLFE(d + acoustic) }
    var main = -1, sub = -1
    for j in 0..<10 {
        b.x[0] = j == 0 ? 1:0; b.render(e,n,lfe:true)
        for i in 0..<n {
            if main < 0 && abs(b.l[i]-b.r[i]) > 0.1 { main = j*n+i }
            if sub < 0 && abs(b.r[i]) > 1e-9 { sub = j*n+i }
        }
    }
    print("onset",rate,n,d,main,sub,acoustic)
    if d >= 0 { precondition(main == d + acoustic && sub == main) }
}
func history(_ dry: Int, _ mode: Int) {
    let e = make(96000,0,512,length:8193,echo:true), b = Buffer()
    b.x[0] = 0.5; b.render(e,512); b.x[0] = 0
    for j in 0..<dry {
        if mode == 1 || (mode == 3 && j < 8) { b.render(e,512) }
        if (mode == 2 && j == 0) || (mode == 3 && j == 8) { e.invalidate() }
    }
    var peak: Float = 0, at = -1
    for j in 0..<24 {
        b.render(e,512)
        for i in 0..<512 where abs(b.l[i]) > peak { peak = abs(b.l[i]); at = j*512+i }
    }
    print("history",dry,mode,at,peak)
    if mode != 0 && dry > 16 { precondition(peak < 1e-6) }
}
func boundary(_ dry: Bool, _ blocks: Int, _ cut: Bool) {
    let a = Rig(192000,channels:2,dry:dry); a.fill(0.125,2); a.warm(60)
    var last = a.output[1022], jump: Float = 0
    a.rt.requestMasterFadeOut()
    for j in 0..<blocks {
        if cut && j == 0 { a.fill(0,2) }
        a.render()
        for i in 0..<512 { let y = a.output[2*i]; jump = max(jump,abs(y-last)); last = y }
    }
    print("stop",dry,blocks,cut,a.rt.isMasterMutedZero,a.rt.isMasterFadedOut,last,jump)
}
func invalidateTest(_ d: Int) {
    let e = make(96000,d,512), clean = make(96000,d,512)
    let b = Buffer(), c = Buffer()
    b.x.update(repeating:0.5,count:1024)
    for _ in 0..<9 { b.render(e,300,lfe:true) }
    e.invalidate()
    b.x.update(repeating:0,count:1024)
    var error: Float = 0
    for i in 0..<40 {
        let n = [1,127,256,300,512,1024][i%6]
        b.x[0] = i == 1 ? 0.2 : 0; c.x[0] = b.x[0]
        b.render(e,n,lfe:true); c.render(clean,n,lfe:true)
        for k in 0..<n { error = max(error,abs(b.l[k]-c.l[k]),abs(b.r[k]-c.r[k])) }
    }
    print("clean",d,error); precondition(error < 2e-6)
}
func bypass(_ policy: Int) {
    let a = Rig(96000, channels:2)
    let e = make(96000,0,512,length:16385,echo:true)
    a.rt.gate.close(); a.rt.spatialMode = .nearfield; a.rt.setMusicBRIREngine(e); a.rt.gate.open()
    a.warm(40); a.input[0] = 0.5; a.render(); a.input[0] = 0
    a.rt.isBypassed = true; a.warm(500)
    if policy == 1 { e.invalidate() }
    if policy == 2 { e.resetState() }
    a.rt.isBypassed = false
    let peak = a.collect(48).map { abs($0) }.max()!
    print("rigReplay",policy,peak)
    precondition(policy == 0 ? peak > 0.1 : peak < 1e-6)
}
func bench(_ rate: Int,_ n: Int,_ d: Int,_ p: Int,_ dual: Bool) {
    let e = make(rate,d,p,length:rate/2), b = Buffer()
    let second = dual ? make(rate,d,p,length:rate/2) : nil
    b.x.update(repeating:0.1,count:n)
    var v = [Double]()
    for j in 0..<360 {
        let t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); b.render(e,n)
        if let second { b.render(second,n) }
        let elapsed = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-t)/1000
        if j >= 60 { v.append(elapsed) }
    }
    v.sort(); let budget = Double(n)*1e6/Double(rate)
    print(dual ? "dual":"us",rate,n,d,p,Int(v.reduce(0,+)/300),Int(v[296]),Int(v.last!),Int(budget),v.filter{$0>budget}.count)
}
@main struct Timeline {
    static func main() {
        var seed: UInt64 = 41
        let random = (0..<100).map { _ -> Int in seed = seed &* 2862933555777941757 &+ 3037000493; return Int(seed>>54)+1 }
        for rate in [44100,48000,88200,96000,176400,192000] {
            let p = rate < 88200 ? 256:512
            for n in [64,128,192,256,300,480,512,1024] {
                var g = p, y = n
                while y != 0 { (g,y) = (y,g%y) }
                for d in [-1,0,p-g] { check(rate,[n],d,p,String(n)) }
                if rate == 96000 { for d in [-1,p-g] { onset(rate,n,d) } }
            }
            for d in [-1,0,p-1] {
                check(rate,random,d,p,"random")
                check(rate,[512,512,1,511,480,300,64,1024,257,255],d,p,"change")
            }
            check(rate,[256],0,256,"short")
            check(rate,random,p/2,p,"surprise")
            check(rate,[300,512,64,1,511,1000],0,128,"small")
        }
        for d in [0,256,511] { invalidateTest(d); onset(96000,256,d,137) }
        for i in 0...2 { bypass(i) }
        for n in [4,12,500] { for mode in 0...3 { history(n,mode) } }
        for dry in [false,true] { for n in [0,4,13,14,25,26] { boundary(dry,n,false) }; boundary(dry,26,true) }
        for rate in [96000,192000] {
            for (n,d,p) in [(512,0,512),(256,0,512),(256,256,512),(256,0,256),(128,0,512),(128,384,512),(128,0,128),(300,0,512),(300,508,512),(64,0,512),(64,448,512),(64,0,64),(480,0,512),(480,480,512),(513,0,512),(513,511,512)] {
                for dual in [false,true] { bench(rate,n,d,p,dual) }
            }
        }
    }
}
