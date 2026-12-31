import AudioToolbox
import Foundation
import Testing
import UpmixDSP
@testable import AudioStage

struct UpmixTests {
    private func render(_ x: [Float], _ y: [Float], _ focused: Bool, rate: Double = 48000,
                        sizes: [Int]) throws -> (Int, [[Float]]) {
        let cap = sizes.max()!
        let dsp = try #require(ASUpmixCreate(rate, Int32(cap)))
        defer { ASUpmixDestroy(dsp) }
        var plane = [Float](repeating: 0, count: cap * 11)
        var output = [[Float]](repeating: [], count: 11)
        var i = 0, b = 0
        while i < x.count {
            let n = min(sizes[b % sizes.count], x.count - i)
            x.withUnsafeBufferPointer { l in y.withUnsafeBufferPointer { r in
                ASUpmixRender(dsp, l.baseAddress! + i, r.baseAddress! + i, Int32(n), focused, &plane)
            } }
            for k in 0..<11 { output[k] += plane[k*cap..<(k*cap+n)] }
            i += n; b += 1
        }
        return (Int(ASUpmixLatency(dsp)), output)
    }

    @Test func referenceAndChangingBlocks() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("UpmixReference.f32")
        let data = try Data(contentsOf: file).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        #expect(data.count == 10240 * 24)
        let l = stride(from: 0, to: data.count, by: 24).map { data[$0] }
        let r = stride(from: 1, to: data.count, by: 24).map { data[$0] }
        for focused in [false, true] {
            let gain: Float = focused ? 1.30576764 : 1.37080830
            let (delay, result) = try render(l, r, focused, sizes: [512])
            let other = try render(l, r, focused, sizes: [1, 7, 133, 63, 513, 31, 8192])
            #expect(other.1 == result)
            #expect(delay == 448)
            var residual = [Double]()
            for k in 0..<11 {
                var e = 0.0, p = 0.0
                for i in 0..<(l.count-delay) {
                    let a = Double(data[24*i + (focused ? 13 : 2) + k])
                    let d = Double(result[k][i+delay] / gain) - a
                    e += d*d; p += a*a
                }
                residual.append(10 * log10(e / p))
                #expect(p > 0 && e <= p * 1e-8)
            }
            print("UPMIX residual", focused ? "D" : "C", residual.map { String(format: "%.2f", $0) })
        }
    }

    @Test func responseAndLatency() throws {
        let base = try #require(ASUpmixCreate(48000, 64))
        defer { ASUpmixDestroy(base) }
        for rate: Double in [44100,48000,88200,96000,176400,192000] {
            let dsp = try #require(ASUpmixCreate(rate, 64))
            defer { ASUpmixDestroy(dsp) }
            let frames = ASUpmixLatency(dsp)
            #expect(Double(frames) <= rate * 0.010)
            var worst = 0.0
            for hz in stride(from: 20.0, through: 16000, by: 10) {
                var front = 0.0
                for k: Int32 in 0...4 {
                    let ratio = ASUpmixResponse(dsp,k,hz) / ASUpmixResponse(base,k,hz)
                    let delta = 20 * log10(ratio)
                    if k == 0 { front = delta }
                    worst = max(worst, abs(delta), k == 4 ? abs(delta + front) : 0)
                }
            }
            #expect(worst < 0.3)
            print("UPMIX Hz frames maxDelta", rate, frames, worst)
            var input = [Float](repeating: 0, count: 8192)
            input[0] = .nan; input[7] = .infinity; input[16] = 0.2
            let output = try render(input,input,true,rate: rate,sizes: [5, 127, 64, 512]).1
            #expect(output.allSatisfy { $0.allSatisfy { $0 == 0 || $0.isNormal } })
            let peak = output[0].indices.max { abs(output[0][$0]) < abs(output[0][$1]) }
            #expect(peak == Int(frames) + 16)
        }
        // Low headset rates keep sounding on every speaker, without diverging.
        for rate: Double in [16000, 22050, 24000, 32000] {
            var state: UInt32 = 7
            let noise = (0..<Int(rate)).map { _ -> Float in
                state = state &* 1664525 &+ 1013904223
                return Float(Int32(bitPattern: state)) * 0x1p-34
            }
            let output = try render(noise, noise.reversed(), true, rate: rate, sizes: [512]).1
            for speaker in output {
                let level = speaker.suffix(4096).map { abs($0) }.max()!
                #expect(level > 0.001 && level < 1)
            }
        }
    }

    static func room(_ format: BRIRChannelFormat = .atmos714_22ch, rate: Double = 48000, tap: Float = 0.1) throws -> MIMOConvolverEngine {
        let n = format == .atmos714_22ch ? 11 : 7
        let preset = BRIRPreset(filename: "test.wav", displayName: "Test", url: URL(fileURLWithPath: "/dev/null"),
            channelCount: format == .hesuvi7ch ? 7 : n*2, format: format, sourceSampleRate: rate, durationSeconds: 0.02)
        var ir = [[Float]](repeating: [Float](repeating: 0, count: 1024), count: 22)
        for i in 0..<n { ir[i*2][0] = tap; ir[i*2+1][0] = tap }
        let prepared = PreparedBRIR(preset: preset, sampleRate: rate, roomTail: .control, autoLevelApplied: false,
            appliedAutoGainDB: 0, directPeakDelaySamples: 0, format: format, speakerIRs: ir,
            activeSpeakers: (0..<11).map { $0 < n }, maxIRLength: 1024)
        return try #require(MIMOConvolverEngine(prepared: prepared))
    }

    @Test func oneClockDuringSwapsAndBypass() throws {
        let rig = BypassHistoryTests.Rig(rate: 48000), rt = rig.rt
        let room = try Self.room()
        rt.setMusicBRIREngine(room); rt.isTelemetryEnabled = true
        rt.gate.open()
        for i in 0..<512 { rig.x[2*i] = 0.12; rig.x[2*i+1] = 0.08 }
        rig.run(12)
        #expect(rt.upmix.renderCount == 0)
        let delay = rt.readTelemetrySnapshot().schedulingDelayFrames
        rt.spatialMode = .surround714
        rig.run(12)
        #expect(rt.readTelemetrySnapshot().schedulingDelayFrames == delay + rt.upmix.latency)
        #expect(rt.upmix.renderCount == 12 && room.lastStereoActiveMask == 2047)
        let incoming = try Self.room()
        rt.beginMusicBRIRCrossfade(to: incoming)
        rt.surroundSound = .spacious
        let count = rt.upmix.renderCount
        rig.run(3)
        #expect(rt.upmix.renderCount == count + 3)
        // The incoming room deliberately does not meter until the fade finishes.
        // An identical pair must null against a single room throughout the fade.
        let single = BypassHistoryTests.Rig(rate: 48000)
        single.rt.setMusicBRIREngine(try Self.room()); single.rt.gate.open()
        single.x.update(from: rig.x, count: 1024); single.run(12)
        single.rt.spatialMode = .surround714; single.run(12)
        single.rt.surroundSound = .spacious; single.run(3)
        for _ in 0..<10 {
            rig.run(); single.run()
            let error = (0..<1024).map { abs(rig.y[$0] - single.y[$0]) }.max()!
            #expect(error < 1e-6)
        }
        #expect(rt.isMusicBRIRCrossfadeDone && incoming.lastTopRMS.0 > 0)
        rt.commitMusicBRIRCrossfade(to: incoming)
        rt.isBypassed = true; rig.run(20)
        rig.x.update(repeating: 0, count: 1024); rt.isBypassed = false
        #expect(rig.run(12) < 1e-6)
        rt.spatialMode = .nearfield
        rig.run(10)
        let parked = rt.upmix.renderCount
        rig.run(5)
        #expect(rt.upmix.renderCount == parked)
        #expect(rt.readTelemetrySnapshot().schedulingDelayFrames == delay)
        rig.x.update(repeating: 0, count: 1024)
        rig.run(8); rt.spatialMode = .surround714
        #expect(rig.run(12) < 1e-6)
    }

    @Test func foldAndTransitions() throws {
        for format in [BRIRChannelFormat.hesuvi7ch, .hesuvi14ch, .atmos714_22ch] {
            let rig = BypassHistoryTests.Rig(rate: 48000), rt = rig.rt
            let room = try Self.room(format)
            rt.setMusicBRIREngine(room); rt.isTelemetryEnabled = true; rt.gate.open()
            rig.x.update(repeating: 0.1, count: 1024); rig.run(20)
            var last = rig.y[1022]
            var worst: Float = 0
            for mode in [SpatialMode.surround714, .nearfield, .surround714, .off, .surround714] {
                rt.spatialMode = mode
                for b in 0..<20 {
                    if b == 7 { rt.surroundSound = .spacious }
                    if b == 9 { rt.surroundSound = .focused }
                    rig.run()
                    for i in 0..<512 { worst = max(worst,abs(rig.y[2*i]-last)); last = rig.y[2*i] }
                }
            }
            #expect(worst < 0.002)
            #expect(room.lastStereoActiveMask == (format == .atmos714_22ch ? 2047 : 127))
            let expected = rt.upmix.samples[511] + (format == .atmos714_22ch ? 0 : rt.upmix.samples[7*8192+511] * 0.5)
            #expect(abs(room.lastStereoSpeakerRMS.0 - abs(expected)) < 0.001)
        }
    }

    @Test func gainProtection() throws {
        let r = BypassHistoryTests.Rig(rate: 48000)
        r.rt.setMusicBRIREngine(try Self.room(tap: 0.6)); r.rt.spatialMode = .surround714
        r.rt.isAutoClipGuardEnabled = true; r.rt.gate.open()
        for i in 0..<1024 { r.x[i] = 0.1 * sinf(Float(i) * 0.13) }
        r.run(24); r.rt.beginLoudnessMatchMeasurement(); r.run(120)
        #expect(r.rt.finishLoudnessMatchMeasurement() != nil)
        r.x.update(repeating: 0.99, count: 1024); r.rt.setOutputGainLinear(4)
        let peak = r.run(120)
        let trim = r.rt.consumePendingAutoClipTrimDB()
        #expect(peak <= 1)
        #expect(trim > 0)
    }

    // Opt-in only: use an untracked copy of the supplied room, never an installed room.
    @Test(.enabled(if: movingFixtures(["Reference - Ideal.wav"]), "Requires local Reference Ideal"))
    func offlineCPU() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/Reference - Ideal.wav")
        let preset = BRIRPreset(filename: url.lastPathComponent, displayName: "Reference - Ideal", url: url,
            channelCount: 22, format: .atmos714_22ch, sourceSampleRate: 48000, durationSeconds: 0.5)
        for rate in [48000,96000] {
            let brir = try BRIRLibrary(directoryURL: url.deletingLastPathComponent()).loadAndPrepare(
                preset: preset, targetSampleRate: Double(rate), roomTail: .full, autoLevel: true, usage: .music)
            for size in [128,512] {
                for path in ["Atmos", "Focused", "Spacious"] {
                    let atmos = path == "Atmos"
                    let rig = BypassHistoryTests.Rig(atmos: atmos, rate: rate), rt = rig.rt
                    let room = try #require(MIMOConvolverEngine(prepared: brir))
                    if atmos { rt.setAtmosBRIREngine(room) } else { rt.setMusicBRIREngine(room) }
                    rt.spatialMode = atmos ? .nearfield : .surround714
                    rt.surroundSound = path == "Spacious" ? .spacious : .focused
                    rt.configureSchedule(fixedFrames: size); rt.isTelemetryEnabled = true; rt.gate.open()
                    var stamp = AudioTimeStamp()
                    var input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(rig.channels), mDataByteSize: UInt32(size*4*rig.channels),mData: rig.x))
                    var output = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(size*8),mData: rig.y))
                    var times = [Double]()
                    for i in 0..<(size*rig.channels) { rig.x[i] = 0.04 * sinf(Float(i)*0.31) }
                    for b in -600..<3000 {
                        let start = DispatchTime.now().uptimeNanoseconds
                        _ = rt.processIO(inNow: &stamp, inInputData: &input, outOutputData: &output, session: rt.gate.session)
                        let ns = DispatchTime.now().uptimeNanoseconds - start
                        if b >= 0 { times.append(Double(ns)*Double(rate)/Double(size)/1e7) }
                    }
                    #expect(atmos ? rt.isLiveMultichannelDetected : rt.upmix.renderCount == 3600)
                    times.sort()
                    print("UPMIX CPU", rate, size, path, times.reduce(0,+)/3000, times[2969], times.suffix(30).reduce(0,+)/30)
                }
            }
        }
    }
}
