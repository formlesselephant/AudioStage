import Foundation

/// Control plane only. Do not cancel a hardware write to process a new intent. Merge
/// requests that have not begun; re-read the hardware and capture scope at execution.
@MainActor final class RouteTransactions {
    struct Request {
        var rate: Double?
        var force = false
        var reuse = true
        var waitForSignal = true
        var restore = false
        var sourceChange = false

        mutating func merge(_ next: Request) {
            if next.sourceChange { rate = nil }
            if let rate = next.rate { self.rate = rate }
            force = force || next.force
            reuse = reuse && next.reuse
            waitForSignal = waitForSignal && next.waitForSignal
            restore = restore || next.restore
            sourceChange = sourceChange || next.sourceChange
        }
    }
    private var pending: Request?
    private var worker: Task<Void, Never>?
    private var generation: UInt64 = 0

    func submit(_ request: Request, run: @escaping @MainActor (Request) async -> Void) {
        if pending != nil { pending?.merge(request) } else { pending = request }
        guard worker == nil else { return }
        let ticket = generation
        worker = Task { @MainActor in
            while ticket == self.generation, let request = self.pending {
                self.pending = nil
                await run(request)
            }
            if ticket == self.generation { self.worker = nil }
        }
    }
    func drain() async { await worker?.value }
    func invalidate() {
        generation &+= 1
        pending = nil
        worker?.cancel()
        worker = nil
    }
}

struct RoutePlan {
    let hardwareRate: Double?
    let reconnect: Bool
    let reuse: Bool

    @MainActor init(request: RouteTransactions.Request, device: OutputDeviceInfo?, enabled: Bool,
                    desired: PipelineStartMode, pipeline: AudioPipelineCoordinator) {
        var rate: Double?
        let acceptsTrackRate: Bool
        if case .runningAtmos714 = desired { acceptsTrackRate = false } else { acceptsTrackRate = enabled }
        if acceptsTrackRate, let device, let requested = request.rate, requested.isFinite, requested > 0,
           let chosen = SampleRateController.selectBestSupportedSampleRate(target: requested, supported: device.availableSampleRates),
           abs(chosen - device.sampleRate) >= 1 { rate = chosen }
        hardwareRate = rate
        let sameDevice = device != nil && pipeline.currentOutputDevice?.uid == device?.uid && pipeline.currentOutputDevice?.id == device?.id
        let target: TapTarget?
        switch desired {
        case .running(let tap): target = tap
        case .runningAtmos714(let physical, let virtual):
            target = .multichannelDevice(deviceUID: virtual.uid, sampleRate: physical.sampleRate)
        default: target = nil
        }
        let modeMatches: Bool
        switch (desired, pipeline.state) {
        case (.standby, .standby), (.paused, .paused), (.waitingForAudio, .waitingForAudio),
             (.running, .running), (.runningAtmos714, .running): modeMatches = true
        default: modeMatches = false
        }
        let matches = pipeline.currentTapTarget == target
        reuse = request.reuse && sameDevice && matches && target != nil
        let changedRate = abs((pipeline.currentOutputDevice?.sampleRate ?? 0) - (device?.sampleRate ?? 0)) >= 0.5
        reconnect = request.force || rate != nil || !sameDevice || !matches || !modeMatches || changedRate || (target != nil) != pipeline.isIOProcRunning
    }
}
