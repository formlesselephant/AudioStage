import Foundation

typealias Frame = SIMD2<Float>
func peak(_ x:Frame)->Float {max(abs(x.x),abs(x.y))}
func db(_ a:Float)->Double {20*log10(max(1e-10,Double(a)))}
func fmt(_ x:Double)->String {precondition(x.isFinite);return String(format:"%.7f",x)}
func scale(_ d:Double)->Float {Float(pow(10,d/20))}
func samples(_ hz:Int,_ ms:Double)->Int {Int((Double(hz)*ms/1000).rounded())}

// Offline-only reconstruction probe. Exclude endpoints and keep the original grid.
struct Interpolator {
    let kernels:[[Float]]
    init(_ factor:Int,_ half:Int) {
        kernels=(1..<factor).map { phase in
            var a=[Double]()
            for i in (1-half)...half {
                let x=Double(i)-Double(phase)/Double(factor), w=Double.pi*x/Double(half)
                let window=0.42+0.5*cos(w)+0.08*cos(2*w)
                a.append(sin(Double.pi*x)/(Double.pi*x)*window)
            }
            let total=a.reduce(0,+)
            return a.map{Float($0/total)}
        }
    }
    func maxPeak(_ x:[Frame],_ range:Range<Int>)->Float {
        let half=kernels[0].count/2
        precondition(range.lowerBound>=half && range.upperBound+half<=x.count)
        var best:Float=0
        for i in range {
            best=max(best,peak(x[i]))
            for h in kernels {
                var v=Frame.zero
                for k in h.indices { v += x[i-half+1+k]*h[k] }
                best=max(best,peak(v))
            }
        }
        return best
    }
}
struct Run {
    var audio=[Frame](), gain=[Float](), hits=0,delay=0
    init(_ x:[Frame],_ hz:Int,_ ms:Int=2,_ ceiling:Float=LookaheadPeakLimiter.defaultCeilingLinear,_ compare:Bool=false) {
        let baseline=LookaheadPeakLimiter(ceiling:ceiling,sampleRate:Double(hz))
        let variant=WindowProbe(ms:ms,ceiling:ceiling,sampleRate:Double(hz))
        delay = ms==2 ? baseline.latencyFrames:variant.latencyFrames
        precondition(delay==samples(hz,Double(ms))-1)
        audio.reserveCapacity(x.count);gain.reserveCapacity(x.count)
        for i in 0..<(x.count+delay) {
            let v=i<x.count ? x[i]:.zero
            var l:Float=0,r:Float=0,g:Float=1,hit=false
            if ms==2 {
                baseline.processSample(inLeft:v.x,inRight:v.y,outLeft:&l,outRight:&r,minGainApplied:&g,clipped:&hit)
                if compare {
                    var a:Float=0,b:Float=0,c:Float=1,d=false
                    variant.processSample(inLeft:v.x,inRight:v.y,outLeft:&a,outRight:&b,minGainApplied:&c,clipped:&d)
                    precondition(l.bitPattern==a.bitPattern && r.bitPattern==b.bitPattern && g==c && hit==d)
                }
            } else {
                variant.processSample(inLeft:v.x,inRight:v.y,outLeft:&l,outRight:&r,minGainApplied:&g,clipped:&hit)
            }
            precondition(l.isFinite && r.isFinite && max(abs(l),abs(r))<=ceiling+1.1e-6)
            if i<delay {precondition(l==0 && r==0);continue}
            hits += hit ? 1:0
            audio.append(Frame(l,r));gain.append(g)
        }
    }
}
func dynamics(_ hz:Int) {
    let n=hz/20, c=LookaheadPeakLimiter.defaultCeilingLinear
    var clean=(0..<n).map {Frame(c*sinf(Float($0)*0.17),-c*cosf(Float($0)*0.13))}
    clean[0]=Frame(-0.0,c);clean[n-1]=Frame(-c,0)
    let y=Run(clean,hz,2,c,true)
    for (a,b) in zip(clean,y.audio) {precondition(a.x.bitPattern==b.x.bitPattern && a.y.bitPattern==b.y.bitPattern)}
    print("clean",hz,n,y.delay,y.hits)
    for ms in [1,2,4] {
        for kind in ["single","repeat","hold"] {
            let last=n+(kind=="single" ? 0 : hz/2)
            var x=[Frame](repeating:Frame(0.125,-0.25),count:last+2*hz)
            for i in n...last where kind != "repeat" || (i-n) % (hz/10)==0 {x[i].x=2}
            let z=Run(x,hz,ms,c,true)
            let g=z.gain
            func elapsed(_ threshold:Float)->Double {
                let k=g[last...].firstIndex{$0>=threshold}!
                return Double(k-last)*1000/Double(hz)
            }
            let lead=Double(n-g.firstIndex{$0<1}!)*1000/Double(hz)
            var step:Float=0,err:Float=0
            for i in 1..<g.count {
                step=max(step,abs(g[i]-g[i-1]));err=max(err,peak(z.audio[i]-x[i]*g[i]))
            }
            precondition(err<1e-6 && z.hits==0 && abs(z.audio[n].x-c)<1e-6)
            print("env",hz,ms,kind,z.delay,[lead,db(g[n]),db(g[n-samples(hz,0.5)]),db(g[last+hz/10]),elapsed(scale(-1)),elapsed(scale(-0.1)),elapsed(1),Double(step),Double(err)].map(fmt).joined(separator:" "))
        }
    }
    if hz==96000 {
        for depth in [0.25,1,3,6,12] {
            for interval in [0,100,250,500] {
                var events=[Frame](repeating:Frame(0.1,-0.1),count:hz*3)
                let hop=interval==0 ? 2*hz:samples(hz,Double(interval))
                for k in stride(from:0,through:hz,by:hop) {events[n+k].x=c*scale(depth)}
                let q=Run(events,hz), last=interval==0 ? n:hz+n
                let near=q.gain[last...].firstIndex{$0>=scale(-0.1)}!
                let unity=q.gain[last...].firstIndex{$0==1}!
                let prior=interval==0 ? 1:q.gain[last-q.delay-1]
                print("release",depth,interval,fmt(db(prior)),fmt(Double(near-last)/96),fmt(Double(unity-last)/96))
            }
        }
    }
    var overload=[Frame]()
    for a:Float in [1,4.1213202,16,1e6,1e12,1e20,Float.greatestFiniteMagnitude,.infinity,.nan] {
        overload += [Frame](repeating:.zero,count:hz/100)
        overload += [Frame(a,-a*0.25),Frame(-a,a*0.25)]
    }
    let extreme=Run(overload,hz,2,c,true)
    print("extreme",hz,extreme.hits,extreme.audio.map(peak).max()!)
}
func reconstruction() {
    let a=Interpolator(4,24),b=Interpolator(16,48)
    for hz in [44100,48000,96000,192000] {
        for freq in [997.0,9500.0,Double(hz)/4,Double(hz)*0.375] {
            for amplitude in [0.8,1.0,1.5] {
                let n=hz/5
                let x=(0..<n).map { i -> Frame in
                    let sample=amplitude*sqrt(2.0)*sin(2*Double.pi*freq*Double(i)/Double(hz)+Double.pi/4)
                    return Frame(Float(sample),0)
                }
                for limit in [-1.0,-2.0] {
                    let y=Run(x,hz,2,scale(limit)).audio, range=(n-2048)..<(n-128)
                    let raw=x[range].map(peak).max()!,out=y[range].map(peak).max()!
                    let p4=a.maxPeak(y,range),p16=b.maxPeak(y,range)
                    if freq==Double(hz)/4 {precondition(abs(db(p16)-db(out)-3.0103)<0.002)}
                    print("isp",hz,freq,amplitude,limit,[raw,out,p4,p16].map{fmt(db($0))}.joined(separator:" "))
                }
            }
        }
    }
}
// Synthetic stress patterns, not recorded music. Fixed peak per channel pair before BRIR.
func material(_ hz:Int,_ count:Int,_ kind:String)->[Frame] {
    var x=[Frame](), top:Float=0
    for i in 0..<count {
        let t=Double(i)/Double(hz), u=t.truncatingRemainder(dividingBy:0.125)
        let mid=0.35*sin(2*Double.pi*113*t)+0.25*cos(2*Double.pi*443*t)+0.18*sin(2*Double.pi*2311*t)
        let side=0.25*sin(2*Double.pi*887*t+0.8)+0.12*cos(2*Double.pi*5791*t)
        let hit=1.8*exp(-u*75)*sin(2*Double.pi*(180*u-440*u*u))
        let l=Float(mid+side+hit),r=Float(mid-side+hit)
        let v:Frame
        switch kind {
        case "mono": v=Frame(l,l)
        case "side": v=Frame(l,-l)
        case "dense": v=Frame(tanhf(3*l),tanhf(3*r))
        default: v=Frame(l,r)
        }
        x.append(v);top=max(top,peak(v))
    }
    let normalized=x.map{$0*(0.99/top)}
    if kind.hasPrefix("drive") {
        let d=Float(kind.dropFirst(5))!
        let gain=0.99/tanhf(0.99*d)
        return normalized.map{Frame(tanhf(d*$0.x),tanhf(d*$0.y))*gain}
    }
    return normalized
}
func render(_ p:PreparedBRIR,_ x:[Frame],_ kind:String)->[Frame] {
    let e=MIMOConvolverEngine(prepared:p)!
    var y=[Frame](),a=[Float](repeating:0,count:512),b=a
    let z=a
    for j in stride(from:0,to:x.count,by:512) {
        let l=x[j..<j+512].map(\.x),r=x[j..<j+512].map(\.y)
        if kind=="atmos" {
            let center=l.map{$0*0.7},s=l.map{$0*0.35},t=r.map{$0*0.35}
            e.renderAtmos714(chL:l,chR:r,chC:center,chLFE:z,chLs:s,chRs:t,chLb:s,chRb:t,chTfl:s,chTfr:t,chTrl:s,chTrr:t,frames:512,destLeft:&a,destRight:&b)
        } else {
            e.renderStereo(inLeft:l,inRight:r,frames:512,modeRaw:kind=="side" ? 3:1,wideEnvelopment:kind=="side",centerFocus:kind=="focus",destLeft:&a,destRight:&b)
        }
        for i in 0..<512 {y.append(Frame(a[i],b[i]))}
    }
    return y
}
func rooms() throws {
    let dir=URL(fileURLWithPath:"rooms"), lib=BRIRLibrary(directoryURL:dir)
    for hz in [44100,48000,88200,96000,176400,192000] {
        // Include a full one-second period in the measured window plus time for lookahead.
        let count=((hz*13/10+511)/512)*512
        let kinds=hz==96000 ? ["stereo","mono","side","dense","focus","atmos","drive1","drive2","drive3","drive4","drive5","drive6"]:["stereo","dense"]
        let inputs=kinds.map{material(hz,count,$0)}
        for name in try FileManager.default.contentsOfDirectory(atPath:dir.path).sorted() {
            let p=try lib.loadAndPrepare(preset:lib.preset(forFilename:name)!,targetSampleRate:Double(hz),roomTail:.control,autoLevel:true)
            for (kind,x) in zip(kinds,inputs) {
                let wet=render(p,x,kind), lo=hz/4,hi=hz*5/4,range=lo..<hi
                precondition(abs(x[range].map(peak).max()! - 0.99) < 1e-5)
                if hz==96000 {
                    let rms=sqrt(x[range].reduce(0.0){$0+Double($1.x*$1.x+$1.y*$1.y)}/Double(range.count*2))
                    let crest=20*log10(Double(x[range].map(peak).max()!)/rms)
                    for ms in [1,2,4] {
                        let run=Run(wet,hz,ms,LookaheadPeakLimiter.defaultCeilingLinear,true)
                        let g=run.gain[range]
                        let over=Double(wet[range].filter{peak($0)>0.8912509}.count)/Double(range.count)
                        let time=Double(g.filter{$0<scale(-0.1)}.count)/Double(range.count)
                        var step:Float=0
                        for i in range { step=max(step,abs(run.gain[i]-run.gain[i-1])) }
                        print("drive",name.dropLast(4).replacingOccurrences(of:" ",with:""),kind,ms,[crest,db(x[range].map(peak).max()!),over*100,time*100,-db(g.min()!),Double(step)].map(fmt).joined(separator:" "))
                    }
                }
                for delta in (hz==96000 ? [-2.5,0.0,1.5,3.0]:[0.0]) {
                    let input=wet.map{$0*scale(delta)},run=Run(input,hz)
                    let gains=run.gain[range],out=run.audio[range],raw=input[range]
                    let fraction=Double(gains.filter{$0<scale(-0.1)}.count)/Double(range.count)
                    let above=Double(raw.filter{peak($0)>0.8912509}.count)/Double(range.count)
                    let rawPeak=raw.map(peak).max()!,outputPeak=out.map(peak).max()!
                    if hz==96000 && delta==0 && ["stereo","dense","atmos","drive4"].contains(kind) {
                        let isp=Interpolator(4,24).maxPeak(run.audio,range)
                        print("wetISP",name.dropLast(4).replacingOccurrences(of:" ",with:""),kind,fmt(db(outputPeak)),fmt(db(isp)))
                    }
                    let loss=db(gains.min()!)
                    func power(_ v:ArraySlice<Frame>)->Double {v.reduce(0){$0+Double($1.x*$1.x+$1.y*$1.y)}}
                    print("room",name.dropLast(4).replacingOccurrences(of:" ",with:""),hz,kind,delta,[db(rawPeak),db(outputPeak),-loss,above*100,fraction*100,10*log10(power(out)/power(raw))].map(fmt).joined(separator:" "),run.hits)
                }
            }
        }
    }
}
@main struct Study {
    static func main() throws {
        for hz in [44100,48000,88200,96000,176400,192000,384000] {dynamics(hz)}
        reconstruction(); try rooms()
    }
}
