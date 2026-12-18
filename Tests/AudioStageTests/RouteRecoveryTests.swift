import Foundation
import Testing
@testable import AudioStage

@MainActor @Suite("Default-output ownership") struct RouteRecoveryTests {
    final class FakeOutput: DefaultOutputAccess {
        var uid = "dac"
        var writes: [String] = []
        var unavailable = Set<String>()
        var ignoreWrite = false
        var readError = false
        var userSwitchedDuringWrite = false
        func current() throws -> String {
            guard !readError else { throw CocoaError(.fileReadUnknown) }
            return uid
        }
        func change(from: String, to: String) throws {
            if userSwitchedDuringWrite { uid = to }
            guard from == uid, !unavailable.contains(to) else { throw CocoaError(.fileNoSuchFile) }
            writes.append(to)
            if !ignoreWrite { uid = to }
        }
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("route.json")
    func cleanup() { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    @Test func restartRestoresOnlyOriginalDevice() throws {
        defer { cleanup() }
        let hal = FakeOutput()
        try RouteRecoveryStore(url: url, output: hal).activate(physical: "dac", virtual: "bh")
        hal.unavailable.insert("dac")
        let relaunched = RouteRecoveryStore(url: url, output: hal)
        #expect(!relaunched.restore())
        #expect(hal.writes == ["bh"])
        hal.unavailable.removeAll()
        hal.ignoreWrite = true
        #expect(!relaunched.restore())
        hal.ignoreWrite = false
        #expect(relaunched.restore())
        #expect(hal.uid == "dac")
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
    @Test func ownershipNeverInferredFromBlackHoleAlone() throws {
        defer { cleanup() }
        let hal = FakeOutput()
        let store = RouteRecoveryStore(url: url, output: hal)
        hal.uid = "bh"
        #expect(store.restore())
        #expect(throws: (any Error).self) { try store.activate(physical: "dac", virtual: "bh") }
        #expect(hal.writes.isEmpty)
        hal.uid = "dac"
        try store.activate(physical: "dac", virtual: "bh")
        try store.activate(physical: "dac", virtual: "bh")
        hal.uid = "user-choice"
        #expect(store.restore())
        #expect(hal.writes == ["bh"] && hal.uid == "user-choice")
    }
    @Test func failedClaimIsNotProofOfOwnership() throws {
        defer { cleanup() }
        let hal = FakeOutput()
        let store = RouteRecoveryStore(url: url, output: hal)
        hal.userSwitchedDuringWrite = true
        #expect(throws: (any Error).self) { try store.activate(physical: "dac", virtual: "bh") }
        hal.userSwitchedDuringWrite = false
        _ = store.restore()
        #expect(hal.writes.isEmpty && hal.uid == "bh")
    }
    @Test func failedReadbackDoesNotCommit() throws {
        defer { cleanup() }
        let hal = FakeOutput()
        let store = RouteRecoveryStore(url: url, output: hal)
        hal.ignoreWrite = true
        #expect(throws: (any Error).self) { try store.activate(physical: "dac", virtual: "bh") }
        #expect(store.restore())
        hal.ignoreWrite = false
        try store.activate(physical: "dac", virtual: "bh")
        hal.readError = true
        #expect(!store.restore())
        hal.readError = false
        #expect(store.restore())
        #expect(hal.uid == "dac")
    }
}
