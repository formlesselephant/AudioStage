import CoreAudio
import Foundation

enum OutputChangeError: Error { case sourceChanged }

@MainActor protocol DefaultOutputAccess {
    func current() throws -> String
    /// Return means accepted, not settled. Throw only if the change was rejected.
    func change(from: String, to: String) throws
}

@MainActor struct SystemDefaultOutput: DefaultOutputAccess {
    func current() throws -> String {
        try CoreAudioHelpers.getDeviceUID(CoreAudioHelpers.getDefaultOutputDeviceID())
    }
    func change(from: String, to: String) throws {
        guard let id = CoreAudioHelpers.findDeviceID(uid: to),
              flag(id, kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal),
              flag(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput),
              try CoreAudioHelpers.getDeviceUID(id) == to else {
            throw CoreAudioError.invalidPropertyData("Default output changed or missing")
        }
        guard (try? current()) == from else { throw OutputChangeError.sourceChanged }
        try CoreAudioHelpers.setDefaultOutputDevice(id)
    }

    private func flag(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector,
                      _ scope: AudioObjectPropertyScope) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr
            && size == MemoryLayout<UInt32>.size && value != 0
    }
}

/// One main-actor writer, one application instance. No numeric device IDs survive a restart.
@MainActor final class RouteRecoveryStore {
    // A failed journal update cannot restore authority in this live manager.
    private var withdrawalFailed = false
    /// The last restore check removed a journal after observing a non-virtual default.
    /// The store cannot prove a live restore even when that default is the original UID.
    private(set) var retiredWithoutRestoring: Bool = false

    enum RestoreOutcome {
        case resolved        // No remaining lease. Not proof of the current device.
        case pending         // Accepted; await a route event, never resubmit on timeout.
        case retryable       // Rejected; retry when the original output is available.
        case needsAttention  // Unknown ownership, interrupted write or journal error.
    }

    private struct Record: Codable {
        enum Phase: String, Codable { case preparing, requested, engaged, restoring }
        let transaction: UUID
        let physical: String
        let virtual: String
        var phase: Phase
        // Absent in legacy files and while a call may be in flight. Neither proves rejection.
        enum Attempt: String, Codable { case rejected, accepted, superseded }
        var attempt: Attempt?
    }
    let url: URL
    let output: any DefaultOutputAccess

    init(url: URL = URL.applicationSupportDirectory.appending(path: "AudioStage/route-recovery.json"),
         output: any DefaultOutputAccess = SystemDefaultOutput()) {
        self.url = url
        self.output = output
    }

    private func load() throws -> Record? {
        do {
            let record = try JSONDecoder().decode(Record.self, from: Data(contentsOf: url))
            guard record.physical != record.virtual, !record.physical.isEmpty, !record.virtual.isEmpty else {
                throw CoreAudioError.invalidPropertyData("Invalid route record")
            }
            return record
        } catch CocoaError.fileReadNoSuchFile { return nil }
    }
    private func save(_ record: Record) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: url, options: .atomic)
    }
    func activate(physical: String, virtual: String) throws {
        guard !withdrawalFailed else { throw OutputChangeError.sourceChanged }
        let current = try output.current()
        let previous = try load()
        if current == virtual, previous?.virtual == virtual, previous?.physical == physical,
           previous?.phase == .engaged { return }
        // A stale physical read must not replace a pending transaction with a new one.
        guard previous == nil, current == physical, physical != virtual, !physical.isEmpty, !virtual.isEmpty else {
            throw CoreAudioError.invalidPropertyData("Output ownership changed")
        }
        var record = Record(transaction: UUID(), physical: physical, virtual: virtual, phase: .preparing)
        try save(record)
        do {
            try output.change(from: physical, to: virtual)
        } catch {
            record.attempt = .rejected
            try save(record)
            throw error
        }
        record.phase = .requested
        try save(record)
        let observed = try output.current()
        guard observed == virtual else {
            _ = try observedElsewhere(observed, record: record)
            throw CoreAudioError.invalidPropertyData("Virtual output not confirmed")
        }
        record.phase = .engaged
        try save(record)
    }

    func relinquish() { _ = relinquishOutcome() }

    /// Explicit user choice supersedes this lease even if the journal is unreadable.
    func relinquishOutcome() -> RestoreOutcome {
        withdrawalFailed = true
        do {
            if try load() != nil { try FileManager.default.removeItem(at: url) }
            withdrawalFailed = false
            return .resolved
        } catch { return .needsAttention }
    }

    @discardableResult func restore() -> Bool { restoreOutcome() == .resolved }

    /// A third UID during an outstanding change can be a user choice or a system
    /// fallback. A later virtual observation no longer suffices; require explicit release.
    private func observedElsewhere(_ uid: String, record: Record) throws -> RestoreOutcome {
        guard !uid.isEmpty else { return .needsAttention }
        if record.phase == .preparing && record.attempt != .rejected { return .needsAttention }
        if record.phase == .requested && uid == record.physical { return .pending }
        let outstanding = record.phase == .requested || (record.phase == .restoring && record.attempt != .rejected)
        withdrawalFailed = true
        if outstanding && uid != record.physical {
            var withdrawn = record
            withdrawn.attempt = .superseded
            try save(withdrawn)
            return .needsAttention
        }
        try FileManager.default.removeItem(at: url)
        withdrawalFailed = false
        retiredWithoutRestoring = true
        return .resolved
    }

    func restoreOutcome(allowRejectedRetry: Bool = true, observedPhysicalUID: String? = nil) -> RestoreOutcome {
        retiredWithoutRestoring = false
        do {
            guard !withdrawalFailed else { return .needsAttention }
            guard var record = try load() else { return .resolved }
            guard record.attempt != .superseded else { return .needsAttention }
            // A non-virtual observation is already evidence of interrupted ownership.
            // Never turn it into permission to write if the default changes back mid-check.
            if let uid = observedPhysicalUID {
                guard uid != record.virtual else { return .needsAttention }
                return try observedElsewhere(uid, record: record)
            }
            let current = try output.current()
            guard current == record.virtual else { return try observedElsewhere(current, record: record) }

            switch record.phase {
            case .preparing: return .needsAttention
            case .restoring:
                if record.attempt == .accepted { return .pending }
                guard record.attempt == .rejected, allowRejectedRetry else { return .needsAttention }
            case .requested, .engaged:
                // Accepted claim plus a fresh observation of this exact virtual UID.
                break
            }

            record.phase = .restoring
            record.attempt = nil
            try save(record)
            do {
                try output.change(from: record.virtual, to: record.physical)
                record.attempt = .accepted
            } catch OutputChangeError.sourceChanged {
                withdrawalFailed = true
                record.attempt = .superseded
                try save(record)
                return .needsAttention
            } catch {
                record.attempt = .rejected
            }
            try save(record)
            let observed = try output.current()
            guard observed == record.virtual else { return try observedElsewhere(observed, record: record) }
            return record.attempt == .rejected ? .retryable : .pending
        } catch { return .needsAttention }
    }
}
