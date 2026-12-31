import Foundation
import Testing
@testable import AudioStage

struct MovingCalibrationTests {
    private let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private var resource: URL { root.appendingPathComponent("Resources/MovableDSP/Ideal.f32") }
    private var rooms: URL { root.appendingPathComponent(".build/rooms") }

    @Test func identityAndCalibration() throws {
        let data = try #require(MovingRoom.load(resource))
        let file = root.appendingPathComponent(".build/reference-app/centre.f32")
        #expect(MovingRoom.load(root.appendingPathComponent("absent")) == nil)
        #expect(MovingRoom.load(root.appendingPathComponent("Resources/MovableDSP/NOTICE.txt")) == nil)
        guard FileManager.default.fileExists(atPath:file.path) else { return }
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

    @Test func routesAndSwitches() throws {
        let head = try #require(MovingRoom.load(resource))
        func room(_ eligible:Bool) throws -> MIMOConvolverEngine {
            let preset = BRIRPreset(filename:"fixture.wav",displayName:"Fixture",url:resource,channelCount:22,format:.atmos714_22ch,sourceSampleRate:48000,durationSeconds:1)
            var ir = [[Float]](repeating:[Float](repeating:0,count:1024),count:22)
            for i in 0..<22 { ir[i][20]=0.08 }
            return try #require(MIMOConvolverEngine(prepared:PreparedBRIR(preset:preset,sampleRate:48000,roomTail:.full,autoLevelApplied:false,appliedAutoGainDB:0,directPeakDelaySamples:20,format:.atmos714_22ch,speakerIRs:ir,activeSpeakers:Array(repeating:true,count:11),maxIRLength:1024,movingGain:eligible ? 1 : nil)))
        }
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
            var last=rig.y[1022], jump:Float=0
            func advance(_ count:Int) {
                for _ in 0..<count {
                    rig.run()
                    for i in 0..<512 { let sample=rig.y[2*i];jump=max(jump,abs(sample-last));last=sample }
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
            print("SWITCH",channels,jump);#expect(jump.isFinite && jump<0.05)
        }
    }
}
