import AppKit
import CryptoKit
import Testing
@testable import AudioStage

func movingFixtures(_ paths: [String]) -> Bool {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".build")
    return paths.allSatisfy { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
}

// PCM hashes measured against 556ad52 with the same callback sequence.
struct MovingBaselineTests {
    @Test(.enabled(if: movingFixtures(["rooms/Reference - Ideal.wav"]), "Requires local Reference Ideal"))
    func offPCM() throws {
        let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent(".build/rooms/Reference - Ideal.wav")
        let library=BRIRLibrary(directoryURL:url.deletingLastPathComponent())
        let preset=try #require(library.preset(forFilename:url.lastPathComponent))
        let ir=try library.loadAndPrepare(preset:preset,targetSampleRate:48000,roomTail:.full,autoLevel:true,usage:.music)
        let frozen = [
            "7568ddf41bbab3691029f24dd383801fa5bd0280c7ac929c5cd4c35f89953f88",
            "8d513afd2447ce3788ec5f6d8c60508de2a0fbbdf811c24c7bddee7c5a6bb986",
            "f126d9eb3b4efcbf8c25ad94620a8c69f7488a700c43b9ebeb5c2fc0926dcc5d",
            "b100c002dca9b67af0b0208b2ba386d5341f1e49310d9ed5fbc45c009163c5d0",
            "684b150a15d4243c913fafeb2189f7e538d0843a8af4c838d04e34bd8375f725"
        ]
        for mode in 0...4 {
            let rig=BypassHistoryTests.Rig(atmos:mode==4,rate:48000), rt=rig.rt
            rt.spatialMode = [SpatialMode.off,.nearfield,.surround714,.surround714,.nearfield][mode]
            rt.surroundSound = mode==3 ? .spacious : .focused
            let room=try #require(MIMOConvolverEngine(prepared:ir))
            if mode==4 { rt.setAtmosBRIREngine(room) } else { rt.setMusicBRIREngine(room) }
            rt.configureSchedule(fixedFrames:512)
            rt.gate.open()
            var digest=SHA256()
            for b in 0..<64 {
                for i in 0..<(512*rig.channels) { rig.x[i]=0.035*sinf(Float(i+17*b)*0.037) }
                rig.run();digest.update(bufferPointer:UnsafeRawBufferPointer(start:rig.y,count:4096))
            }
            let result=digest.finalize().map { String(format:"%02x",$0) }.joined()
            #expect(result == frozen[mode])
            #expect(rt.readTelemetrySnapshot().schedulingDelayFrames == [0,0,448,448,0][mode])
            #expect(rt.movingSlot.current == nil)
        }
    }
}
