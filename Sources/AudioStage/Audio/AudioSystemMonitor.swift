import AppKit
import CoreAudio
import Foundation

@MainActor
final class AudioSystemMonitor {
    struct Callbacks {
        var onPhysicalDefaultObserved: (OutputDeviceInfo) -> Void = { _ in }
        var onPhysicalRemovalObserved: () -> Void = {}
        var onJackRemoved: () -> Void = {}
        var onJackReconnected: (OutputDeviceInfo) -> Void = { _ in }
        var onDefaultOutputDeviceChanged: () -> Void = {}
        var onDeviceListChanged: () -> Void = {}
        var onOutputSampleRateChanged: () -> Void = {}
        var onProcessListChanged: () -> Void = {}
        var onAudioActivityChanged: (Bool) -> Void = { _ in }
        var onMusicAppLaunched: () -> Void = {}
        var onMusicAppTerminated: () -> Void = {}
        var onSystemWillSleep: () -> Void = {}
        var onSystemDidWake: () -> Void = {}
        var onAudioServiceRestarted: () -> Void = {}
        var onMonitoredDeviceDisconnected: () -> Void = {}
    }

    private let callbacks: Callbacks
    private let listenerQueue = DispatchQueue(label: "io.github.formlesselephant.AudioStage.hal-monitor")

    private var defaultOutputListenerBlock: AudioObjectPropertyListenerBlock?
    private var deviceListListenerBlock: AudioObjectPropertyListenerBlock?
    private var processListListenerBlock: AudioObjectPropertyListenerBlock?
    private var serviceRestartedListenerBlock: AudioObjectPropertyListenerBlock?
    private var sampleRateListenerBlock: AudioObjectPropertyListenerBlock?
    private var jackListenerBlock: AudioObjectPropertyListenerBlock?
    private var deviceAliveListenerBlock: AudioObjectPropertyListenerBlock?
    private var processRunningListeners: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private var monitoredOutputDeviceID: AudioDeviceID = kAudioObjectUnknown

    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultDeviceDebounceTask: Task<Void, Never>?
    private var deviceListDebounceTask: Task<Void, Never>?
    private var sampleRateDebounceTask: Task<Void, Never>?
    private var processListDebounceTask: Task<Void, Never>?
    private var audioIdleDebounceTask: Task<Void, Never>?
    private var serviceRestartDebounceTask: Task<Void, Never>?
    private var wakeDebounceTask: Task<Void, Never>?

    init(callbacks: Callbacks) {
        self.callbacks = callbacks
    }

    func start() {
        stop()

        let systemID = CoreAudioHelpers.systemObjectID

        var defaultDeviceAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defaultBlock = Self.makeListenerBlock { [weak self] in
            // Preserve the event's snapshot across the main-actor hop. A later
            // readback may already be BlackHole again and cannot undo departure.
            let observed = try? CoreAudioHelpers.getDefaultOutputDeviceInfo()
            Task { @MainActor [weak self] in
                if let observed {
                    self?.callbacks.onPhysicalDefaultObserved(observed)
                }
                self?.scheduleDefaultOutputChange()
            }
        }
        if AudioObjectAddPropertyListenerBlock(systemID, &defaultDeviceAddr, listenerQueue, defaultBlock) == noErr {
            defaultOutputListenerBlock = defaultBlock
        }

        var deviceListAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let deviceListBlock = Self.makeListenerBlock { [weak self] in
            // Snapshot before debounce: a USB endpoint can disappear and return with
            // the same ID by the time normal routing work runs. Ignore aggregate churn.
            let ids = CoreAudioHelpers.getAllDeviceIDs()
            Task { @MainActor [weak self] in
                guard let self else { return }
                let monitored = self.monitoredOutputDeviceID
                if monitored != kAudioObjectUnknown, !ids.isEmpty, !ids.contains(monitored) {
                    self.callbacks.onPhysicalRemovalObserved()
                }
                self.scheduleDeviceListChange()
            }
        }
        if AudioObjectAddPropertyListenerBlock(systemID, &deviceListAddr, listenerQueue, deviceListBlock) == noErr {
            deviceListListenerBlock = deviceListBlock
        }

        var processListAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let processBlock = Self.makeListenerBlock { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleProcessListChange()
            }
        }
        if AudioObjectAddPropertyListenerBlock(systemID, &processListAddr, listenerQueue, processBlock) == noErr {
            processListListenerBlock = processBlock
        }

        var serviceRestartAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyServiceRestarted,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let serviceBlock = Self.makeListenerBlock { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleServiceRestart()
            }
        }
        if AudioObjectAddPropertyListenerBlock(systemID, &serviceRestartAddr, listenerQueue, serviceBlock) == noErr {
            serviceRestartedListenerBlock = serviceBlock
        }

        if let currentDeviceID = try? CoreAudioHelpers.getDefaultOutputDeviceID() {
            attachOutputDeviceListeners(to: currentDeviceID)
        }

        syncProcessRunningListeners()
        installWorkspaceObservers()
    }

    func updateMonitoredOutputDevice(_ deviceID: AudioDeviceID) {
        guard deviceID != monitoredOutputDeviceID else { return }
        detachOutputDeviceListeners()
        if deviceID != kAudioObjectUnknown {
            attachOutputDeviceListeners(to: deviceID)
        }
    }

    func stop() {
        defaultDeviceDebounceTask?.cancel()
        deviceListDebounceTask?.cancel()
        sampleRateDebounceTask?.cancel()
        processListDebounceTask?.cancel()
        audioIdleDebounceTask?.cancel()
        serviceRestartDebounceTask?.cancel()
        wakeDebounceTask?.cancel()
        defaultDeviceDebounceTask = nil
        deviceListDebounceTask = nil
        sampleRateDebounceTask = nil
        processListDebounceTask = nil
        audioIdleDebounceTask = nil
        serviceRestartDebounceTask = nil
        wakeDebounceTask = nil

        let systemID = CoreAudioHelpers.systemObjectID

        if let block = defaultOutputListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(systemID, &addr, listenerQueue, block)
            defaultOutputListenerBlock = nil
        }

        if let block = deviceListListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(systemID, &addr, listenerQueue, block)
            deviceListListenerBlock = nil
        }

        if let block = processListListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyProcessObjectList,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(systemID, &addr, listenerQueue, block)
            processListListenerBlock = nil
        }

        if let block = serviceRestartedListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyServiceRestarted,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(systemID, &addr, listenerQueue, block)
            serviceRestartedListenerBlock = nil
        }

        detachAllProcessRunningListeners()
        detachOutputDeviceListeners()

        let wsCenter = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            wsCenter.removeObserver(token)
        }
        workspaceObservers.removeAll()
    }

    // MARK: - Private

    private func syncProcessRunningListeners() {
        let currentProcesses = CoreAudioHelpers.getAllAudioProcesses()
        var desiredIDs = Set<AudioObjectID>()
        for proc in currentProcesses {
            if AudioSourceCatalog.isSelfProcess(proc) { continue }
            desiredIDs.insert(proc.objectID)
        }

        // Remove stale listeners for exited processes.
        let existingIDs = Array(processRunningListeners.keys)
        for objID in existingIDs where !desiredIDs.contains(objID) {
            if let block = processRunningListeners.removeValue(forKey: objID) {
                var addr = AudioObjectPropertyAddress(
                    mSelector: kAudioProcessPropertyIsRunning,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                _ = AudioObjectRemovePropertyListenerBlock(objID, &addr, listenerQueue, block)
            }
        }

        // Attach event-driven `IsRunning` listeners to newly discovered audio processes.
        // Note: on macOS Core Audio, `kAudioProcessPropertyIsRunning` delivers listener
        // notifications reliably whereas `kAudioProcessPropertyIsRunningOutput` is query-only.
        for objID in desiredIDs where processRunningListeners[objID] == nil {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunning,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let block = Self.makeListenerBlock { [weak self] in
                let isNowRunning = Self.isProcessRunningOutputNonisolated(objID)
                Task { @MainActor [weak self] in
                    self?.handleProcessRunningChanged(isNowRunning: isNowRunning)
                }
            }
            if AudioObjectAddPropertyListenerBlock(objID, &addr, listenerQueue, block) == noErr {
                processRunningListeners[objID] = block
            }
        }
    }

    private func detachAllProcessRunningListeners() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunning,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        for (objID, block) in processRunningListeners {
            _ = AudioObjectRemovePropertyListenerBlock(objID, &addr, listenerQueue, block)
        }
        processRunningListeners.removeAll()
    }

    private func handleProcessRunningChanged(isNowRunning: Bool) {
        if isNowRunning {
            // Wake immediately with zero artificial delay when any process starts outputting audio.
            audioIdleDebounceTask?.cancel()
            audioIdleDebounceTask = nil
            callbacks.onAudioActivityChanged(true)
        } else {
            audioIdleDebounceTask?.cancel()
            audioIdleDebounceTask = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(120))
                } catch {
                    return
                }
                self?.callbacks.onAudioActivityChanged(false)
            }
        }
    }

    private func attachOutputDeviceListeners(to deviceID: AudioDeviceID) {
        var rateAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let rateBlock = Self.makeListenerBlock { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleSampleRateChange()
            }
        }
        if AudioObjectAddPropertyListenerBlock(deviceID, &rateAddr, listenerQueue, rateBlock) == noErr {
            sampleRateListenerBlock = rateBlock
        }

        var aliveAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let aliveBlock = Self.makeListenerBlock { [weak self] in
            let alive = Self.isDeviceAlive(deviceID)
            Task { @MainActor [weak self] in
                guard let self, self.monitoredOutputDeviceID == deviceID else { return }
                if alive, let device = try? CoreAudioHelpers.getOutputDeviceInfo(for: deviceID) {
                    self.callbacks.onJackReconnected(device)
                } else {
                    self.callbacks.onMonitoredDeviceDisconnected()
                }
            }
        }
        if AudioObjectAddPropertyListenerBlock(deviceID, &aliveAddr, listenerQueue, aliveBlock) == noErr {
            deviceAliveListenerBlock = aliveBlock
        }

        var jack = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyJackIsConnected,
                                              mScope: kAudioObjectPropertyScopeOutput, mElement: 0)
        let jackBlock = Self.makeListenerBlock { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.monitoredOutputDeviceID == deviceID else { return }
                var property = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyJackIsConnected,
                                                          mScope: kAudioObjectPropertyScopeOutput, mElement: 0)
                var connected: UInt32 = 0, size: UInt32 = 4
                if AudioObjectGetPropertyData(deviceID, &property, 0, nil, &size, &connected) == noErr,
                   connected == 1, let output = try? CoreAudioHelpers.getOutputDeviceInfo(for: deviceID) {
                    self.callbacks.onJackReconnected(output)
                } else {
                    self.callbacks.onJackRemoved()
                }
            }
        }
        if AudioObjectHasProperty(deviceID, &jack),
           AudioObjectAddPropertyListenerBlock(deviceID, &jack, listenerQueue, jackBlock) == noErr {
            jackListenerBlock = jackBlock
        }
        monitoredOutputDeviceID = deviceID
    }

    private func detachOutputDeviceListeners() {
        guard monitoredOutputDeviceID != kAudioObjectUnknown else {
            sampleRateListenerBlock = nil
            deviceAliveListenerBlock = nil
            return
        }

        if let block = sampleRateListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyNominalSampleRate,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(monitoredOutputDeviceID, &addr, listenerQueue, block)
            sampleRateListenerBlock = nil
        }

        if let block = jackListenerBlock {
            var jack = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyJackIsConnected,
                                                 mScope: kAudioObjectPropertyScopeOutput, mElement: 0)
            _ = AudioObjectRemovePropertyListenerBlock(monitoredOutputDeviceID, &jack, listenerQueue, block)
            jackListenerBlock = nil
        }
        if let block = deviceAliveListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsAlive,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(monitoredOutputDeviceID, &addr, listenerQueue, block)
            deviceAliveListenerBlock = nil
        }

        monitoredOutputDeviceID = kAudioObjectUnknown
    }

    private func installWorkspaceObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter

        let terminateToken = wsCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let isMusic = (app?.bundleIdentifier == AudioSourceCatalog.appleMusicBundleID)
            Task { @MainActor [weak self] in
                if isMusic {
                    self?.callbacks.onMusicAppTerminated()
                }
                self?.scheduleProcessListChange()
            }
        }

        let launchToken = wsCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let isMusic = (app?.bundleIdentifier == AudioSourceCatalog.appleMusicBundleID)
            Task { @MainActor [weak self] in
                if isMusic {
                    self?.callbacks.onMusicAppLaunched()
                }
                self?.scheduleProcessListChange()
            }
        }

        let sleepToken = wsCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.wakeDebounceTask?.cancel()
                self?.wakeDebounceTask = nil
                self?.callbacks.onSystemWillSleep()
            }
        }

        let wakeToken = wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleSystemWake()
            }
        }

        workspaceObservers = [terminateToken, launchToken, sleepToken, wakeToken]
    }

    private func scheduleDefaultOutputChange() {
        defaultDeviceDebounceTask?.cancel()
        defaultDeviceDebounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(200))
            } catch {
                return
            }
            guard let self else { return }
            // Do NOT blindly overwrite `monitoredOutputDeviceID` here: when Atmos 7.1.4 switches macOS Default Output
            // to `BlackHole 16ch`, AppController must keep `DeviceIsAlive` & `SampleRate` attached to the real DAC.
            self.callbacks.onDefaultOutputDeviceChanged()
        }
    }

    private func scheduleDeviceListChange() {
        deviceListDebounceTask?.cancel()
        deviceListDebounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }
            self?.callbacks.onDeviceListChanged()
        }
    }

    private func scheduleSampleRateChange() {
        sampleRateDebounceTask?.cancel()
        sampleRateDebounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(150))
            } catch {
                return
            }
            self?.callbacks.onOutputSampleRateChanged()
        }
    }

    private func scheduleProcessListChange() {
        processListDebounceTask?.cancel()
        processListDebounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(200))
            } catch {
                return
            }
            guard let self else { return }
            self.syncProcessRunningListeners()
            self.callbacks.onProcessListChanged()
        }
    }

    private func scheduleServiceRestart() {
        serviceRestartDebounceTask?.cancel()
        serviceRestartDebounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(500))
            } catch {
                return
            }
            self?.callbacks.onAudioServiceRestarted()
        }
    }

    private func scheduleSystemWake() {
        wakeDebounceTask?.cancel()
        wakeDebounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(1000))
            } catch {
                return
            }
            self?.callbacks.onSystemDidWake()
        }
    }

    private nonisolated static func isDeviceAlive(_ deviceID: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var alive: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &alive)
        return status == noErr && alive != 0
    }

    private nonisolated static func isProcessRunningOutputNonisolated(_ processObjectID: AudioObjectID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(processObjectID, &addr, 0, nil, &size, &running)
        return status == noErr && running != 0
    }

    /// Created outside @MainActor so Swift 6 does not insert a main-queue runtime
    /// assertion when Core Audio invokes the listener block on `listenerQueue`.
    private nonisolated static func makeListenerBlock(
        _ handler: @escaping @Sendable () -> Void
    ) -> AudioObjectPropertyListenerBlock {
        return { _, _ in
            handler()
        }
    }
}
