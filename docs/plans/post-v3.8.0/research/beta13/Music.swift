import Foundation
import Accelerate

// No playback or audio export. All printed identifiers are positional.
func db(_ x: Double) -> Double { 10*log10(max(1e-25,x)) }
func fmt(_ x: Double) -> String { precondition(x.isFinite); return String(format:"%.5f",x) }
struct Band {
    var l = 0.0, r = 0.0, re = 0.0, im = 0.0
    var energy: Double { l+r }
    var side: Double { db((energy-2*re)/(energy+2*re)) }
    var rho: Double { re/sqrt(l*r) }
    var phase: Double { atan2(im,re)*180/Double.pi }
    mutating func add(_ x: SIMD4<Double>) { l+=x.x; r+=x.y; re+=x.z; im+=x.w }
}
final class Analysis {
    let n=4096, setup=vDSP_create_fftsetupD(12,FFTRadix(kFFTRadix2))!
    let w=(0..<4096).map { 0.5-0.5*cos(2*Double.pi*Double($0)/4096) }
    deinit { vDSP_destroy_fftsetupD(setup) }
    func bands(_ x: [Stereo],_ sr: Int) -> [Band] {
        var sum=[SIMD4<Double>](repeating:.zero,count:n/2)
        var a=[Double](repeating:0,count:n), b=a
        for pos in stride(from:sr/4,through:x.count-sr/4-n,by:n/2) {
            // One complex FFT, unpack the two real channels using conjugate symmetry.
            for i in 0..<n { a[i]=Double(x[pos+i].x)*w[i]; b[i]=Double(x[pos+i].y)*w[i] }
            a.withUnsafeMutableBufferPointer { left in b.withUnsafeMutableBufferPointer { right in
                var z=DSPDoubleSplitComplex(realp:left.baseAddress!,imagp:right.baseAddress!)
                vDSP_fft_zipD(setup,&z,1,12,FFTDirection(FFT_FORWARD))
            }}
            for i in 1..<n/2 {
                let u=(a[i]+a[n-i])*0.5, v=(b[i]-b[n-i])*0.5
                let s=(b[i]+b[n-i])*0.5, t=(a[n-i]-a[i])*0.5
                sum[i] += SIMD4(u*u+v*v,s*s+t*t,u*s+v*t,v*s-u*t)
            }
        }
        var ranges=[(30.0,200.0),(250,6000),(1000,2000),(2000,4000),(4000,6000)]
        for i in 0..<13 { let lo=250*pow(2,Double(i)/3); ranges.append((lo,lo*pow(2,1.0/3))) }
        return ranges.map { low,high in
            var band=Band()
            for i in Int(ceil(low*Double(n)/Double(sr)))..<Int(ceil(high*Double(n)/Double(sr))) { band.add(sum[i]) }
            return band
        }
    }
}
func energy(_ x: ArraySlice<Stereo>) -> Double {
    x.reduce(0.0){$0+Double($1.x*$1.x+$1.y*$1.y)}
}
func attacks(_ off:[Stereo],_ sr:Int) -> [Int] {
    let hop=sr/100
    let e=stride(from:0,through:off.count-hop,by:hop).map { energy(off[$0..<$0+hop]) }
    var indices=[Int]()
    let ranked=(30..<(e.count-30)).sorted { e[$0]-e[$0-1]>e[$1]-e[$1-1] }
    for i in ranked where e[i]>e[i-1] && indices.allSatisfy({abs($0-i)>20}) {
        indices.append(i); if indices.count==12 { break }
    }
    precondition(indices.count==12)
    return indices.map{$0*hop}
}
func peak(_ x:ArraySlice<Stereo>) -> Double { Double(x.reduce(Float.zero){max($0,abs($1.x),abs($1.y))}) }
// Zero-phase offline probe only. Difference path gets 25% everywhere plus
// up to 25% at low frequencies. The reverse pass is noncausal.
func tilt(_ off:[Stereo],_ on:[Stereo],_ sr:Int,causal:Bool = false) -> [Stereo] {
    var low=zip(off,on).map{$1-$0}
    let k=Float(1-exp(-2*Double.pi*2000/Double(sr)))
    var state=Stereo.zero
    for i in low.indices { state += (low[i]-state)*k; low[i]=state }
    if causal {
        for i in low.indices { low[i]=off[i]+(on[i]-off[i]+low[i])*0.25 }
        return low
    }
    state = .zero
    for i in low.indices.reversed() { state += (low[i]-state)*k; low[i]=off[i]+(on[i]-off[i]+state)*0.25 }
    return low
}
func run(_ a:Analysis,_ url:URL,_ id:Int,_ room:String,_ start:Int) throws {
    let dir=URL(fileURLWithPath:"rooms"), name="Cinema - ASH \(room).wav"
    let (source,off,on,sr)=try endpoints(url,dir,name,start)
    precondition(off.count==sr*20)
    let half=zip(on,off).map{($0+$1)*0.5}
    if room=="Hall" && start==45 {
        let old=try prepare(url,dir,name,start,Focus.allCases), ref=try match(on,off,sr,Focus.allCases)
        precondition(old.a==ref.a && old.b==ref.b && old.c==ref.c)
    }
    let input=a.bands(source,sr), base=a.bands(off,sr), reference=level(off,sr)
    if room=="Hall" {
        for j in 0..<5 { let g=input[j]; print("source",id,start,sr,j,fmt(g.side),fmt(g.rho),fmt(g.phase)) }
    }
    let positions=attacks(off,sr), length=sr/50
    let variants:[(String,[Stereo])]=[("25",zip(off,on).map{$0*0.75+$1*0.25}),("35",zip(off,on).map{$0*0.65+$1*0.35}),("50",half),("100",on),("tilt",tilt(off,on,sr)),("causal",tilt(off,on,sr,causal:true))]
    for (tag,x) in variants {
        let b=a.bands(x,sr), gain=level(x,sr)-reference
        let delta=b.indices.map{db(b[$0].energy/base[$0].energy)-gain}
        let rms=sqrt(delta.dropFirst(5).reduce(0){$0+$1*$1}/13)
        let center=db(b[1].l/b[1].r)-db(base[1].l/base[1].r)
        var peaks=[Double](), body=[Double]()
        for i in positions {
            let p=x[i..<i+length], q=off[i..<i+length]
            peaks.append(2*db(peak(p)/peak(q))-gain)
            body.append(db(energy(p)/energy(q))-gain)
        }
        let values=[gain,rms,delta[0],delta[2],delta[3],delta[4],b[1].side-base[1].side,b[1].rho-base[1].rho,center,peaks.reduce(0,+)/12,peaks.map(abs).max()!,body.reduce(0,+)/12]
        print("out",id,start,room,tag,values.map(fmt).joined(separator:" "))
    }
}
@main struct MusicStudy {
    static func main() throws {
        let a=Analysis()
        for sr in [44100,48000] {
            let test=(0..<sr).map { i -> Stereo in let t=Double(i)*2*Double.pi*1000/Double(sr);return Stereo(Float(sin(t)),Float(0.5*cos(t))) }
            let g=a.bands(test,sr)[1]
            precondition(abs(g.phase+90)<0.001 && abs(g.rho)<1e-5 && abs(g.l/g.r-4)<1e-5)
        }
        for (id,file) in CommandLine.arguments.dropFirst().enumerated() {
            for t in [45,95] { for room in ["Hall","Wide"] { try run(a,URL(fileURLWithPath:file),id+1,room,t) } }
        }
    }
}
