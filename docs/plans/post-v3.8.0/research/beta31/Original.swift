import Foundation
import AVFoundation
@main struct Original {
    static func main() {
        let isp=ISP(),test=(0..<8192).map{Float(($0%4<2 ? 1:-1))*0.8}
        let v=isp.measure(Array(test[0..<8192]),8192)
        precondition(v>=1.131 && v<1.3)
        let urls=files(CommandLine.arguments[1])
        for (i,url) in urls.enumerated() {
            autoreleasepool {
                guard let x=try? load(url) else {exit(2)}
                let hz=Int(x.format.sampleRate),n=Int(x.frameLength),ch=x.floatChannelData!
                let pk=max(maximum(ch[0],n),maximum(ch[1],n)),rms=sqrt((energy(ch[0],n)+energy(ch[1],n))/Double(2*n))
                let tp=max(isp.measure(ch[0],n),isp.measure(ch[1],n))
                let seconds=n/hz
                let power=(0..<seconds).map { j in energy(ch[0]+j*hz,hz)+energy(ch[1]+j*hz,hz) }
                var start=2, best=0.0
                for j in 2..<(seconds-13) {
                    let sum=power[j..<j+12].reduce(0,+)
                    if sum>best {start=j;best=sum}
                }
                print(i+1,hz,n,fmt(db(Double(pk))),fmt(db(Double(tp))),fmt(db(rms)),fmt(db(Double(pk)/rms)),start)
            }
        }
    }
}
