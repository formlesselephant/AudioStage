import Foundation

// Separate stimulus set: default 220 ms cap vs Full, early 1–4 kHz correlation
// and whole-response energy for equally powered inputs of specified correlation.
func arrival(_ x: [Pair],_ anchor: Int) -> Double {
    var frame = [Pair](repeating:.zero,count:4096)
    for j in -96..<480 where anchor+j >= 0 {
        let f = j < 0 ? Double(j)/96 : Double(j)/480
        frame[j+96] = x[anchor+j]*(0.5+0.5*cos(Double.pi*f))
    }
    let a = spectrum(frame.map(\.x)), b = spectrum(frame.map(\.y))
    let bins = 43...170
    let scores = (-48...48).map { lag -> Double in
        var y = 0.0
        for k in bins {
            let t = Double(k*lag)*Double.pi/2048
            let re = a[k].x*b[k].x+a[k].y*b[k].y
            let im = a[k].x*b[k].y-a[k].y*b[k].x
            y += re*cos(t)-im*sin(t)
        }
        return y
    }
    let i = scores.firstIndex(of:scores.max()!)!
    precondition(i>0 && i<96)
    let frac = 0.5*(scores[i-1]-scores[i+1])/(scores[i-1]+scores[i+1]-2*scores[i])
    return (Double(i-48)+frac)*1e6/96000
}
func direct(_ lib: BRIRLibrary) throws {
    for file in try FileManager.default.contentsOfDirectory(atPath:"fixtures").sorted() {
        for tail in [BRIRRoomTail.control,.full] {
            let rate = 96000
            let p = try lib.loadAndPrepare(preset:lib.preset(forFilename:file)!,targetSampleRate:Double(rate),roomTail:tail)
            let e = MIMOConvolverEngine(prepared:p)!
            let off = impulse(e,rate,1,0,false), base = IR(off,rate)
            let s = IR(impulse(e,rate,1,0,true),rate)
            let anchor = p.directPeakDelaySamples
            for t in [0,25,50,75,100] {
                #if ORIGINAL
                if t != 0 && t != 100 { continue }
                #endif
                let x = t == 0 ? off : impulse(e,rate,1,t,false)
                let y = measure(IR(x,rate),s,rate,base)
                let values = [arrival(x,anchor),y[9],y[2],y[19],y[20],y[12],y[13]]
                print(file.dropLast(4).replacingOccurrences(of:" ",with:""),tail == .control ? 220 : 1000,1,t,values.map(text).joined(separator:" "))
            }
        }
    }
}
