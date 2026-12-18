import Synchronization

/// One MainActor writer, at most one admitted DSP reader. A rejected IOProc writes silence
/// without touching the DSP buffers. Bit 63 closes admission; odd epochs identify a reader.
/// Only an admitted reader advances the epoch on exit, never a skipped callback or a timeout.
final class RenderGate: Sendable {
    private static let closed: UInt64 = 1 << 63
    private let state = Atomic<UInt64>(0)
    // Published by open() and read by HAL only after successful admission.
    private let sessionID = Atomic<UInt64>(0)
    var session: UInt64 { sessionID.load(ordering: .relaxed) }

    @inline(__always) func enter(_ expectedSession: UInt64) -> Bool {
        let word = state.load(ordering: .relaxed)
        guard word & (Self.closed | 1) == 0,
              state.compareExchange(expected: word, desired: word | 1, ordering: .acquiringAndReleasing).exchanged
        else { return false }
        guard expectedSession == session else { leave(); return false }
        return true
    }

    @inline(__always) func leave() {
        state.wrappingAdd(1, ordering: .releasing)
    }

    @discardableResult func close() -> Bool {
        state.bitwiseOr(Self.closed, ordering: .acquiringAndReleasing).oldValue & Self.closed == 0
    }
    var drained: Bool { state.load(ordering: .acquiring) & (Self.closed | 1) == Self.closed }
    private var epoch: UInt64 { state.load(ordering: .acquiring) & ~Self.closed }

    func advanceSession() {
        precondition(drained)
        sessionID.wrappingAdd(1, ordering: .relaxed)
    }

    func open() { state.bitwiseAnd(~Self.closed, ordering: .releasing) }

    /// This RMW, after pointer publication, is the cutoff: later successful admissions acquire
    /// the publication via this release sequence. Only the already-admitted reader can hold old data.
    func retirementTicket() -> UInt64? {
        let stamp = state.bitwiseOr(0, ordering: .acquiringAndReleasing).oldValue & ~Self.closed
        return stamp & 1 == 0 ? nil : stamp
    }

    func completed(_ ticket: UInt64) -> Bool { epoch != ticket }
}

/// Control-side ownership travels with the renderer retained by the HAL block. RT loads only
/// the atomic addresses. At most one outgoing resource per slot, even if a plugin stalls forever.
final class RenderSlot<Resource: AnyObject> {
    let active = Atomic<UInt>(0)
    let incoming = Atomic<UInt>(0)
    private(set) var current: Resource?
    private var candidate: Resource?
    private var retired: (resource: Resource, ticket: UInt64)?

    private func address(_ resource: Resource?) -> UInt {
        resource.map { UInt(bitPattern: Unmanaged.passUnretained($0).toOpaque()) } ?? 0
    }

    func replaceWhileDrained(_ resource: Resource?) {
        active.store(address(resource), ordering: .releasing)
        incoming.store(0, ordering: .releasing)
        current = resource
        candidate = nil
        retired = nil
    }

    func begin(_ resource: Resource) {
        precondition(candidate == nil)
        candidate = resource
        incoming.store(address(resource), ordering: .releasing)
    }

    @discardableResult func collect(gate: RenderGate) -> Bool {
        if let retired, !gate.completed(retired.ticket) { return false }
        retired = nil
        return true
    }

    /// Reader loads incoming before active. Seeing the cleared incoming slot implies seeing
    /// the new active slot; either view stays alive until the cutoff reader has finished.
    @discardableResult func publish(_ resource: Resource?, gate: RenderGate) -> Bool {
        // Reattaching to an empty slot does not create a second retirement.
        guard collect(gate: gate) || current == nil || current === resource else { return false }
        guard candidate == nil || candidate === resource else { return false }
        active.store(address(resource), ordering: .releasing)
        incoming.store(0, ordering: .releasing)
        if let current, current !== resource, let ticket = gate.retirementTicket() {
            retired = (current, ticket)
        }
        current = resource
        candidate = nil
        return true
    }
}
