import Synchronization

/// One serialized control plane, one RenderGate-admitted producer. Low two bits:
/// closed, empty, writing, complete. Only control can advance the window. A writer
/// never waits for the reader: losing either transition discards its publication.
struct MatchPublication: ~Copyable {
    private let state = Atomic<UInt64>(0)
    private let dry = Atomic<UInt32>(0)
    private let wet = Atomic<UInt32>(0)
    private let peak = Atomic<UInt32>(0)

    struct Ticket {
        fileprivate let word: UInt64
        fileprivate var window: UInt64 { word & ~3 }
        var firstBlock: Bool { word & 3 == 1 }
    }

    func begin() {
        let next = (state.load(ordering: .relaxed) & ~3) &+ 4
        state.store(next | 1, ordering: .releasing)
    }

    func cancel() {
        state.bitwiseAnd(~3, ordering: .acquiringAndReleasing)
    }

    func finish() -> (dry: Float, wet: Float, peak: Float)? {
        // Acquire a complete publication and close admission in the same RMW.
        // No writer can now reserve the payload before the next control begin.
        let previous = state.bitwiseAnd(~3, ordering: .acquiringAndReleasing).oldValue
        guard previous & 3 == 3 else { return nil }
        return (Float(bitPattern: dry.load(ordering: .relaxed)),
                Float(bitPattern: wet.load(ordering: .relaxed)),
                Float(bitPattern: peak.load(ordering: .relaxed)))
    }

    @inline(__always) func capture() -> Ticket? {
        let word = state.load(ordering: .acquiring)
        return word & 1 == 0 ? nil : Ticket(word: word)
    }

    @inline(__always) func reject(_ ticket: Ticket) {
        _ = state.compareExchange(expected: ticket.word, desired: ticket.window, ordering: .releasing)
    }

    @inline(__always) func reserve(_ ticket: Ticket) -> Bool {
        state.compareExchange(expected: ticket.word, desired: ticket.window | 2,
                              ordering: .acquiringAndReleasing).exchanged
    }

    /// Only after reserve succeeds; Gate excludes a second writer even across begin.
    @inline(__always) func publish(_ ticket: Ticket, dryRMS: Float, wetRMS: Float, rawPeak: Float) {
        dry.store(dryRMS.bitPattern, ordering: .relaxed)
        wet.store(wetRMS.bitPattern, ordering: .relaxed)
        peak.store(rawPeak.bitPattern, ordering: .relaxed)
        _ = state.compareExchange(expected: ticket.window | 2, desired: ticket.window | 3, ordering: .releasing)
    }
}

/// High half is the generation, low half the exact positive Float trim (zero if
/// empty). Invalidation and consumption both retire the generation, even when
/// consecutive overloads request identical trims. No independent clear/store race.
struct AutoClipPublication: ~Copyable {
    private let state = Atomic<UInt64>(0)

    @inline(__always) func capture() -> UInt64 { state.load(ordering: .acquiring) }

    private func next(_ word: UInt64) -> UInt64 { ((word >> 32) &+ 1) << 32 }

    func invalidate() {
        state.store(next(capture()), ordering: .releasing)
    }

    var pending: UInt64? {
        let word = capture()
        return UInt32(truncatingIfNeeded: word) == 0 ? nil : word
    }

    func consume(_ ticket: UInt64) -> Float {
        let trim = UInt32(truncatingIfNeeded: ticket)
        guard trim != 0, state.compareExchange(expected: ticket, desired: next(ticket),
                                               ordering: .acquiringAndReleasing).exchanged else { return 0 }
        return Float(bitPattern: trim)
    }

    @inline(__always) func publish(_ ticket: UInt64, trim: Float) -> Bool {
        let previous = Float(bitPattern: UInt32(truncatingIfNeeded: ticket))
        let updated = (ticket & 0xffff_ffff_0000_0000) | UInt64(max(previous, trim).bitPattern)
        return state.compareExchange(expected: ticket, desired: updated, ordering: .releasing).exchanged
    }
}
