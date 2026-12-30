import AudioToolbox
import AVFAudio
import Foundation
import Synchronization
import Testing
@testable import AudioStage

@Suite("Bypass history boundaries") struct BypassHistoryTests {
    final class Rig {
        let rt = RealtimeRenderEngine()
        let channels: Int
        let x: UnsafeMutablePointer<Float>, y: UnsafeMutablePointer<Float>
        init(atmos: Bool = false, rate: Int = 96000) {
            channels = atmos ? 16 : 2
            x = .allocate(capacity: 512*channels); y = .allocate(capacity: 1024)
            x.initialize(repeating: 0, count: 512*channels); y.initialize(repeating: 0, count: 1024)
            rt.gate.close()
            rt.configureInput(TapInputLayout(aggregate: [UInt32(channels)], physical: [], channels: channels, planar: false)!)
            rt.isAtmosTrackHintActive = atmos
            rt.setDiscreteAtmosMode(active: atmos, builtInEngine: nil)
            rt.spatialMode = .nearfield; rt.setSampleRate(Double(rate))
            rt.isActive = true
        }
        deinit { rt.gate.close(); x.deallocate(); y.deallocate() }
        @discardableResult func run(_ blocks: Int = 1) -> Float {
            var stamp = AudioTimeStamp(), peak: Float = 0
            var input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(2048*channels), mData: x))
            var output = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 4096, mData: y))
            for _ in 0..<blocks {
                _ = rt.processIO(inNow: &stamp, inInputData: &input, outOutputData: &output, session: rt.gate.session)
                for i in 0..<1024 { peak = max(peak,abs(y[i])) }
            }
            return peak
        }
    }

    @Test(arguments: [48000,96000,192000]) func alignedFrozenTailNeverReturns(_ rate: Int) throws {
        for channel in [0,1,3] {
            let r = Rig(atmos: channel != 0, rate: rate)
            let e = try offlineImpulse(rate: Double(rate), delay: 16384)
            if channel == 0 { r.rt.setMusicBRIREngine(e) } else { r.rt.setAtmosBRIREngine(e) }
            r.rt.configureSchedule(fixedFrames: 512); r.rt.gate.open(); r.run(40)
            r.x[channel] = 0.5; r.run(); r.x[channel] = 0
            r.rt.isBypassed = true; r.run(500)
            r.rt.isBypassed = false
            let replay = r.run(48)
            #expect(replay < 1e-6)
            r.x[channel] = 0.5; r.run(); r.x[channel] = 0
            let fresh = r.run(48)
            #expect(fresh > 1e-5)
        }
    }

    @Test func reverseBeforeDryPreservesNaturalTail() throws {
        let r = Rig()
        r.rt.setMusicBRIREngine(try offlineImpulse(rate: 96000, delay: 8192))
        r.rt.gate.open(); r.run(24); r.x[0] = 0.5; r.run(); r.x[0] = 0
        r.rt.isBypassed = true; r.run(2); r.rt.isBypassed = false
        let natural = r.run(24)
        #expect(natural > 0.4)
    }

    final class Echo: AUTransientOwner, Sendable {
        let calls = Atomic<Int>(0)
        let resets = Atomic<Int>(0)
        let remaining = Atomic<Int>(0)
        let gain: Float = 0.375
        @MainActor func resetRenderHistory() {
            remaining.store(0, ordering: .releasing)
            resets.wrappingAdd(1, ordering: .relaxed)
        }
        func block() -> AURenderBlock {
            { [self] flags, time, count, bus, output, pull in
                calls.wrappingAdd(1, ordering: .relaxed)
                guard let pull, pull(flags,time,count,bus,output) == noErr else { return -1 }
                let b = UnsafeMutableAudioBufferListPointer(output)
                let l = b[0].mData!.assumingMemoryBound(to: Float.self)
                let r = b[1].mData!.assumingMemoryBound(to: Float.self)
                let d = remaining.load(ordering: .acquiring)
                if d > 0 { remaining.store(d-1, ordering: .releasing) }
                for i in 0..<Int(count) { l[i] *= gain; r[i] *= gain }
                if d == 1 { l[0] += 0.5 }
                return noErr
            }
        }
    }

    @MainActor @Test func parkedAUResetsOffRenderBeforeWetAndKeepsCalibration() async throws {
        let r = Rig(), e = Echo()
        let pipeline = AudioPipelineCoordinator(renderEngine: r.rt, hardware: RenderLifetimeTests.FakeHAL())
        r.rt.setAURenderBlock(e.block(), owner: e)
        r.rt.gate.open(); r.run(24)
        e.remaining.store(21, ordering: .releasing)
        pipeline.isBypassed = true; r.run(16)
        let parked = e.calls.load(ordering: .acquiring)
        r.x[0] = 0.25; r.run(10)
        #expect(r.y[0] == 0.25)
        r.x[0] = 0; pipeline.isBypassed = false
        // Without yielding MainActor, the reset event cannot have run yet.
        let replay = r.run(32)
        let stillParked = e.calls.load(ordering: .acquiring)
        #expect(stillParked == parked && replay == 0)
        for _ in 0..<100 where e.resets.load(ordering: .acquiring) == 0 {
            try await Task.sleep(for: .milliseconds(2))
        }
        let resets = e.resets.load(ordering: .acquiring)
        #expect(resets == 1)
        let silence = r.run(40)
        #expect(silence < 1e-6)
        for i in 0..<1024 { r.x[i] = 0.25 }
        r.run(4)
        // Built-in stereo plays at the rooms' level.
        let trim = Discrete71HRTFEngine.roomLevelTrim(
            crossfeedAlpha: Float(exp(-2.0 * .pi * 700.0 / 96_000)), sampleRate: 96_000)
        #expect(abs(r.y[1023] - 0.25*e.gain*trim) < 1e-6)
    }

    @MainActor @Test func offlineAppleDelayClearsTailWithoutLosingParameters() throws {
        // An unattached system effect. No AVAudioEngine, HAL, third-party state or playback.
        let description = AudioComponentDescription(componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_Delay, componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0)
        let unit = try AUAudioUnit(componentDescription: description)
        let tree = try #require(unit.parameterTree)
        let time = try #require(tree.parameter(withAddress: AUParameterAddress(kDelayParam_DelayTime)))
        let feedback = try #require(tree.parameter(withAddress: AUParameterAddress(kDelayParam_Feedback)))
        let mix = try #require(tree.parameter(withAddress: AUParameterAddress(kDelayParam_WetDryMix)))
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 96000, channels: 2))
        try unit.inputBusses[0].setFormat(format)
        try unit.outputBusses[0].setFormat(format)
        unit.inputBusses[0].isEnabled = true; unit.outputBusses[0].isEnabled = true
        unit.maximumFramesToRender = 512
        try unit.allocateRenderResources()
        defer { unit.deallocateRenderResources() }
        time.value = 0.125; feedback.value = 0; mix.value = 100
        let r = Rig()
        r.rt.installWetResetHandler()
        r.rt.setAURenderBlock(unit.renderBlock, owner: unit)
        r.rt.gate.open(); r.run(40)
        r.x[0] = 0.25; r.run(); r.x[0] = 0
        let reference = r.run(100)
        #expect(reference > 0.01 && !r.rt.hasAUOutputFault)
        r.x[0] = 0.25; r.run(); r.x[0] = 0
        r.rt.isBypassed = true; r.run(100)
        r.rt.finishParkedReset(); r.rt.isBypassed = false
        let replay = r.run(48)
        #expect(replay < 1e-6)
        #expect(abs(time.value-0.125) < 0.0001 && feedback.value == 0 && mix.value == 100)
        r.x[0] = 0.25; r.run(); r.x[0] = 0
        let after = r.run(100)
        #expect(abs(reference-after) < 1e-5 && !r.rt.hasAUOutputFault)
        r.rt.gate.close(); r.rt.setAURenderBlock(nil)
    }

    @MainActor @Test func repeatedParkAndResumeOnlyResetAfterActualGaps() {
        let r = Rig(), e = Echo()
        r.rt.installWetResetHandler()
        r.rt.setAURenderBlock(e.block(), owner: e)
        r.rt.gate.open(); r.run(32)
        for _ in 0..<100 {
            r.rt.isBypassed = true; r.run(2); r.rt.isBypassed = false; r.run(10)
            r.rt.finishParkedReset()
            r.rt.isBypassed = true; r.run(12); r.rt.finishParkedReset()
            r.run(20); r.rt.finishParkedReset()
            r.rt.isBypassed = false; r.run(12)
        }
        let resets = e.resets.load(ordering: .acquiring)
        #expect(resets == 100)
    }

    @MainActor @Test func stopSettlesResetBeforeNewSession() {
        let r = Rig(), old = Echo(), new = Echo()
        let p = AudioPipelineCoordinator(renderEngine: r.rt, hardware: RenderLifetimeTests.FakeHAL())
        r.rt.setAURenderBlock(old.block(), owner: old); r.rt.gate.open(); r.run(32)
        p.isBypassed = true; r.run(16)
        let session = r.rt.gate.session
        #expect(p.stop())
        #expect(session != r.rt.gate.session)
        r.rt.setAURenderBlock(new.block(), owner: new)
        r.rt.finishParkedReset()
        let oldCount = old.resets.load(ordering: .acquiring)
        let newCount = new.resets.load(ordering: .acquiring)
        #expect(oldCount == 1 && newCount == 0)
    }

    @MainActor @Test func sameUnitReattachmentMustNotCancelItsPendingReset() {
        let r = Rig(), a = Echo()
        r.rt.installWetResetHandler()
        r.rt.setAURenderBlock(a.block(), owner: a); r.rt.gate.open(); r.run(24)
        r.rt.isBypassed = true; r.run(12)
        r.rt.gate.close(); r.rt.setAURenderBlock(a.block(), owner: a); r.rt.gate.open()
        r.rt.finishParkedReset(); r.rt.finishParkedReset()
        let count = a.resets.load(ordering: .acquiring)
        #expect(count == 1)
    }

    @MainActor @Test func queuedResetCannotTouchReplacement() {
        let r = Rig(), a = Echo(), b = Echo()
        r.rt.installWetResetHandler()
        r.rt.setAURenderBlock(a.block(), owner: a); r.rt.gate.open(); r.run(24)
        r.rt.isBypassed = true; r.run(12)
        r.rt.gate.close(); r.rt.setAURenderBlock(b.block(), owner: b); r.rt.gate.open()
        r.rt.finishParkedReset(); r.rt.isBypassed = false; r.run(16)
        let resets = b.resets.load(ordering: .acquiring), calls = b.calls.load(ordering: .acquiring)
        #expect(resets == 0 && calls > 0)
    }

    @MainActor @Test func discreteSpatialMixerClearsOldLFEAndRecovers() throws {
        let r = Rig(atmos: true)
        let mixer = try Discrete71HRTFEngine(sampleRate: 96000)
        r.rt.installWetResetHandler()
        r.rt.setDiscreteAtmosMode(active: true, builtInEngine: mixer)
        r.rt.gate.open(); r.run(40)
        for i in 0..<512 { r.x[16*i+3] = 0.2; r.x[16*i+4] = 0.1 }
        let first = r.run(20)
        #expect(first > 0.001 && !mixer.usingBedFallback)
        r.rt.isBypassed = true; r.run(24)
        r.x.update(repeating: 0, count: 512*16)
        // The final Atmos limiter must still deliver the last 191 Dry samples.
        let finalDry = r.run()
        #expect(finalDry > 0.01)
        r.rt.finishParkedReset(); r.rt.isBypassed = false
        let replay = r.run(48)
        #expect(replay < 1e-6)
        r.x[4] = 0.25
        let recovered = r.run(8)
        #expect(recovered > 0.001 && !mixer.usingBedFallback)
    }

    @Test func resetSurroundIsAsCleanAsFresh() throws {
        let e = try SurroundHRTFEngine(sampleRate: 96000)
        var l = [Float](repeating: 0, count: 512), r = l, x = l, z = l
        func render() -> Float {
            l = z; r = z
            e.renderAndAdd(inLeft: x, inRight: z, frames: 512, targetActive: true, enableSide: true,
                           wideEnvelopment: true, destLeft: &l, destRight: &r, measureBuses: true)
            let m = e.lastBusRMS
            return max(m.0,m.1,m.2,m.3,l.map(abs).max()!,r.map(abs).max()!)
        }
        for _ in 0..<20 { _ = render() }
        x[511] = 0.5; _ = render(); e.resetState(); x = z
        let residual = (0..<16).map { _ in render() }.max()!
        #expect(residual < 1e-7)
        x[0] = 0.25; _ = render(); x[0] = 0
        let recovered = (0..<12).map { _ in render() }.max()!
        #expect(recovered > 1e-5)
    }
}
