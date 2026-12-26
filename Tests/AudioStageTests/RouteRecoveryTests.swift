import Foundation
import Testing
@testable import AudioStage

@MainActor @Suite("Default-output ownership") struct RouteRecoveryTests {
    final class FakeOutput: DefaultOutputAccess {
        var uid = "dac"
        var writes: [String] = []
        var unavailable = Set<String>()
        var deferWrite = false
        private(set) var pending: String?
        func settle() throws {
            uid = try #require(pending)
            pending = nil
        }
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
            if deferWrite { pending = to } else { uid = to }
        }
    }

    @Test func restartRestoresOnlyOriginalDevice() throws {
        try IsolatedFixture.withDirectory { root in
            let url = root.appendingPathComponent("route.json")
            let hal = FakeOutput()
            try RouteRecoveryStore(url: url, output: hal).activate(physical: "dac", virtual: "bh")
            hal.unavailable.insert("dac")
            let relaunched = RouteRecoveryStore(url: url, output: hal)
            #expect(!relaunched.restore())
            #expect(hal.writes == ["bh"])
            hal.unavailable.removeAll()
            hal.deferWrite = true
            #expect(!relaunched.restore())
            #expect(relaunched.restoreOutcome() == .pending)
            #expect(hal.writes == ["bh", "dac"] && hal.uid == "bh")
            try hal.settle()
            #expect(relaunched.restore())
            #expect(hal.writes == ["bh", "dac"])
            #expect(hal.uid == "dac")
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }
    @Test func ownershipNeverInferredFromBlackHoleAlone() throws {
        try IsolatedFixture.withDirectory { root in
            let url = root.appendingPathComponent("route.json")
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
    }
    @Test func failedClaimIsNotProofOfOwnership() throws {
        try IsolatedFixture.withDirectory { root in
            let url = root.appendingPathComponent("route.json")
            let hal = FakeOutput()
            let store = RouteRecoveryStore(url: url, output: hal)
            hal.userSwitchedDuringWrite = true
            #expect(throws: (any Error).self) { try store.activate(physical: "dac", virtual: "bh") }
            hal.userSwitchedDuringWrite = false
            _ = store.restore()
            #expect(hal.writes.isEmpty && hal.uid == "bh")
        }
    }
    @Test func failedReadbackDoesNotCommit() throws {
        try IsolatedFixture.withDirectory { root in
            let url = root.appendingPathComponent("route.json")
            let hal = FakeOutput()
            let store = RouteRecoveryStore(url: url, output: hal)
            hal.unavailable.insert("bh")
            #expect(throws: (any Error).self) { try store.activate(physical: "dac", virtual: "bh") }
            #expect(store.restore() && hal.writes.isEmpty)
            hal.unavailable.removeAll()
            hal.deferWrite = true
            #expect(throws: (any Error).self) { try store.activate(physical: "dac", virtual: "bh") }
            #expect(store.restoreOutcome() == .pending)
            #expect(hal.uid == "dac" && hal.writes == ["bh"])
            try hal.settle()
            hal.deferWrite = false
            hal.readError = true
            #expect(!store.restore())
            hal.readError = false
            #expect(store.restore())
            #expect(hal.uid == "dac")
        }
    }
}
