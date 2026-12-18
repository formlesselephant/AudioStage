import AudioToolbox
import AVFAudio
import Foundation

// No hardware, playback, file-backed impulses, actual AU or live user state.
final class Rig {
    let rt = RealtimeRenderEngine()
    let n: Int, c: Int, sr: Int
    let input: UnsafeMutablePointer<Float>, output: UnsafeMutablePointer<Float>
    init(_ rate: Int, channels: Int = 16, dry: Bool = false, engine: Bool = true, builtIn: Discrete71HRTFEngine? = nil, block: AURenderBlock? = nil) {
        sr = rate; n = rate <= 48000 ? 256 : 512; c = channels
        input = .allocate(capacity: n*c); output = .allocate(capacity: 2*n)
        input.initialize(repeating: 0, count: n*c); output.initialize(repeating: 0, count: n*2)
        rt.gate.close(); rt.configureInput(TapInputLayout(aggregate:[UInt32(c)],physical:[],channels:c,planar:false)!)
        rt.spatialMode = .off; rt.isBypassed = dry; rt.setSampleRate(Double(rate))
        if c > 2 {
            if engine { rt.setAtmosBRIREngine(impulse(rate)) }
            rt.setDiscreteAtmosMode(active:true, builtInEngine:builtIn)
        }
        rt.setAURenderBlock(block); rt.isActive = true; rt.gate.open()
    }
    deinit { rt.gate.close(); input.deallocate(); output.deallocate() }
    func fill(_ x: Float, _ active: Int) {
        for i in 0..<n { for j in 0..<c { input[i*c+j] = j < active ? x : 0 } }
    }
    @discardableResult func render() -> Double {
        var time = AudioTimeStamp()
        var a = AudioBufferList(mNumberBuffers:1,mBuffers:AudioBuffer(mNumberChannels:UInt32(c),mDataByteSize:UInt32(n*c*4),mData:input))
        var b = AudioBufferList(mNumberBuffers:1,mBuffers:AudioBuffer(mNumberChannels:2,mDataByteSize:UInt32(n*8),mData:output))
        let t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        _ = rt.processIO(inNow:&time,inInputData:&a,outOutputData:&b)
        return Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-t)/1000
    }
    func warm(_ count: Int = 28) { for _ in 0..<count { render() } }
    var samples: UnsafeBufferPointer<Float> { UnsafeBufferPointer(start:output,count:n*2) }
    var peak: Float { samples.reduce(0) { max($0, abs($1)) } }
    var bad: Int { samples.filter { !$0.isFinite }.count }
    func collect(_ count: Int) -> [Float] {
        var result:[Float] = []
        for _ in 0..<count { render();result.append(contentsOf:samples) }
        return result
    }
}
func impulse(_ rate: Int) -> MIMOConvolverEngine {
    let sr = Double(rate), n = 1024
    let preset = BRIRPreset(filename:"synthetic.wav", displayName:"Synthetic", url:URL(fileURLWithPath:"/dev/null"),channelCount:4,format:.stereo4ch,sourceSampleRate:sr,durationSeconds:Double(n)/sr)
    var ir=Array(repeating:Array(repeating:Float.zero,count:n),count:22);ir[0][0]=1;ir[3][0]=1
    return MIMOConvolverEngine(prepared:PreparedBRIR(preset:preset,sampleRate:sr,roomTail:.control,autoLevelApplied:false,appliedAutoGainDB:0,directPeakDelaySamples:0,format:.stereo4ch,speakerIRs:ir,activeSpeakers:(0..<11).map{$0<2},maxIRLength:n))!
}
final class Unit {
    var fault = 0
    func block() -> AURenderBlock {
        { [self] _,_,frames,_,abl,_ in
            if fault == 1 { return -1 }
            let b = UnsafeMutableAudioBufferListPointer(abl)
            for ch in 0..<2 {
                let p=b[ch].mData!.assumingMemoryBound(to:Float.self)
                let length = (fault == 3 || fault == 4) ? Int(frames)/2 : Int(frames)
                p.update(repeating:fault == 2 ? (ch == 0 ? .nan : .infinity) : (fault >= 3 ? 0 : 0.25), count:length)
                if fault == 3 { b[ch].mDataByteSize = UInt32(length*4) }
            }
            return noErr
        }
    }
}
@main struct Study {
    static func main() throws {
        let id=CommandLine.arguments[1]
        var reference = Data()
        for rate in [44100,48000,88200,96000,176400,192000] {
            let delay = Int((Double(rate)*0.002).rounded())-1
            for active in [8,12] {
                let r=Rig(rate);r.fill(1,active);r.warm()
                let wet=r.peak
                var toDry:Float=0, toWet:Float=0, reverse:Float=0
                r.rt.isBypassed=true
                for _ in 0..<Int(0.035*Double(rate)/Double(r.n)) { r.render();toDry=max(toDry,r.peak) }
                r.warm();let dry=r.peak
                r.rt.isBypassed=false
                for _ in 0..<30 { r.render();toWet=max(toWet,r.peak) }
                for i in 0..<40 { if i%3==0 {r.rt.isBypassed.toggle()};r.render();reverse=max(reverse,r.peak) }
                print("peak",rate,active,wet,toDry,dry,toWet,reverse)
                if id != "base" {precondition(max(wet,toDry,dry,toWet,reverse)<0.89126)}
            }
            for channels in [2,16] {
                let r=Rig(rate,channels:channels,dry:true); r.warm();r.input[0]=0.25;r.render()
                let ix=r.samples.firstIndex(where:{$0 != 0}).map{$0/2} ?? -1
                print("impulse",rate,channels,ix)
                precondition(ix == ((id == "base" || (channels == 2 && id != "A")) ? 0 : delay))
                r.fill(0,0);r.warm()
                for i in 0..<r.n { r.input[i*channels] = Float(i%29)/32; r.input[i*channels+1] = -Float(i%23)/32 }
                let y=r.collect(2);let offset=2*ix
                let diffs=(0..<(2*r.n)).filter { y[$0+offset].bitPattern != r.input[($0/2)*channels+$0%2].bitPattern }.count
                print("dryDiff",rate,channels,diffs);precondition(diffs==0)
                r.fill(1,2);r.warm(); print("fullLR",rate,channels,r.peak)
                r.fill(0,0);r.warm();r.input[0] = .nan;r.input[channels+1] = .infinity;r.input[channels*2] = -.infinity
                r.render();print("badDry",rate,channels,r.bad);if id != "base" { precondition(r.bad==0) }
            }
            let wet=Rig(rate);wet.fill(0.125,12);wet.warm();let signal=wet.collect(3)
            signal.withUnsafeBytes{reference.append(contentsOf:$0)}
            if rate == 96000 {
                let r=Rig(rate,dry:true);r.rt.isAtmosTrackHintActive=true;r.warm()
                for ch in 0..<12 {
                    r.fill(0,0);r.input[ch]=0.25;r.render()
                    print("channel",ch,r.output[id == "base" ? 0 : 2*delay],r.output[id == "base" ? 1 : 2*delay+1])
                }
                let missing=Rig(rate,engine:false);missing.fill(0.25,12);missing.warm();print("missingRenderer",missing.peak)
                let u=Unit(), q=Rig(rate,channels:2,block:u.block());q.fill(0.625,2);q.warm()
                print("auBefore",q.peak);u.fault=1;q.warm(2);print("auError",q.peak)
                u.fault=0;q.warm(3);u.fault=3;q.warm(3);print("shortAU",q.peak,q.samples.filter{$0 != 0}.count)
                u.fault=2;q.warm(3);print("badAU",q.bad,q.peak);u.fault=0;q.warm(3);print("auRecovered",q.peak)
                u.fault=4;q.warm(3);print("undeclaredShortAU",q.peak,q.samples.filter{$0 != 0}.count)
                let fake=try Discrete71HRTFEngine(sampleRate:Double(rate))
                let noMixer=Rig(rate,engine:false,builtIn:fake);noMixer.rt.isAtmosTrackHintActive=true;noMixer.warm()
                for ch in [0,2,3,4,8] {
                    noMixer.fill(0,0);noMixer.warm(30);noMixer.input[ch]=0.25
                    print("hrtfFailure",ch,noMixer.collect(2).map{abs($0)}.max()!)
                }
                let corrupt=Rig(rate);corrupt.rt.isAtmosTrackHintActive=true;corrupt.fill(0.125,2);corrupt.warm()
                let clean=corrupt.peak;corrupt.input[0] = .nan;corrupt.input[1] = -.infinity
                corrupt.render();corrupt.fill(0.125,2)
                var lost = 0, bad = 0
                for _ in 0..<12 {corrupt.render(); lost += corrupt.samples.filter {abs($0) < 0.01}.count; bad += corrupt.bad}
                print("wetAfterFault",clean,lost,bad,corrupt.peak)
                let stress=Rig(rate,dry:true);stress.rt.isAtmosTrackHintActive=true;stress.warm();var state:UInt64=17
                var peak:Float=0, nonfinite=0
                for k in 0..<300 {
                    if k%8==0 {stress.rt.isBypassed.toggle()}
                    for i in 0..<stress.n*stress.c {
                        state = state &* 6364136223846793005 &+ 1
                        stress.input[i] = Float(Int32(truncatingIfNeeded:state>>32))/2147483648
                    }
                    stress.render();peak=max(peak,stress.peak);nonfinite += stress.bad
                }
                print("random",peak,nonfinite);if id != "base" {precondition(peak<0.89126 && nonfinite==0)}
                let h=Rig(rate,dry:true);h.fill(1,12);h.warm();h.fill(0.1,2);h.rt.isBypassed=false
                for j in 1...500 { h.render();if [1,10,40,100,300,500].contains(j){ print("release",j,h.output[2*h.n-2]) } }
                for channels in [2,16] {
                    // Identical L/R-only branches, 250 Hz has nearly opposite phase after 2 ms.
                    let t=Rig(rate,channels:channels);var idx=0
                    func tone(){for i in 0..<t.n {t.input[i*channels]=Float(0.25*sin(2*Double.pi*250*Double(idx)/Double(rate)));idx+=1};t.render()}
                    for _ in 0..<30 {tone()};t.rt.isBypassed=true
                    var middle:[Double]=[]
                    for j in 0..<8 {tone();for i in 0..<t.n where abs(j*t.n+i-1680)<192 {middle.append(Double(t.output[2*i]))}}
                    print("mid250dB",channels,10*log10(middle.map{$0*$0}.reduce(0,+)/Double(middle.count)/0.03125))
                }
            }
        }
        // Exact delayed program comparison, below ceiling. Transient release is measured separately.
        let music=Rig(96000);music.rt.isAtmosTrackHintActive=true; music.warm()
        for k in 0..<100 {
            for i in 0..<music.n {
                music.input[i*16]=Float(0.17*sin(Double(i+k*music.n)*0.076))
                music.input[i*16+1]=Float(0.23*cos(Double(i+k*music.n)*0.093))
            }
            music.render();reference.append(UnsafeRawPointer(music.output).assumingMemoryBound(to:UInt8.self),count:music.n*8)
        }
        try reference.write(to:URL(fileURLWithPath:id+".wet"))
        if CommandLine.arguments.count>2 {
            for rate in [48000,96000,192000] { for dry in [true,false] {
                let r=Rig(rate,dry:dry);r.fill(0.1,12);r.warm(60)
                let v=(0..<600).map{_ in r.render()}.sorted()
                print("bench",rate,dry,v[300],v[569],v[593],v[599],v.filter{$0>Double(r.n)*1e6/Double(rate)}.count)
            }}
        }
    }
}
