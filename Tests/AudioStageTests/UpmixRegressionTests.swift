import Foundation
import Testing
import CryptoKit
@testable import AudioStage

struct UpmixRegressionTests {
    // Captured from c31c817 on the same toolchain, including startup and limiter.
    @Test func baselinePCM() throws {
        for mode in 0...3 {
            let rig = BypassHistoryTests.Rig(atmos: mode == 3, rate: 48000)
            rig.rt.spatialMode = mode == 0 ? .off : .nearfield
            rig.rt.isCenterFocusEnabled = mode == 2
            let room = try offlineImpulse(rate: 48000, delay: 47)
            if mode == 3 { rig.rt.setAtmosBRIREngine(room) } else { rig.rt.setMusicBRIREngine(room) }
            rig.rt.gate.open()
            var state: UInt32 = 19
            var digest = SHA256()
            for _ in 0..<32 {
                for i in 0..<(512 * rig.channels) {
                    state = state &* 1664525 &+ 1013904223
                    rig.x[i] = Float(Int32(bitPattern: state)) * 0x1p-36
                }
                rig.run()
                digest.update(data: Data(bytes: rig.y, count: 4096))
            }
            let hashes = [
                "89d4be15598fa7663e5c5b55ccbeb8bce676a1d830743517e2dac24bb4a942b5",
                "486109222e2d3aa29737fa46669c5d4e5212f5d410fb4ae7c8e75223bd0dd501",
                "486109222e2d3aa29737fa46669c5d4e5212f5d410fb4ae7c8e75223bd0dd501",
                "9f50639189184e806461556d20ff88a98fd27c87d2746431bb9df93ac49aeb36"
            ]
            let actual = digest.finalize().map { String(format: "%02x", $0) }.joined()
            #expect(actual == hashes[mode])
        }
    }
}
