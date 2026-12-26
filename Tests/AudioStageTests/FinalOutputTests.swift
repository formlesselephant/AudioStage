import AudioToolbox
import AVFAudio
import Foundation
import Testing
@testable import AudioStage

@Suite("Final output and fault boundaries") struct FinalOutputTests {
    @Test func revokedLimiterCannotLeakIntoBypassOrImmediateNone() throws {
        for channels in [2, 16] {
            for bypass in [false, true] {
                let r = try Rig(channels: channels)
                r.rt.gate.close()
                r.rt.setAURenderBlock { _, _, n, _, output, _ in
                    for plane in UnsafeMutableAudioBufferListPointer(output) {
                        plane.mData!.assumingMemoryBound(to: Float.self).update(repeating: 0.25, count: Int(n))
                    }
                    return noErr
                }
                r.rt.gate.open()
                r.fill(0, active: 2); r.run(32)
                try #require(r.samples.last == 0.25)
                r.rt.requireAU(true)
                if bypass { r.rt.isBypassed = true }
                else {
                    r.rt.gate.close(); r.rt.setAURenderBlock(nil); r.rt.requireAU(false); r.rt.gate.open()
                }
                r.run()
                #expect(r.samples.allSatisfy { $0 == 0 }, "channels=\(channels) bypass=\(bypass)")
            }
        }
    }

    @Test func revokedUnitCannotLeakThroughLimiterOrFailedDetach() throws {
        for detached in [true, false] {
            let r = try Rig(channels: 2)
            r.rt.gate.close()
            r.rt.setAURenderBlock { flags, time, n, bus, output, pull in
                pull?(flags, time, n, bus, output) ?? -1
            }
            r.rt.gate.open()
            r.fill(0.25, active: 2); r.run(32)
            try #require(r.samples.last == 0.25)
            r.rt.requireAU(true)
            if detached {
                r.rt.gate.close(); r.rt.setAURenderBlock(nil); r.rt.gate.open()
            }
            r.run()
            #expect(r.samples.allSatisfy { $0 == 0 })
            r.rt.gate.close(); r.rt.setAURenderBlock(nil); r.rt.requireAU(false); r.rt.gate.open()
            r.fill(0, active: 2); r.run()
            #expect(r.samples.allSatisfy { $0 == 0 })
        }
    }

    private final class Rig {
        let rt = RealtimeRenderEngine()
        let n: Int, channels: Int
        let input: UnsafeMutablePointer<Float>, output: UnsafeMutablePointer<Float>
        init(_ rate: Int = 96000, channels: Int = 16, dry: Bool = false, gain: Float = 1, frames: Int? = nil) throws {
            let ir = channels > 2 ? try offlineImpulse(rate: Double(rate)) : nil
            self.channels = channels
            n = frames ?? (rate <= 48000 ? 256 : 512)
            input = .allocate(capacity: n * channels); output = .allocate(capacity: n * 2)
            input.initialize(repeating: 0, count: n * channels); output.initialize(repeating: 0, count: n * 2)
            rt.gate.close()
            rt.configureInput(TapInputLayout(aggregate: [UInt32(channels)], physical: [], channels: channels, planar: false)!)
            rt.spatialMode = .off; rt.isBypassed = dry; rt.setOutputGainLinear(gain); rt.setSampleRate(Double(rate))
            if let ir {
                rt.setAtmosBRIREngine(ir)
                rt.setDiscreteAtmosMode(active: true, builtInEngine: nil)
            }
            rt.isActive = true; rt.gate.open()
        }
        deinit { rt.gate.close(); input.deallocate(); output.deallocate() }
        func fill(_ x: Float, active: Int) {
            for i in 0..<n { for c in 0..<channels { input[i*channels+c] = c < active ? x : 0 } }
        }
        var samples: UnsafeBufferPointer<Float> { .init(start: output, count: n*2) }
        func run(_ blocks: Int = 1, frames: Int? = nil) {
            let n = frames ?? self.n
            precondition((1...self.n).contains(n))
            var ts = AudioTimeStamp()
            var a = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(n*channels*4), mData: input))
            var b = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(n*8), mData: output))
            for _ in 0..<blocks { _ = rt.processIO(inNow: &ts, inInputData: &a, outOutputData: &b) }
        }
    }

    @Test(arguments: [44100,48000,88200,96000,176400,192000])
    func finalAtmosCeiling(_ rate: Int) throws {
        for width in [8,12,16] {
            let r = try Rig(rate, channels: width)
            r.fill(1, active: min(width,12)); r.run(24)
            var peak: Float = 0, bad = false
            for i in 0..<75 {
                if i == 0 || i == 24 || (i >= 48 && i % 3 == 0) { r.rt.isBypassed.toggle() }
                r.run()
                for x in r.samples { peak = max(peak, abs(x)); bad = bad || !x.isFinite }
            }
            #expect(!bad && peak > 0.8 && peak <= 0.891252)
        }
    }

    // Test-only, serial render owner. Its 73-frame delay is not reported to the host.
    private final class DelayUnit {
        private var ring = [Float](repeating: 0, count: 146)
        private var cursor = 0
        func block() -> AURenderBlock {
            { [self] flags, time, count, bus, output, pull in
                guard let pull, pull(flags, time, count, bus, output) == noErr else { return -50 }
                let planes = UnsafeMutableAudioBufferListPointer(output)
                for i in 0..<Int(count) {
                    for plane in planes {
                        let samples = plane.mData!.assumingMemoryBound(to: Float.self)
                        swap(&ring[cursor], &samples[i])
                        cursor = (cursor + 1) % ring.count
                    }
                }
                return noErr
            }
        }
    }

    @Test(arguments: [48000, 96000, 192000])
    func tapToOutputImpulseBudget(_ rate: Int) throws {
        let partition = rate == 48000 ? 256 : 512
        let lookahead = rate / 500 - 1
        for (fixed, schedule) in [(Optional(partition), 0), (300, partition - 4), (nil, partition - 1)] {
            let sizes = fixed.map { [$0] } ?? [128, 300, 512, 192, 480]
            for atmos in [false, true] {
                for (bypass, room, plugin) in [(false,false,false), (false,true,false), (false,true,true), (true,true,true)] {
                    let r = try Rig(rate, channels: atmos ? 16 : 2, dry: bypass, frames: 512)
                    r.rt.gate.close()
                    r.rt.isAtmosTrackHintActive = atmos
                    if room {
                        let ir = try offlineImpulse(rate: Double(rate), delay: 137)
                        if atmos { r.rt.setAtmosBRIREngine(ir) } else { r.rt.setMusicBRIREngine(ir) }
                        r.rt.spatialMode = .nearfield
                    } else if atmos {
                        r.rt.setAtmosBRIREngine(nil)
                    }
                    if plugin { r.rt.setAURenderBlock(DelayUnit().block()) }
                    r.rt.configureSchedule(fixedFrames: fixed)
                    r.rt.gate.open()
                    for i in 0..<100 { r.run(frames: sizes[i % sizes.count]) }
                    let base = room ? schedule : 0
                    let expected = bypass ? (atmos ? base + lookahead : 0) :
                        base + (room ? 137 : 0) + (plugin ? 73 : 0) + lookahead
                    let label = "rate=\(rate) sizes=\(sizes) atmos=\(atmos) room=\(room) AU=\(plugin) dry=\(bypass)"
                    r.input[0] = 0.25; r.input[1] = -0.125
                    var peaks = [Int](), offset = 0, error: Float = 0
                    for i in 0..<12 {
                        let n = sizes[i % sizes.count]
                        r.run(frames: n); r.input[0] = 0; r.input[1] = 0
                        for j in 0..<n {
                            let l = r.output[2*j], right = r.output[2*j+1]
                            if !l.isFinite || !right.isFinite { error = .infinity }
                            if abs(l) > 0.01 { peaks.append(offset+j) }
                            let v: Float = offset+j == expected ? 0.25 : 0
                            error = max(error, abs(l-v), abs(right+v/2))
                        }
                        offset += n
                    }
                    #expect(peaks == [expected], "\(label)")
                    #expect(error < 1e-5 && !r.rt.hasAUOutputFault, "\(label)")
                }
            }
        }
    }

    @Test func nonAlignedAtmosDelaysAllParallelBranchesOnlyOnce() throws {
        for n in [256,300,480] {
            let d = PartitionSchedule(rate: 96000, fixedFrames: n).delay
            for dry in [true,false] {
                for multichannel in [true,false] {
                    let r = try Rig(dry: dry, frames: n)
                    r.rt.gate.close(); r.rt.configureSchedule(fixedFrames: n); r.rt.gate.open()
                    r.rt.isAtmosTrackHintActive = multichannel
                    r.run(48); r.input[0] = 0.25
                    var left: [Float] = []
                    for _ in 0..<5 {
                        r.run(); r.input[0] = 0
                        left += stride(from: 0,to: n*2,by: 2).map { r.output[$0] }
                    }
                    #expect(left.firstIndex { abs($0) > 0.01 } == d+191)
                    #expect(abs(left[d+191]-0.25) < 0.00001)
                    let t = r.rt.readTelemetrySnapshot()
                    #expect(t.bufferFrames == n && t.schedulingDelayFrames == d)
                }
            }
        }
    }

    @Test func stereoDryStaysImmediateWithScheduledMusicBRIR() throws {
        let r = try Rig(channels: 2, dry: true, frames: 256)
        r.rt.gate.close(); r.rt.setMusicBRIREngine(try offlineImpulse(rate: 96000))
        r.rt.configureSchedule(fixedFrames: 256); r.rt.gate.open()
        r.run(32); r.input[0] = 0.75; r.run()
        #expect(r.output[0] == 0.75)
    }

    @Test func delayedAtmosBypassAndReversalsStayOnOneTimeline() throws {
        let r = try Rig(frames: 300)
        r.rt.gate.close(); r.rt.configureSchedule(fixedFrames: 300); r.rt.gate.open()
        r.rt.isAtmosTrackHintActive = true
        var worst: Float = 0
        for block in 0..<150 {
            if [42,44,47,80,120].contains(block) { r.rt.isBypassed.toggle() }
            for i in 0..<r.n { r.input[i*16] = 0.2 * sinf(Float(block*r.n+i)*0.035) }
            r.run()
            if block > 36 {
                for i in 0..<r.n {
                    let expected = 0.2 * sinf(Float(block*r.n+i-508-191)*0.035)
                    worst = max(worst, abs(r.output[2*i]-expected))
                }
            }
        }
        #expect(worst < 0.000002)
    }

    @Test func scheduledAtmosCrossfadeDoesNotDipOnIdenticalEngines() throws {
        let r = try Rig(frames: 256)
        r.rt.gate.close(); r.rt.configureSchedule(fixedFrames: 256); r.rt.gate.open()
        r.rt.isAtmosTrackHintActive = true; r.fill(0.125, active: 2); r.run(48)
        let incoming = try offlineImpulse(rate: 96000)
        r.rt.beginAtmosBRIRCrossfade(to: incoming)
        var error: Float = 0
        for _ in 0..<32 {
            r.run()
            for value in r.samples { error = max(error,abs(value-0.125)) }
        }
        #expect(incoming.schedulingDelay == 256)
        #expect(error < 0.000002)
        r.rt.commitAtmosBRIRCrossfade(to: incoming)
    }

    @Test func delayIsRouteSpecificNotTrackSpecific() throws {
        for width in [2,16] {
            let r = try Rig(channels: width, dry: true); r.run(20)
            r.input[0] = 0.25; r.input[1] = -0.125
            r.run()
            let offset = width == 2 ? 0 : 191
            #expect(r.samples.firstIndex(where: { $0 != 0 }) == offset * 2)
            #expect(r.output[offset * 2] == 0.25 && r.output[offset * 2 + 1] == -0.125)
            r.fill(1, active: 2); r.run(3)
            if width == 2 { #expect(r.samples.allSatisfy { $0.bitPattern == Float(1).bitPattern }) }
            else { #expect(r.samples.allSatisfy { abs($0) <= 0.891252 }) }
            r.input[0] = .nan; r.input[1] = .infinity; r.input[width] = -.infinity; r.run()
            #expect(r.samples.allSatisfy { $0.isFinite })
        }
    }

    @Test func noCombCancellationAcrossAtmosBypass() throws {
        let r = try Rig()
        var error: Float = 0
        for k in 0..<60 {
            if k == 24 || k == 40 { r.rt.isBypassed.toggle() }
            for i in 0..<r.n { r.input[16*i] = Float(0.25 * sin(Double(k*r.n+i) * .pi / 192)) }
            r.run()
            if k >= 24 {
                for i in 0..<r.n {
                    let expected = Float(0.25 * sin(Double(k*r.n+i-191) * .pi / 192))
                    error = max(error, abs(r.output[2*i] - expected))
                }
            }
        }
        #expect(error < 1e-6)
    }

    @Test func dryReleaseCannotTrimWetGain() throws {
        let r = try Rig(dry: true, gain: 2)
        r.rt.isTelemetryEnabled = true
        r.fill(1, active: 12); r.run(30)
        #expect(r.rt.readTelemetrySnapshot().limiterGRdB < -10)
        r.fill(0.05, active: 2); r.rt.isBypassed = false; r.run(50)
        #expect(r.rt.consumePendingAutoClipTrimDB() == 0)
        r.run(480); r.fill(1, active: 2); r.run(12)
        #expect(r.rt.consumePendingAutoClipTrimDB() > 0)
    }

    @Test func sustainedWetOverloadAfterDryDoesNotDisableGuard() throws {
        let r = try Rig(dry: true, gain: 2)
        r.fill(1, active: 12); r.run(28)
        r.fill(0.6, active: 2); r.rt.isBypassed = false; r.run(60)
        let trim = r.rt.consumePendingAutoClipTrimDB()
        // Attribute at most the reduction dictated by Wet 1.2, not the preceding 4.12 fold.
        #expect(trim > 0 && trim < 2)
    }

    @Test func interruptedMatchNeverCommitsThePreBypassWindow() throws {
        let r = try Rig(); r.fill(0.125, active: 2); r.run(28)
        r.rt.beginLoudnessMatchMeasurement(); r.run(8)
        r.rt.isBypassed = true; r.run(12)
        #expect(r.rt.finishLoudnessMatchMeasurement() == nil)
    }

    @Test func corruptInputCannotPoisonHistory() throws {
        let r = try Rig(); r.rt.isAtmosTrackHintActive = true
        r.fill(0.125, active: 2); r.run(28)
        r.input[0] = .nan; r.input[1] = -.infinity; r.run()
        r.fill(0.125, active: 2)
        var lost = 0
        for _ in 0..<12 { r.run(); lost += r.samples.filter { !$0.isFinite || abs($0) < 0.01 }.count }
        #expect(lost == 0)
    }

    @Test func unavailableSpatialRendererDoesNotDiscardDialogueOrHeight() throws {
        let r = try Rig()
        r.rt.gate.close(); r.rt.setAtmosBRIREngine(nil); r.rt.gate.open()
        r.rt.isAtmosTrackHintActive = true; r.run(28)
        for ch in [2,4,8] {
            r.input[ch] = 0.25; r.run(); r.input[ch] = 0
            #expect(r.output[382] > 0.1)
            if ch == 2 { #expect(r.output[383] == r.output[382]) }
        }
        r.fill(1, active: 12); r.run(5)
        #expect(r.samples.allSatisfy { $0.isFinite && abs($0) <= 0.891252 })
    }

    @Test func stereoOverrangeIsLinkedAndFinite() throws {
        let r = try Rig(channels: 2, dry: true); r.run(24)
        r.input[0] = 2; r.input[1] = -0.5; r.run()
        #expect(r.output[0] == 1 && r.output[1] == -0.25)
    }

    @Test func limiterExtremeFiniteSpike() {
        let p = LookaheadPeakLimiter(sampleRate: 192000)
        var l: Float = 0, r: Float = 0, gr: Float = 1, clip = false, peak: Float = 0
        for i in 0..<2048 {
            let x: Float = i == 768 ? 1e12 : 0.1
            p.processSample(inLeft: x, inRight: -x/4, outLeft: &l, outRight: &r, minGainApplied: &gr, clipped: &clip)
            peak = max(peak, abs(l)); if r != -l/4 { Issue.record("link lost"); return }
        }
        #expect(peak <= 0.891252 && peak > 0.88)
    }

    private final class Unit {
        var fault = 0
        func block() -> AURenderBlock {
            { [self] _,_,frames,_,abl,_ in
                if fault == 1 { return -1 }
                let b = UnsafeMutableAudioBufferListPointer(abl)
                for ch in 0..<2 {
                    let p = b[ch].mData!.assumingMemoryBound(to: Float.self)
                    p.update(repeating: fault == 0 ? 0.25 : (fault > 3 ? 0.875 : 0), count: fault == 0 || fault > 3 ? Int(frames) : Int(frames)/2)
                    if fault == 2 { b[ch].mDataByteSize /= 2 }
                }
                if fault == 4 { b[0].mNumberChannels = 2 }
                if fault == 5 { b[1].mData = nil }
                if fault == 6 { b[1].mData = b[0].mData }
                if fault == 7 { abl.pointee.mNumberBuffers = 1 }
                if fault == 8 { b[0].mData!.assumingMemoryBound(to: Float.self)[5] = .nan }
                return noErr
            }
        }
    }
    @Test func selectionDoesNotFallBackToRawInputWhenDetached() throws {
        let r = try Rig(channels: 2)
        r.rt.requireAU(true); r.fill(0.625, active: 2); r.run(20)
        #expect(r.samples.allSatisfy { $0 == 0 })
        r.rt.requireAU(false); r.run(20)
        #expect(r.samples.allSatisfy { $0 == 0.625 })
    }

    @MainActor @Test func invalidFirstSignalIsNotAnAuthorizationRequest() throws {
        let r = try Rig()
        r.rt.armVolumeCheck(2)
        r.input[2] = .infinity; r.input[1] = .nan
        r.run()
        #expect(!r.rt.authorizeVolume(2))
        r.input[2] = 0.1; r.run()
        #expect(r.samples.allSatisfy { $0 == 0 })
        #expect(r.rt.authorizeVolume(2))
    }

    @Test func oldAUOutputDoesNotReturnOnBypassExitIntoFault() throws {
        let unit = Unit(), r = try Rig(channels: 2)
        r.rt.gate.close(); r.rt.setAURenderBlock(unit.block()); r.rt.gate.open()
        r.run(24); r.rt.isBypassed = true; r.run(40)
        unit.fault = 1; r.rt.isBypassed = false; r.run()
        #expect(r.samples.allSatisfy { $0 == 0 })
    }

    @Test(arguments: [1,2,3,4,5,6,7,8]) func unitCannotLeakStaleOrUnattenuatedPCM(_ fault: Int) throws {
        let unit = Unit(), r = try Rig(channels: 2)
        r.rt.gate.close(); r.rt.setAURenderBlock(unit.block()); r.rt.gate.open()
        r.fill(0.625, active: 2); r.run(24)
        #expect(r.output[0] == 0.25)
        unit.fault = fault; r.run()
        #expect(r.samples.allSatisfy { abs($0) <= 0.25 })
        r.run(3); #expect(r.samples.allSatisfy { $0 == 0 })
        if fault != 3 { #expect(r.rt.hasAUOutputFault) }
        unit.fault = 0; r.run(4); #expect(r.output[0] == 0.25)
        #expect(!r.rt.hasAUOutputFault)
    }
}
