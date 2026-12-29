import CoreAudio

/// A connection, not a song, owns the Atmos clock. Only used by the stopped control plane.
struct AtmosClock: Equatable {
    let physicalID: AudioDeviceID
    let physicalUID: String
    let virtualID: AudioDeviceID
    let virtualUID: String
    let session: UInt64

    init(_ physical: OutputDeviceInfo, _ virtual: VirtualReceiverDevice, session: UInt64) {
        physicalID = physical.id
        physicalUID = physical.uid
        virtualID = virtual.id
        virtualUID = virtual.uid
        self.session = session
    }

    static func matches(_ lhs: Double, _ rhs: Double) -> Bool { abs(lhs - rhs) < 1 }

    /// On entry try each common clock at most once. Later external rate changes are
    /// authoritative: resync the receiver, never fight another app for the DAC.
    @MainActor func negotiate(entry: Bool,
                              current: () -> Bool,
                              read: (AudioDeviceID) throws -> OutputDeviceInfo,
                              write: (OutputDeviceInfo, Double) async throws -> Double) async -> Double? {
        func pair() -> (OutputDeviceInfo, OutputDeviceInfo)? {
            guard !Task.isCancelled, current(),
                  let p = try? read(physicalID), p.uid == physicalUID, p.id == physicalID,
                  let v = try? read(virtualID), v.uid == virtualUID, v.id == virtualID else { return nil }
            return (p, v)
        }
        guard let initial = pair() else { return nil }
        let targets = entry ? [96_000.0, 48_000.0, 44_100.0] : [initial.0.sampleRate]
        for target in targets {
            guard let (physical, virtual) = pair() else { return nil }
            guard target.isFinite, target > 0,
                  [physical, virtual].allSatisfy({ device in
                      Self.matches(device.sampleRate, target) || device.availableSampleRates.contains { Self.matches($0, target) }
                  }) else { continue }
            if !Self.matches(physical.sampleRate, target) {
                guard entry else { return nil }
                guard let actual = try? await write(physical, target), Self.matches(actual, target) else { continue }
            }
            guard let (confirmed, receiver) = pair() else { return nil }
            guard Self.matches(confirmed.sampleRate, target) else { return nil }
            var actual: Double? = receiver.sampleRate
            if !Self.matches(receiver.sampleRate, target) {
                actual = try? await write(receiver, target)
            }
            // Do not overwrite an external clock change while the receiver was locking.
            guard let (p, v) = pair(), Self.matches(p.sampleRate, target) else { return nil }
            if let actual, Self.matches(actual, target), Self.matches(v.sampleRate, target),
               Self.matches(p.sampleRate, v.sampleRate) { return p.sampleRate }
        }
        return nil
    }
}
