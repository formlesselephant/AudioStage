import AudioToolbox
import AVFAudio
import Foundation

struct AUPluginDescriptor: Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let manufacturer: String
    let componentDescription: AudioComponentDescription

    var menuTitle: String {
        if manufacturer.isEmpty || name.localizedCaseInsensitiveContains(manufacturer) {
            return name
        }
        return "\(manufacturer): \(name)"
    }


    var isAppleBuiltIn: Bool {
        componentDescription.componentManufacturer == kAudioUnitManufacturer_Apple
    }

    static func == (lhs: AUPluginDescriptor, rhs: AUPluginDescriptor) -> Bool {
        lhs.id == rhs.id
    }

    static func makeID(from desc: AudioComponentDescription) -> String {
        "\(fourCC(desc.componentType))-\(fourCC(desc.componentSubType))-\(fourCC(desc.componentManufacturer))"
    }

    private static func fourCC(_ value: OSType) -> String {
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ]
        if bytes.allSatisfy({ $0 >= 32 && $0 <= 126 }), let str = String(bytes: bytes, encoding: .ascii) {
            return str
        }
        return String(format: "%08X", value)
    }
}

enum AUPluginError: LocalizedError, Sendable {
    case invalidAudioFormat(Double)
    case missingBusses

    var errorDescription: String? {
        switch self {
        case .invalidAudioFormat(let rate):
            return "Failed to create stereo Float32 format at \(rate) Hz"
        case .missingBusses:
            return "Audio Unit does not expose stereo input and output busses"
        }
    }
}

@MainActor
protocol AUStateStorage: AnyObject {
    func readState(forPluginID pluginID: String, deviceUID: String?) -> StoreRead<[String: Any]>
    func saveState(_ fullState: [String: Any], forPluginID pluginID: String, deviceUID: String?) -> Bool
}

@MainActor
protocol AUHostState: AUStateStorage {
    var lastSelectedPluginID: String? { get set }
    var isExplicitlyNoneSelected: Bool { get }
    func assignState(_ state: [String: Any], forPluginID pluginID: String, deviceUID: String) -> Bool
}

extension AUHostState {
    func assignState(_ state: [String: Any], forPluginID pluginID: String, deviceUID: String) -> Bool {
        saveState(state, forPluginID: pluginID, deviceUID: deviceUID)
    }
}

extension AUStateStore: AUHostState {}

@MainActor
protocol AUHostUnit: AUTransientOwner {
    var fullState: [String: Any]? { get set }
    var renderBlock: AURenderBlock { get }
    var renderResourcesAllocated: Bool { get }
    func allocateRenderResources() throws
    func deallocateRenderResources()
}

extension AUAudioUnit: AUHostUnit {}

enum AUStateIssue: String, LocalizedError {
    case unknownDevice = "Cannot restore Audio Unit settings without an output device."
    case invalid = "Audio Unit settings are damaged. Repair them or choose None."
    case failed = "Could not read Audio Unit settings. Reconnect to retry or choose None."
    case unresolved = "Previous Audio Unit settings have no known device. Choose None to continue."
    case noDefault = "No clean Audio Unit state is available. Reload the plugin or choose None."
    case saveFailed = "Could not save Audio Unit settings. Reconnect to retry."

    var errorDescription: String? { rawValue }
}

/// A revision spans one instance and device. Only a successful restore grants write access.
@MainActor
final class AUStateOwnership {
    private let store: any AUStateStorage
    private(set) var deviceUID: String?
    private(set) var revision: UInt64 = 0
    private(set) var ownerID: String?
    private(set) var issue: AUStateIssue? {
        didSet { if issue != oldValue { onStateError(issue?.rawValue) } }
    }
    var onStateError: (String?) -> Void = { _ in }
    var hasUnsavedState: Bool { issue == .saveFailed }

    init(store: any AUStateStorage) {
        self.store = store
    }

    // A shallow dictionary copy may still share mutable data with the live unit.
    static func factorySnapshot(_ state: [String: Any]?) -> [String: Any]? {
        guard let state, PropertyListSerialization.propertyList(state, isValidFor: .binary) else { return nil }
        return CFPropertyListCreateDeepCopy(nil, state as NSDictionary, 0) as? [String: Any]
    }

    @discardableResult
    func setDeviceUID(_ uid: String?) -> Bool {
        guard deviceUID != uid else { return true }
        guard !hasUnsavedState else { return false }
        deviceUID = uid
        invalidate()
        return true
    }

    func invalidate(clearError: Bool = true) {
        revision &+= 1
        ownerID = nil
        if clearError { issue = nil }
    }

    func restore(pluginID: String, factory: [String: Any]?, apply: ([String: Any]) -> Void) -> Bool {
        guard ownerID == nil else { return ownerID == pluginID }
        guard let deviceUID, !deviceUID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            issue = .unknownDevice
            return false
        }
        switch store.readState(forPluginID: pluginID, deviceUID: deviceUID) {
        case .value(let state): apply(state)
        case .missing:
            guard let factory else { issue = .noDefault; return false }
            apply(factory)
        case .invalid: issue = .invalid; return false
        case .failed: issue = .failed; return false
        case .unresolved: issue = .unresolved; return false
        }
        ownerID = pluginID
        issue = nil
        return true
    }

    func save(_ state: @autoclosure () -> [String: Any]?, pluginID: String, revision: UInt64) -> Bool {
        guard revision == self.revision, ownerID == pluginID, let deviceUID else { return false }
        guard let state = state(), store.saveState(state, forPluginID: pluginID, deviceUID: deviceUID) else {
            issue = .saveFailed
            return false
        }
        issue = nil
        return true
    }
}

/// Compare what can be heard. Full state also holds window size and the selected band,
/// so it only decides for units that publish no parameters.
@MainActor
struct PluginReference {
    private let values: [UInt64: Float]
    private let steps: [UInt64: Float]
    private let state: [String: Any]?

    init(_ unit: any AUHostUnit) {
        let parameters = ((unit as? AUAudioUnit)?.parameterTree?.allParameters ?? []).filter {
            $0.flags.contains(.flag_IsWritable) && !$0.flags.contains(.flag_MeterReadOnly)
        }
        values = Dictionary(parameters.map { ($0.address, $0.value) }, uniquingKeysWith: { a, _ in a })
        steps = Dictionary(parameters.map { ($0.address, max(($0.maxValue - $0.minValue) * 1e-5, 1e-6)) },
                           uniquingKeysWith: { a, _ in a })
        state = values.isEmpty ? AUStateOwnership.factorySnapshot(unit.fullState) : nil
    }

    func matches(_ other: PluginReference) -> Bool {
        if values.isEmpty || other.values.isEmpty {
            guard values.isEmpty, other.values.isEmpty else { return false }
            return (state as NSDictionary?) == (other.state as NSDictionary?)
        }
        guard values.count == other.values.count else { return false }
        return values.allSatisfy { address, value in
            guard let now = other.values[address] else { return false }
            return now == value || abs(now - value) <= (steps[address] ?? 0)
        }
    }
}

@MainActor
final class AUPluginManager {
    var onPluginInvalidated: (String) -> Void = { _ in }
    /// The live settings no longer match what was restored for this device UID.
    var onEdited: (String) -> Void = { _ in }

    private let stateStore: any AUHostState
    private let factory: (@MainActor (AUPluginDescriptor) async throws -> any AUHostUnit)?
    private let ownership: AUStateOwnership

    private(set) var availablePlugins: [AUPluginDescriptor] = []
    // A request can outlive discovery, a rate change, or a rejected swap. Never relabel
    // the outgoing instance: its state must still be written under its own descriptor.
    private(set) var requestedPluginID: String?
    private(set) var selectedDescriptor: AUPluginDescriptor?
    var requiresPlugin: Bool { requestedPluginID != nil && !isExplicitlyNoneSelected }
    var requestedDescriptor: AUPluginDescriptor? {
        guard requiresPlugin else { return nil }
        return availablePlugins.first { $0.id == requestedPluginID }
    }
    private(set) var audioUnit: (any AUHostUnit)?
    private(set) var currentSampleRate: Double = 48_000
    var activeDeviceUID: String? { ownership.deviceUID }
    var stateIssue: AUStateIssue? { ownership.issue }
    var stateError: String? { ownership.issue?.rawValue }
    var hasUnsavedState: Bool { ownership.hasUnsavedState }
    /// UI notification only; do not change the route from this callback.
    var onStateError: (String?) -> Void {
        get { ownership.onStateError }
        set { ownership.onStateError = newValue }
    }

    private var factoryDefaultState: [String: Any]?
    /// Only for a themed unit, whose editor needs the AudioUnit. Releasing the node disposes
    /// that unit, so it stays until the unload that follows a detach.
    private var unitNode: AVAudioUnit?
    private var parameterObserverToken: AUParameterObserverToken?
    private var invalidationObserver: NSObjectProtocol?
    private var debouncedSaveTask: Task<Void, Never>?
    private var reference: PluginReference?
    private var referenceTask: Task<Void, Never>?
    /// Some units keep adjusting parameters briefly after a restore. That is not a user edit.
    private let settleTime: Duration?

    /// No component discovery, notifications or real storage for an isolated host.
    init(isolated store: any AUHostState, available: [AUPluginDescriptor],
         factory: @escaping @MainActor (AUPluginDescriptor) async throws -> any AUHostUnit) {
        stateStore = store
        requestedPluginID = store.lastSelectedPluginID
        ownership = AUStateOwnership(store: store)
        availablePlugins = available
        self.factory = factory
        settleTime = nil
    }

    init(stateStore: AUStateStore) {
        factory = nil
        settleTime = .milliseconds(500)
        self.stateStore = stateStore
        requestedPluginID = stateStore.lastSelectedPluginID
        ownership = AUStateOwnership(store: stateStore)
        refreshAvailablePlugins()
        installInvalidationObserver()
    }

    func node(for unit: AUAudioUnit) -> AVAudioUnit? {
        unitNode?.auAudioUnit === unit ? unitNode : nil
    }

    func refreshAvailablePlugins() {
        let searchDescription = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: 0,
            componentManufacturer: 0,
            componentFlags: 0,
            componentFlagsMask: 0
        )

        let components = AVAudioUnitComponentManager.shared().components(matching: searchDescription)
        var seen = Set<String>()
        var descriptors: [AUPluginDescriptor] = []

        for component in components {
            let desc = component.audioComponentDescription
            let id = AUPluginDescriptor.makeID(from: desc)
            guard seen.insert(id).inserted else { continue }
            descriptors.append(
                AUPluginDescriptor(
                    id: id,
                    name: component.name,
                    manufacturer: component.manufacturerName,
                    componentDescription: desc
                )
            )
        }

        // Third-party Audio Units first, then Apple built-in effects, alphabetically.
        descriptors.sort { lhs, rhs in
            if lhs.isAppleBuiltIn != rhs.isAppleBuiltIn {
                return !lhs.isAppleBuiltIn
            }
            return lhs.menuTitle.localizedCaseInsensitiveCompare(rhs.menuTitle) == .orderedAscending
        }

        availablePlugins = descriptors
    }

    var isExplicitlyNoneSelected: Bool {
        requestedPluginID == AUStateStore.nonePluginSentinel
    }

    func preferredInitialPlugin() -> AUPluginDescriptor? { requestedDescriptor }

    func rememberRequest(_ id: String) {
        requestedPluginID = id
        stateStore.lastSelectedPluginID = id
    }

    /// Also runs for a same-UID restart, where ProfileHandoff intentionally skips the read.
    /// A different UID has already saved the previous owner and revoked its write access.
    func alignStoppedSelection() -> Bool {
        let target = requestedDescriptor
        if selectedDescriptor == target, requiresPlugin || stateError == nil { return true }
        if ownership.ownerID != nil && !saveCurrentStateNow() { return false }
        guard unloadInstanceKeepingSelection() else { return false }
        selectedDescriptor = target
        return true
    }

    func selectDescriptorWithoutLoading(_ descriptor: AUPluginDescriptor?) {
        guard audioUnit == nil else { return }
        if selectedDescriptor != descriptor { ownership.invalidate() }
        selectedDescriptor = descriptor
        if let descriptor { rememberRequest(descriptor.id) }
    }

    /// Updates the active device context for per-device plugin state persistence.
    /// Call `saveCurrentStateNow()` for the outgoing device BEFORE calling this method.
    @discardableResult
    func setActiveDeviceUID(_ deviceUID: String?) -> Bool {
        guard activeDeviceUID != deviceUID else { return true }
        guard ownership.setDeviceUID(deviceUID) else { return false }
        debouncedSaveTask?.cancel()
        debouncedSaveTask = nil
        return true
    }

    /// Only while stopped. A failed read stays pending, including for same-UID retries.
    @discardableResult
    func applyPendingDeviceStateIfNeeded() -> Bool {
        guard let unit = audioUnit, let descriptor = selectedDescriptor else { return stateError == nil }
        guard ownership.ownerID == nil else { return ownership.ownerID == descriptor.id }
        removeParameterObserver(from: unit)
        guard restoreState(for: unit, pluginID: descriptor.id) else { return false }
        installParameterObserver(for: unit)
        return true
    }

    @discardableResult
    func selectNonePlugin(saveCurrent: Bool = true) -> Bool {
        if saveCurrent { saveCurrentStateNow() }
        guard unloadInstanceKeepingSelection() else { return false }
        selectedDescriptor = nil
        rememberRequest(AUStateStore.nonePluginSentinel)
        return true
    }

    func loadPlugin(_ descriptor: AUPluginDescriptor, sampleRate: Double) async throws -> any AUHostUnit {
        saveCurrentStateNow()
        guard !hasUnsavedState else { throw AUStateIssue.saveFailed }
        unloadInstanceKeepingSelection(clearError: false)
        let revision = ownership.revision

        let instantiated: any AUHostUnit
        var node: AVAudioUnit?
        if let factory {
            instantiated = try await factory(descriptor)
        } else if EqualizerTheme.hosts(descriptor.componentDescription) {
            let themed = try await AVAudioUnit.instantiate(with: descriptor.componentDescription, options: [])
            node = themed
            instantiated = themed.auAudioUnit
        } else {
            instantiated = try await AUAudioUnit.instantiate(with: descriptor.componentDescription, options: [])
        }

        // A superseded instantiation must not replace the owner of a live render block.
        try Task.checkCancellation()
        guard revision == ownership.revision, requestedPluginID == descriptor.id else { throw CancellationError() }
        factoryDefaultState = AUStateOwnership.factorySnapshot(instantiated.fullState)

        try configureFormatAndAllocate(instantiated, sampleRate: sampleRate, restorePluginID: descriptor.id)

        audioUnit = instantiated
        unitNode = node
        selectedDescriptor = descriptor
        currentSampleRate = sampleRate

        installParameterObserver(for: instantiated)
        return instantiated
    }

    /// Re-allocates the active AU render resources in-place for a new sample rate without
    /// destroying the instance or closing an open plugin UI window.
    func updateSampleRate(_ newSampleRate: Double) throws -> AURenderBlock? {
        guard let unit = audioUnit, let descriptor = selectedDescriptor else {
            currentSampleRate = newSampleRate
            return nil
        }

        if abs(currentSampleRate - newSampleRate) < 0.5, unit.renderResourcesAllocated {
            guard applyPendingDeviceStateIfNeeded() else { throw ownership.issue ?? .failed }
            if hasUnsavedState && !saveCurrentStateNow() { throw AUStateIssue.saveFailed }
            return unit.renderBlock
        }

        // Never save a previous device's state before configuring a pending target.
        if ownership.ownerID != nil && !saveCurrentStateNow() { throw AUStateIssue.saveFailed }
        // Same settings at a new rate. Edits made right after the switch still count.
        let kept = ownership.ownerID == descriptor.id ? reference : nil
        removeParameterObserver(from: unit)
        ownership.invalidate(clearError: false)
        unit.deallocateRenderResources()
        try configureFormatAndAllocate(unit, sampleRate: newSampleRate, restorePluginID: descriptor.id)
        if let kept, ownership.ownerID == descriptor.id {
            forgetReference()
            reference = kept
        }
        currentSampleRate = newSampleRate
        installParameterObserver(for: unit)
        return unit.renderBlock
    }

    @discardableResult
    func saveCurrentStateNow() -> Bool {
        debouncedSaveTask?.cancel()
        debouncedSaveTask = nil
        return saveState(revision: ownership.revision)
    }

    // MARK: - Headphone presets

    /// Live settings when this device owns them, otherwise its stored working copy.
    func currentState() -> [String: Any]? {
        guard let id = requestedPluginID, requiresPlugin else { return nil }
        if let unit = audioUnit, ownership.ownerID == id { return AUStateOwnership.factorySnapshot(unit.fullState) }
        guard let uid = activeDeviceUID else { return nil }
        return stateStore.readState(forPluginID: id, deviceUID: uid).storedValue
    }

    /// Only while stopped, after the outgoing settings were saved or given up. The live
    /// unit loses its owner here and is restored again from this copy.
    func replaceState(_ state: [String: Any], forPluginID id: String) -> Bool {
        guard let uid = activeDeviceUID, !hasUnsavedState else { return false }
        debouncedSaveTask?.cancel()
        debouncedSaveTask = nil
        forgetReference()
        ownership.invalidate()
        return stateStore.assignState(state, forPluginID: id, deviceUID: uid)
    }

    /// The live settings were just written to a preset.
    func markAsReference() {
        guard let unit = audioUnit, ownership.ownerID != nil else { return }
        forgetReference()
        reference = PluginReference(unit)
    }

    private func forgetReference() {
        referenceTask?.cancel()
        referenceTask = nil
        reference = nil
    }

    private func trackEdits(of unit: any AUHostUnit) {
        forgetReference()
        guard let settleTime else { reference = PluginReference(unit); return }
        referenceTask = Task { @MainActor [weak self, weak unit] in
            try? await Task.sleep(for: settleTime)
            guard !Task.isCancelled, let self, let unit, self.audioUnit === unit else { return }
            self.reference = PluginReference(unit)
        }
    }

    private func noteEdits() {
        guard let unit = audioUnit, ownership.ownerID != nil, let uid = activeDeviceUID,
              let reference, !reference.matches(PluginReference(unit)) else { return }
        onEdited(uid)
    }

    private func saveState(revision: UInt64) -> Bool {
        guard let unit = audioUnit, let descriptor = selectedDescriptor else { return true }
        noteEdits()
        return ownership.save(unit.fullState, pluginID: descriptor.id, revision: revision)
    }

    @discardableResult
    func unloadInstanceKeepingSelection(clearError: Bool = true) -> Bool {
        guard !hasUnsavedState else { return false }
        debouncedSaveTask?.cancel()
        debouncedSaveTask = nil
        ownership.invalidate(clearError: clearError)
        forgetReference()
        factoryDefaultState = nil

        if let unit = audioUnit {
            removeParameterObserver(from: unit)
            if unit.renderResourcesAllocated {
                unit.deallocateRenderResources()
            }
        }
        audioUnit = nil
        unitNode = nil
        return true
    }

    func unloadCurrentPlugin() {
        guard unloadInstanceKeepingSelection() else { return }
        selectedDescriptor = nil
    }

    private func configureFormatAndAllocate(
        _ unit: any AUHostUnit,
        sampleRate: Double,
        restorePluginID: String
    ) throws {
        if let native = unit as? AUAudioUnit { try configureBusses(native, sampleRate: sampleRate) }
        guard restoreState(for: unit, pluginID: restorePluginID) else { throw ownership.issue ?? .failed }
        do {
            try unit.allocateRenderResources()
        } catch {
            ownership.invalidate()
            throw error
        }
    }

    private func configureBusses(_ unit: AUAudioUnit, sampleRate: Double) throws {
        guard unit.inputBusses.count > 0, unit.outputBusses.count > 0 else {
            throw AUPluginError.missingBusses
        }
        guard let format = AVAudioFormat(
            standardFormatWithSampleRate: sampleRate,
            channels: 2
        ) else {
            throw AUPluginError.invalidAudioFormat(sampleRate)
        }

        try unit.inputBusses[0].setFormat(format)
        try unit.outputBusses[0].setFormat(format)
        unit.inputBusses[0].isEnabled = true
        unit.outputBusses[0].isEnabled = true
        unit.maximumFramesToRender = AUAudioFrameCount(RealtimeRenderEngine.maxFrames)
    }

    private func restoreState(for unit: any AUHostUnit, pluginID: String) -> Bool {
        ownership.restore(pluginID: pluginID, factory: factoryDefaultState) { unit.fullState = $0; trackEdits(of: unit) }
    }

    private func installInvalidationObserver() {
        let name = NSNotification.Name(rawValue: String(kAudioComponentInstanceInvalidationNotification))
        invalidationObserver = NotificationCenter.default.addObserver(
            forName: name,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let invalidatedID = (notification.object as AnyObject?).map(ObjectIdentifier.init)
            Task { @MainActor [weak self] in
                self?.handleComponentInvalidation(invalidatedID)
            }
        }
    }

    private func handleComponentInvalidation(_ invalidatedID: ObjectIdentifier?) {
        guard let activeUnit = audioUnit else { return }
        if let invalidatedID, invalidatedID != ObjectIdentifier(activeUnit) {
            return
        }
        let crashedName = selectedDescriptor?.name ?? "Audio Unit"
        debouncedSaveTask?.cancel()
        debouncedSaveTask = nil
        ownership.invalidate()
        factoryDefaultState = nil
        removeParameterObserver(from: activeUnit)
        audioUnit = nil
        onPluginInvalidated(crashedName)
    }

    private func removeParameterObserver(from unit: any AUHostUnit) {
        guard let token = parameterObserverToken else { return }
        (unit as? AUAudioUnit)?.parameterTree?.removeParameterObserver(token)
        parameterObserverToken = nil
    }

    private func installParameterObserver(for unit: any AUHostUnit) {
        guard let tree = (unit as? AUAudioUnit)?.parameterTree else { return }
        let revision = ownership.revision
        parameterObserverToken = Self.addParameterObserver(to: tree) { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedSave(revision: revision)
            }
        }
    }

    /// Created outside @MainActor so Swift 6 does not insert a main-queue runtime
    /// assertion into the closure invoked on `AUParameterTree.observationQueue`.
    private nonisolated static func addParameterObserver(
        to tree: AUParameterTree,
        onChange: @escaping @Sendable () -> Void
    ) -> AUParameterObserverToken {
        tree.token(byAddingParameterObserver: { _, _ in
            onChange()
        })
    }

    private func scheduleDebouncedSave(revision: UInt64) {
        guard revision == ownership.revision, ownership.ownerID != nil else { return }
        debouncedSaveTask?.cancel()
        debouncedSaveTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(500))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            _ = self?.saveState(revision: revision)
        }
    }
}
