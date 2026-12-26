import Testing
@testable import AudioStage

@MainActor
private final class MemoryCalibration: AUStateStorage {
    var states: [String: StoreRead<[String: Any]>] = [:]
    var reject = false
    var attempts: [String] = []

    func readState(forPluginID pluginID: String, deviceUID: String?) -> StoreRead<[String: Any]> {
        guard let deviceUID else { Issue.record("Global read"); return .failed }
        return states[deviceUID] ?? .missing
    }

    func saveState(_ fullState: [String: Any], forPluginID pluginID: String, deviceUID: String?) -> Bool {
        guard let deviceUID else { Issue.record("Global write"); return false }
        attempts.append(deviceUID)
        guard !reject else { return false }
        states[deviceUID] = .value(fullState)
        return true
    }
}

@MainActor
struct ProfileHandoffTests {
    private let a = DeviceAudioProfile(selectedPluginID: "P", spatialModeRaw: "off",
        isWideEnvelopmentEnabled: false, isCenterFocusEnabled: false,
        musicBRIRFilename: nil, atmosBRIRFilename: nil, musicBRIRRoomTailRaw: "control",
        atmosBRIRRoomTailRaw: "full", atmosGainRaw: "zero", outputGainDB: -4)

    private func activate(_ gate: ProfileHandoff, _ uid: String?, stopped: Bool = true,
                          read: (String) -> StoreRead<DeviceAudioProfile>,
                          write: ProfileHandoff.Write = { _, _ in Issue.record("Unexpected write"); return false },
                          bind: (String?) -> Bool = { _ in true },
                          apply: (DeviceAudioProfile) -> Bool = { _ in true },
                          initial: (() -> DeviceAudioProfile)? = nil) -> Bool {
        gate.activate(uid, stopped: stopped, read: read, write: write, bind: bind, apply: apply, initial: {
            guard let initial else { Issue.record("Unexpected initialization"); return a }
            return initial()
        })
    }

    @Test func onlyAbsenceCanSeedFromCurrentSettings() {
        #expect(ProfileHandoff.decision(.missing) == .initialize)
        #expect(ProfileHandoff.decision(.failed) == .block)
        #expect(ProfileHandoff.decision(.invalid) == .block)
        #expect(ProfileHandoff.decision(.unresolved) == .block)
    }

    @Test func badReadRevokesBothOwnersUntilManualRetry() {
        let gate = ProfileHandoff()
        var applied: [DeviceAudioProfile] = []
        var bound: [String?] = []
        func bind(_ uid: String?) -> Bool { bound.append(uid); return true }
        func apply(_ profile: DeviceAudioProfile) -> Bool { applied.append(profile); return true }
        #expect(activate(gate, "A", read: { _ in .value(a) }, bind: bind, apply: apply))
        #expect(!activate(gate, "B", read: { _ in .failed }, bind: bind, apply: apply))
        #expect(gate.activeUID == nil)
        #expect(gate.error?.contains("read") == true)
        for uid in ["A", "B"] {
            #expect(!gate.save(a, for: uid) { _, _ in Issue.record("Lost owner"); return true })
            #expect(!activate(gate, uid, read: { _ in Issue.record("Automatic retry"); return .missing }))
        }
        gate.requestReadRetry()
        #expect(!activate(gate, "B", read: { _ in .invalid }, bind: bind, apply: apply))
        #expect(bound == ["A"] && applied == [a])
        var b = a
        b.outputGainDB = -1
        gate.requestReadRetry()
        #expect(activate(gate, "B", read: { _ in .value(b) }, bind: bind, apply: apply))
        #expect(bound == ["A", "B"] && applied == [a, b])
        #expect(gate.activeUID == "B" && gate.error == nil)
    }

    @Test func pendingSnapshotCannotMoveOrBeRebuilt() {
        let gate = ProfileHandoff()
        var reject = true
        var writes: [String] = []
        var stored: [String: DeviceAudioProfile] = [:]
        func write(_ profile: DeviceAudioProfile, _ uid: String) -> Bool {
            writes.append(uid)
            guard !reject else { return false }
            stored[uid] = profile
            return true
        }
        #expect(!gate.save(a, for: "A", write: write))
        #expect(activate(gate, "A", read: { _ in .value(a) }))
        var changed = a
        changed.outputGainDB = -6
        #expect(!gate.save(changed, for: "A", write: write))
        #expect(!activate(gate, "B", read: { _ in Issue.record("Switched"); return .missing }, write: write))
        #expect(!gate.save(a, for: "B", write: write))
        #expect(!activate(gate, nil, read: { _ in .failed }, write: write))
        #expect(gate.error?.contains("save") == true && gate.activeUID == nil)
        reject = false
        #expect(activate(gate, "B", read: { _ in .missing }, write: write, initial: { a }))
        #expect(writes == ["A", "A", "A", "A", "B"])
        #expect(stored == ["A": changed, "B": a])
        let reopened = ProfileHandoff()
        #expect(activate(reopened, "A", read: { stored[$0].map(StoreRead.value) ?? .failed },
                         apply: { $0 == changed }))
    }

    @Test func firstWriteAndDirtyReleaseCanRetrySeparately() {
        let gate = ProfileHandoff()
        #expect(!activate(gate, "A", read: { _ in .missing }, write: { _, _ in false }, initial: { a }))
        #expect(gate.error?.contains("save") == true)
        var restoredUID: String?
        #expect(activate(gate, "A", read: { _ in Issue.record("Reinitialized"); return .missing },
                         write: { profile, uid in restoredUID = uid; return profile == a }))
        #expect(restoredUID == "A" && gate.error == nil)
        #expect(!activate(gate, nil, read: { _ in .failed }, bind: { _ in false }))
        #expect(gate.activeUID == nil && gate.error != nil)
        #expect(!activate(gate, nil, read: { _ in .failed }, bind: { $0 == nil }))
        #expect(gate.activeUID == nil && gate.error == nil)
    }

    @Test func identityAndStoppedGraphAreMandatory() {
        let gate = ProfileHandoff()
        for uid in ["", "  ", "A"] {
            #expect(!activate(gate, uid, stopped: uid != "A", read: { _ in Issue.record("Early read"); return .missing }))
        }
        #expect(activate(gate, "A", read: { _ in .value(a) }))
        #expect(gate.accepts(uid: "A", managerUID: "A", outputUID: "A", sameInstance: true))
        #expect(!gate.accepts(uid: "A", managerUID: "A", outputUID: "A", sameInstance: false))
        #expect(!gate.accepts(uid: "A", managerUID: "B", outputUID: "A", sameInstance: true))
        #expect(!gate.accepts(uid: "A", managerUID: "A", outputUID: "B", sameInstance: true))
        #expect(activate(gate, "B", read: { _ in .value(a) }))
        #expect(!gate.accepts(uid: "A", managerUID: "A", outputUID: "A", sameInstance: true))
        #expect(!activate(gate, "C", read: { _ in .value(a) }, apply: { _ in false }))
        #expect(gate.activeUID == nil)
        #expect(ProfileHandoff.requiresAU(ready: false, selected: false, stateError: nil))
    }

    @Test func failedAUWritePinsInstanceAndRetriesOnlyOriginal() {
        let gate = ProfileHandoff()
        let store = MemoryCalibration()
        let owner = AUStateOwnership(store: store)
        #expect(activate(gate, "A", read: { _ in .value(a) }, bind: owner.setDeviceUID))
        #expect(owner.restore(pluginID: "P", factory: ["eq": 0]) { _ in })
        let revision = owner.revision
        func bind(_ uid: String?) -> Bool {
            ProfileHandoff.saveOwnedUnit(uid: owner.deviceUID, stateError: owner.issue?.rawValue,
                                         dirty: owner.hasUnsavedState) {
                owner.save(["eq": 7], pluginID: "P", revision: revision)
            } && owner.setDeviceUID(uid)
        }
        store.reject = true
        #expect(!activate(gate, "B", read: { _ in .missing }, bind: bind))
        #expect(owner.hasUnsavedState && owner.deviceUID == "A" && owner.revision == revision)
        #expect(gate.activeUID == nil && gate.error != nil)
        store.reject = false
        #expect(activate(gate, "B", read: { _ in .value(a) }, bind: bind))
        #expect(store.attempts == ["A", "A"])
        #expect(store.states["A"]?.storedValue?["eq"] as? Int == 7)
        var restored: Int?
        #expect(owner.restore(pluginID: "P", factory: ["eq": 0]) { restored = $0["eq"] as? Int })
        #expect(restored == 0)
        #expect(!owner.save(["eq": 7], pluginID: "P", revision: revision))
        #expect(store.states["B"] == nil)
    }

    @Test func failedReconfigurationCannotReuseLastSuccessfulRate() {
        #expect(!ProfileHandoff.canReuseUnit(allocated: false, currentRate: 96000, targetRate: 96000))
        #expect(!ProfileHandoff.canReuseUnit(allocated: true, currentRate: 48000, targetRate: 96000))
        #expect(ProfileHandoff.canReuseUnit(allocated: true, currentRate: 96000, targetRate: 96000))
    }

    @Test func unreadCalibrationBlocksWetButNotExplicitNone() {
        let store = MemoryCalibration()
        let owner = AUStateOwnership(store: store)
        #expect(owner.setDeviceUID("B"))
        for outcome in [StoreRead<[String: Any]>.unresolved, .failed, .invalid] {
            store.states["B"] = outcome
            #expect(!owner.restore(pluginID: "P", factory: ["eq": 0]) { _ in Issue.record("Fallback") })
            #expect(ProfileHandoff.requiresAU(ready: true, selected: false, stateError: owner.issue?.rawValue))
            #expect(ProfileHandoff.saveOwnedUnit(uid: owner.deviceUID, stateError: owner.issue?.rawValue,
                                                 dirty: owner.hasUnsavedState) { Issue.record("Unowned save"); return false })
            owner.invalidate()
            #expect(!ProfileHandoff.requiresAU(ready: true, selected: false, stateError: owner.issue?.rawValue))
        }
        store.states["B"] = .value(["eq": 3])
        var restored: Int?
        #expect(owner.restore(pluginID: "P", factory: nil) { restored = $0["eq"] as? Int })
        #expect(restored == 3)
        #expect(owner.issue == nil && store.attempts.isEmpty)
        #expect(ProfileHandoff.requiresAU(ready: true, selected: true, stateError: nil))
    }
}
