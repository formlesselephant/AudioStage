import Foundation
import AVFoundation
import Accelerate

// Offline only. AVAudioConverter asks for a bounded amount of source on each pull.
func resample(_ x:AVAudioPCMBuffer,_ hz:Int,_ start:Int,_ duration:Int) throws -> AVAudioPCMBuffer {
    let sr=Int(x.format.sampleRate),begin=start*sr
    let length=duration==0 ? Int(x.frameLength):duration*sr
    precondition(begin>=0 && begin+length<=Int(x.frameLength))
    let n=Int((Double(length)*Double(hz)/Double(sr)).rounded())
    let target=AVAudioFormat(standardFormatWithSampleRate:Double(hz),channels:2)!
    let y=AVAudioPCMBuffer(pcmFormat:target,frameCapacity:AVAudioFrameCount(n+2048))!
    if sr==hz {
        y.frameLength=AVAudioFrameCount(n)
        for k in 0...1 {y.floatChannelData![k].update(from:x.floatChannelData![k]+begin,count:n)}
        return y
    }
    let converter=AVAudioConverter(from:x.format,to:target)!
    converter.sampleRateConverterQuality=AVAudioQuality.max.rawValue
    let input=AVAudioPCMBuffer(pcmFormat:x.format,frameCapacity:32768)!
    let output=AVAudioPCMBuffer(pcmFormat:target,frameCapacity:32768)!
    var cursor=0,total=0
    while true {
        var error:NSError?;output.frameLength=0
        let status=converter.convert(to:output,error:&error) { requested,flag in
            if cursor==length {flag.pointee = .endOfStream;return nil}
            let m=min(length-cursor,Int(requested),32768)
            input.frameLength=AVAudioFrameCount(m)
            for k in 0...1 {input.floatChannelData![k].update(from:x.floatChannelData![k]+(begin+cursor),count:m)}
            cursor+=m;flag.pointee = .haveData;return input
        }
        if let error {throw error}
        let count=Int(output.frameLength);precondition(total+count<=Int(y.frameCapacity) && status != .error)
        for k in 0...1 {(y.floatChannelData![k]+total).update(from:output.floatChannelData![k],count:count)}
        total+=count
        if status == .endOfStream || count==0 {break}
    }
    precondition(cursor==length && abs(total-n)<=2)
    y.frameLength=AVAudioFrameCount(total);return y
}
func render(_ x:AVAudioPCMBuffer,_ e:MIMOConvolverEngine)->AVAudioPCMBuffer {
    let n=Int(x.frameLength),ch=x.floatChannelData!
    let y=AVAudioPCMBuffer(pcmFormat:x.format,frameCapacity:AVAudioFrameCount(n+512))!
    y.frameLength=AVAudioFrameCount(n)
    let out=y.floatChannelData!
    e.resetState()
    for i in stride(from:0,to:n,by:512) {
        e.renderStereo(inLeft:ch[0]+i,inRight:ch[1]+i,frames:min(512,n-i),modeRaw:1,
            wideEnvelopment:false,centerFocus:false,destLeft:out[0]+i,destRight:out[1]+i)
    }
    return y
}
struct Stats {
    var above=0,active=0,deep=0,events=0,hits=0,run=0,longest=0
    var peakIn:Float=0,peakOut:Float=0,minGain:Float=1
    var sumIn=0.0,sumOut=0.0,gainPower=0.0,stepPower=0.0
    var last:Float=1
    mutating func record(_ a:Float,_ b:Float,_ l:Float,_ r:Float,_ g:Float,_ hit:Bool) {
        let p=max(abs(a),abs(b));peakIn=max(peakIn,p);peakOut=max(peakOut,abs(l),abs(r));minGain=min(minGain,g)
        if p>0.8912509 { above+=1 }; if hit {hits+=1}
        if g<0.9885531 {active+=1;if run==0 {events+=1};run+=1;longest=max(longest,run)} else {run=0}
        if g<0.8912509 {deep+=1}
        sumIn+=Double(a*a+b*b);sumOut+=Double(l*l+r*r)
        gainPower+=Double((1-g)*(1-g));stepPower+=Double((g-last)*(g-last));last=g
    }
    func line(_ hz:Int,_ n:Int,_ isp:Float)->String {
        let m=Double(n)
        precondition(peakOut<=0.891252 && hits==0 && sumIn>0 && sumOut>0)
        let fields=[db(Double(peakIn)),db(Double(peakOut)),db(Double(isp)),-db(Double(minGain)),Double(above)/m*100,Double(active)/m*100,Double(deep)/m*100,10*log10(sumOut/sumIn),Double(longest)/Double(hz),sqrt(gainPower/m),sqrt(stepPower/m)]
        return "\(n) \(events) "+fields.map(fmt).joined(separator:" ")
    }
}
func measure(_ wet:AVAudioPCMBuffer,_ headroom:Double,_ section:Bool,_ policy:Int)->String {
    let hz=Int(wet.format.sampleRate),total=Int(wet.frameLength),lo=section ? hz:0,hi=section ? 13*hz:total
    let gain=Float(pow(10,(-headroom+3.5)/20)),ch=wet.floatChannelData!,a=ch[0],b=ch[1]
    let limiter=LookaheadPeakLimiter(sampleRate:Double(hz)),alt=ReleaseProbe(policy:policy,sampleRate:Double(hz))
    let d=limiter.latencyFrames,store=headroom==3.5 && policy==0 && !section
    let left=UnsafeMutablePointer<Float>.allocate(capacity:store ? hi-lo:1),right=UnsafeMutablePointer<Float>.allocate(capacity:store ? hi-lo:1)
    defer {left.deallocate();right.deallocate()}
    var s=Stats()
    for i in 0..<(hi+d) {
        let u:Float=i<total ? a[i]*gain:0,v:Float=i<total ? b[i]*gain:0
        var l:Float=0,r:Float=0,g:Float=1,hit=false
        if policy==0 {
            limiter.processSample(inLeft:u,inRight:v,outLeft:&l,outRight:&r,minGainApplied:&g,clipped:&hit)
        } else {
            alt.processSample(inLeft:u,inRight:v,outLeft:&l,outRight:&r,minGainApplied:&g,clipped:&hit)
        }
        let j=i-d
        if j>=lo {
            s.record(a[j]*gain,b[j]*gain,l,r,g,hit)
            if store {left[j-lo]=l;right[j-lo]=r}
        }
    }
    var tp:Float=0
    if store {
        let p=ISP();tp=max(p.measure(left,hi-lo),p.measure(right,hi-lo))
    }
    return s.line(hz,hi-lo,tp)
}
@main struct Music {
    static func main() throws {
        let args=CommandLine.arguments,urls=files(args[1]),index=Int(args[2])!,start=Int(args[3])!,mode=args[4]
        let dir=URL(fileURLWithPath:"rooms"),lib=BRIRLibrary(directoryURL:dir)
        let original=try load(urls[index-1])
        for hz in (mode=="full" ? [96000]:[96000,192000]) {
            let short=mode != "full"
            let x=try resample(original,hz,short ? start-1:0,short ? 14:0)
            for name in try FileManager.default.contentsOfDirectory(atPath:dir.path).sorted() {
                try autoreleasepool {
                    let p=try lib.loadAndPrepare(preset:lib.preset(forFilename:name)!,targetSampleRate:Double(hz),roomTail:.control,autoLevel:true)
                    let e=MIMOConvolverEngine(prepared:p)!,wet=render(x,e)
                    for headroom in [3.5,4.5,5,6] {
                        let line=measure(wet,headroom,short,0)
                        print(mode,index,hz,name.dropLast(4).replacingOccurrences(of:" ",with:""),headroom,0,line)
                    }
                    if short && hz==96000 {
                        for policy in [1,2] {
                            let line=measure(wet,3.5,true,policy)
                            print(mode,index,hz,name.dropLast(4).replacingOccurrences(of:" ",with:""),3.5,policy,line)
                        }
                    }
                }
            }
        }
    }
}
