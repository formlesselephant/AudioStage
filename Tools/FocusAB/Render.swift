import AVFoundation
import Synchronization

typealias Stereo = SIMD2<Float>
struct PairAB: Sendable {
    let a,b: [Stereo]
    let rate: Int
    let swapped: Bool
}
enum ABError: String, LocalizedError {
    case range = "Choose a start with at least 2 seconds remaining."
    case format = "Choose an unprotected stereo file at 44.1, 48, 88.2, 96, 176.4 or 192 kHz."
    case signal = "Silent or invalid signal. Try another passage."
    case room = "Could not prepare this room."
    var errorDescription: String? { rawValue }
}

// K weighting, fixed passage with no gating. Only differences are used for matching.
private struct Filter {
    let b0,b1,b2,a1,a2: Double
    var z1 = SIMD2<Double>.zero, z2 = SIMD2<Double>.zero
    init(_ rate: Int,_ shelf: Bool) {
        let k = tan(Double.pi * (shelf ? 1681.974450955533 : 38.13547087602444)/Double(rate))
        let d = k/(shelf ? 0.7071752369554196 : 0.5003270373238773), h = 1+d+k*k
        let v = pow(10,3.999843853973347/20.0), g = pow(v,0.4996667741545416)
        b0 = shelf ? (v+g*d+k*k)/h : 1
        b1 = shelf ? 2*(k*k-v)/h : -2
        b2 = shelf ? (v-g*d+k*k)/h : 1
        a1 = 2*(k*k-1)/h; a2 = (1-d+k*k)/h
    }
    mutating func apply(_ x: SIMD2<Double>) -> SIMD2<Double> {
        let y = x*b0+z1
        z1 = x*b1-y*a1+z2; z2 = x*b2-y*a2
        return y
    }
}
func level(_ samples: [Stereo],_ rate: Int) -> Double {
    var hi = Filter(rate,true), low = Filter(rate,false), sum = 0.0
    for p in samples {
        let x = low.apply(hi.apply(SIMD2<Double>(p)))
        sum += x.x*x.x+x.y*x.y
    }
    return 10*log10(sum/Double(samples.count))-0.691
}
func match(_ a: [Stereo],_ b: [Stereo],_ rate: Int,_ swapped: Bool) throws -> PairAB {
    let x = level(a,rate), y = level(b,rate)
    guard x.isFinite,y.isFinite,min(x,y) > -80 else { throw ABError.signal }
    let target = min(-23.0,x,y)
    let ga = Float(pow(10,(target-x)/20)), gb = Float(pow(10,(target-y)/20))
    func peak(_ p: [Stereo]) -> Float {
        p.reduce(0){ max($0,abs($1.x),abs($1.y)) }
    }
    let trim = min(1,0.5/max(peak(a)*ga,peak(b)*gb))
    let first = a.map{$0*(ga*trim)}, second = b.map{$0*(gb*trim)}
    return PairAB(a:swapped ? second:first,b:swapped ? first:second,rate:rate,swapped:swapped)
}
func prepare(_ url: URL,_ dir: URL,_ room: String,_ second: Int,_ swapped: Bool) throws -> PairAB {
    let file = try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
    let fmt = file.processingFormat
    guard fmt.channelCount==2, [44100.0,48000,88200,96000,176400,192000].contains(fmt.sampleRate) else { throw ABError.format }
    let rate = Int(fmt.sampleRate)
    guard (0...86400).contains(second) else { throw ABError.range }
    let start = second*rate, pre = min(start,rate/2)
    let count = min(Int(file.length)-start,rate*20)
    guard count>=2*rate,let pcm = AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:AVAudioFrameCount(count+pre)) else { throw ABError.range }
    file.framePosition = AVAudioFramePosition(start-pre)
    try file.read(into:pcm)
    guard let p = pcm.floatChannelData,Int(pcm.frameLength)==count+pre else { throw ABError.range }
    let lib = BRIRLibrary(directoryURL:dir)
    guard let preset = lib.preset(forFilename:room) else { throw ABError.room }
    let brir = try lib.loadAndPrepare(preset:preset,targetSampleRate:fmt.sampleRate,roomTail:.control)
    guard brir.activeSpeakers[2],let engine = MIMOConvolverEngine(prepared:brir) else { throw ABError.room }
    var on = [Stereo](repeating:.zero,count:count), half = on
    var l = [Float](repeating:0,count:512),r = l, left = l,right = l
    for enabled in [true,false] {
        engine.resetState()
        for k in stride(from:-(rate/4/512+1)*512,to:count+pre,by:512) {
            for i in 0..<512 {
                let j = k+i
                let a: Float = j>=0 && j<count+pre ? p[0][j] : 0
                let b: Float = j>=0 && j<count+pre ? p[1][j] : 0
                guard a.isFinite,b.isFinite,abs(a)<=8,abs(b)<=8 else { throw ABError.signal }
                left[i]=a; right[i]=b
            }
            engine.renderStereo(inLeft:left,inRight:right,frames:512,modeRaw:1,wideEnvelopment:false,centerFocus:enabled,destLeft:&l,destRight:&r)
            for i in 0..<512 {
                let j = k+i-pre
                if j>=0 && j<count {
                    let w = min(1,Float(min(j,count-1-j))/Float(rate/20))
                    let sample = Stereo(l[i],r[i])*(0.5-0.5*cosf(.pi*w))
                    if enabled { on[j] = sample } else { half[j] = (sample+on[j])*0.5 }
                }
            }
        }
    }
    return try match(on,half,rate,swapped)
}

// One render reader. Only the requested target crosses threads.
final class Feed: Sendable {
    private let pair: PairAB
    private let target = Atomic<Bool>(false)
    private let step: Float
    private let state = Atomic<UInt64>(0)
    private let stopping = Atomic<Bool>(false)
    private let fade = Atomic<Float>(1)
    init(_ p: PairAB,initialB: Bool = false) {
        pair=p; step=1/(Float(p.rate)*0.025)
        target.store(initialB,ordering:.relaxed)
        state.store(UInt64(Float(initialB ? 1:0).bitPattern),ordering:.relaxed)
    }
    func fadeOut() { stopping.store(true,ordering:.relaxed) }
    func select(_ b: Bool) { target.store(b,ordering:.relaxed) }
    func next() -> Stereo {
        let old = state.load(ordering:.relaxed)
        var position = Int(old >> 32)
        let previous = Float(bitPattern:UInt32(truncatingIfNeeded:old))
        let blend = target.load(ordering:.relaxed) ? min(1,previous+step) : max(0,previous-step)
        let y = pair.a[position]*(1-blend)+pair.b[position]*blend
        position += 1; if position==pair.a.count { position=0 }
        state.store((UInt64(position)<<32) | UInt64(blend.bitPattern),ordering:.relaxed)
        if stopping.load(ordering:.relaxed) {
            let gain = max(0,fade.load(ordering:.relaxed)-step)
            fade.store(gain,ordering:.relaxed)
            return y*gain
        }
        return y
    }
}
