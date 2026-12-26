import Foundation
import Testing
@testable import AudioStage

@MainActor @Suite struct RouteLeaseTests {
    private final class Output: DefaultOutputAccess {
        var uid = "P"
        var delay = false
        var reject = false
        var changedAtWrite = false
        var onRead: (() throws -> Void)?
        var failReadAfterAcceptance = false
        var unreadable = false
        var pending: String?
        var attempts: [String] = []
        var accepted: [String] = []
        var observations: [String] = []

        func current() throws -> String {
            guard !unreadable else { throw CocoaError(.fileReadUnknown) }
            try onRead?()
            observations.append(uid)
            return uid
        }

        func change(from: String, to: String) throws {
            if changedAtWrite { throw OutputChangeError.sourceChanged }
            attempts.append(to)
            guard uid == from, !reject else { throw CocoaError(.fileNoSuchFile) }
            accepted.append(to)
            unreadable = failReadAfterAcceptance
            if delay { pending = to } else { uid = to }
        }

        func deliver() throws {
            uid = try #require(pending)
            pending = nil
            delay = false
        }
    }

    private struct Entry: Decodable {
        let transaction: UUID
        let phase: String
    }

    private func entry(_ file: URL) throws -> Entry? {
        do { return try JSONDecoder().decode(Entry.self, from: Data(contentsOf: file)) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    private func isolated(_ body: (Output, URL) throws -> Void) throws {
        try IsolatedFixture.withDirectory { dir in
            try body(Output(), dir.appendingPathComponent("journal.json"))
        }
    }

    @Test func acceptedClaimOutlivesStalePhysicalReads() throws {
        try isolated { out, file in
            let store = RouteRecoveryStore(url: file, output: out)
            out.delay = true
            #expect(throws: (any Error).self) { try store.activate(physical: "P", virtual: "V") }
            let claim = try #require(try entry(file))
            try #require(claim.phase == "requested" && out.pending == "V")
            for _ in 0..<3 {
                #expect(!RouteRecoveryStore(url: file, output: out).restore())
                #expect(try entry(file)?.transaction == claim.transaction)
            }
            #expect(store.restoreOutcome() == .pending)
            #expect(throws: (any Error).self) { try store.activate(physical: "P", virtual: "V") }
            #expect(try entry(file)?.transaction == claim.transaction)
            try out.deliver()
            let restarted = RouteRecoveryStore(url: file, output: out)
            #expect(restarted.restore())
            #expect(restarted.retiredWithoutRestoring)
            #expect(out.attempts == ["V", "P"] && out.uid == "P" && out.observations.last == "P")
            #expect(try entry(file) == nil)
        }
    }

    @Test func acceptedRestoreIsNotReissuedAfterRestart() throws {
        try isolated { out, file in
            let store = RouteRecoveryStore(url: file, output: out)
            try store.activate(physical: "P", virtual: "V")
            let claim = try #require(try entry(file))
            out.delay = true
            #expect(!store.restore())
            try #require(out.pending == "P" && out.uid == "V")
            for _ in 0..<3 {
                #expect(!RouteRecoveryStore(url: file, output: out).restore())
                #expect(try entry(file)?.transaction == claim.transaction)
            }
            #expect(out.attempts == ["V", "P"])
            try out.deliver()
            let restarted = RouteRecoveryStore(url: file, output: out)
            #expect(restarted.restoreOutcome() == .resolved)
            #expect(restarted.retiredWithoutRestoring) // Persisted acceptance is not live proof.
            #expect(out.accepted == ["V", "P"] && out.observations.last == "P")
            #expect(try entry(file) == nil)
        }
    }

    @Test(arguments: ["P", "T"])
    func nonVirtualDefaultAtLaunchRetiresLeaseWithoutRestoring(_ defaultUID: String) throws {
        try isolated { out, file in
            try RouteRecoveryStore(url: file, output: out).activate(physical: "P", virtual: "V")
            out.uid = defaultUID
            let restarted = RouteRecoveryStore(url: file, output: out)
            #expect(!restarted.retiredWithoutRestoring)
            #expect(restarted.restoreOutcome() == .resolved)
            #expect(restarted.retiredWithoutRestoring)
            #expect(try entry(file) == nil)
            #expect(out.attempts == ["V"] && out.uid == defaultUID)

            out.unreadable = true // No journal: resolve without consulting the default.
            #expect(restarted.restoreOutcome() == .resolved)
            #expect(!restarted.retiredWithoutRestoring)
        }
    }

    @Test func thirdDefaultDuringPendingRestoreDoesNotRetireLease() throws {
        try isolated { out, file in
            let store = RouteRecoveryStore(url: file, output: out)
            try store.activate(physical: "P", virtual: "V")
            let claim = try #require(try entry(file))
            out.delay = true
            #expect(store.restoreOutcome() == .pending)
            #expect(!store.retiredWithoutRestoring)

            out.uid = "T"
            #expect(store.restoreOutcome() == .needsAttention)
            #expect(!store.retiredWithoutRestoring)
            #expect(try entry(file)?.transaction == claim.transaction)
            try out.deliver()
            let restarted = RouteRecoveryStore(url: file, output: out)
            #expect(restarted.restoreOutcome() == .needsAttention)
            #expect(!restarted.retiredWithoutRestoring)
            #expect(out.attempts == ["V", "P"])
        }
    }

    @Test func sourceChangeAtWriteCannotBeRetriedAfterFallback() throws {
        try isolated { out, file in
            let store = RouteRecoveryStore(url: file, output: out)
            try store.activate(physical: "P", virtual: "V")
            out.changedAtWrite = true // The adapter saw T; the next read already sees V again.
            #expect(store.restoreOutcome() == .needsAttention)
            out.changedAtWrite = false
            #expect(RouteRecoveryStore(url: file, output: out).restoreOutcome() == .needsAttention)
            #expect(out.attempts == ["V"])
        }
    }

    @Test func failedRetirementCannotReviveObservedExternalChoice() throws {
        try isolated { out, file in
            let store = RouteRecoveryStore(url: file, output: out)
            try store.activate(physical: "P", virtual: "V")
            let parent = file.deletingLastPathComponent()
            let saved = parent.appendingPathComponent("held")
            out.uid = "T"
            out.onRead = { try FileManager.default.moveItem(at: file, to: saved) }
            #expect(store.restoreOutcome() == .needsAttention)
            #expect(!store.retiredWithoutRestoring)
            out.onRead = nil
            try FileManager.default.moveItem(at: saved, to: file)
            out.uid = "V"
            #expect(store.restoreOutcome() == .needsAttention)
            #expect(out.attempts == ["V"])
        }
    }

    @Test func failedWithdrawalSaveBlocksReplayUntilExplicitRelease() throws {
        try isolated { out, file in
            let store = RouteRecoveryStore(url: file, output: out)
            out.delay = true
            #expect(throws: (any Error).self) { try store.activate(physical: "P", virtual: "V") }
            let saved = file.deletingLastPathComponent().appendingPathComponent("held")
            out.uid = "T"
            out.onRead = {
                try FileManager.default.moveItem(at: file, to: saved)
                try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            }
            #expect(store.restoreOutcome() == .needsAttention)
            out.onRead = nil
            #expect(store.relinquishOutcome() == .needsAttention)
            try FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: saved, to: file)
            try out.deliver()
            #expect(store.restoreOutcome() == .needsAttention)
            #expect(store.relinquishOutcome() == .resolved)
            #expect(store.restore() && out.attempts == ["V"])
        }
    }

    @Test func rejectedRestoreCanRetryOnlyOriginal() throws {
        try isolated { out, file in
            let store = RouteRecoveryStore(url: file, output: out)
            try store.activate(physical: "P", virtual: "V")
            try store.activate(physical: "P", virtual: "V")
            let claim = try #require(try entry(file))
            out.reject = true
            #expect(store.restoreOutcome() == .retryable)
            #expect(try entry(file)?.transaction == claim.transaction)
            out.reject = false
            #expect(RouteRecoveryStore(url: file, output: out).restore())
            #expect(out.uid == "P" && out.observations.last == "P")
            #expect(out.attempts == ["V", "P", "P"] && out.accepted == ["V", "P"])
            #expect(try entry(file) == nil)
        }
    }

    @Test func unreadableRestoreConfirmationCannotAuthorizeReplay() throws {
        try isolated { out, file in
            let store = RouteRecoveryStore(url: file, output: out)
            try store.activate(physical: "P", virtual: "V")
            out.delay = true
            out.failReadAfterAcceptance = true
            #expect(store.restoreOutcome() == .needsAttention)
            out.unreadable = false
            #expect(RouteRecoveryStore(url: file, output: out).restoreOutcome() == .pending)
            try out.deliver()
            #expect(store.restoreOutcome() == .resolved)
            #expect(out.attempts == ["V", "P"] && out.observations.last == "P")
        }
    }

    @Test func externalChoiceDuringPendingClaimBlocksLateRecovery() throws {
        try isolated { out, file in
            let store = RouteRecoveryStore(url: file, output: out)
            out.delay = true
            #expect(throws: (any Error).self) { try store.activate(physical: "P", virtual: "V") }
            out.uid = "T"
            #expect(store.restoreOutcome() == .needsAttention)
            try out.deliver()
            #expect(RouteRecoveryStore(url: file, output: out).restoreOutcome() == .needsAttention)
            store.relinquish()
            #expect(store.restore())
            #expect(out.uid == "V" && out.attempts == ["V"])
            #expect(try entry(file) == nil)
        }
    }

    @Test func legacyRestoreCouldAlreadyHaveBeenAccepted() throws {
        try isolated { out, file in
            let old = """
            {"physical":"P","virtual":"V","transaction":"\(UUID())","phase":"restoring"}
            """
            try Data(old.utf8).write(to: file, options: .withoutOverwriting)
            out.uid = "V"
            let store = RouteRecoveryStore(url: file, output: out)
            #expect(store.restoreOutcome() == .needsAttention)
            #expect(try entry(file)?.phase == "restoring")
            out.uid = "P"
            #expect(store.restoreOutcome() == .resolved)
            #expect(out.attempts.isEmpty)
            #expect(try entry(file) == nil)
        }
    }

    @Test func intentChoiceAndNoJournalCannotAuthorizeRecovery() throws {
        try isolated { out, file in
            let store = RouteRecoveryStore(url: file, output: out)
            out.reject = true
            #expect(throws: (any Error).self) { try store.activate(physical: "P", virtual: "V") }
            try #require(try entry(file)?.phase == "preparing")
            out.reject = false
            out.uid = "V"
            #expect(!store.restore())
            store.relinquish()
            #expect(store.restore())
            out.uid = "P"
            try store.activate(physical: "P", virtual: "V")
            out.uid = "T"
            #expect(store.restore())
            out.uid = "V"
            #expect(store.restore())
            #expect(out.attempts == ["V", "V"] && out.accepted == ["V"])
            #expect(try entry(file) == nil)
        }
    }
}
