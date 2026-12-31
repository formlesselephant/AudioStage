import Foundation
import Testing
import MovableDSP

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
private func floats(_ file: String) throws -> [Float] {
    try Data(contentsOf: root.appendingPathComponent(file)).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
}
private final class Fixture {
    let dsp: OpaquePointer
    let latency: Int
    init(_ rate: Int = 48000) throws {
        let head = try floats("Resources/MovableDSP/Ideal.f32")
        dsp = try #require(ASMovableCreate(Int32(rate), head, head.count * 4, 0.8472610190781418))
        latency = Int(ASMovableLatency(dsp))
        ASMovableStart(dsp)
    }
    deinit { ASMovableDestroy(dsp) }
    func process(_ x: [Float], blocks: [Int] = [512]) -> ([Float], [Float]) {
        let n = x.count / 11
        var y = [Float](repeating: 0, count: n*2), z = y
        x.withUnsafeBufferPointer { src in
            y.withUnsafeMutableBufferPointer { dst in
                z.withUnsafeMutableBufferPointer { direct in
                    var i = 0, b = 0
                    while i < n {
                        let length = min(blocks[b % blocks.count], n-i)
                        ASMovableProcess(dsp, src.baseAddress! + 11*i, dst.baseAddress! + 2*i,
                                         direct.baseAddress! + 2*i, length)
                        i += length; b += 1
                    }
                }
            }
        }
        return (y,z)
    }
}

struct MovableTests {
    @Test(arguments: ["mix", "single", "steps"])
    func frozenPrefix(_ name: String) throws {
        let data = try floats("Tests/MovableFixtures/\(name).f32")
        let f = try Fixture()
        var x = [Float]()
        for i in stride(from: 0, to: data.count, by: 15) { x += data[i..<(i+11)] }
        let (y,z) = f.process(x)
        ASMovableReset(f.dsp); ASMovableMonitor(f.dsp, true)
        let other = f.process(x, blocks: [1,127,3,512,257,2049,64])
        #expect(y == other.0 && z == other.1)
        #expect(f.latency == 1024 && y.prefix(2048).allSatisfy { $0 == 0 })
        var err = 0.0, orig = 0.0, energy = 0.0
        // Only compare frames whose entire analysis window is in this prefix.
        for j in 2048..<y.count {
            let index = ((j-2048)/2)*15 + 11 + j%2
            let expected = Double(data[index+2])
            let delta = Double(z[j]) + Double(y[j]) - expected
            let dry = Double(z[j]) - Double(data[index])
            err += delta*delta; orig += dry*dry; energy += expected*expected
        }
        #expect(energy > 0 && err < energy*1e-6 && orig < energy*1e-10)
        if name == "single" { #expect(y.allSatisfy { $0 == 0 }) }
    }

    private func pair(_ n: Int) -> [Float] {
        var x = [Float](repeating: 0, count: n*11)
        for i in 0..<n { x[i*11] = 0.1 * sinf(Float(i%16) * .pi / 8); x[i*11+1] = x[i*11] }
        return x
    }

    @Test func monitor() throws {
        let f = try Fixture(); ASMovableMonitor(f.dsp,true)
        _ = f.process(pair(48000))
        var zones = [ASRegion](repeating: ASRegion(), count: 29), left = [Float](repeating: 0, count: 11)
        #expect(ASMovableRead(f.dsp,&zones,&left))
        // Equal L/R => front, zone 1. Rank-one covariance, ambient floor .02 tr:
        // extraction = 1/1.02, residual = .02/1.02. Windowed 3 kHz bin power
        // summed with squared reference band weights gives .09412457 moved RMS.
        #expect(abs(zones[1].azimuth) < 0.01 && abs(zones[1].elevation) < 0.01)
        #expect(abs(zones[1].rms - 0.09412457) < 0.0001)
        #expect(zones.enumerated().allSatisfy { $0.offset == 1 || $0.element.rms == 0 })
        #expect(abs(left[0] - 0.00138648) < 0.0001 && left[0] == left[1])
        #expect(left.dropFirst(2).allSatisfy { $0 == 0 })
        ASMovableReset(f.dsp)
        #expect(ASMovableRead(f.dsp,&zones,&left) && zones.allSatisfy { $0.rms == 0 })
    }

    @Test(arguments: [44100,48000,88200,96000,176400,192000])
    func clockAndHistory(_ rate: Int) throws {
        let f = try Fixture(rate)
        #expect(f.latency == (rate <= 48000 ? 1024 : rate <= 96000 ? 2048 : 4096))
        #expect(f.latency * 1000 <= rate * 30)
        var x = pair(5*f.latency); x[5] = .nan; x[11] = .infinity; x[18] = .greatestFiniteMagnitude
        let a = f.process(x,blocks: [127,1,251,4097])
        #expect(a.0.allSatisfy { $0 == 0 || $0.isNormal })
        #expect(a.1.allSatisfy { $0.isFinite } && a.1.contains { abs($0)>0.001 })
        ASMovableStop(f.dsp); #expect(f.process(x).0.allSatisfy { $0 == 0 })
        ASMovableStart(f.dsp)
        let quiet = f.process([Float](repeating: 0, count: x.count))
        #expect(quiet.0.allSatisfy { $0 == 0 } && quiet.1.allSatisfy { $0 == 0 })
        ASMovableReset(f.dsp); #expect(f.process(x).0 == a.0)
    }

    @Test func switchEnvelope() throws {
        let f = try Fixture(), control = try Fixture()
        let x = pair(8192); _ = f.process(x); _ = control.process(x)
        for enabled in [false,true] {
            ASMovableEnable(f.dsp,enabled)
            let y = f.process(x,blocks:[97,256,3]).0, base = control.process(x).0
            var worst: Float = 0
            for i in y.indices {
                let t = min(1,Float(i/2+1)/960)
                worst = max(worst,abs(y[i] - base[i]*(enabled ? t : 1-t)))
            }
            #expect(worst < 1e-6 && base.contains { abs($0) > 0.001 })
        }
    }

    @Test func offlineBudget() throws {
        // Full synthetic input is local only. Measure the module, never the device.
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(".build/ref/mix-96000-in.f32").path) else { return }
        for rate in [48000,96000] {
            let input = try floats(rate == 48000 ? ".build/ref/mix-in.f32" : ".build/ref/mix-96000-in.f32")
            for block in [128,512] {
                let f = try Fixture(rate)
                for monitor in [false,true] {
                    ASMovableStart(f.dsp); ASMovableMonitor(f.dsp, monitor)
                    var out = [Float](repeating: 0,count: block*2)
                    var times = [Double](); times.reserveCapacity(3000)
                    let handle = f.dsp
                    input.withUnsafeBufferPointer { x in out.withUnsafeMutableBufferPointer { y in
                        let dst = y.baseAddress!
                        var start = 0
                        for i in -600..<3000 {
                            if start+block*11 > x.count { start = 0 }
                            let src = x.baseAddress! + start
                            let begin = DispatchTime.now().uptimeNanoseconds
                            ASMovableProcess(handle,src,dst,nil,block)
                            let ns = DispatchTime.now().uptimeNanoseconds - begin
                            if i >= 0 { times.append(Double(ns)*Double(rate)/Double(block)/1e7) }
                            start += block*11
                        }
                    } }
                    times.sort()
                    print("MOVABLE CPU",rate,block,monitor,"avg p50 p95 p99 tail max",times.reduce(0,+)/3000,
                          times[1499],times[2849],times[2969],times.suffix(30).reduce(0,+)/30,times.last!)
                }
            }
        }
    }
}
