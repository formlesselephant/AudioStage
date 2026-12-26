import Foundation
import Testing
@testable import AudioStage

@MainActor
struct AUStateOwnershipTests {
    private final class Memory: AUStateStorage {
        var result: StoreRead<[String: Any]> = .missing
        var writable = true
        var reads: [String?] = []
        var attempts: [String?] = []
        var levels: [Int?] = []

        func readState(forPluginID pluginID: String, deviceUID: String?) -> StoreRead<[String: Any]> {
            reads.append(deviceUID)
            return result
        }

        func saveState(_ fullState: [String: Any], forPluginID pluginID: String, deviceUID: String?) -> Bool {
            attempts.append(deviceUID)
            levels.append(fullState["level"] as? Int)
            return writable
        }
    }

    @Test func unassignedOriginalBlocksFactoryAndWriteback() {
        let store = Memory()
        store.result = .unresolved
        let host = AUStateOwnership(store: store)
        host.setDeviceUID("A")
        var applied = false
        let restored = host.restore(pluginID: "P", factory: ["level": 0]) { _ in applied = true }
        #expect(!restored)
        #expect(!applied)
        #expect(!host.save(["level": 0], pluginID: "P", revision: host.revision))
        #expect(store.attempts.isEmpty)
        #expect(host.issue == .unresolved)
        #expect(!host.hasUnsavedState)
        host.invalidate() // Explicit None can release a blocked read without saving.
        #expect(host.issue == nil)
    }

    @Test func unknownDeviceNeverUsesGlobalStorage() {
        let store = Memory()
        let host = AUStateOwnership(store: store)
        for uid in [nil, "", " \n"] {
            host.setDeviceUID(uid)
            let restored = host.restore(pluginID: "P", factory: [:]) { _ in Issue.record("Unexpected restore") }
            #expect(!restored)
            #expect(host.issue == .unknownDevice)
            #expect(!host.save([:], pluginID: "P", revision: host.revision))
        }
        #expect(store.reads.isEmpty)
        #expect(store.attempts.isEmpty)
    }

    @Test func failedReadsRemainBlockedUntilSuccessfulReread() {
        let store = Memory()
        let host = AUStateOwnership(store: store)
        var events: [String?] = []
        host.onStateError = { events.append($0) }
        host.setDeviceUID("A")
        var applied: [Int] = []
        func restore() -> Bool {
            host.restore(pluginID: "P", factory: ["level": 0]) { applied.append($0["level"] as? Int ?? -1) }
        }
        store.result = .value(["level": 9])
        #expect(restore())
        host.setDeviceUID("B")
        store.result = .invalid
        #expect(!restore())
        #expect(host.issue == .invalid)
        store.result = .failed
        #expect(!restore())
        #expect(!restore())
        #expect(host.issue == .failed)
        #expect(!host.hasUnsavedState)
        #expect(!host.save(["level": 9], pluginID: "P", revision: host.revision))
        #expect(store.attempts.isEmpty)
        store.result = .value(["level": 3])
        #expect(restore())
        #expect(restore())
        #expect(applied == [9, 3])
        #expect(store.reads == ["A", "B", "B", "B", "B"])
        #expect(events == [AUStateIssue.invalid.rawValue, AUStateIssue.failed.rawValue, nil])
        #expect(host.save(["level": 4], pluginID: "P", revision: host.revision))
        #expect(store.attempts == ["B"])
    }

    @Test func factorySnapshotDoesNotShareMutablePluginData() throws {
        let payload = NSMutableData(data: Data([0]))
        let factory = try #require(AUStateOwnership.factorySnapshot(["payload": payload]))
        payload.setData(Data([9]))
        #expect(factory["payload"] as? Data == Data([0]))
        #expect(AUStateOwnership.factorySnapshot(["bad": NSNull()]) == nil)
    }

    @Test func missingRequiresCleanStateAndRejectsOldCallbacks() {
        let store = Memory()
        let host = AUStateOwnership(store: store)
        var level = -1
        func restore(_ factory: [String: Any]?) -> Bool {
            host.restore(pluginID: "P", factory: factory) { level = $0["level"] as? Int ?? -1 }
        }
        host.setDeviceUID("A")
        store.result = .value(["level": 9])
        #expect(restore(nil))
        #expect(level == 9)
        let a = host.revision
        host.setDeviceUID("B")
        store.result = .missing
        #expect(!restore(nil))
        #expect(host.issue == .noDefault)
        #expect(!host.save(["level": level], pluginID: "P", revision: host.revision))
        #expect(restore(["level": 0]))
        #expect(level == 0)
        #expect(!host.save(["level": 9], pluginID: "P", revision: a))
        let b = host.revision
        host.invalidate() // Replacement instance, same descriptor and UID.
        #expect(restore(["level": 2]))
        #expect(!host.save(["level": 0], pluginID: "P", revision: b))
        #expect(!host.save(["level": 0], pluginID: "Q", revision: host.revision))
        #expect(host.save(["level": level], pluginID: "P", revision: host.revision))
        #expect(store.attempts == ["B"])
        #expect(store.levels == [2])
    }

    @Test func failedOwnedWriteRetainsDeviceAndReportsRetryOnce() {
        let store = Memory()
        let host = AUStateOwnership(store: store)
        var events: [String?] = []
        host.onStateError = { events.append($0) }
        host.setDeviceUID("A")
        let restored = host.restore(pluginID: "P", factory: [:]) { _ in }
        #expect(restored)
        let revision = host.revision
        store.writable = false
        #expect(!host.save(["level": 7], pluginID: "P", revision: revision))
        #expect(host.hasUnsavedState)
        #expect(!host.setDeviceUID("B"))
        #expect(!host.setDeviceUID(nil))
        #expect(host.deviceUID == "A")
        #expect(!host.save(nil, pluginID: "P", revision: revision))
        #expect(host.hasUnsavedState)
        store.writable = true
        #expect(host.save(["level": 8], pluginID: "P", revision: revision))
        #expect(!host.hasUnsavedState)
        #expect(host.setDeviceUID("B"))
        #expect(store.attempts == ["A", "A"])
        #expect(store.levels == [7, 8])
        #expect(events == [AUStateIssue.saveFailed.rawValue, nil])
    }
}
