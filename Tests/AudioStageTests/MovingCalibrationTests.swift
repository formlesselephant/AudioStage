import Foundation
import Synchronization
import Testing
@testable import AudioStage

struct MovingCalibrationTests {
    private let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private var resource: URL { root.appendingPathComponent("Resources/MovableDSP/Ideal.f32") }
    private var rooms: URL { root.appendingPathComponent(".build/rooms") }

    @Test(.enabled(if: movingFixtures(["reference-app/centre.f32", "rooms/Reference - Ideal.wav", "rooms/Studio - Ideal.wav", "rooms/Cinema - Ideal.wav"]), "Requires local centre and three Ideal rooms"))
    func identityAndCalibration() throws {
        let data = try #require(MovingRoom.load(resource))
        let file = root.appendingPathComponent(".build/reference-app/centre.f32")
        #expect(MovingRoom.load(root.appendingPathComponent("absent")) == nil)
        #expect(MovingRoom.load(root.appendingPathComponent("Resources/MovableDSP/NOTICE.txt")) == nil)
        let expected = try Data(contentsOf:file).withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
        let offset=(891+29)*3+2800
        let error = (0..<1400).map { abs(data[offset+$0] - expected[$0/2+($0%2)*700]) }.max()!
        print("CENTER maximum",error)
        #expect(error < 1e-6)
        let lib=BRIRLibrary(directoryURL:rooms)
        for (name,gain) in [("Reference",MovingRoom.reference),("Studio",0.8652710606279097),("Cinema",0.8082955733694545)] {
            let preset = try #require(lib.preset(forFilename:"\(name) - Ideal.wav"))
            for auto in [false,true] {
                let prepared = try lib.loadAndPrepare(preset:preset,targetSampleRate:48000,roomTail:.full,autoLevel:auto,usage:.atmos)
                let factor = try #require(prepared.movingGain)
                let expected = Float(gain / MovingRoom.reference) * powf(10,prepared.appliedAutoGainDB/20)
                #expect(abs(factor-expected)<1e-6)
                print("IDEAL",name,auto,factor)
            }
        }
        try IsolatedFixture.withDirectory { dir in
            let copy = dir.appendingPathComponent("not-ideal.wav")
            var bytes = try Data(contentsOf:rooms.appendingPathComponent("Reference - Ideal.wav"))
            try bytes.write(to:copy); #expect(MovingRoom.gain(copy) == 1)
            bytes[bytes.count-1] ^= 1;try bytes.write(to:copy); #expect(MovingRoom.gain(copy) == nil)
        }
    }

    @Test func monitorHandedness() throws {
        let head = try #require(MovingRoom.load(resource))
        for side in [0,1] {
            let path = try #require(MovingPath(rate:48000,head:head))
            for i in 0..<512 {
                let tone = 0.1*sinf(Float(i%16) * .pi/8)
                path.input[11*i+side]=tone;path.input[11*i+2]=tone
            }
            for _ in 0..<48 { path.prepare(512,graph:0,enabled:true,monitor:true,cold:true) }
            var rms=[Float](repeating:0,count:12)
            let loud=try #require(path.read(&rms).max { $0.rms < $1.rms })
            #expect(loud.rms > 0.03 && (side==0 ? loud.azimuth < 0 : loud.azimuth > 0))
        }
    }

    private func room(_ eligible: Bool, _ rate: Double = 48000) throws -> MIMOConvolverEngine {
            let preset = BRIRPreset(filename:"fixture.wav",displayName:"Fixture",url:resource,channelCount:22,format:.atmos714_22ch,sourceSampleRate:48000,durationSeconds:1)
            var ir = [[Float]](repeating:[Float](repeating:0,count:1024),count:22)
            for i in 0..<22 { ir[i][20]=0.08 }
            return try #require(MIMOConvolverEngine(prepared:PreparedBRIR(preset:preset,sampleRate:rate,roomTail:.full,autoLevelApplied:false,appliedAutoGainDB:0,directPeakDelaySamples:20,format:.atmos714_22ch,speakerIRs:ir,activeSpeakers:Array(repeating:true,count:11),maxIRLength:1024,movingGain:eligible ? 1 : nil)))
        }

    @Test @MainActor func unsupportedClockAndShortBypass() async throws {
        let url = resource
        func start(_ rate: Double) throws -> (BypassHistoryTests.Rig, AudioPipelineCoordinator) {
            let rig = BypassHistoryTests.Rig(rate: 48000)
            let p = AudioPipelineCoordinator(renderEngine: rig.rt, hardware: RenderLifetimeTests.FakeHAL())
            p.loadMovingHead = { MovingRoom.load(url) }
            p.setMusicBRIREngineWhileStopped(try room(true, rate))
            p.setSpatialMode(.surround714)
            let device = OutputDeviceInfo(id: 101, uid: "offline", name: "mock", sampleRate: rate, availableSampleRates: [])
            #expect(p.start(mode: .running(.allSystem(excludedProcessIDs: [])), explicitOutputDevice: device) == .running(device))
            p.movingSpeakers = true
            return (rig, p)
        }
        // The row must not offer what cannot run at this clock.
        let (odd, idle) = try start(32000)
        #expect(!idle.musicIdeal && odd.rt.movingSlot.current == nil && idle.movingSpeakers)
        #expect(idle.stop())
        // Leaving a Bypass that had only just parked must still let the instances go.
        for blocks in 4...6 {
            let (rig, p) = try start(48000)
            for _ in 0..<500 where rig.rt.movingSlot.current == nil { try await Task.sleep(for: .milliseconds(2)) }
            try #require(rig.rt.movingSlot.current != nil)
            rig.run(30); p.isBypassed = true; rig.run(blocks); p.isBypassed = false
            p.setSpatialMode(.off); rig.run(30); p.movingSpeakers = false
            for _ in 0..<200 where rig.rt.movingSlot.current != nil { rig.run(); try await Task.sleep(for: .milliseconds(2)) }
            #expect(rig.rt.movingSlot.current == nil)
            #expect(p.stop())
        }
    }

    @Test @MainActor func demandAndRetirement() async throws {
        let rig = BypassHistoryTests.Rig(rate: 48000), rt = rig.rt
        let hal = RenderLifetimeTests.FakeHAL()
        let pipeline = AudioPipelineCoordinator(renderEngine: rt, hardware: hal)
        let device = OutputDeviceInfo(id:101, uid:"offline", name:"mock", sampleRate:48000, availableSampleRates:[])
        let loads = Counter(), url = resource
        pipeline.loadMovingHead = {
            #expect(!Thread.isMainThread)
            loads.count.wrappingAdd(1, ordering: .relaxed)
            return MovingRoom.load(url)
        }
        func start() {
            #expect(pipeline.start(mode:.running(.allSystem(excludedProcessIDs:[])),explicitOutputDevice:device) == .running(device))
        }
        pipeline.setMusicBRIREngineWhileStopped(try room(false))
        pipeline.movingSpeakers=true; start()
        #expect(rt.movingSlot.current == nil && !pipeline.musicIdeal)
        #expect(pipeline.stop())
        pipeline.movingSpeakers=false
        pipeline.setMusicBRIREngineWhileStopped(try room(true)); start()
        #expect(rt.movingSlot.current == nil && pipeline.musicIdeal)
        #expect(loads.count.load(ordering:.relaxed)==0)
        pipeline.setSpatialMode(.surround714)
        pipeline.movingSpeakers=true
        for _ in 0..<500 where rt.movingSlot.current == nil { try await Task.sleep(for:.milliseconds(2)) }
        weak var active = rt.movingSlot.current
        try #require(active != nil)
        rig.run(15)
        #expect(loads.count.load(ordering:.relaxed)==1)
        #expect(active?.music.running == true)
        pipeline.movingSpeakers=false
        rig.run(1);#expect(rt.movingSlot.current != nil)
        pipeline.movingSpeakers=true;rig.run(8)
        #expect(rt.movingSlot.current === active)
        pipeline.movingSpeakers=false;rig.run(10)
        for _ in 0..<500 where rt.movingSlot.current != nil { try await Task.sleep(for:.milliseconds(2)) }
        #expect(rt.movingSlot.current == nil && active == nil)
        // Removing the last Ideal room while bypassed must not need another
        // audible callback to release the idle bank. No preference reset.
        pipeline.isBypassed = true;rig.run(16)
        pipeline.movingSpeakers = true
        for _ in 0..<500 where rt.movingSlot.current == nil { try await Task.sleep(for:.milliseconds(2)) }
        weak var second = rt.movingSlot.current
        try #require(second != nil)
        await pipeline.setMusicBRIREngineSmooth(try room(false))
        for _ in 0..<500 where second != nil { try await Task.sleep(for:.milliseconds(2)) }
        #expect(second == nil && !pipeline.musicIdeal && pipeline.movingSpeakers)
        #expect(pipeline.stop())
        // A failed resource check is only performed on demand and hides the row.
        pipeline.loadMovingHead = { nil }
        pipeline.setMusicBRIREngineWhileStopped(try room(true));start()
        for _ in 0..<500 where pipeline.musicIdeal { try await Task.sleep(for:.milliseconds(2)) }
        #expect(!pipeline.musicIdeal && rt.movingSlot.current == nil)
        #expect(pipeline.stop())
        #expect(AudioPipelineCoordinator.roomFadePolls(movingFrames:1280,rate:48000) == 24)
        #expect(AudioPipelineCoordinator.roomFadePolls(movingFrames:0,rate:48000) == 18)
        #expect(AudioPipelineCoordinator.roomFadePolls(movingFrames:5120,rate:176400) == 24)
    }
    private final class Counter: Sendable { let count = Atomic<Int>(0) }

    @Test func bypassStartupAndRouting() throws {
        let head = try #require(MovingRoom.load(resource))
        for mc in [false,true] {
            let rig=BypassHistoryTests.Rig(atmos:mc,rate:48000), rt=rig.rt
            rt.isBypassed=true;rt.setSampleRate(48000);rt.spatialMode = .surround714
            rt.setMusicBRIREngine(try room(true));rt.setAtmosBRIREngine(try room(true))
            rt.configureSchedule(fixedFrames:512);rt.configureMoving(head);rt.movingSpeakers=true
            rt.gate.open()
            for i in 0..<512 { rig.x[i*rig.channels] = 0.015*sinf(Float(i)*Float.pi/32) }
            rig.run(16);rt.isBypassed=false
            var minRMS = Float.infinity, jump:Float=0, last=rig.y[1022]
            for _ in 0..<16 {
                rig.run()
                for offset in stride(from:0,to:512,by:64) {
                    var e:Float=0
                    for i in offset..<(offset+64) {
                        let v=rig.y[i*2];e+=v*v;jump=max(jump,abs(v-last));last=v
                    }
                    minRMS=min(minRMS,sqrt(e/64))
                }
            }
            print("BYPASS EXIT",mc,minRMS,jump)
            #expect(minRMS > 0.00035 && jump < 0.003)
            if mc {
                rt.isAtmosTrackHintActive=false
                let bank=try #require(rt.movingSlot.current)
                for _ in 0..<180 { rig.run();if bank.atmosRoute.compensating { break } }
                #expect(bank.atmosRoute.compensating)
                rig.run(4);rt.movingSpeakers=false;rig.run(2)
                #expect(bank.atmosRoute.compensating)
                rig.run(10);#expect(!bank.atmosRoute.compensating && !bank.musicRoute.compensating)
            }
        }
    }

    @Test(.enabled(if: movingFixtures(["rooms/Reference - Ideal.wav"]), "Requires local Reference Ideal"))
    func stereoDelayEnvelope() throws {
        let lib = BRIRLibrary(directoryURL: rooms)
        let preset = try #require(lib.preset(forFilename:"Reference - Ideal.wav"))
        let prepared = try lib.loadAndPrepare(preset:preset,targetSampleRate:48000,roomTail:.full,autoLevel:true,usage:.atmos)
        let head = try #require(MovingRoom.load(resource))
        // Reproduce the review tone and distinguish the delayed copy of the
        // original layout fade from a genuinely missing beginning of a block.
        for bypass in [false,true] { for hz in [200.0,206.25,1000.0] {
            func render(_ enabled: Bool) throws -> [Float] {
                let rig = BypassHistoryTests.Rig(rate:48000), rt = rig.rt
                rt.spatialMode = bypass ? .surround714 : .off
                rt.setMusicBRIREngine(try #require(MIMOConvolverEngine(prepared:prepared)))
                rt.configureSchedule(fixedFrames:512)
                if enabled { rt.configureMoving(head);rt.movingSpeakers=true }
                rt.gate.open()
                var pcm = [Float]()
                for b in -96..<28 {
                    if b == -48 && bypass { rt.isBypassed = true }
                    if b == 0 { rt.isBypassed=false;rt.spatialMode = .surround714 }
                    for i in 0..<512 {
                        let v = Float(sin(2 * Double.pi * hz * Double(b*512+i)/48000))*0.03
                        rig.x[2*i]=v;rig.x[2*i+1]=v*0.8
                    }
                    rig.run()
                    if b >= 0 { pcm.append(contentsOf:UnsafeBufferPointer(start:rig.y,count:1024)) }
                }
                return pcm
            }
            let off = try render(false), on = try render(true)
            #expect(on.prefix(2*1280).elementsEqual(off.prefix(2*1280)))
            func levels(_ x:[Float]) -> (Float,Int) {
                let rms = stride(from:0,through:x.count-480,by:96).map { i in
                    sqrt(x[i..<(i+480)].reduce(Float.zero) { $0+$1*$1 }/480)
                }
                let settled = rms.suffix(60).reduce(0,+)/60
                var longest=0, current=0
                for v in rms { current = v < settled*0.7 ? current+1 : 0;longest=max(longest,current) }
                return (rms.min()!/settled,longest)
            }
            let a=levels(off), b=levels(on)
            print("STEREO DIP bypass,Hz,off/on (min ratio, longest ms below 70% of steady RMS)",bypass,hz,a,b)
            #expect(b.0 > 0.1 && b.1 <= a.1+30)
        } }
    }

    @Test func routesAndSwitches() throws {
        let head = try #require(MovingRoom.load(resource))
        for channels in [2,6,8,12] {
            let mc=channels>2
            let rig=BypassHistoryTests.Rig(atmos:mc,rate:48000),rt=rig.rt
            rt.configureMoving(head);rt.spatialMode = .surround714
            rt.setMusicBRIREngine(try room(!mc));rt.setAtmosBRIREngine(try room(mc))
            rt.configureSchedule(fixedFrames:512);rt.isTelemetryEnabled=true;rt.gate.open()
            for i in 0..<512 { for c in 0..<channels { rig.x[i*rig.channels+c]=0.015*sinf(Float(i)*Float.pi/32) } }
            let path = try #require(mc ? rt.movingAtmos : rt.movingMusic)
            let idle = try #require(mc ? rt.movingMusic : rt.movingAtmos)
            let base=rt.readTelemetrySnapshot().schedulingDelayFrames
            rig.run(12);#expect(path.calls == 0)
            var last=rig.y[1022], jump:Float=0, quietest=Float.infinity
            func advance(_ count:Int) {
                for _ in 0..<count {
                    rig.run()
                    var power: Float = 0
                    for i in 0..<512 {
                        let sample=rig.y[2*i];jump=max(jump,abs(sample-last));last=sample
                        power += sample*sample
                        if i%64==63 { quietest=min(quietest,sqrt(power/64));power=0 }
                    }
                }
            }
            rt.movingSpeakers=true;advance(22)
            #expect(path.calls==22 && idle.calls==0)
            let t=rt.readTelemetrySnapshot();#expect(t.movableSpeakersActive && t.moving.count==29)
            #expect(t.schedulingDelayFrames==base+1280)
            if mc {
                rt.movingAtmosAllowed=false;advance(8);#expect(!path.running)
                rt.movingAtmosAllowed=true;advance(12)
            } else {
                rt.surroundSound = .spacious;advance(12)
                for mode in [SpatialMode.nearfield,.off,.surround714] {
                    rt.spatialMode=mode;advance(18);#expect(path.running == mode.isSurround)
                }
            }
            for eligible in [true,false,true] {
                let next=try room(eligible),count=path.calls
                if mc { rt.beginAtmosBRIRCrossfade(to:next) } else { rt.beginMusicBRIRCrossfade(to:next) }
                advance(14);#expect(path.calls-count<=14)
                if mc { rt.commitAtmosBRIRCrossfade(to:next) } else { rt.commitMusicBRIRCrossfade(to:next) }
                _=rt.collectRetiredEngines();advance(6);#expect(path.running==eligible)
            }
            if mc {
                // Same discrete tap, but the music room is not Ideal. Let the real release hold expire.
                rt.isAtmosTrackHintActive=false
                for i in 0..<512 { for c in 2..<channels { rig.x[i*rig.channels+c]=0 } }
                advance(170);#expect(!rt.isLiveMultichannelDetected && !path.running && idle.calls==0)
                rt.isAtmosTrackHintActive=true;advance(24);#expect(path.running && idle.calls==0)
            }
            rt.isBypassed=true;advance(12);#expect(!path.running)
            rt.isBypassed=false;advance(18);#expect(path.running)
            rt.movingSpeakers=false;advance(12);#expect(!path.running && idle.calls==0)
            #expect(rt.readTelemetrySnapshot().schedulingDelayFrames==base)
            print("SWITCH",channels,jump,quietest)
            #expect(jump.isFinite && jump < 0.003 && quietest > 0.0003)
        }
    }
}
