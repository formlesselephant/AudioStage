import Foundation

struct RoomRequest: Sendable {
    let rate: Double
    let autoLevel: Bool
    let music, atmos: String?
    let musicTail, atmosTail: BRIRRoomTail
    let updateMusic, updateAtmos: Bool

    // Prepare the whole pair before touching either slot. Nil is an explicit deselection,
    // never the result of a failed lookup, invalid IR or allocation failure.
    func build(_ library: BRIRLibrary) throws -> (music: MIMOConvolverEngine?, atmos: MIMOConvolverEngine?) {
        var cache: PreparedBRIR?
        func engine(_ name: String?, _ tail: BRIRRoomTail, _ usage: BRIRUsage) throws -> MIMOConvolverEngine? {
            guard let name else { return nil }
            let prepared: PreparedBRIR
            if let cache, name == music, tail == musicTail {
                try BRIRLibrary.validateRequiredIRs(format: cache.format, activeSpeakers: cache.activeSpeakers, usage: usage)
                prepared = cache
            } else {
                guard let preset = library.preset(forFilename: name) else {
                    throw BRIRLibraryError.unreadableFile("Selected room unavailable")
                }
                prepared = try library.loadAndPrepare(preset: preset, targetSampleRate: rate,
                    roomTail: tail, autoLevel: autoLevel, usage: usage)
                cache = prepared
            }
            guard let result = MIMOConvolverEngine(prepared: prepared) else {
                throw BRIRLibraryError.unreadableFile("Failed to initialize convolver")
            }
            return result
        }
        let m = updateMusic ? try engine(music, musicTail, .music) : nil
        let a = updateAtmos ? try engine(atmos, atmosTail, .atmos) : nil
        return (m, a)
    }
}

@MainActor
final class RoomSelection {
    private var pending: Task<Void, Never>?
    private var latest: UInt64 = 0
    private(set) var isBusy = false
    var onIdle: () -> Void = {}

    static func mode(_ current: SpatialMode, hasSurround: Bool) -> SpatialMode {
        return current.usesSurroundHRTF && !hasSurround ? .nearfield : current
    }

    func cancel() {
        pending?.cancel()
        isBusy = false
    }

    func wait() async { await pending?.value }

    @discardableResult
    func submit(_ reconcile: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = pending
        previous?.cancel()
        latest &+= 1
        let ticket = latest
        isBusy = true
        let next = Task { @MainActor in
            defer {
                if ticket == self.latest && self.isBusy {
                    self.isBusy = false
                    self.onIdle()
                }
            }
            // A published crossfade can still commit after cancellation. Compare the
            // desired pair with actual engines only after that commit has retired.
            await previous?.value
            guard !Task.isCancelled else { return }
            await reconcile()
        }
        pending = next
        return next
    }
}
