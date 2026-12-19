import AVFoundation
import Synchronization

typealias Stereo = SIMD2<Float>
enum Focus: String, CaseIterable, Sendable {
    case quarter = "25%", half = "50%", off = "Off"
}
struct Trial: Sendable {
    let a,b,c: [Stereo]
    let rate: Int
    let order: [Focus]
    var reveal: String { "A = \(order[0].rawValue)   ·   B = \(order[1].rawValue)   ·   C = \(order[2].rawValue)" }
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
func match(_ on: [Stereo],_ off: [Stereo],_ rate: Int,_ order: [Focus]) throws -> Trial {
    guard !on.isEmpty,on.count == off.count,order.count == 3,Set(order).count == 3 else { throw ABError.signal }
    // Interpolate the untrimmed endpoints, never the already level-matched versions.
    let quarter = zip(on,off).map { $0*0.25 + $1*0.75 }
    let half = zip(on,off).map { ($0+$1)*0.5 }
    let signals: [Focus:[Stereo]] = [.quarter:quarter,.half:half,.off:off]
    let levels = signals.mapValues { level($0,rate) }
    guard levels.values.allSatisfy({ $0.isFinite && $0 > -80 }) else { throw ABError.signal }
    let target = min(-23,levels.values.min()!)
    let gains = levels.mapValues { Float(pow(10,(target-$0)/20)) }
    var trim: Float = 1
    for (key,signal) in signals {
        let peak = signal.reduce(Float.zero){ max($0,abs($1.x),abs($1.y)) }
        trim = min(trim,0.5/(peak*gains[key]!))
    }
    func scaled(_ key: Focus) -> [Stereo] {
        let g = gains[key]! * trim
        return signals[key]!.map { $0*g }
    }
    return Trial(a:scaled(order[0]),b:scaled(order[1]),c:scaled(order[2]),rate:rate,order:order)
}
func prepare(_ url: URL,_ dir: URL,_ room: String,_ second: Int,_ order: [Focus] = Focus.allCases.shuffled()) throws -> Trial {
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
    var on = [Stereo](repeating:.zero,count:count), off = on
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
                    if enabled { on[j] = sample } else { off[j] = sample }
                }
            }
        }
    }
    return try match(on,off,rate,order)
}

// One render reader. Retarget from the actual three-way mix, even mid-ramp.
final class Feed: Sendable {
    private let trial: Trial
    private let target = Atomic<Int>(0), stopping = Atomic<Bool>(false)
    private let position = Atomic<Int>(0), destination = Atomic<Int>(0)
    private let weightB = Atomic<Float>(0), weightC = Atomic<Float>(0)
    private let remaining = Atomic<Int>(0), fade = Atomic<Float>(1)
    private let frames: Int
    init(_ p: Trial, initial: Int = 0) {
        trial=p; frames=Int((Double(p.rate)*0.025).rounded())
        select(initial); destination.store(initial,ordering:.relaxed)
        weightB.store(initial==1 ? 1:0,ordering:.relaxed)
        weightC.store(initial==2 ? 1:0,ordering:.relaxed)
    }
    func fadeOut() { stopping.store(true,ordering:.relaxed) }
    func select(_ index: Int) {
        if (0...2).contains(index) { target.store(index,ordering:.relaxed) }
    }
    func next() -> Stereo {
        let i = position.load(ordering:.relaxed), index = target.load(ordering:.relaxed)
        var left = remaining.load(ordering:.relaxed)
        if destination.load(ordering:.relaxed) != index {
            destination.store(index,ordering:.relaxed); left=frames
        }
        var b = weightB.load(ordering:.relaxed), c = weightC.load(ordering:.relaxed)
        if left > 0 {
            b += ((index==1 ? 1:0)-b)/Float(left)
            c += ((index==2 ? 1:0)-c)/Float(left)
            c = min(c,1-b)
            weightB.store(b,ordering:.relaxed); weightC.store(c,ordering:.relaxed)
            remaining.store(left-1,ordering:.relaxed)
        }
        let y = trial.a[i]*(1-b-c)+trial.b[i]*b+trial.c[i]*c
        position.store(i+1==trial.a.count ? 0:i+1,ordering:.relaxed)
        if stopping.load(ordering:.relaxed) {
            let gain = max(0,fade.load(ordering:.relaxed)-1/Float(frames))
            fade.store(gain,ordering:.relaxed)
            return y*gain
        }
        return y
    }
}
