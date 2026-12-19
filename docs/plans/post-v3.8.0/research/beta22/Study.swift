import Foundation

typealias L=BRIRLibrary
typealias Pair=([Float],[Float])
func fmt(_ x:Float)->String {precondition(x.isFinite);return String(format:"%.9g",Double(x))}
func diff(_ a:[Float],_ b:[Float])->Float {precondition(a.count==b.count);return zip(a,b).reduce(Float.zero){max($0,abs($1.0-$1.1))}}
func error(_ x:Pair,_ y:Pair)->Float {max(diff(x.0,y.0),diff(x.1,y.1))}
func compare(_ a:[[Float]],_ hz:Double)->[Pair] {
    [L.centerB,L.centerC].map{$0(a[0],a[1],a[2],a[3],a[4],a[5],hz)} + [L.centerD(flToL:a[0],flToR:a[1],frToL:a[2],frToR:a[3],cToL:a[4],cToR:a[5],sampleRate:hz)]
}
func split(_ a:[[Float]],_ hz:Double)->[Pair] {
    let e=L.centerE(flToL:a[0],flToR:a[1],frToL:a[2],frToR:a[3],cToL:a[4],cToR:a[5],sampleRate:hz)
    let f=L.centerF(flToL:a[0],flToR:a[1],frToL:a[2],frToR:a[3],cToL:a[4],cToR:a[5],sampleRate:hz)
    let h=L.centerH(flToL:a[0],flToR:a[1],frToL:a[2],frToR:a[3],cToL:a[4],cToR:a[5],sampleRate:hz)
    return [e,f,h]
}
func centers(_ hz:Int) {
    let sr=Double(hz),n=hz/16,delta=2*(hz/8000)+1
    let zero=[Float](repeating:0,count:n)
    var state:UInt64=79
    func noise()->Float {state=state &* 6364136223846793005 &+ 1;return Float(state>>40)/8388608-1}
    for j in [0,hz/500,min(4096,Int((sr*0.015).rounded()))-1,hz/50] {
        for type in ["same","odd","flip","zero","opposite","quiet","early","loud","inverse","narrow","different","independent","sharedLate","diffuse"] {
            for seed in 1...(type=="independent" || type=="sharedLate" || type=="diffuse" ? 12:1) {
                var l=zero,r=zero,f=zero
                l[j]=1;r[j]=1;f[j]=1
                let k=j+hz/200
                switch type {
                case "odd":r[j]=0;r[j+delta]=1
                case "flip":l[j] = -1;r[j] = -1
                case "zero":f=zero
                case "opposite":r[j] = -1
                case "quiet","early","loud","inverse":
                    let a:Float=type=="quiet" ? 0.2 : (type=="early" ? 0.9:4)
                    l[k]=a;r[k]=a;f[k+hz/4000]=type=="inverse" ? -a:a
                case "narrow","different":
                    for i in 0..<(hz/100) {
                        let t=Double(i)/sr
                        l[j+i]=Float(cos(2*Double.pi*700*t));r[j+i]=l[j+i]
                        f[j+i]=Float(cos(2*Double.pi*(type=="narrow" ? 700:1100)*t+0.7))
                    }
                case "independent","sharedLate","diffuse":
                    for i in 0..<(hz/100) {
                        let q=type=="diffuse" ? k+i:j+i
                        let amplitude:Float=type=="diffuse" ? 0.02:1
                        l[q]=amplitude*noise();r[q]=type=="diffuse" ? amplitude*noise():l[q];f[q]=amplitude*noise()
                    }
                    if type=="sharedLate" {l[k]=14;r[k]=14;f[k+hz/4000] = -14}
                default:break
                }
                let base=L.calibrateCenterChannel(flToL:f,flToR:f,frToL:f,frToR:f,cToL:l,cToR:r,sampleRate:sr)
                var all=[base]+compare([f,f,f,f,l,r],sr)
                if type=="odd" {all+=split([f,f,f,f,l,r],sr)}
                for (v,p) in all.enumerated() {
                    let post=j+hz*16/1000
                    let tail=diff(Array(p.0[post...]),Array(l[post...]))
                    print("C",hz,j,type,seed,v,fmt(error(p,(l,r))),fmt(p.0[j]),fmt(p.1[j]),fmt(tail))
                }
            }
        }
    }
}
func edges(_ hz:Int) throws {
    for n in [4096,65536,131072,131073,153600] where hz==192000 {
        for shift in [-12,12] {
            var x=[Float](repeating:0,count:n);x[shift<0 ? 2:n-3]=1;x[n/2]=0.5
            var ref=[Float](repeating:0,count:n);ref[n/2+shift]=0.5
            for (v,y) in [L.fractionalShiftFFT(x,shiftSamples:Double(shift)),L.linearShift(x,shiftSamples:Double(shift))].enumerated() {
                print("F",n,shift,v,fmt(diff(y,ref)),fmt(y[n/2+shift]),fmt(shift<0 ? y[n-10]:y[9]))
            }
        }
    }
    let sr=Double(hz), z=[Float](repeating:0,count:320), skip=hz*320/48000
    func convert(_ x:[Float]) throws -> [Float] {try L.resampleAndTrim(x,from:48000,to:sr,maxFrames:hz,fadeOutFrames:0,microTaperFrames:0)}
    for pos in [0,1,8,64] {
        var x=[Float](repeating:0,count:4800);x[pos]=1
        let y=try convert(x), full=try convert(z+x+z)
        var folded=y;folded[0]+=full.prefix(skip).reduce(0,+)
        for freq in [0,1000,6000,16000,20000] {
            func level(_ a:[Float])->Double {
                var re=0.0,im=0.0
                for i in a.indices where a[i] != 0 {let angle=2*Double.pi*Double(freq*i)/sr;re+=Double(a[i])*cos(angle);im+=Double(a[i])*sin(angle)}
                return 20*log10(hypot(re,im))
            }
            let reference=level(full)
            print("S",hz,pos,freq,fmt(Float(level(y)-reference)),fmt(Float(level(folded)-reference)))
        }
    }
    for ms in [32,100,220,450,1000] {
        let n=Int((sr*Double(ms)/1000).rounded()),fade=Int((sr*min(0.015,Double(ms)/4000)).rounded())
        let micro=Int((sr*0.002).rounded())
        var x=[Float](repeating:0,count:n);let pos=n-micro-1;x[pos]=1
        for extra in [0,1,64] {
            let y=try L.resampleAndTrim(x+[Float](repeating:0,count:extra),from:sr,to:sr,maxFrames:n,fadeOutFrames:fade,microTaperFrames:micro)
            print("T",hz,ms,extra,fmt(y[pos]))
        }
    }
}
func gain(_ x:[[Float]],_ sr:Double,_ full:Bool)->Float {
    let fn=full ? L.wholeGain:L.computeFrontBroadbandAutoLevelGain
    return 20*log10f(fn(x[0],x[1],x[2],x[3],sr))
}
func levels(_ timing:Bool) {
    for hz in [48000,96000,192000] {
        let sr=Double(hz)
        for ms in [220,450,800,1000] {
            let n=hz*ms/1000
            var a=[Float](repeating:0,count:n);a[0]=1;a[n*9/10]=1
            let z=[Float](repeating:0,count:n),x=[a,z,z,a]
            for full in [false,true] {
                var times=[UInt64](),v:Float=0
                for _ in 0..<(timing ? 15:1) {
                    let start=DispatchTime.now().uptimeNanoseconds
                    v+=gain(x,sr,full);times.append(DispatchTime.now().uptimeNanoseconds-start)
                }
                print("G",hz,ms,full,fmt(v/Float(times.count)),timing ? times.sorted()[7]/1000:0)
            }
        }
    }
}
@main struct Study {
    static func main() throws {
        if CommandLine.arguments.count>1 {levels(true);return}
        for hz in [44100,48000,88200,96000,176400,192000,384000] {centers(hz);if hz<=192000 {try edges(hz)}}
        levels(false)
        let dir=URL(fileURLWithPath:"rooms"),lib=L(directoryURL:dir)
        for name in try FileManager.default.contentsOfDirectory(atPath:dir.path).sorted() {
            for hz in [44100,48000,88200,96000,176400,192000] {
                for tail in [BRIRRoomTail.dry,.tight,.control,.studio,.full] {
                    let p=try lib.loadAndPrepare(preset:lib.preset(forFilename:name)!,targetSampleRate:Double(hz),roomTail:tail,autoLevel:false)
                    let a=gain(p.speakerIRs,p.sampleRate,false),b=gain(p.speakerIRs,p.sampleRate,true)
                    print("A",name.replacingOccurrences(of:" ",with:""),hz,Int(tail.maxSeconds*1000),fmt(a),fmt(b),fmt(b-a))
                }
            }
        }
    }
}
