import Foundation

// Isolate each contribution without changing the engine's active speaker flags.
func pathStudy(_ lib: BRIRLibrary) throws {
    let rate = 96000
    for file in try FileManager.default.contentsOfDirectory(atPath:"fixtures").sorted() {
        let p = try lib.loadAndPrepare(preset:lib.preset(forFilename:file)!,targetSampleRate:Double(rate),roomTail:.control)
        func part(_ channels: Range<Int>) -> [Pair] {
            var ir = p.speakerIRs
            for i in ir.indices where !channels.contains(i) { ir[i] = Array(repeating:0,count:ir[i].count) }
            let q = PreparedBRIR(preset:p.preset,sampleRate:p.sampleRate,roomTail:p.roomTail,autoLevelApplied:p.autoLevelApplied,appliedAutoGainDB:p.appliedAutoGainDB,directPeakDelaySamples:p.directPeakDelaySamples,format:p.format,speakerIRs:ir,activeSpeakers:p.activeSpeakers,maxIRLength:p.maxIRLength)
            return impulse(MIMOConvolverEngine(prepared:q)!,rate,1,100,false)
        }
        let front = part(0..<4), center = part(4..<6)
        let e = MIMOConvolverEngine(prepared:p)!
        let whole = impulse(e,rate,1,100,false), off = impulse(e,rate,1,0,false)
        let err = whole.indices.reduce(0.0){max($0,power(whole[$1]-front[$1]-center[$1]))}
        precondition(err < 1e-12)
        let f = IR(front,rate), c = IR(center,rate), b = IR(off,rate), y = IR(whole,rate)
        let step = Double(rate)/Double(whole.count)
        for (lo,hi) in [(250,6000),(1000,2000),(2000,4000),(4000,6000)] {
            var pf = 0.0, pc = 0.0, pb = 0.0, py = 0.0, half = 0.0, restored = 0.0
            for i in Int(ceil(Double(lo)/step))..<Int(ceil(Double(hi)/step)) {
                let w = 1/Double(i)
                func energy(_ a: IR) -> Double { w*(power(a.l[i])+power(a.r[i])) }
                pf += energy(f); pc += energy(c); pb += energy(b); py += energy(y)
                half += w*(power(f.l[i]+c.l[i]*0.5)+power(f.r[i]+c.r[i]*0.5))
                restored += w*(power((y.l[i]+b.l[i])*0.5)+power((y.r[i]+b.r[i])*0.5))
            }
            let rho = (py-pf-pc)/(2*sqrt(pf*pc))
            precondition(abs(rho) <= 1.00001)
            let info = [db(pf/pb),db(pc/pb),rho,db(py/(pf+pc)),db(py/pb),db(half/pb),db(restored/pb),sqrt(err)]
            print(file.dropLast(4).replacingOccurrences(of:" ",with:""),lo,hi,info.map(text).joined(separator:" "))
        }
    }
}
