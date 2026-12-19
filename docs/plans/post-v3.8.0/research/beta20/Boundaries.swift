import Foundation
import AVFoundation

typealias Lib = BRIRLibrary
func fmt(_ x: Double) -> String { precondition(x.isFinite); return String(format:"%.8f",x) }
func db(_ a: Float) -> Double { 20*log10(max(1e-20,Double(abs(a)))) }
func peak(_ a: [Float]) -> Int { a.indices.max { abs(a[$0]) < abs(a[$1]) }! }
func energy(_ x: [Float]) -> Double { x.reduce(0.0) { $0 + Double($1)*Double($1) } }
func centers() {
    for hz in [44100,48000,88200,96000,176400,192000,384000] {
        let rate = Double(hz), n = hz/10
        for ms in [0,3,14,15,20,40] {
            let j = hz*ms/1000
            for kind in ["same","inverted","delay","weak","blank","reflection","preNoise"] {
                var f=[Float](repeating:0,count:n), x=f, y=f
                f[j]=1
                let v: Float = kind=="inverted" ? -1 : kind=="weak" ? 1e-7 : 1
                x[j]=v; y[j+(kind=="delay" ? hz/4000:0)]=v
                if kind=="blank" { f[j]=0 }
                if kind=="reflection" { x[j+hz/50]=1.5; y[j+hz/50]=1.5 }
                if kind=="preNoise" && ms>=15 { x[4]=0.0001; y[9]=0.0001; f[8]=0.0001 }
                let a=Lib.calibrateCenterChannel(flToL:f,flToR:f,frToL:f,frToR:f,cToL:x,cToR:y,sampleRate:rate)
                let b=Lib.alternative(flToL:f,flToR:f,frToL:f,frToR:f,cToL:x,cToR:y,sampleRate:rate)
                func describe(_ l:[Float],_ r:[Float])->String {
                    let peaks=l.indices.filter{abs(l[$0])>abs(v)*0.2}
                    let diff=zip(l,r).reduce(Float.zero){max($0,abs($1.0-$1.1))}
                    return "\(peak(l)-j) \(fmt(Double(l[j]/abs(v)))) \(peaks.count) \(fmt(Double(diff)))"
                }
                print("center",hz,ms,kind,describe(a.0,a.1),describe(b.0,b.1))
            }
        }
    }
}
func resampling() throws {
    for rate in [44100,48000,88200,96000,176400,192000] {
        let pad=320, shift=pad*rate/48000, n=4800, length=n*rate/48000
        func convert(_ x:[Float],_ taper:Int=0) throws -> [Float] {
            try Lib.resampleAndTrim(x,from:48000,to:Double(rate),maxFrames:rate,fadeOutFrames:0,microTaperFrames:taper)
        }
        for i in [0,1,2,4,8,16,32,64,128,2400,n-128,n-32,n-2,n-1] {
            var x=[Float](repeating:0,count:n); x[i]=1
            let z=[Float](repeating:0,count:pad)
            let y=try convert(x), both=try convert(z+x+z), cropped=Array(both.dropFirst(shift).prefix(length))
            let tapered=try convert(x,rate/500)
            func sum(_ v:[Float]) -> Double {v.reduce(0){$0+Double($1)}}
            let expected=Double(i*rate)/48000
            let vals=[sum(y),sum(both),sum(cropped),sum(tapered),Double(peak(y))-expected,Double(peak(both)-shift)-expected,energy(y),energy(both)]
            print("src",rate,i,y.count,vals.map(fmt).joined(separator:" "))
        }
    }
}
// Measure actual pre/post ringing lost outside the returned window, independently
// of Auto Level, center calibration and the intentional final taper.
func measureEdges(_ raw: [[Float]],_ source: Double,_ rate: Double,_ name: String) throws {
    var pad=320
    while pad<Int(source) && (pad*Int(rate))%Int(source) != 0 { pad += 1 }
    let offset=pad*Int(rate)/Int(source), z=[Float](repeating:0,count:pad)
    var left=0.0, right=0.0, total=0.0, maxError: Float=0
    for x in raw where !x.isEmpty {
        func src(_ input:[Float]) throws -> [Float] {
            try Lib.resampleAndTrim(input,from:source,to:rate,maxFrames:Int(rate)*2,fadeOutFrames:0,microTaperFrames:0)
        }
        let plain=try src(x), padded=try src(z+x+z)
        precondition(offset+plain.count<=padded.count)
        for i in plain.indices { maxError=max(maxError,abs(plain[i]-padded[offset+i])) }
        left += energy(Array(padded.prefix(offset)))
        right += energy(Array(padded.dropFirst(offset+plain.count)))
        total += energy(padded)
    }
    func relative(_ v:Double)->String {fmt(10*log10(max(1e-20,v/total)))}
    print("edges",name.dropLast(4).replacingOccurrences(of:" ",with:""),Int(source),Int(rate),relative(left),relative(right),fmt(Double(maxError)))
}
func rooms() throws {
    let dir=URL(fileURLWithPath:"rooms"), lib=Lib(directoryURL:dir)
    for name in try FileManager.default.contentsOfDirectory(atPath:dir.path).sorted() {
        let preset=lib.preset(forFilename:name)!
        for rate in [44100,48000,88200,96000,176400,192000] {
            for tail in [BRIRRoomTail.dry,.tight,.control,.studio,.full] {
                let p=try lib.loadAndPrepare(preset:preset,targetSampleRate:Double(rate),roomTail:tail,autoLevel:false)
                let z=p.speakerIRs
                let now=Lib.computeFrontBroadbandAutoLevelGain(flToL:z[0],flToR:z[1],frToL:z[2],frToR:z[3],sampleRate:p.sampleRate)
                let whole=Lib.wholeGain(flToL:z[0],flToR:z[1],frToL:z[2],frToR:z[3],sampleRate:p.sampleRate)
                let front=z.prefix(4).flatMap{$0}, late=z.prefix(4).flatMap{$0.dropFirst(65536)}
                let end=z.compactMap{$0.last}.map(abs).max()!
                let vals=[db(now),db(whole),db(whole)-db(now),energy(late)/energy(front),Double(end),Double(peak(z[4]))*1000/p.sampleRate,Double(p.directPeakDelaySamples)*1000/p.sampleRate]
                print("room",name.dropLast(4).replacingOccurrences(of:" ",with:""),rate,Int(tail.maxSeconds*1000),p.maxIRLength,vals.map(fmt).joined(separator:" "))
            }
        }
    }
    for hz in [48000,96000,192000] {
        var x=[Float](repeating:0,count:hz); x[0]=1; x[hz*3/4]=1
        let z=[Float](repeating:0,count:hz)
        let a=Lib.computeFrontBroadbandAutoLevelGain(flToL:x,flToR:z,frToL:z,frToR:x,sampleRate:Double(hz))
        let b=Lib.wholeGain(flToL:x,flToR:z,frToL:z,frToR:x,sampleRate:Double(hz))
        print("echo",hz,fmt(db(a)),fmt(db(b)))
    }
}
@main struct Study {
    static func main() throws { centers(); try resampling(); try rooms() }
}
