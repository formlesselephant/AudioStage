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

    var isPreferredEQMachine: Bool {
        let combined = "\(manufacturer) \(name)"
        return combined.localizedCaseInsensitiveContains("EQ Machine")
            || combined.localizedCaseInsensitiveContains("AIAIAI")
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
final class AUPluginManager {
    var onPluginInvalidated: (String) -> Void = { _ in }

    private let stateStore: AUStateStore

    private(set) var availablePlugins: [AUPluginDescriptor] = []
    private(set) var selectedDescriptor: AUPluginDescriptor?
    private(set) var audioUnit: AUAudioUnit?
    private(set) var currentSampleRate: Double = 48_000

    private var parameterObserverToken: AUParameterObserverToken?
    private var invalidationObserver: NSObjectProtocol?
    private var debouncedSaveTask: Task<Void, Never>?

    init(stateStore: AUStateStore) {
        self.stateStore = stateStore
        refreshAvailablePlugins()
        installInvalidationObserver()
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

        // Preferred EQ Machine first, then third-party effects, then Apple built-in effects.
        descriptors.sort { lhs, rhs in
            if lhs.isPreferredEQMachine != rhs.isPreferredEQMachine {
                return lhs.isPreferredEQMachine
            }
            if lhs.isAppleBuiltIn != rhs.isAppleBuiltIn {
                return !lhs.isAppleBuiltIn
            }
            return lhs.menuTitle.localizedCaseInsensitiveCompare(rhs.menuTitle) == .orderedAscending
        }

        availablePlugins = descriptors
    }

    var isExplicitlyNoneSelected: Bool {
        stateStore.isExplicitlyNoneSelected
    }

    func preferredInitialPlugin() -> AUPluginDescriptor? {
        if stateStore.isExplicitlyNoneSelected {
            return nil
        }
        if let savedID = stateStore.lastSelectedPluginID,
           let saved = availablePlugins.first(where: { $0.id == savedID })
        {
            return saved
        }
        return availablePlugins.first(where: { $0.isPreferredEQMachine })
    }

    func selectDescriptorWithoutLoading(_ descriptor: AUPluginDescriptor?) {
        selectedDescriptor = descriptor
        if let descriptor {
            stateStore.lastSelectedPluginID = descriptor.id
        }
    }

    func selectNonePlugin() {
        saveCurrentStateNow()
        unloadInstanceKeepingSelection()
        selectedDescriptor = nil
        stateStore.lastSelectedPluginID = AUStateStore.nonePluginSentinel
    }

    func loadPlugin(_ descriptor: AUPluginDescriptor, sampleRate: Double) async throws -> AUAudioUnit {
        saveCurrentStateNow()
        unloadInstanceKeepingSelection()

        let instantiated = try await AUAudioUnit.instantiate(
            with: descriptor.componentDescription,
            options: []
        )

        try configureFormatAndAllocate(instantiated, sampleRate: sampleRate, restorePluginID: descriptor.id)

        audioUnit = instantiated
        selectedDescriptor = descriptor
        currentSampleRate = sampleRate
        stateStore.lastSelectedPluginID = descriptor.id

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
            return unit.renderBlock
        }

        saveCurrentStateNow()
        unit.deallocateRenderResources()
        try configureFormatAndAllocate(unit, sampleRate: newSampleRate, restorePluginID: descriptor.id)
        currentSampleRate = newSampleRate
        return unit.renderBlock
    }

    func saveCurrentStateNow() {
        debouncedSaveTask?.cancel()
        debouncedSaveTask = nil
        guard let unit = audioUnit, let descriptor = selectedDescriptor else { return }
        if let fullState = unit.fullState {
            stateStore.saveState(fullState, forPluginID: descriptor.id)
        }
    }

    func unloadInstanceKeepingSelection() {
        debouncedSaveTask?.cancel()
        debouncedSaveTask = nil

        if let unit = audioUnit {
            if let token = parameterObserverToken {
                unit.parameterTree?.removeParameterObserver(token)
                parameterObserverToken = nil
            }
            if unit.renderResourcesAllocated {
                unit.deallocateRenderResources()
            }
        }
        audioUnit = nil
    }

    func unloadCurrentPlugin() {
        unloadInstanceKeepingSelection()
        selectedDescriptor = nil
    }

    private func configureFormatAndAllocate(
        _ unit: AUAudioUnit,
        sampleRate: Double,
        restorePluginID: String
    ) throws {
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

        if let savedState = stateStore.loadState(forPluginID: restorePluginID) {
            unit.fullState = savedState
        }

        try unit.allocateRenderResources()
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
        if let token = parameterObserverToken {
            activeUnit.parameterTree?.removeParameterObserver(token)
            parameterObserverToken = nil
        }
        audioUnit = nil
        onPluginInvalidated(crashedName)
    }

    private func installParameterObserver(for unit: AUAudioUnit) {
        guard let tree = unit.parameterTree else { return }
        parameterObserverToken = Self.addParameterObserver(to: tree) { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedSave()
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

    private func scheduleDebouncedSave() {
        debouncedSaveTask?.cancel()
        debouncedSaveTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(500))
            } catch {
                return
            }
            self?.saveCurrentStateNow()
        }
    }
}
