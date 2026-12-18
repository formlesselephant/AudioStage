import CoreAudio
import Foundation
import Synchronization

protocol RateChangeIO: AnyObject {
    @MainActor func startListening()
    @MainActor func stopListening()
    @MainActor var isLocked: Bool { get }
    @MainActor func uid() throws -> String
    @MainActor func rate() throws -> Double
    @MainActor func write(_ rate: Double) throws
    @MainActor func wait(_ duration: Duration) async throws
}

@MainActor
final class SampleRateController {
    /// Picks the best hardware sample rate supported by the output device:
    /// 1. Exact match
    /// 2. Highest integer divisor (e.g., 192 kHz -> 96 kHz, 176.4 kHz -> 88.2 kHz / 44.1 kHz)
    /// 3. Lowest integer multiple (e.g., 44.1 kHz -> 88.2 kHz)
    /// 4. Nearest available rate
    /// Returns `nil` for single-rate devices (e.g., Bluetooth headphones) so hardware isn't poked.
    static func selectBestSupportedSampleRate(target: Double, supported: [Double]) -> Double? {
        guard target.isFinite, target > 0 else { return nil }
        let uniqueSorted = Array(Set(supported.filter { $0.isFinite && $0 > 0 })).sorted()
        guard uniqueSorted.count > 1 else { return nil }

        if let exact = uniqueSorted.first(where: { abs($0 - target) < 1.0 }) {
            return exact
        }

        let integerDivisors = uniqueSorted.filter { rate in
            guard rate < target, rate > 0 else { return false }
            let ratio = target / rate
            return abs(ratio.rounded() - ratio) < 0.001
        }
        if let highestDivisor = integerDivisors.max() {
            return highestDivisor
        }

        let integerMultiples = uniqueSorted.filter { rate in
            guard rate > target else { return false }
            let ratio = rate / target
            return abs(ratio.rounded() - ratio) < 0.001
        }
        if let lowestMultiple = integerMultiples.min() {
            return lowestMultiple
        }

        return uniqueSorted.min(by: { abs($0 - target) < abs($1 - target) })
    }

    /// Switches the physical output device nominal sample rate, running `whileSwitching` concurrently
    /// (e.g., AU & Surround in-place re-allocation) while the hardware / USB DAC re-clocks.
    /// Uses an event-driven HAL property listener (`kAudioDevicePropertyNominalSampleRate`) with a
    /// 5 ms fallback check so we wake immediately on lock instead of polling every 30 ms.
    func switchSampleRate(
        device: OutputDeviceInfo,
        to chosenRate: Double,
        transport: (any RateChangeIO)? = nil,
        whileSwitching: @MainActor () -> Void = {}
    ) async throws -> Double {
        let waiter = transport ?? NominalRateWaiter(deviceID: device.id, targetRate: chosenRate)
        waiter.startListening()
        defer { waiter.stopListening() }

        try Task.checkCancellation()
        guard try waiter.uid() == device.uid else {
            throw CoreAudioError.invalidPropertyData("Output changed before rate write")
        }
        try waiter.write(chosenRate)

        // Overlap CPU work (AU + AUSpatialMixer format update) with hardware/DAC re-clocking.
        whileSwitching()

        // Wait up to 800 ms for external USB DACs or Built-in HAL config changes to confirm lock.
        if !waiter.isLocked {
            for _ in 0..<160 {
                if waiter.isLocked || Task.isCancelled {
                    break
                }
                if let current = try? waiter.rate(),
                   abs(current - chosenRate) < 1.0
                {
                    break
                }
                try await waiter.wait(.milliseconds(5))
            }
        }

        try Task.checkCancellation()

        // Brief 15 ms post-lock settle cushion for external USB DAC digital filters before fade-in.
        try await waiter.wait(.milliseconds(15))
        try Task.checkCancellation()
        guard try waiter.uid() == device.uid else {
            throw CoreAudioError.invalidPropertyData("Output changed during rate switch")
        }
        return try waiter.rate()
    }
}

/// Non-isolated HAL property listener for `kAudioDevicePropertyNominalSampleRate` so Swift 6
/// never inserts a MainActor queue assertion on Core Audio's listener dispatch queue.
private final class NominalRateWaiter: RateChangeIO, @unchecked Sendable {
    func uid() throws -> String { try CoreAudioHelpers.getDeviceUID(deviceID) }
    func rate() throws -> Double { try CoreAudioHelpers.getNominalSampleRate(deviceID) }
    func write(_ rate: Double) throws { try CoreAudioHelpers.setNominalSampleRate(rate, on: deviceID) }
    func wait(_ duration: Duration) async throws { try await Task.sleep(for: duration) }
    private static let listenerQueue = DispatchQueue(
        label: "io.github.formlesselephant.AudioStage.sample-rate-waiter",
        qos: .userInteractive
    )

    private let deviceID: AudioDeviceID
    private let targetRate: Double
    private let lockedFlag = Atomic<Bool>(false)
    private var listenerBlock: AudioObjectPropertyListenerBlock?

    init(deviceID: AudioDeviceID, targetRate: Double) {
        self.deviceID = deviceID
        self.targetRate = targetRate
    }

    var isLocked: Bool {
        lockedFlag.load(ordering: .acquiring)
    }

    nonisolated func startListening() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let devID = deviceID
        let target = targetRate

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            var rate = Float64(0)
            var size = UInt32(MemoryLayout<Float64>.size)
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyNominalSampleRate,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &rate) == noErr,
               abs(rate - target) < 1.0
            {
                self?.lockedFlag.store(true, ordering: .releasing)
            }
        }

        if AudioObjectAddPropertyListenerBlock(deviceID, &address, Self.listenerQueue, block) == noErr {
            listenerBlock = block
        }
    }

    nonisolated func stopListening() {
        guard let block = listenerBlock else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectRemovePropertyListenerBlock(deviceID, &address, Self.listenerQueue, block)
        listenerBlock = nil
    }
}
