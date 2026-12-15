import AppKit
import CoreAudio
import Foundation

@MainActor
final class AudioSystemMonitor {
    struct Callbacks {
        var onDefaultOutputDeviceChanged: () -> Void = {}
        var onOutputSampleRateChanged: () -> Void = {}
        var onProcessListChanged: () -> Void = {}
        var onMusicAppLaunched: () -> Void = {}
        var onMusicAppTerminated: () -> Void = {}
        var onSystemWillSleep: () -> Void = {}
        var onSystemDidWake: () -> Void = {}
        var onAudioServiceRestarted: () -> Void = {}
        var onMonitoredDeviceDisconnected: () -> Void = {}
    }

    private let callbacks: Callbacks
    private let listenerQueue = DispatchQueue(label: "io.github.formlesselephant.MusicAUHost.hal-monitor")

    private var defaultOutputListenerBlock: AudioObjectPropertyListenerBlock?
    private var processListListenerBlock: AudioObjectPropertyListenerBlock?
    private var serviceRestartedListenerBlock: AudioObjectPropertyListenerBlock?
    private var sampleRateListenerBlock: AudioObjectPropertyListenerBlock?
    private var deviceAliveListenerBlock: AudioObjectPropertyListenerBlock?
    private var monitoredOutputDeviceID: AudioDeviceID = kAudioObjectUnknown

    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultDeviceDebounceTask: Task<Void, Never>?
    private var sampleRateDebounceTask: Task<Void, Never>?
    private var processListDebounceTask: Task<Void, Never>?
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
            Task { @MainActor [weak self] in
                self?.scheduleDefaultOutputChange()
            }
        }
        if AudioObjectAddPropertyListenerBlock(systemID, &defaultDeviceAddr, listenerQueue, defaultBlock) == noErr {
            defaultOutputListenerBlock = defaultBlock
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
        sampleRateDebounceTask?.cancel()
        processListDebounceTask?.cancel()
        serviceRestartDebounceTask?.cancel()
        wakeDebounceTask?.cancel()
        defaultDeviceDebounceTask = nil
        sampleRateDebounceTask = nil
        processListDebounceTask = nil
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

        detachOutputDeviceListeners()

        let wsCenter = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            wsCenter.removeObserver(token)
        }
        workspaceObservers.removeAll()
    }

    // MARK: - Private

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
            guard !alive else { return }
            Task { @MainActor [weak self] in
                self?.callbacks.onMonitoredDeviceDisconnected()
            }
        }
        if AudioObjectAddPropertyListenerBlock(deviceID, &aliveAddr, listenerQueue, aliveBlock) == noErr {
            deviceAliveListenerBlock = aliveBlock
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
            guard app?.bundleIdentifier == AudioPipelineCoordinator.appleMusicBundleID else { return }
            Task { @MainActor [weak self] in
                self?.callbacks.onMusicAppTerminated()
            }
        }

        let launchToken = wsCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == AudioPipelineCoordinator.appleMusicBundleID else { return }
            Task { @MainActor [weak self] in
                self?.callbacks.onMusicAppLaunched()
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
            if let newID = try? CoreAudioHelpers.getDefaultOutputDeviceID() {
                self.updateMonitoredOutputDevice(newID)
            }
            self.callbacks.onDefaultOutputDeviceChanged()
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
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }
            self?.callbacks.onProcessListChanged()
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
