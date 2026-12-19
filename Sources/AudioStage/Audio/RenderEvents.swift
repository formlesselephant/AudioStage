import Darwin
import Foundation
import Synchronization

/// Coalesced edge notifications. HAL only sets bits and signals an already-created Mach
/// semaphore on the empty -> pending transition. No dispatch source, Task or polling on HAL.
/// The single sleeping relay (started only when registering handlers) owns the receive lifetime.
final class RenderEvents: Sendable {
    enum Event: UInt32, Sendable { case multichannel = 1, clipGuard = 2, layout = 4, verifyVolume = 8, renderStatus = 16, wetReset = 32 }

    private final class Channel: Sendable {
        let pending = Atomic<UInt32>(0)
        let stopping = Atomic<Bool>(false)
        let semaphore: semaphore_t

        init?() {
            var port = semaphore_t()
            guard semaphore_create(mach_task_self_, &port, SYNC_POLICY_FIFO, 0) == KERN_SUCCESS else { return nil }
            semaphore = port
        }
        deinit { semaphore_destroy(mach_task_self_, semaphore) }
    }

    private let channel = Channel()
    @MainActor private var handlers: [Event: @MainActor @Sendable () -> Void] = [:]
    var isAvailable: Bool { channel != nil }

    @inline(__always) func post(_ event: Event) {
        guard let channel else { return }
        if channel.pending.bitwiseOr(event.rawValue, ordering: .releasing).oldValue == 0 {
            semaphore_signal(channel.semaphore)
        }
    }

    @MainActor func listen(_ event: Event, handler: @escaping @MainActor @Sendable () -> Void) {
        let start = handlers.isEmpty
        handlers[event] = handler
        guard start, let channel else { return }
        Thread.detachNewThread { [weak self, channel] in
            while true {
                let status = semaphore_wait(channel.semaphore)
                if channel.stopping.load(ordering: .acquiring) { return }
                if status == KERN_ABORTED { continue }
                guard status == KERN_SUCCESS else { return }
                DispatchQueue.main.async { [weak self, channel] in
                    guard let self else { return }
                    let bits = channel.pending.exchange(0, ordering: .acquiringAndReleasing)
                    if bits & Event.layout.rawValue != 0 { self.handlers[.layout]?() }
                    if bits & Event.verifyVolume.rawValue != 0 { self.handlers[.verifyVolume]?() }
                    if bits & Event.wetReset.rawValue != 0 { self.handlers[.wetReset]?() }
                    if bits & Event.multichannel.rawValue != 0 { self.handlers[.multichannel]?() }
                    if bits & Event.renderStatus.rawValue != 0 { self.handlers[.renderStatus]?() }
                    if bits & Event.clipGuard.rawValue != 0 { self.handlers[.clipGuard]?() }
                }
            }
        }
    }

    deinit {
        if let channel {
            channel.stopping.store(true, ordering: .releasing)
            semaphore_signal(channel.semaphore)
        }
    }
}
