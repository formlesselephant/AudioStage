import Foundation
import AudioToolbox
import Darwin

func resident() -> UInt64 {
    var info = mach_task_basic_info()
    var n = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
    let status = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &n)
        }
    }
    precondition(status == KERN_SUCCESS)
    return info.resident_size
}

@main struct Soak {
    static func main() throws {
        let full = CommandLine.arguments[1] == "full"
        for (rate, channels, minutes) in [(96000,2,30), (96000,16,30), (192000,16,10)] {
            try autoreleasepool { try measure(rate, channels, full ? minutes : 1) }
        }
    }

    static func measure(_ rate: Int, _ channels: Int, _ minutes: Int) throws {
        let lib = BRIRLibrary(directoryURL: URL(fileURLWithPath: "rooms"))
        let p = try lib.loadAndPrepare(preset: lib.preset(forFilename: "Cinema - ASH Hall.wav")!,
            targetSampleRate: Double(rate), roomTail: .full, autoLevel: true)
        let room = MIMOConvolverEngine(prepared: p)!, rt = RealtimeRenderEngine()
        let n = 512, blocks = rate * 60 / n
        precondition(blocks*n == rate*60)
        rt.gate.close()
        rt.configureInput(TapInputLayout(aggregate: [UInt32(channels)], physical: [], channels: channels, planar: false)!)
        rt.spatialMode = .nearfield
        rt.setSampleRate(Double(rate))
        if channels == 16 {
            rt.setDiscreteAtmosMode(active: true, builtInEngine: nil)
            rt.isAtmosTrackHintActive = true
            rt.setAtmosBRIREngine(room)
        } else { rt.setMusicBRIREngine(room) }
        rt.configureSchedule(fixedFrames: n); rt.isActive = true; rt.gate.open()
        let x = UnsafeMutablePointer<Float>.allocate(capacity: n*channels)
        let y = UnsafeMutablePointer<Float>.allocate(capacity: n*2)
        defer { rt.gate.close(); x.deallocate(); y.deallocate() }
        x.initialize(repeating: 0, count: n*channels)
        for i in 0..<n {
            for k in 0..<min(channels,12) {
                x[i*channels+k] = 0.012 * sinf(Float(2*Double.pi*Double(i*(k+1))/Double(n)) + Float(k))
            }
        }
        var a = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(n*channels*4), mData: x))
        var b = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(n*8), mData: y))
        var stamp = AudioTimeStamp()
        stamp.mFlags = .sampleTimeValid
        func render() {
            let status = rt.processIO(inNow: &stamp, inInputData: &a, outOutputData: &b, session: rt.gate.session)
            precondition(status == noErr); stamp.mSampleTime += Double(n)
        }
        for _ in 0..<2*rate/n { render() }
        let reference = Array(UnsafeBufferPointer(start: y, count: n*2))
        precondition(reference.contains {abs($0)>0.001})
        var times = [UInt64](repeating: 0, count: blocks)
        let budget = UInt64(1e9 * Double(n) / Double(rate))
        for minute in 1...minutes {
            var peak: Float = 0, error: Float = 0, late = 0
            for i in 0..<blocks {
                let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                render()
                let elapsed = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start
                times[i] = elapsed
                if elapsed > budget { late += 1 }
                for j in 0..<n*2 {
                    let v = y[j]; precondition(v.isFinite)
                    peak = max(peak, abs(v)); error = max(error, abs(v-reference[j]))
                }
            }
            times.sort()
            print("minute",rate,channels,minute,blocks,resident(),times[blocks/2],times[blocks*99/100],times.last!,late,peak,error)
            fflush(nil)
            precondition(peak <= 0.891252 && error < 1e-5)
        }
    }
}
