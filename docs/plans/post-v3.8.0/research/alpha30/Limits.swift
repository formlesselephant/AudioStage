import Foundation
@main struct Limits {
    static func main() {
        for sr in [44100,48000,88200,96000,176400,192000] {
            for x:Float in [4.1213202,16,1e6,1e12,1e20,.greatestFiniteMagnitude] {
                let lim=LookaheadPeakLimiter(sampleRate:Double(sr))
                var gain:Float=1, l:Float=0, r:Float=0, pk:Float=0, clipped=false, bad=0, linkError:Float=0
                let n=lim.lookaheadFrames
                for i in 0..<(10*n) {
                    let a:Float = i == 2*n ? x : 0.1
                    lim.processSample(inLeft:a,inRight:-0.25*a,outLeft:&l,outRight:&r,minGainApplied:&gain,clipped:&clipped)
                    if !l.isFinite || !r.isFinite {bad+=1}
                    pk=max(pk,abs(l),abs(r));linkError=max(linkError,abs(l*0.25+r))
                }
                print("transient",sr,x,pk,clipped,bad,linkError)
            }
        }
    }
}
