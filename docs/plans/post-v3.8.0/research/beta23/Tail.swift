import Foundation

@main struct Tail {
    static func main() throws {
        let dir=URL(fileURLWithPath:"rooms"), lib=BRIRLibrary(directoryURL:dir)
        for tail in [BRIRRoomTail.dry,.tight,.control,.studio,.full] {
            for file in try FileManager.default.contentsOfDirectory(atPath:dir.path).sorted() {
                _=try lib.loadAndPrepare(preset:lib.preset(forFilename:file)!,targetSampleRate:96000,roomTail:tail)
            }
            let n=Int((48000*tail.maxSeconds).rounded())
            var x=[Float](repeating:0,count:n);x[48]=1;x[n-97]=0.1
            for rate in [44100,48000,88200,96000,176400,192000] {
                let hz=Double(rate)
                func probe(_ v:[Float]) throws -> [Float] {
                    try BRIRLibrary.resampleAndTrim(v,from:48000,to:hz,maxFrames:Int((hz*tail.maxSeconds).rounded()),
                        fadeOutFrames:Int((hz*tail.truncationFadeSeconds).rounded()),microTaperFrames:Int((hz*0.002).rounded()))
                }
                let ref=try probe(x)
                for extra in [1,64,2400] {
                    for a:Float in [0,1e-9,1e-5,0.1] {
                        var v=x+[Float](repeating:0,count:extra);v[n+extra-1]=a
                        // Source-domain decision would be shared by ALL channels, before SRC.
                        let y=try probe(v), candidate=v[n...].allSatisfy{$0==0} ? try probe(Array(v.prefix(n))):y
                        func err(_ z:[Float])->Float {
                            var largest:Float=0
                            for i in 0..<max(z.count,ref.count) {
                                largest=max(largest,abs((i<z.count ? z[i]:0)-(i<ref.count ? ref[i]:0)))
                            }
                            return largest
                        }
                        print("T",Int(tail.maxSeconds*1000),rate,extra,a,err(y),err(candidate),ref.count,y.count)
                    }
                }
            }
        }
    }
}
