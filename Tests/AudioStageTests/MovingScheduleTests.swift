import Foundation
import MovableDSP
import Testing

struct MovingScheduleTests {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    @Test func staged() throws {
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/MovableDSP/Ideal.f32"))
        for rate in [44100,48000,88200,96000,176400,192000] {
            let p = try #require(data.withUnsafeBytes { ASMovableCreate(Int32(rate),$0.bindMemory(to: Float.self).baseAddress,data.count,0.8472610190781418) })
            defer { ASMovableDestroy(p) }
            let n = Int(ASMovableLatency(p)), h = n/4, frames = n*12 + 97
            let x = (0..<frames*11).map { sinf(Float($0)*0.019) * 0.06 }
            func run(_ staged: Bool) -> [Float] {
                ASMovableStop(p); ASMovableStage(p,staged); ASMovableStart(p); ASMovableMonitor(p,true)
                ASMovableEnable(p,true)
                let count = frames + Int(ASMovableLatency(p))
                var y = [Float](repeating:0,count:count*2), d = y
                x.withUnsafeBufferPointer { src in y.withUnsafeMutableBufferPointer { a in d.withUnsafeMutableBufferPointer { b in
                    var i=0,k=0
                    for end in [n*6,n*8,frames,count] {
                        while i<end {
                            let len = min(end-i,staged ? [1,127,13,2049,33,512,17][k%7] : 512)
                            ASMovableProcess(p,i<frames ? src.baseAddress!+i*11 : nil,a.baseAddress!+i*2,b.baseAddress!+i*2,len)
                            i+=len;k+=1
                        }
                        ASMovableEnable(p,end != n*6)
                    }
                } } }
                return Array(y.suffix(frames*2)) + d.suffix(frames*2)
            }
            let original = run(false), spread = run(true)
            #expect(original.elementsEqual(spread, by: { $0.bitPattern == $1.bitPattern }))
            #expect(Int(ASMovableLatency(p)) == n+h)
            if rate == 96000 {
                var y = [Float](repeating:0,count:256)
                for meter in [false,true] {
                    ASMovableReset(p);ASMovableMonitor(p,meter)
                    var timings = [[Double]](repeating:[],count:4)
                    x.withUnsafeBufferPointer { src in y.withUnsafeMutableBufferPointer { dst in
                        for i in 0..<3600 {
                            let input = src.baseAddress! + (i % (frames/128))*128*11
                            let start = DispatchTime.now().uptimeNanoseconds
                            ASMovableProcess(p,input,dst.baseAddress!,nil,128)
                            let t = DispatchTime.now().uptimeNanoseconds - start
                            if i>=600 { timings[i%4].append(Double(t)*0.000075) }
                        }
                    } }
                    let all = timings.flatMap { $0 }.sorted()
                    print("STAGED",meter,timings.map { $0.reduce(0,+)/750 },all.reduce(0,+)/3000,all.suffix(30).reduce(0,+)/30)
                }
            }
        }
    }
}
