import CoreAudio

/// MainActor transport boundary. The HAL block itself is registered by the nonisolated renderer.
@MainActor
protocol PipelineHardware: AnyObject {
    var currentTarget: TapTarget? { get }
    var registered: Bool { get }
    func prepare(target: TapTarget, deviceUID: String, reuseTap: Bool, renderer: RealtimeRenderEngine) throws
    func start() throws
    func pause() throws
    func unregister() throws
    func destroyAggregate() throws
    func destroyTap() throws
}

@MainActor
final class HALPipelineHardware: PipelineHardware {
    private let tap = ProcessTapManager()
    private let aggregate = AggregateDeviceManager()
    private var proc: AudioDeviceIOProcID?
    private var started = false
    var currentTarget: TapTarget? { tap.currentTarget }
    var registered: Bool { proc != nil }

    func prepare(target: TapTarget, deviceUID: String, reuseTap: Bool, renderer: RealtimeRenderEngine) throws {
        precondition(!registered && renderer.gate.drained)
        let reusable = reuseTap ? tap.reusableTap(for: target) : nil
        let uid = try reusable?.tapUID ?? tap.createTap(for: target).tapUID
        let device = try aggregate.createAggregateDevice(outputDeviceUID: deviceUID, tapUID: uid)
        let layout = try TapInputLayout.resolve(aggregate: device, outputUID: deviceUID, tap: tap.tapID, target: target)
        renderer.configureInput(layout)
        renderer.configureSchedule(fixedFrames: CoreAudioHelpers.fixedBufferFrames(device))
        proc = try renderer.registerIOProc(on: device)
    }

    func start() throws {
        guard let proc else { throw CoreAudioError.missingProperty("IOProc") }
        let status = AudioDeviceStart(aggregate.aggregateDeviceID, proc)
        guard status == noErr else { throw CoreAudioError.osStatus(status, "AudioDeviceStart") }
        started = true
    }

    func pause() throws {
        guard started, let proc else { return }
        let status = AudioDeviceStop(aggregate.aggregateDeviceID, proc)
        guard status == noErr else { throw CoreAudioError.osStatus(status, "AudioDeviceStop") }
        started = false
    }

    func unregister() throws {
        guard let proc else { return }
        let status = AudioDeviceDestroyIOProcID(aggregate.aggregateDeviceID, proc)
        guard status == noErr || status == kAudioHardwareBadDeviceError || status == kAudioHardwareBadObjectError else {
            throw CoreAudioError.osStatus(status, "AudioDeviceDestroyIOProcID")
        }
        self.proc = nil
        started = false
    }

    func destroyAggregate() throws {
        let status = aggregate.destroyAggregateDevice()
        guard status == noErr else { throw CoreAudioError.osStatus(status, "AudioHardwareDestroyAggregateDevice") }
    }

    func destroyTap() throws {
        let status = tap.destroyTap()
        guard status == noErr else { throw CoreAudioError.osStatus(status, "AudioHardwareDestroyProcessTap") }
    }
}
