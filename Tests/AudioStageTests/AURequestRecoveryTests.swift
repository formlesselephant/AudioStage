import AudioToolbox
import Foundation
import Synchronization
import Testing
@testable import AudioStage

// No UserDefaults, files, AU discovery, component, listener, HAL, coordinator or AppController.
@MainActor private final class Memory: StoreValues, AUHostState {
    private var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func string(forKey key: String) -> String? { values[key] as? String }
    func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func float(forKey key: String) -> Float { values[key] as? Float ?? 0 }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func set(_ value: Bool, forKey key: String) { values[key] = value }
    func set(_ value: Float, forKey key: String) { values[key] = value }
    func removeObject(forKey key: String) { values[key] = nil }

    var lastSelectedPluginID: String?
    var isExplicitlyNoneSelected: Bool { lastSelectedPluginID == AUStateStore.nonePluginSentinel }
    var states: [String: [String: Any]] = ["AP": ["gain": Float(0.5)], "AQ": ["gain": Float(1)],
                                         "BP": ["gain": Float(0.25)], "BQ": ["gain": Float(0.75)]]
    var history: [String] = []
    var unreadable: String?
    var rejectWrites = false
    func saveState(_ state: [String: Any], forPluginID id: String, deviceUID uid: String?) -> Bool {
        guard let uid else { Issue.record("Global write"); return false }
        let key = uid + id
        history.append("write:\(key)=\(state["gain"] as? Float ?? -1)")
        guard !rejectWrites else { return false }
        states[key] = state
        return true
    }
    func readState(forPluginID id: String, deviceUID uid: String?) -> StoreRead<[String: Any]> {
        guard let uid else { Issue.record("Global read"); return .failed }
        let key = uid + id
        history.append("read:\(key)")
        if unreadable == key { return .invalid }
        return states[key].map(StoreRead.value) ?? .missing
    }
}

// Each synthetic instance owns a distinct signal. Only counters, not owners, survive retirement.
private final class Signal: Sendable {
    let label: String
    let calls = Atomic<Int>(0)
    let gain = Atomic<Float>(0.125)
    init(_ label: String) { self.label = label }
    func capture() -> AURenderBlock {
        { [self] flags, time, count, bus, output, pull in
            calls.wrappingAdd(1, ordering: .relaxed)
            guard let pull, pull(flags, time, count, bus, output) == noErr else { return -1 }
            let planes = UnsafeMutableAudioBufferListPointer(output)
            let factor = gain.load(ordering: .acquiring)
            for ear in 0..<2 {
                let data = planes[ear].mData!.assumingMemoryBound(to: Float.self)
                for i in 0..<Int(count) { data[i] *= factor }
            }
            return noErr
        }
    }
}

@MainActor private final class SyntheticUnit: AUHostUnit {
    let signal: Signal
    init(_ signal: Signal) { self.signal = signal }
    var fullState: [String: Any]? {
        get { ["gain": signal.gain.load(ordering: .acquiring)] }
        set { signal.gain.store(newValue?["gain"] as? Float ?? -1, ordering: .releasing) }
    }
    var renderBlock: AURenderBlock { signal.capture() }
    var renderResourcesAllocated = false
    func allocateRenderResources() throws { renderResourcesAllocated = true }
    func deallocateRenderResources() { renderResourcesAllocated = false }
    func resetRenderHistory() {}
}

@MainActor private final class Factory {
    var signals: [Signal] = []
    var duringQ: (@MainActor () async -> Void)?
    var failQ = false
    func make(_ d: AUPluginDescriptor) async throws -> any AUHostUnit {
        let s = Signal("\(d.id)#\(signals.count + 1)")
        signals.append(s)
        if d.id == "Q" {
            let interrupt = duringQ
            duringQ = nil
            await interrupt?()
            if failQ { throw AUPluginError.missingBusses }
        }
        return SyntheticUnit(s)
    }
}

@MainActor private final class OfflineSink: AURequestPipeline {
    let rt = RealtimeRenderEngine()
    var currentOutputDevice: OutputDeviceInfo?
    weak var owner: SyntheticUnit?
    var canConfigureWhileStopped: Bool { rt.gate.drained }
    var isAUDetached: Bool { !rt.hasAURenderBlock }
    var reject: Int?
    var attempts = 0
    var events: [String] = []
    var required = false
    init() {
        rt.gate.close()
        precondition(rt.gate.drained)
        rt.configureInput(TapInputLayout(aggregate: [2], physical: [], channels: 2, planar: false)!)
        rt.spatialMode = .off
        rt.setSampleRate(96_000)
        rt.isActive = true
    }
    func requireAU(_ required: Bool) {
        self.required = required
        rt.requireAU(required)
    }
    func detachAU() -> Bool { stoppedAU(nil, owner: nil); return true }
    func swapAU(_ unit: (any AUHostUnit)?, ifCurrent: @escaping @MainActor () -> Bool) async -> Bool {
        attempts += 1
        let target = (unit as? SyntheticUnit)?.signal.label ?? "-"
        guard reject != attempts, !Task.isCancelled, ifCurrent(), unit?.renderResourcesAllocated != false else {
            events.append("\(attempts):reject:\(target)")
            return false
        }
        events.append("\(attempts):ok:\(target)")
        stoppedAU(unit?.renderBlock, owner: unit)
        return true
    }
    func stoppedAU(_ block: AURenderBlock?, owner: (any AUHostUnit)?) {
        precondition(rt.gate.drained)
        rt.setAURenderBlock(block, owner: owner)
        self.owner = block == nil ? nil : owner as? SyntheticUnit
        events.append("commit:\(self.owner?.signal.label ?? "-")")
    }

    // Measure first and steady callbacks separately. No expected ID is passed to the renderer.
    func measure(_ signals: [Signal], retainedButRevoked: Bool) -> (String, Float, String) {
        precondition(rt.gate.drained)
        let x = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
        let y = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
        x.initialize(repeating: 0.25, count: 1024)
        y.initialize(repeating: 0, count: 1024)
        defer { x.deallocate(); y.deallocate() }
        var input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 4096, mData: x))
        var output = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 4096, mData: y))
        var stamp = AudioTimeStamp()
        let refs: [Float] = [0, 0.0625, 0.125, 0.1875, 0.25]
        var error = refs.map { _ in Float.zero }
        var first: Float = 0
        var deltas = signals.map { _ in 0 }
        var valid = true
        rt.gate.open()
        for block in 0..<20 {
            let before = signals.map { $0.calls.load(ordering: .acquiring) }
            y.update(repeating: .nan, count: 1024)
            let status = rt.processIO(inNow: &stamp, inInputData: &input, outOutputData: &output, session: rt.gate.session)
            if status != noErr { valid = false }
            for i in signals.indices {
                let delta = signals[i].calls.load(ordering: .acquiring) - before[i]
                deltas[i] += delta
                if delta != (!retainedButRevoked && signals[i] === owner?.signal ? 1 : 0) { valid = false }
            }
            if block == 0 { first = y[0] }
            for i in 0..<1024 {
                if !y[i].isFinite || ((retainedButRevoked || (required && owner == nil)) && y[i] != 0) { valid = false }
                if block >= 16 {
                    for j in refs.indices { error[j] = max(error[j], abs(y[i] - refs[j])) }
                }
            }
        }
        rt.gate.close()
        precondition(rt.gate.drained)
        let j = error.indices.min { error[$0] < error[$1] }!
        let calls = signals.indices.map { "\(signals[$0].label):\(deltas[$0])" }.joined(separator: ",")
        let actual = signals.indices.filter { deltas[$0] != 0 }.map { signals[$0].label }.joined(separator: ",")
        #expect(valid && error[j] < 1e-5, "invalid callback/owner or PCM outside reference bank")
        #expect(!rt.hasAUOutputFault)
        return (actual, refs[j], "first=\(first) steady=\(refs[j]) maxErr=\(error[j]) calls=[\(calls)] valid=\(valid)")
    }
}

@MainActor private final class Host: AURequestHost {
    let pipeline = OfflineSink()
    let factory: Factory
    let preferences: PreferencesStore
    let pluginManager: AUPluginManager
    let store: Memory
    let profiles = ProfileHandoff()
    var activeProfileDeviceUID: String? { profiles.activeUID }
    func confirmedProfileUID(sameInstance: Bool = true) -> String? {
        guard let uid = activeProfileDeviceUID,
              profiles.accepts(uid: uid, managerUID: pluginManager.activeDeviceUID,
                               outputUID: pipeline.currentOutputDevice?.uid, sameInstance: sameInstance) else { return nil }
        return uid
    }
    var activeLoadTask: Task<Void, Never>? {
        didSet { if let activeLoadTask { jobs.append(activeLoadTask) } }
    }
    var jobs: [Task<Void, Never>] = []
    var pluginLoadError: String?
    var canHostPluginNow = true
    var targetRate = 96_000.0
    var refreshes = 0
    var shown = "-"
    func applyActiveSettings() {}
    func invalidateWindow(hide: Bool) {}
    func presentUnit(_ unit: any AUHostUnit, name: String, open: Bool) {}
    func refreshAUUI() { refreshes += 1; shown = pluginLoadError ?? "-" }
    func pick(_ preset: HeadphonePreset) -> Bool {
        pluginLoadError = nil
        beginStoppedAUChange()
        _ = activateStoppedProfile(pipeline.currentOutputDevice)
        let ready = installPreset(preset)
        syncStoppedAU(ready: ready, rate: targetRate)
        syncPluginLifecycleForCurrentState()
        return ready
    }

    init(_ memory: Memory) {
        store = memory
        preferences = PreferencesStore(values: memory)
        preferences.enabledDeviceUIDs = ["A", "B"]
        let ports = Factory()
        factory = ports
        let catalog = ["P", "Q"].map {
            AUPluginDescriptor(id: $0, name: $0, manufacturer: "Synthetic", componentDescription: AudioComponentDescription())
        }
        pluginManager = AUPluginManager(isolated: memory, available: catalog, factory: { try await ports.make($0) })
        pluginManager.selectDescriptorWithoutLoading(pluginManager.preferredInitialPlugin())
    }
    func seed(_ uid: String, _ raw: String?) {
        preferences.saveDeviceProfile(preferences.currentSettingsProfile(selectedPluginID: raw), for: uid)
        #expect(preferences.deviceProfile(for: uid) != nil)
        #expect(preferences.deviceProfile(for: uid)?.selectedPluginID == raw)
    }
    func reconnect(_ uid: String) {
        precondition(pipeline.rt.gate.drained)
        pluginLoadError = nil
        let device = OutputDeviceInfo(id: 1, uid: uid, name: uid, sampleRate: targetRate, availableSampleRates: [48_000, 96_000])
        pipeline.currentOutputDevice = device
        pipeline.rt.setSampleRate(targetRate)
        beginStoppedAUChange()
        let ready = activateStoppedProfile(device)
        syncStoppedAU(ready: ready, rate: targetRate)
        syncPluginLifecycleForCurrentState()
    }
    func drain() async {
        var i = 0
        while i < jobs.count { await jobs[i].value; i += 1 }
    }
    func close() async {
        await drain()
        factory.duringQ = nil
        activeLoadTask = nil
        pipeline.stoppedAU(nil, owner: nil)
        pluginManager.unloadCurrentPlugin()
        pipeline.rt.isActive = false
    }
    var profile: String? { preferences.deviceProfile(for: activeProfileDeviceUID ?? "-")?.selectedPluginID }
    var selected: String? { pluginManager.selectedDescriptor?.id }
    var instance: SyntheticUnit? { pluginManager.audioUnit as? SyntheticUnit }
    func snapshot(_ label: String, retainedButRevoked: Bool = false) -> Reading {
        let (actual, pcm, metrics) = pipeline.measure(factory.signals, retainedButRevoked: retainedButRevoked)
        let owner = pipeline.owner?.signal.label ?? "-"
        let instanceName = instance?.signal.label ?? "-"
        let tasks = jobs.map { $0.isCancelled ? "X" : "O" }.joined()
        print("AUROW \(label) device=\(activeProfileDeviceUID ?? "-") global=\(store.lastSelectedPluginID ?? "-") deviceID=\(profile ?? "-") selected=\(selected ?? "-") instance=\(instanceName) owner=\(owner) required=\(pipeline.required) error=\(pluginLoadError ?? "-") refresh=\(refreshes):\(shown) rate=\(pluginManager.currentSampleRate) tasks=\(tasks) swaps=\(pipeline.attempts) \(pipeline.events) \(store.history) \(metrics)")
        #expect(pipeline.isAUDetached == (pipeline.owner == nil))
        #expect(pluginManager.activeDeviceUID == activeProfileDeviceUID)
        return Reading(executed: actual, owner: owner, instance: instanceName, pcm: pcm)
    }
}

private struct Reading {
    let executed: String, owner: String, instance: String
    let pcm: Float
    func matches(_ plugin: String?, _ reference: Float) -> Bool {
        if let plugin {
            return owner.hasPrefix(plugin + "#") && instance == owner && executed == owner && pcm == reference
        }
        return executed.isEmpty && owner == "-" && instance == "-" && pcm == reference
    }
}

@MainActor @Suite struct AURequestRecoveryTests {
    private func preset(_ h: Host, _ name: String, _ plugin: String?, gain: Float) -> HeadphonePreset {
        HeadphonePreset(id: UUID(), name: name, revision: UUID(),
            settings: PresetSettings(h.preferences.currentSettingsProfile(selectedPluginID: plugin)),
            pluginState: plugin == nil ? nil : ["gain": gain])
    }

    /// Same DAC throughout: EQ follows the preset, gains stay, and no outgoing edit leaks across.
    @Test func presetsSwitchOnOneDeviceWithoutMixingEQ() async {
        let h = await initial()
        h.pluginManager.onEdited = { uid in
            guard var link = h.preferences.presetLink(for: uid) else { return }
            link.pluginEdited = true
            h.preferences.setPresetLink(link, for: uid)
        }
        h.preferences.outputGainDB = -4
        let one = preset(h, "One", "P", gain: 0.25), two = preset(h, "Two", "Q", gain: 0.75), dry = preset(h, "Dry", nil, gain: 0)
        #expect(h.pick(one)); await h.drain()
        #expect(h.snapshot("preset/one").matches("P", 0.0625))
        #expect(h.preferences.presetLink(for: "A") == PresetLink(one))
        #expect(h.pluginManager.saveCurrentStateNow() && h.preferences.presetLink(for: "A")?.isEdited == false)

        h.instance?.fullState = ["gain": Float(1)] // An unsaved edit the user chose to give up.
        #expect(h.pluginManager.saveCurrentStateNow() && h.preferences.presetLink(for: "A")?.pluginEdited == true)
        #expect(h.pick(two)); await h.drain()
        #expect(h.snapshot("preset/two").matches("Q", 0.1875))
        #expect(h.preferences.presetLink(for: "A") == PresetLink(two), "outgoing edits must not mark the incoming preset")
        #expect(h.pick(one)); await h.drain()
        #expect(h.snapshot("preset/one-again").matches("P", 0.0625))
        h.instance?.fullState = ["gain": Float(1)]
        #expect(h.pick(one)); await h.drain()
        #expect(h.snapshot("preset/reverted").matches("P", 0.0625))
        #expect(h.pick(dry)); await h.drain()
        #expect(h.snapshot("preset/dry").matches(nil, 0.25) && !h.pipeline.required)
        #expect(h.preferences.outputGainDB == -4 && h.preferences.deviceProfile(for: "A")?.outputGainDB == -4)
        h.reconnect("A"); await h.drain()
        #expect(h.snapshot("preset/dry-reconnect").matches(nil, 0.25))
        await h.close()
    }

    @Test func missingPresetPluginStaysMutedAndRecoverable() async {
        let h = await initial()
        #expect(!h.pick(preset(h, "Gone", "Missing", gain: 0.5))); await h.drain()
        #expect(h.pluginLoadError != nil && h.pipeline.required)
        #expect(h.snapshot("preset/missing").matches(nil, 0))
        #expect(h.pick(preset(h, "One", "P", gain: 0.25))); await h.drain()
        #expect(h.snapshot("preset/recovered").matches("P", 0.0625) && h.pluginLoadError == nil)
        await h.close()
    }

    private func initial(_ rate: Double = 96_000) async -> Host {
        let h = Host(Memory())
        h.targetRate = rate
        h.seed("A", "P")
        h.reconnect("A")
        await h.drain()
        #expect(h.selected == "P" && h.instance === h.pipeline.owner && h.instance != nil)
        #expect(h.pipeline.attempts == 2 && h.pluginLoadError == nil)
        return h
    }

    private func controls(_ n: Int) async {
        let h = await initial()
        let p = h.snapshot("\(n)/control/AP")
        #expect(p.matches("P", 0.125) && !p.matches("P", 0.0625))
        h.selectPlugin(at: 1); await h.drain()
        let q = h.snapshot("\(n)/control/AQ")
        #expect(q.matches("Q", 0.25) && !q.matches(nil, 0.25) && !q.matches("P", 0.25))
        h.seed("B", AUStateStore.nonePluginSentinel); h.reconnect("B"); await h.drain()
        let none = h.snapshot("\(n)/control/None")
        #expect(none.matches(nil, 0.25) && !none.matches("Q", 0.25))
        h.seed("B", "P"); h.reconnect("A"); await h.drain(); h.reconnect("B"); await h.drain()
        let bp = h.snapshot("\(n)/control/BP")
        #expect(bp.matches("P", 0.0625) && !bp.matches("P", 0.125))
        await h.close()
    }

    private func profiles(_ n: Int, warm: Bool, raw: String?) async {
        let h: Host
        if warm { h = await initial() } else { h = Host(Memory()) }
        let key = "\(n)/B/\(warm ? "AP" : "empty")/\(raw ?? "nil")"
        h.seed("B", raw)
        h.reconnect("B"); await h.drain()
        let before = h.snapshot(key + "/before")
        #expect(h.profile == raw)
        if raw == "Q" { #expect(before.matches("Q", 0.1875) && h.selected == "Q") }
        if raw == AUStateStore.nonePluginSentinel { #expect(before.matches(nil, 0.25)) }
        if raw == nil && warm { #expect(!before.matches("P", 0.125)) }
        if raw == "Missing" {
            #expect(h.pluginLoadError != nil && h.shown != "-" && h.selected == nil, "\(key) visible missing target")
            #expect(h.pipeline.required && before.matches(nil, 0), "\(key) no substitution or dry output")
            h.reconnect("B"); await h.drain()
            #expect(h.snapshot(key + "/sameUID").matches(nil, 0) && h.pluginLoadError != nil)
        }
        h.persistCurrentDeviceProfile()
        let after = h.profile
        print("AUSAVE \(key) saved=\(after ?? "-")")
        if raw != nil { #expect(after == raw, "\(key) explicit device choice must survive save") }
        let memory = h.store
        await h.close()
        let rebuilt = Host(memory)
        rebuilt.reconnect("B"); await rebuilt.drain()
        let readback = rebuilt.snapshot(key + "/rebuilt")
        #expect(rebuilt.profile == after)
        if raw == "Q" { #expect(readback.matches("Q", 0.1875)) }
        if raw == AUStateStore.nonePluginSentinel { #expect(readback.matches(nil, 0.25)) }
        if raw == "Missing" {
            #expect(rebuilt.profile == raw && readback.matches(nil, 0) && rebuilt.pluginLoadError != nil, "\(key) rebuild")
            rebuilt.selectNonePlugin(); await rebuilt.drain()
            #expect(rebuilt.snapshot(key + "/explicitNone").matches(nil, 0.25))
            #expect(rebuilt.profile == AUStateStore.nonePluginSentinel && rebuilt.pluginLoadError == nil)
            #expect(memory.lastSelectedPluginID == AUStateStore.nonePluginSentinel)
        }
        await rebuilt.close()
    }

    private func rapid(_ n: Int, late: Bool) async {
        let h = await initial()
        let key = "\(n)/PQP/\(late ? "instantiating" : "submitted")"
        if late {
            h.factory.duringQ = { [weak h] in
                // Re-enter only at the external instantiate await, after unloading P.
                await Task { @MainActor in h?.selectPlugin(at: 0) }.value
            }
        }
        h.selectPlugin(at: 1)
        let q = h.activeLoadTask
        if !late { h.selectPlugin(at: 0) }
        await h.drain()
        let r = h.snapshot(key)
        #expect(q?.isCancelled == true, "\(key) Q cancelled")
        #expect(r.matches("P", 0.125) && h.selected == "P" && h.profile == "P", "\(key) final P")
        await h.close()
    }

    private func recovery(_ n: Int, refusal: Int) async {
        let h = await initial()
        let key = "\(n)/reject/\(refusal)"
        if refusal == 0 { h.factory.failQ = true } else { h.pipeline.reject = h.pipeline.attempts + refusal }
        h.selectPlugin(at: 1); await h.drain()
        let failed = h.snapshot(key + "/failed", retainedButRevoked: refusal == 1)
        if refusal == 1 {
            #expect(failed.owner.hasPrefix("P#") && failed.instance == failed.owner)
            #expect(failed.executed.isEmpty && failed.pcm == 0, "Retained P is not authorized for Q")
        } else {
            #expect(h.pipeline.required && failed.executed.isEmpty && failed.pcm == 0)
        }
        #expect(h.pluginLoadError != nil && h.shown != "-", "\(key) visible failure")
        h.persistCurrentDeviceProfile()
        #expect(h.profile == "Q" && h.store.lastSelectedPluginID == "Q", "\(key) save the request, not the old owner")
        h.factory.failQ = false
        h.pipeline.reject = nil
        h.selectPlugin(at: 1); await h.drain()
        let retry = h.snapshot(key + "/retry")
        #expect(retry.matches("Q", 0.25) && h.profile == "Q" && h.pluginLoadError == nil, "\(key) retry")
        h.syncPluginLifecycleForCurrentState(); await h.drain()
        let synced = h.snapshot(key + "/sync")
        #expect(synced.matches("Q", 0.25), "\(key) lifecycle")
        h.reconnect("A"); await h.drain()
        let restart = h.snapshot(key + "/reconnect")
        #expect(restart.matches("Q", 0.25), "\(key) stopped sync")
        await h.close()
    }

    private func rate(_ n: Int, pending: Bool) async {
        let h = await initial(48_000)
        let routes = RouteTransactions()
        let key = "\(n)/rate/\(pending ? "instantiating" : "complete")"
        // Only the real route worker yields; no fabricated delay inside the request path.
        let route: @MainActor () async -> Void = { [weak h] in
            routes.submit(.init(rate: 96_000)) { [weak h] request in
                guard let h, let rate = request.rate else { return }
                print("AUROUTE \(key) previous=\(h.pluginManager.currentSampleRate) selected=\(h.selected ?? "-") instance=\(h.instance?.signal.label ?? "-") next=\(rate)")
                h.targetRate = rate
                h.reconnect("A")
            }
            await routes.drain()
        }
        if pending { h.factory.duringQ = route }
        h.selectPlugin(at: 1); await h.drain()
        if !pending { await route(); await h.drain() }
        await routes.drain()
        let r = h.snapshot(key)
        #expect(h.pluginManager.currentSampleRate == 96_000)
        #expect(r.matches("Q", 0.25) && h.profile == "Q", "\(key) Q survives rate request")
        await h.close()
    }

    @Test func missingGlobalDoesNotSeedNoneOrAnAvailablePlugin() async {
        let memory = Memory()
        memory.lastSelectedPluginID = "Missing"
        let h = Host(memory)
        h.reconnect("A"); await h.drain()
        #expect(h.profile == "Missing" && h.pluginLoadError != nil && h.pipeline.required)
        #expect(h.snapshot("global/missing").matches(nil, 0))
        h.selectPlugin(at: 1); await h.drain()
        #expect(h.snapshot("global/explicitQ").matches("Q", 0.25))
        #expect(h.profile == "Q" && h.pluginLoadError == nil)
        await h.close()
    }

    @Test func failedNoneDetachKeepsOwnerButDoesNotRenderIt() async {
        let h = await initial()
        h.pipeline.reject = h.pipeline.attempts + 1
        h.selectNonePlugin(); await h.drain()
        let failed = h.snapshot("None/failed", retainedButRevoked: true)
        #expect(failed.owner.hasPrefix("P#") && failed.instance == failed.owner)
        #expect(failed.executed.isEmpty && failed.pcm == 0)
        h.pipeline.reject = nil
        h.selectNonePlugin(); await h.drain()
        #expect(h.snapshot("None/retry").matches(nil, 0.25))
        await h.close()
    }

    @Test func pendingNoneSurvivesRateChangeAndRestart() async {
        let h = await initial(48_000)
        h.selectNonePlugin()
        h.targetRate = 96_000
        h.reconnect("A"); await h.drain()
        #expect(h.snapshot("None/rate").matches(nil, 0.25))
        #expect(h.profile == AUStateStore.nonePluginSentinel)
        await h.close()
        let rebuilt = Host(h.store)
        rebuilt.reconnect("A"); await rebuilt.drain()
        #expect(rebuilt.snapshot("None/restart").matches(nil, 0.25))
        #expect(!rebuilt.pipeline.required && rebuilt.profile == AUStateStore.nonePluginSentinel)
        await rebuilt.close()
    }

    @Test func dirtyOwnerAndUnreadableStateRemainProtected() async {
        let h = await initial()
        h.store.rejectWrites = true
        h.selectPlugin(at: 1); await h.drain()
        #expect(h.pluginManager.hasUnsavedState && h.profile == "P")
        #expect(h.snapshot("dirty").matches("P", 0.125))
        h.store.rejectWrites = false
        // Retry the dirty owner while stopped; the new graph also starts with a clean limiter delay.
        h.reconnect("A"); await h.drain()
        #expect(!h.pluginManager.hasUnsavedState && h.profile == "P")
        h.store.unreadable = "AQ"
        h.selectPlugin(at: 1); await h.drain()
        #expect(h.pluginManager.stateError != nil && h.pipeline.required)
        #expect(h.snapshot("unreadable").matches(nil, 0))
        h.selectNonePlugin(); await h.drain()
        #expect(h.snapshot("unreadable/None").matches(nil, 0.25))
        #expect(!h.store.history.contains { $0.hasPrefix("write:AQ") })
        await h.close()
    }

    @Test func evidence() async {
        for n in 1...2 { await controls(n) }
        for n in 1...2 {
            for warm in [false, true] {
                for raw: String? in ["Missing", nil, AUStateStore.nonePluginSentinel, "Q"] {
                    await profiles(n, warm: warm, raw: raw)
                }
            }
            for late in [false, true] { await rapid(n, late: late) }
            for refusal in 0...2 { await recovery(n, refusal: refusal) }
            for pending in [false, true] { await rate(n, pending: pending) }
        }
    }
}
