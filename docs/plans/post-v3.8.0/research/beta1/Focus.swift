import Foundation
import Accelerate

typealias Pair = SIMD2<Double>
func power(_ p: Pair) -> Double { p.x*p.x + p.y*p.y }
func db(_ p: Double) -> Double { 10*log10(max(1e-24,p)) }
func text(_ p: Double) -> String { precondition(p.isFinite); return String(format:"%.6f",p) }
func spectrum(_ x: [Double]) -> [Pair] {
    var re = x, im = [Double](repeating:0,count:x.count)
    let logN = vDSP_Length(x.count.trailingZeroBitCount)
    let setup = vDSP_create_fftsetupD(logN, FFTRadix(kFFTRadix2))!
    defer { vDSP_destroy_fftsetupD(setup) }
    re.withUnsafeMutableBufferPointer { a in im.withUnsafeMutableBufferPointer { b in
        var z = DSPDoubleSplitComplex(realp:a.baseAddress!,imagp:b.baseAddress!)
        vDSP_fft_zipD(setup,&z,1,logN,FFTDirection(FFT_FORWARD))
    }}
    var total = 0.0
    let result = x.indices.map { i in let z = Pair(re[i],im[i]); total += power(z); return z }
    precondition(abs(total/Double(x.count)-x.reduce(0){$0+$1*$1}) < 1e-8)
    return result
}
struct IR {
    let l,r: [Pair]
    let peak,early: Double
    init(_ data: [Pair],_ rate: Int) {
        l = spectrum(data.map(\.x)); r = spectrum(data.map(\.y))
        let p = data.map(power), t = p.firstIndex(of:p.max()!)!
        let cut = t + rate/200
        let ratio = p.prefix(cut).reduce(0,+)/max(1e-20,p.dropFirst(cut).reduce(0,+))
        early = db(ratio)
        peak = data.reduce(0.0){max($0,abs($1.x),abs($1.y))}
    }
}
func impulse(_ e: MIMOConvolverEngine,_ rate: Int,_ mode: Int,_ amount: Int,_ anti: Bool) -> [Pair] {
    e.resetState()
    #if !ORIGINAL
    e.studyMix = Float(amount)/100
    #endif
    let n = 512, size = rate == 192000 ? 262144 : rate == 96000 ? 131072 : 65536
    var a = [Float](repeating:0,count:n), b = a, l = a, r = a
    var data = [Pair](); data.reserveCapacity(size)
    for k in -(rate/5/n+1)..<(size/n) {
        a[0] = k == 0 ? 0.25 : 0; b[0] = anti ? -a[0] : a[0]
        e.renderStereo(inLeft:a,inRight:b,frames:n,modeRaw:UInt8(min(mode,3)),wideEnvelopment:mode==4,centerFocus:amount>0,destLeft:&l,destRight:&r)
        if k>=0 { for i in 0..<n { data.append(Pair(Double(l[i])*4,Double(r[i])*4)) } }
    }
    precondition(data.suffix(1024).allSatisfy { power($0) < 1e-12 })
    return data
}
func measure(_ m: IR,_ s: IR,_ rate: Int,_ base: IR) -> [Double] {
    let ranges = [(30,100),(100,250),(250,6000),(250,500),(500,1000),(1000,2000),(2000,4000),(4000,6000),(6000,12000)]
    let step = Double(rate)/Double(m.l.count)
    var result = [Double]()
    for (lo,hi) in ranges {
        var mid = 0.0, weight = 0.0
        for i in Int(ceil(Double(lo)/step))..<Int(ceil(Double(hi)/step)) {
            let w = 1/Double(i); weight += w; mid += w*(power(m.l[i])+power(m.r[i]))/2
        }
        result.append(db(mid/weight))
    }
    var ml = 0.0, mr = 0.0, hl = 0.0, hr = 0.0, rl = 0.0, rr = 0.0
    var sum = 0.0, diff = 0.0, side = 0.0, cross = 0.0, fold = 0.0, reference = 0.0
    for i in Int(ceil(250/step))..<Int(ceil(6000/step)) {
        let w = 1/Double(i), a = m.l[i], b = m.r[i], c = s.l[i], d = s.r[i]
        sum += w*power(a+b); diff += w*power(a-b); side += w*(power(c)+power(d))
        cross += w*(a.x*b.x+a.y*b.y); fold += w*power((a+b)*0.5); reference += w
        if Double(i)*step >= 1000 && Double(i)*step < 4000 {
            ml += w*power(a); mr += w*power(b)
            hl += w*power(a+c); hr += w*power(b+d)
            rl += w*power(a-c); rr += w*power(b-d)
        }
    }
    let mid = (sum+diff)*0.5
    result += [db(ml/mr),db(hl/hr),db(rr/rl),db(diff/sum),db(mid/side),2*cross/mid,db(fold/reference),db(m.peak*m.peak),m.early]
    // After matching the entire 250–6000 Hz energy, compare timbre and waveform separately.
    var norm = 0.0, residual = 0.0, squares = 0.0
    let scale = sqrt(mid/(baseEnergy(base,step)))
    for i in Int(ceil(250/step))..<Int(ceil(6000/step)) {
        residual += (power(m.l[i] - base.l[i]*scale) + power(m.r[i] - base.r[i]*scale))/Double(i)
    }
    for k in 0..<13 {
        let lo = 250*pow(2,Double(k)/3), hi = lo*pow(2,1.0/3)
        var x = 0.0, y = 0.0
        for i in Int(ceil(lo/step))..<Int(ceil(hi/step)) {
            x += (power(m.l[i])+power(m.r[i]))/Double(i)
            y += (power(base.l[i])+power(base.r[i]))/Double(i)
        }
        let v = db(x/(y*scale*scale)); squares += v*v; norm = max(norm,abs(v))
    }
    result += [db(residual/mid),sqrt(squares/13),norm]
    return result
}
func baseEnergy(_ base: IR,_ step: Double) -> Double {
    var value = 0.0
    for i in Int(ceil(250/step))..<Int(ceil(6000/step)) {
        value += (power(base.l[i])+power(base.r[i]))/Double(i)
    }
    return value
}
@main struct Focus {
    static func main() throws {
        let lib = BRIRLibrary(directoryURL:URL(fileURLWithPath:"fixtures"))
        if CommandLine.arguments.contains("direct") { try direct(lib); return }
        for file in try FileManager.default.contentsOfDirectory(atPath:"fixtures").sorted() {
            for rate in [48000,96000,192000] {
                let p = try lib.loadAndPrepare(preset:lib.preset(forFilename:file)!,targetSampleRate:Double(rate),roomTail:.full)
                let e = MIMOConvolverEngine(prepared:p)!
                for mode in (rate == 96000 ? [1,2,3,4] : [1]) {
                    let side = impulse(e,rate,mode,0,true), s = IR(side,rate)
                    let off = impulse(e,rate,mode,0,false), on = impulse(e,rate,mode,100,false)
                    let base = IR(off,rate)
                    for amount in [0,25,50,75,100] {
                        #if ORIGINAL
                        if amount != 0 && amount != 100 { continue }
                        #endif
                        let m = amount == 0 ? off : amount == 100 ? on : impulse(e,rate,mode,amount,false)
                        let other = amount == 0 ? side : impulse(e,rate,mode,amount,true)
                        let t = Double(amount)/100
                        var err = 0.0, sideErr = 0.0
                        for i in off.indices {
                            err = max(err,power(m[i] - (off[i]*(1-t) + on[i]*t)))
                            sideErr = max(sideErr,power(other[i]-side[i]))
                        }
                        let values = measure(IR(m,rate),s,rate,base) + [sqrt(err),sqrt(sideErr)]
                        print(file.dropLast(4).replacingOccurrences(of:" ",with:""),rate,mode,amount,values.map(text).joined(separator:" "))
                    }
                }
            }
        }
    }
}
