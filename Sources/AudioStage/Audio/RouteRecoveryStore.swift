import CoreAudio
import Foundation

@MainActor protocol DefaultOutputAccess {
    func current() throws -> String
    func change(from: String, to: String) throws
}

@MainActor struct SystemDefaultOutput: DefaultOutputAccess {
    func current() throws -> String {
        try CoreAudioHelpers.getDeviceUID(CoreAudioHelpers.getDefaultOutputDeviceID())
    }
    func change(from: String, to: String) throws {
        guard let id = CoreAudioHelpers.findDeviceID(uid: to),
              try current() == from, try CoreAudioHelpers.getDeviceUID(id) == to else {
            throw CoreAudioError.invalidPropertyData("Default output changed or missing")
        }
        try CoreAudioHelpers.setDefaultOutputDevice(id)
    }
}

/// One main-actor writer, one application instance. No numeric device IDs survive a restart.
@MainActor struct RouteRecoveryStore {
    private struct Record: Codable {
        enum Phase: String, Codable { case preparing, requested, engaged, restoring }
        let transaction: UUID
        let physical: String
        let virtual: String
        var phase: Phase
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
        let current = try output.current()
        let previous = try load()
        if current == virtual, previous?.virtual == virtual, previous?.physical == physical,
           previous?.phase == .engaged { return }
        guard current == physical, physical != virtual, !physical.isEmpty, !virtual.isEmpty else {
            throw CoreAudioError.invalidPropertyData("Output ownership changed")
        }
        var record = Record(transaction: UUID(), physical: physical, virtual: virtual, phase: .preparing)
        try save(record)
        try output.change(from: physical, to: virtual)
        record.phase = .requested
        try save(record)
        guard try output.current() == virtual else { throw CoreAudioError.invalidPropertyData("Virtual output not confirmed") }
        record.phase = .engaged
        try save(record)
    }

    func relinquish() {
        // Explicit user choice supersedes this lease. Never call change() here.
        if (try? load()) != nil { try? FileManager.default.removeItem(at: url) }
    }

    /// If the user has selected another output, relinquish the lease without writing HAL.
    /// A missing original device or unconfirmed readback leaves a retryable journal.
    @discardableResult func restore() -> Bool {
        do {
            guard var record = try load() else { return true }
            if try output.current() == record.virtual {
                // An interrupted intent alone cannot distinguish our write from the
                // user concurrently selecting BlackHole. Keep evidence, do not redirect.
                guard record.phase != .preparing else { return false }
                record.phase = .restoring
                try save(record)
                try output.change(from: record.virtual, to: record.physical)
                guard try output.current() == record.physical else { return false }
            }
            try FileManager.default.removeItem(at: url)
            return true
        } catch { return false }
    }
}
