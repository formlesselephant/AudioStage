import Foundation
import AVFoundation
import Accelerate

func files(_ path:String) -> [URL] {
    let root=URL(fileURLWithPath:path).standardizedFileURL
    let urls=FileManager.default.enumerator(at:root,includingPropertiesForKeys:[.isSymbolicLinkKey,.isRegularFileKey],options:[.skipsHiddenFiles])!.compactMap { item -> URL? in
        guard let f=item as? URL, f.pathExtension.lowercased()=="m4a" else {return nil}
        let attrs=try! f.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey])
        precondition(attrs.isRegularFile==true && attrs.isSymbolicLink==false && f.resolvingSymlinksInPath().path==f.standardizedFileURL.path)
        return f
    }.sorted{$0.path<$1.path}
    precondition(urls.count==24)
    return urls
}
func load(_ url:URL) throws -> AVAudioPCMBuffer {
    let f=try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
    precondition(f.fileFormat.streamDescription.pointee.mFormatID==kAudioFormatAppleLossless && f.processingFormat.channelCount==2)
    let x=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:AVAudioFrameCount(f.length))!
    try f.read(into:x)
    precondition(f.length==Int64(x.frameLength));return x
}
func db(_ a:Double)->Double {20*log10(max(a,1e-12))}
func fmt(_ a:Double)->String {precondition(a.isFinite);return String(format:"%.8f",a)}
func energy(_ x:UnsafePointer<Float>,_ n:Int)->Double {
    var total=0.0
    for i in stride(from:0,to:n,by:4096) {
        var p:Float=0; vDSP_svesq(x+i,1,&p,vDSP_Length(min(n-i,4096)));total+=Double(p)
    }
    return total
}
func maximum(_ x:UnsafePointer<Float>,_ n:Int)->Float {
    var v:Float=0;vDSP_maxmgv(x,1,&v,vDSP_Length(n));return v
}
// Offline polyphase windowed sinc; includes original samples and zero-extends file ends.
struct ISP {
    let half:Int
    let kernels:[[Float]]
    init(_ factor:Int=4,_ radius:Int=24) {
        half=radius
        kernels=(1..<factor).map { phase in
            var a=[Double]()
            for i in (1-radius)...radius {
                let x=Double(i)-Double(phase)/Double(factor), w=Double.pi*x/Double(radius)
                a.append(sin(Double.pi*x)/(Double.pi*x)*(0.42+0.5*cos(w)+0.08*cos(2*w)))
            }
            let sum=a.reduce(0,+);return a.map{Float($0/sum)}
        }
    }
    func measure(_ x:UnsafePointer<Float>,_ n:Int)->Float {
        let block=32768
        var work=[Float](repeating:0,count:block+2*half),out=[Float](repeating:0,count:block)
        var best=maximum(x,n)
        for i in stride(from:0,to:n,by:block) {
            let start=i-half+1, count=min(block,n-i),lo=max(0,start),hi=min(n,i+count+half)
            work.withUnsafeMutableBufferPointer { p in
                let a=p.baseAddress!
                if start<0 || hi==n {a.update(repeating:0,count:p.count)}
                (a+(lo-start)).update(from:x+lo,count:hi-lo)
                for h in kernels {
                    vDSP_conv(a,1,h,1,&out,1,vDSP_Length(count),vDSP_Length(h.count))
                    best=max(best,maximum(out,count))
                }
            }
        }
        return best
    }
}
