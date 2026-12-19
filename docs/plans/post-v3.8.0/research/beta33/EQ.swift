import Foundation
import AVFoundation
import Accelerate

struct Band:Decodable { let type:Int, hz:Double, gain:Double, q:Double }
struct Settings:Decodable { let trim:Double, bands:[Band] }
struct EQ {
    let coefficients:[Double], trim:Double
    init(_ config:Settings,_ rate:Int,_ model:Int) {
        trim=pow(10,config.trim/20)
        var c=[Double]()
        for v in config.bands {
            precondition(v.hz>0 && v.hz<Double(rate)/2 && v.q>0)
            let w=2*Double.pi*v.hz/Double(rate),a=pow(10,v.gain/40),s=sin(w),t=cos(w)
            let alpha=model==0 ? s/(2*v.q) : s*sinh(asinh(1/(2*v.q))*w/s)
            let u=a+1,b=a-1,k=2*sqrt(a)*alpha
            let z:[Double]
            switch v.type {
            case 0: z=[1+alpha*a,-2*t,1-alpha*a,1+alpha/a,-2*t,1-alpha/a]
            case 1: z=[a*(u-b*t+k),2*a*(b-u*t),a*(u-b*t-k),u+b*t+k,-2*(b+u*t),u+b*t-k]
            case 3: z=[a*(u+b*t+k),-2*a*(b+u*t),a*(u+b*t-k),u-b*t+k,2*(b-u*t),u-b*t-k]
            default: fatalError("unsupported static band")
            }
            c += [0,1,2,4,5].map{z[$0]/z[3]}
        }
        precondition(!c.isEmpty && c.allSatisfy(\.isFinite));coefficients=c
    }
    func response(_ hz:Double,_ rate:Int)->Double {
        let w=2*Double.pi*hz/Double(rate)
        func mag(_ a:Double,_ b:Double,_ c:Double)->Double {hypot(a+b*cos(w)+c*cos(2*w),b*sin(w)+c*sin(2*w))}
        var value=trim
        let c=coefficients
        for i in stride(from:0,to:c.count,by:5) { value *= mag(c[i],c[i+1],c[i+2])/mag(1,c[i+3],c[i+4]) }
        return db(value)
    }
    func apply(_ x:AVAudioPCMBuffer)->AVAudioPCMBuffer {
        let n=Int(x.frameLength),size=32768,count=coefficients.count/5
        let setup=vDSP_biquad_CreateSetupD(coefficients,vDSP_Length(count))!
        defer {vDSP_biquad_DestroySetupD(setup)}
        let y=AVAudioPCMBuffer(pcmFormat:x.format,frameCapacity:x.frameLength)!
        y.frameLength=x.frameLength
        var a=[Double](repeating:0,count:size),b=a,g=trim
        for k in 0...1 {
            var delay=[Double](repeating:0,count:2*(count+1))
            for i in stride(from:0,to:n,by:size) {
                let m=vDSP_Length(min(size,n-i))
                vDSP_vspdp(x.floatChannelData![k]+i,1,&a,1,m)
                vDSP_biquadD(setup,&delay,a,1,&b,1,m)
                vDSP_vsmulD(b,1,&g,&a,1,m)
                vDSP_vdpsp(a,1,y.floatChannelData![k]+i,1,m)
            }
        }
        return y
    }
}
func verify(_ settings:Settings) {
    for hz in [96000,192000] {
        for m in 0...1 {
            let eq=EQ(settings,hz,m)
            let sweep=(20...20000).map{eq.response(Double($0),hz)}
            let top=sweep.max()!
            print("band",hz,m,sweep.firstIndex(of:top)!+20,fmt(top),fmt(sweep.min()!))
            let fmtIn=AVAudioFormat(standardFormatWithSampleRate:Double(hz),channels:2)!
            let x=AVAudioPCMBuffer(pcmFormat:fmtIn,frameCapacity:UInt32(hz))!;x.frameLength=UInt32(hz)
            var worst=0.0
            for freq in [32,52,176,488,972,1752,4228,6308,11052,15136,19000] {
                let p=x.floatChannelData!
                for i in 0..<hz {p[0][i]=Float(0.25*sin(2*Double.pi*Double(i*freq)/Double(hz))); p[1][i] = -p[0][i]}
                let y=eq.apply(x),out=y.floatChannelData!
                let power=energy(out[0]+hz/2,hz/2)/energy(p[0]+hz/2,hz/2)
                let err=abs(10*log10(power)-eq.response(Double(freq),hz))
                worst=max(err,worst)
                for i in 0..<hz {precondition(out[0][i] == -out[1][i])}
                print("tone",hz,m,freq,fmt(10*log10(power)))
            }
            precondition(worst<0.001);print("worst",hz,m,fmt(worst))
        }
    }
}
func sp(_ x:AVAudioPCMBuffer,_ short:Bool)->Float {
    let hz=Int(x.format.sampleRate),n=short ? hz*12:Int(x.frameLength),lo=short ? hz:0
    let p=x.floatChannelData!;return max(maximum(p[0]+lo,n),maximum(p[1]+lo,n))
}
@main struct Study {
    static func main() throws {
        let settings=try JSONDecoder().decode(Settings.self,from:FileHandle.standardInput.readDataToEndOfFile())
        let args=CommandLine.arguments
        if args.count==1 {verify(settings);return}
        let index=Int(args[2])!,start=Int(args[3])!,short=args[4]=="short"
        let original=try load(files(args[1])[index-1])
        let dir=URL(fileURLWithPath:"rooms"),lib=BRIRLibrary(directoryURL:dir)
        for hz in (short ? [96000,192000]:[96000]) {
            let x=try resample(original,hz,short ? start-1:0,short ? 14:0)
            for name in ["off"] + (try FileManager.default.contentsOfDirectory(atPath:dir.path).sorted()) {
                try autoreleasepool {
                    let wet:AVAudioPCMBuffer
                    if name=="off" {wet=x} else {
                        let p=try lib.loadAndPrepare(preset:lib.preset(forFilename:name)!,targetSampleRate:Double(hz),roomTail:.control,autoLevel:true)
                        wet=render(x,MIMOConvolverEngine(prepared:p)!)
                    }
                    let label=name=="off" ? name:String(name.dropLast(4)).replacingOccurrences(of:" ",with:"")
                    print("before",index,hz,label,fmt(db(Double(sp(wet,short)))))
                    for m in 0...1 {
                        autoreleasepool {
                            let y=EQ(settings,hz,m).apply(wet)
                            // Production limiter always measured on the baseline. If its input
                            // never crosses the ceiling including pre-roll, more attenuation
                            // is unity after latency compensation, so no extra pass is needed.
                            let wholePeak=sp(y,false)
                            for h in (name=="off" ? [3.5]:[3.5,4.5,5,6]) {
                                if h>3.5 && wholePeak*Float(pow(10,(3.5-h)/20))<0.8912508 {
                                    print("unity",index,hz,label,m,h);continue
                                }
                                let line=measure(y,h,short,0)
                                print("eq",index,hz,label,m,h,line)
                            }
                        }
                    }
                }
            }
        }
    }
}
