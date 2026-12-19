import Foundation
import CryptoKit

func text(_ v:Float)->String { precondition(v.isFinite); return String(format:"%.8f",Double(v)) }
func add(_ x:[Float],_ h:inout SHA256) { x.withUnsafeBytes { h.update(bufferPointer:$0) } }
func center(_ hz:Int) {
    let n=hz/16, edge=min(4096,Int((0.015*Double(hz)).rounded())), delta=2*(hz/8000)
    let zero=[Float](repeating:0,count:n)
    for j in [0,hz/500,edge-delta,edge-1,edge,edge+1,hz/50,hz/25] {
        for kind in ["same","lag","lead","odd","flip","weak","noise","late","blank","oneEar","remote","tinyLead","oppose","short"] {
            var f=zero,l=zero,r=zero
            let scale:Float=kind=="weak" ? 1e-7 : 1
            f[j]=scale; l[j]=scale; r[j]=scale
            switch kind {
            case "lag": r[j]=0;r[j+delta]=1
            case "lead": l[j]=0;l[j+delta]=1
            case "odd": r[j]=0;r[j+delta+1]=1
            case "flip": l[j] = -1;r[j] = -1
            case "blank": f=zero
            case "oneEar": r=zero
            case "oppose": r[j] = -1
            case "remote": f[j]=0;f[j+hz/200]=1
            case "tinyLead": l[j]=0.02;r[j]=0.02;l[j+hz/100]=1;r[j+hz/100+delta]=1
            case "short": l=Array(l.prefix(max(64,j+1)));r=l;f=l
            case "noise": if j>12 {l[1]=0.0001;r[7]=0.0001;f[9]=0.0001}
            case "late": l[j+hz/50]=1.5;r[j+hz/50]=1.5
            default: break
            }
            let (x,y)=BRIRLibrary.calibrateCenterChannel(flToL:f,flToR:f,frToL:f,frToR:f,cToL:l,cToR:r,sampleRate:Double(hz))
            let err=max(zip(x,l).reduce(Float.zero){max($0,abs($1.0-$1.1))},zip(y,r).reduce(Float.zero){max($0,abs($1.0-$1.1))})
            let peaks=x.filter{abs($0)>scale*0.2}.count
            print("C",hz,j,kind,text(x[j]/scale),text(y[j]/scale),peaks,text(err/scale))
        }
    }
}
func render(_ p:PreparedBRIR,_ mode:UInt8,_ wide:Bool,_ signal:Int,_ blocks:Int) -> String {
    let e=MIMOConvolverEngine(prepared:p)!
    var l=[Float](repeating:0,count:512), r=l, a=l,b=l,h=SHA256()
    for i in l.indices {
        l[i]=Float(sin(Double(i)*2*Double.pi*43/512))*0.25
        r[i]=signal==0 ? -l[i] : (signal==1 ? l[i] : 0)
    }
    var monoError:Float=0
    for k in 0..<blocks {
        e.renderStereo(inLeft:l,inRight:r,frames:512,modeRaw:mode,wideEnvelopment:wide,centerFocus:false,destLeft:&a,destRight:&b,measureSpeakers:true)
        if signal==1 {
            for i in l.indices {monoError=max(monoError,abs(l[i]-a[i]),abs(r[i]-b[i]))}
        }
        if k==0 || k==blocks-1 {add(a,&h);add(b,&h)}
    }
    let t=e.lastStereoSpeakerRMS
    let levels=[t.0,t.1,t.2,t.3,t.4,t.5,t.6]
    let power=levels.indices.reduce(Float.zero){$0+(p.activeSpeakers[$1] ? levels[$1]*levels[$1] : 0)}
    func rms(_ x:[Float])->Float {sqrt(x.reduce(Float.zero){$0+$1*$1}/512)}
    return "\(e.lastStereoActiveMask) \(text(power)) \(text(rms(a))) \(text(rms(b))) \(text(monoError)) \(h.finalize())"
}
func surround(_ hz:Int) {
    let rate=Double(hz)
    let preset=BRIRPreset(filename:"synthetic.wav",displayName:"Test",url:URL(fileURLWithPath:"/dev/null"),channelCount:14,format:.hesuvi14ch,sourceSampleRate:rate,durationSeconds:512/rate)
    for mask in 0..<16 {
        var ir=[[Float]](repeating:[],count:22)
        let active=(0..<11).map{ $0<2 || ($0>=3 && $0<=6 && (mask & (1<<($0-3))) != 0) }
        for s in 0..<7 where active[s] {
            ir[2*s]=[Float](repeating:0,count:512);ir[2*s+1]=ir[2*s]
            ir[2*s+([1,4,6].contains(s) ? 1 : 0)][0]=1
        }
        let p=PreparedBRIR(preset:preset,sampleRate:rate,roomTail:.control,autoLevelApplied:false,appliedAutoGainDB:0,directPeakDelaySamples:0,format:preset.format,speakerIRs:ir,activeSpeakers:active,maxIRLength:512)
        for signal in 0...2 {
            for (m,w) in [(UInt8(1),false),(2,false),(2,true),(3,false),(3,true)] {
                print("S",hz,mask,signal,m,w ? 1:0,render(p,m,w,signal,hz/2048+2))
            }
        }
    }
}
func rooms() throws {
    let dir=URL(fileURLWithPath:"rooms"), lib=BRIRLibrary(directoryURL:dir)
    for name in try FileManager.default.contentsOfDirectory(atPath:dir.path).sorted() {
        for rate in [44100,48000,88200,96000,176400,192000] {
            for tail in [BRIRRoomTail.dry,.tight,.control,.studio,.full] {
                let p=try lib.loadAndPrepare(preset:lib.preset(forFilename:name)!,targetSampleRate:Double(rate),roomTail:tail,autoLevel:true)
                var h=SHA256(); add(p.speakerIRs[4],&h);add(p.speakerIRs[5],&h)
                let active=p.activeSpeakers[3...6].map{$0 ? "1":"0"}.joined()
                print("R",name.replacingOccurrences(of:" ",with:""),rate,Int(tail.maxSeconds*1000),active,h.finalize())
                if tail == .control { for mode:UInt8 in [2,3] {print("P",name.replacingOccurrences(of:" ",with:""),rate,mode,render(p,mode,true,0,12))} }
            }
        }
    }
}
@main struct Probe { static func main() throws {
    for hz in [44100,48000,88200,96000,176400,192000,384000] {center(hz);if hz<=192000 {surround(hz)}}
    try rooms()
} }
