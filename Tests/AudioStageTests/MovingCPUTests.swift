import AudioToolbox
import Dispatch
import Foundation
import Testing
@testable import AudioStage

struct MovingCPUTests {
    private static let warmup = 600
    private static let samples = 3_000

    @Test func offlineCPU() async throws {
        #if DEBUG
        print("MOVING CPU skipped: run the Release test in isolation")
        #else
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let rooms = root.appendingPathComponent(".build/rooms", isDirectory: true)
        let reference = rooms.appendingPathComponent("Reference - Ideal.wav")
        let studio = rooms.appendingPathComponent("Studio - Ideal.wav")
        let head = root.appendingPathComponent("Resources/MovableDSP/Ideal.f32")
        let missing = [reference, studio, head].filter { !FileManager.default.fileExists(atPath: $0.path) }
        guard missing.isEmpty else {
            print("MOVING CPU skipped: missing local fixtures:", missing.map(\.path).joined(separator: ", "))
            return
        }

        // Room preparation recognizes Ideal content only off the main thread. Keep all
        // renderers and measurements local to the same worker; no HAL or UI is created.
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(with: Result { try Self.matrix(reference: reference, studio: studio, head: head) })
            }
        }
        #endif
    }

    private enum Path: String, CaseIterable {
        case atmos = "Atmos", focused = "Focused", spacious = "Spacious"
    }

    private enum Condition: String, CaseIterable {
        case off, offMonitor = "off+Monitor", on, onMonitor = "on+Monitor"
        var moving: Bool { self == .on || self == .onMonitor }
        var monitor: Bool { self == .offMonitor || self == .onMonitor }
    }

    private static func matrix(reference: URL, studio: URL, head: URL) throws {
        let data = try #require(MovingRoom.load(head), "Invalid Ideal.f32 fixture")
        for rate in [48_000, 96_000] {
            let atmosRef = try prepare(reference, rate: rate, usage: .atmos)
            let atmosStudio = try prepare(studio, rate: rate, usage: .atmos)
            let musicRef = try prepare(reference, rate: rate, usage: .music)
            let musicStudio = try prepare(studio, rate: rate, usage: .music)
            for frames in [128, 512] {
                for path in Path.allCases {
                    let (active, incoming) = path == .atmos ? (atmosRef, atmosStudio) : (musicRef, musicStudio)
                    for condition in Condition.allCases {
                        try steady(rate: rate, frames: frames, path: path, condition: condition,
                                   room: active, head: data)
                    }
                    try swaps(rate: rate, frames: frames, path: path, reference: active,
                              studio: incoming, head: data)
                }
                for path in [Path.focused, .spacious] {
                    try transitions(rate: rate, frames: frames, path: path, music: musicStudio,
                                    atmos: atmosRef, head: data)
                }
            }
        }
    }

    private static func prepare(_ url: URL, rate: Int, usage: BRIRUsage) throws -> PreparedBRIR {
        let preset = BRIRPreset(filename: url.lastPathComponent, displayName: url.deletingPathExtension().lastPathComponent,
                               url: url, channelCount: 22, format: .atmos714_22ch,
                               sourceSampleRate: 48_000, durationSeconds: 0.5)
        let room = try BRIRLibrary(directoryURL: url.deletingLastPathComponent()).loadAndPrepare(
            preset: preset, targetSampleRate: Double(rate), roomTail: .full, autoLevel: true, usage: usage)
        try #require(room.movingGain != nil, "Room is not an eligible Ideal fixture: \(url.lastPathComponent)")
        return room
    }

    private final class Callback {
        let rig: BypassHistoryTests.Rig
        var rt: RealtimeRenderEngine { rig.rt }
        let frames: Int
        let percentPerNanosecond: Double
        var stamp = AudioTimeStamp()
        var input: AudioBufferList
        var output: AudioBufferList
        var calls: SIMD2<Int> { SIMD2(rt.movingMusic?.calls ?? 0, rt.movingAtmos?.calls ?? 0) }

        init(rate: Int, frames: Int, path: Path, music: MIMOConvolverEngine?, atmos: MIMOConvolverEngine?,
             head: [Float], moving: Bool, monitor: Bool) throws {
            let rig = BypassHistoryTests.Rig(atmos: atmos != nil, rate: rate)
            self.rig = rig
            self.frames = frames
            percentPerNanosecond = Double(rate) / Double(frames) / 1e7
            input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: UInt32(rig.channels), mDataByteSize: UInt32(frames * rig.channels * 4), mData: rig.x))
            output = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 2, mDataByteSize: UInt32(frames * 8), mData: rig.y))
            rt.isAtmosTrackHintActive = false  // Use measured channel activity and normal release hysteresis.
            rt.spatialMode = path == .atmos ? .nearfield : .surround714
            rt.surroundSound = path == .spacious ? .spacious : .focused
            rt.setMusicBRIREngine(music)
            rt.setAtmosBRIREngine(atmos)
            rt.configureSchedule(fixedFrames: frames)
            rt.configureMoving(head)
            try #require(rt.movingMusic != nil && rt.movingAtmos != nil)
            rt.movingSpeakers = moving
            rt.isTelemetryEnabled = monitor
            signal(multichannel: path == .atmos)
            rt.gate.open()
        }

        func signal(multichannel: Bool) {
            // Repeat a deterministic synthetic block, with nonzero signal in all 12
            // discrete channels for Atmos; stereo uses only L/R on either tap layout.
            for i in 0..<frames {
                for ch in 0..<rig.channels {
                    rig.x[i * rig.channels + ch] = (ch < 2 || (multichannel && ch < 12))
                        ? 0.04 * sinf(Float(i) * (0.13 + Float(ch) * 0.019) + Float(ch) * 0.7)
                        : 0
                }
            }
        }

        @discardableResult func run(timed: Bool = false) -> Double {
            let rt = rig.rt, session = rt.gate.session
            let start = timed ? DispatchTime.now().uptimeNanoseconds : 0
            _ = rt.processIO(inNow: &stamp, inInputData: &input, outOutputData: &output, session: session)
            return timed ? Double(DispatchTime.now().uptimeNanoseconds - start) * percentPerNanosecond : 0
        }

        func run(_ count: Int) {
            for _ in 0..<count { run() }
        }
    }

    private static func steady(rate: Int, frames: Int, path: Path, condition: Condition,
                               room: PreparedBRIR, head: [Float]) throws {
        let engine = try #require(MIMOConvolverEngine(prepared: room))
        let isAtmos = path == .atmos
        let io = try Callback(rate: rate, frames: frames, path: path, music: isAtmos ? nil : engine,
                              atmos: isAtmos ? engine : nil, head: head,
                              moving: condition.moving, monitor: condition.monitor)
        io.run(warmup)
        let before = io.calls, upmixBefore = io.rt.upmix.renderCount
        var times: [Double] = []
        times.reserveCapacity(samples)
        for _ in 0..<samples { times.append(io.run(timed: true)) }
        let calls = io.calls &- before
        let expected = condition.moving ? samples : 0
        try #require(calls == (isAtmos ? SIMD2(0, expected) : SIMD2(expected, 0)))
        try #require(io.rt.isLiveMultichannelDetected == isAtmos)
        try #require(io.rt.upmix.renderCount - upmixBefore == (isAtmos ? 0 : UInt64(samples)))
        try #require((0..<(frames * 2)).contains { abs(io.rig.y[$0]) > 1e-6 }, "Rendered output is silent")
        report(times, rate: rate, frames: frames, path: path, label: condition.rawValue, calls: calls)
    }

    private static func swaps(rate: Int, frames: Int, path: Path, reference: PreparedBRIR,
                              studio: PreparedBRIR, head: [Float]) throws {
        let ref = try #require(MIMOConvolverEngine(prepared: reference))
        let stu = try #require(MIMOConvolverEngine(prepared: studio))
        let isAtmos = path == .atmos
        let io = try Callback(rate: rate, frames: frames, path: path, music: isAtmos ? nil : ref,
                              atmos: isAtmos ? ref : nil, head: head, moving: true, monitor: true)
        let rt = io.rt
        func done() -> Bool { isAtmos ? rt.isAtmosBRIRCrossfadeDone : rt.isMusicBRIRCrossfadeDone }
        let movingPath = try #require(isAtmos ? rt.movingAtmos : rt.movingMusic)
        let priming = PartitionSchedule(rate: Double(rate), fixedFrames: frames).delay + movingPath.latency
        let swapLimit = (priming + rate / 10) / frames + 2
        let expected = isAtmos ? SIMD2<Int>(0, 1) : SIMD2<Int>(1, 0)
        io.run(warmup)
        var times: [Double] = [], calls = SIMD2<Int>.zero
        times.reserveCapacity(samples)
        var swaps = 0
        while times.count < samples {
            let incoming = swaps.isMultiple(of: 2) ? stu : ref
            incoming.resetState()  // An unpublished candidate, as with a freshly prepared room.
            incoming.movingDelay?.clear()
            if isAtmos { rt.beginAtmosBRIRCrossfade(to: incoming) }
            else { rt.beginMusicBRIRCrossfade(to: incoming) }
            let startCount = times.count
            var block = 0
            // A callback that starts before done renders both rooms, including the
            // callback that finishes the fade. Exclude wholly priming-only callbacks,
            // and never sample after done or during commit/reset/settling.
            while !done() && block < swapLimit {
                block += 1
                let keep = block * frames > priming && times.count < samples
                let before = io.calls
                let time = io.run(timed: keep)
                let delta = io.calls &- before
                try #require(delta == expected, "Ideal swap should call one shared MovingPath")
                if keep { times.append(time); calls = calls &+ delta }
            }
            try #require(done() && times.count > startCount, "Room fade did not complete with overlap samples")
            if isAtmos { rt.commitAtmosBRIRCrossfade(to: incoming) }
            else { rt.commitMusicBRIRCrossfade(to: incoming) }
            swaps += 1
            io.run(8 + swaps % 7)
        }
        report(times, rate: rate, frames: frames, path: path, label: "IdealSwap+Monitor", calls: calls)
    }

    private static func transitions(rate: Int, frames: Int, path: Path, music: PreparedBRIR,
                                    atmos: PreparedBRIR, head: [Float]) throws {
        let musicEngine = try #require(MIMOConvolverEngine(prepared: music))
        let atmosEngine = try #require(MIMOConvolverEngine(prepared: atmos))
        let io = try Callback(rate: rate, frames: frames, path: path, music: musicEngine, atmos: atmosEngine,
                              head: head, moving: true, monitor: true)
        io.run(warmup)
        try #require(!io.rt.isLiveMultichannelDetected)
        var toAtmos: [Double] = [], toMusic: [Double] = []
        var atmosCalls = SIMD2<Int>.zero, musicCalls = SIMD2<Int>.zero
        for trial in 0..<16 {
            for target in [true, false] {
                io.signal(multichannel: target)
                let from = target ? SIMD2<Int>(1, 0) : SIMD2<Int>(0, 1)
                let to = target ? SIMD2<Int>(0, 1) : SIMD2<Int>(1, 0)
                var overlapCount = 0, completed = false
                // Wait for the real 1.5 s Atmos release hold on the way back. Only
                // retain callbacks in which both paths actually call MovableDSP.
                for _ in 0..<(rate * 2 / frames) {
                    let before = io.calls
                    let time = io.run(timed: true)
                    let delta = io.calls &- before
                    if delta == SIMD2(1, 1) {
                        try #require(io.rt.isLiveMultichannelDetected == target)
                        overlapCount += 1
                        if target { toAtmos.append(time); atmosCalls = atmosCalls &+ delta }
                        else { toMusic.append(time); musicCalls = musicCalls &+ delta }
                    } else if delta == to {
                        completed = true
                        break
                    } else {
                        try #require(delta == from && overlapCount == 0)
                    }
                }
                try #require(completed && overlapCount > 0, "Expected overlap and handoff in both directions")
                io.run((rate / 10) / frames + trial % 7)
            }
        }
        for (label, times, calls) in [("Upmix->Atmos", toAtmos, atmosCalls), ("Atmos->Upmix", toMusic, musicCalls)] {
            let peak = try #require(times.max())
            print("MOVING CPU \(rate)Hz \(frames)f \(path.rawValue) \(label)+Monitor n=\(times.count) " +
                  "max%=\(peak) movingCallsMusic=\(calls.x) movingCallsAtmos=\(calls.y)")
        }
    }

    private static func report(_ times: [Double], rate: Int, frames: Int, path: Path, label: String, calls: SIMD2<Int>) {
        let sorted = times.sorted()
        let count = sorted.count
        let tail = sorted.suffix(count / 100)
        print("MOVING CPU \(rate)Hz \(frames)f \(path.rawValue) \(label) n=\(count) " +
              "avg%=\(sorted.reduce(0, +) / Double(count)) p99%=\(sorted[count - tail.count - 1]) " +
              "slow1Mean%=\(tail.reduce(0, +) / Double(tail.count)) max%=\(sorted[count - 1]) " +
              "movingCallsMusic=\(calls.x) movingCallsAtmos=\(calls.y)")
    }
}
