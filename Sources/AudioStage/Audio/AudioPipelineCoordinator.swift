import AudioToolbox
import CoreAudio
import Foundation

@MainActor
enum PipelineState: Equatable {
    case idle
    case waitingForAudio(OutputDeviceInfo)
    case standby(OutputDeviceInfo)
    case paused(OutputDeviceInfo)
    case running(OutputDeviceInfo)
    case error(OutputDeviceInfo?, String)
}

enum PipelineStartMode: Sendable, Equatable {
    case running(TapTarget)
    case runningAtmos714(physicalOutput: OutputDeviceInfo, virtualDevice: VirtualReceiverDevice)
    case paused
    case standby
    case waitingForAudio
}

@MainActor
final class AudioPipelineCoordinator {
    nonisolated static let appleMusicBundleID = AudioSourceCatalog.appleMusicBundleID

    private let renderEngine: RealtimeRenderEngine
    private let hardware: any PipelineHardware
    private var surroundEngine: SurroundHRTFEngine?
    private var surroundSampleRate: Double = 0
    private var discrete71Engine: Discrete71HRTFEngine?
    private var discrete71SampleRate: Double = 0
    private var musicBRIREngine: MIMOConvolverEngine?
    private var atmosBRIREngine: MIMOConvolverEngine?
    private var deferredSurroundDisposeTask: Task<Void, Never>?
    private var operationQueueTail: Task<Void, Never>?
    // Invalidate suspended control jobs even when a synchronous teardown fails mid-way.
    private var revision: UInt64 = 0
    var routeRevision: UInt64 { revision }

    private(set) var requestedSpatialMode: SpatialMode = .off
    private(set) var isSpatialSuppressedForAtmos = false
    private(set) var isAtmos714Active = false
    private(set) var state: PipelineState = .idle
    private(set) var currentOutputDevice: OutputDeviceInfo?
    /// The user moved on from a lost output. It must not be reported lost again.
    func forgetOutput() { currentOutputDevice = nil }

    init(renderEngine: RealtimeRenderEngine = RealtimeRenderEngine(), hardware: any PipelineHardware = HALPipelineHardware()) {
        self.renderEngine = renderEngine
        self.hardware = hardware
        renderEngine.gate.close()
        renderEngine.installWetResetHandler()
    }

    // Offline dry graphs only: no wet chain and no background event relay.
    init(offlineDryRenderer: RealtimeRenderEngine, hardware: any PipelineHardware) {
        self.renderEngine = offlineDryRenderer
        self.hardware = hardware
        offlineDryRenderer.gate.close()
    }

    var isBypassed: Bool {
        get { renderEngine.isBypassed }
        set {
            renderEngine.isBypassed = newValue
            invalidateGainIntent()
        }
    }
    var isWideEnvelopmentEnabled: Bool {
        get { renderEngine.isWideEnvelopmentEnabled }
        set { renderEngine.isWideEnvelopmentEnabled = newValue; invalidateGainIntent() }
    }
    var isCenterFocusEnabled: Bool {
        get { renderEngine.isCenterFocusEnabled }
        set { renderEngine.isCenterFocusEnabled = newValue; invalidateGainIntent() }
    }
    var isAtmosTrackHintActive: Bool {
        get { renderEngine.isAtmosTrackHintActive }
        set { renderEngine.isAtmosTrackHintActive = newValue }
    }
    var isTelemetryEnabled: Bool {
        get { renderEngine.isTelemetryEnabled }
        set { renderEngine.isTelemetryEnabled = newValue }
    }
    var isAutoClipGuardEnabled: Bool {
        get { renderEngine.isAutoClipGuardEnabled }
        set { renderEngine.isAutoClipGuardEnabled = newValue; invalidateGainIntent() }
    }
    func setAtmosGainLinear(_ gain: Float) { renderEngine.setAtmosGainLinear(gain); invalidateGainIntent() }
    func setOutputGainLinear(_ gain: Float) { renderEngine.setOutputGainLinear(gain); invalidateGainIntent() }
    var clipCount: UInt64 { renderEngine.clipCount }
    var hasAUOutputFault: Bool { renderEngine.hasAUOutputFault }
    var isAwaitingAU: Bool { renderEngine.isAwaitingAU }
    var isUsingAtmosFold: Bool { renderEngine.isUsingAtmosFold }
    func resetClipCount() { renderEngine.resetClipCount() }
    func readTelemetrySnapshot() -> RenderTelemetrySnapshot { renderEngine.readTelemetrySnapshot() }
    var hasRecentInputSignal: Bool { renderEngine.hasRecentInputSignal }

    // The renderer owns publications; only the current host window owns the timer and UI.
    struct GainTarget: Equatable {
        let uid: String
        let session: UInt64
        let revision: UInt64
        let gainDB: Float
    }
    @MainActor final class MatchWindow {
        let target: GainTarget
        var timer: Task<Void, Never>?
        fileprivate init(_ target: GainTarget) { self.target = target }
    }
    private(set) var matchWindow: MatchWindow?
    // A forced reconnect can wait behind another job. Fence both submission and
    // completion: even the old graph can publish *after* the first invalidation.
    var gainTransition: UUID? { didSet { invalidateGainIntent() } }
    private var gainMutationRevision: UInt64?

    func gainTarget(profileUID: String?, session: UInt64, gainDB: Float) -> GainTarget? {
        guard gainTransition == nil, gainMutationRevision != revision,
              case .running(let device) = state, isIOProcRunning, !isBypassed,
              !hasAUOutputFault, !(isUsingAtmosFold && isLiveMultichannelActive),
              !device.uid.isEmpty, device.uid == profileUID, session == authorizedVolumeSession else { return nil }
        return GainTarget(uid: device.uid, session: session, revision: revision, gainDB: gainDB)
    }

    func invalidateGainIntent() {
        matchWindow?.timer?.cancel()
        matchWindow = nil
        renderEngine.invalidateGainIntent()
    }

    func beginMatch(for target: GainTarget) -> MatchWindow {
        matchWindow?.timer?.cancel()
        let window = MatchWindow(target)
        matchWindow = window
        renderEngine.beginLoudnessMatchMeasurement()
        return window
    }

    func finishMatch(_ window: MatchWindow, current: GainTarget?) -> Float? {
        guard matchWindow === window else { return nil }
        matchWindow = nil
        guard current == window.target else { renderEngine.invalidateGainIntent(); return nil }
        guard let measurement = renderEngine.finishLoudnessMatchMeasurement() else { return nil }
        let gain = window.target.gainDB
        return PreferencesStore.clampOutputGainDB(min(gain - measurement.gainDeltaDB,
                                                      gain + (-3.5 - measurement.rawWetPeakDB)))
    }

    func guardedGainDB(for ticket: UInt64, current: GainTarget?) -> Float? {
        let excess = renderEngine.consumePendingAutoClipTrimDB(for: ticket)
        guard let current, isAutoClipGuardEnabled, current.gainDB > 0.05, excess > 0 else { return nil }
        let step = min(2.0, max(0.5, floor(excess * 2.0) / 2.0))
        return max(0.0, current.gainDB - step)
    }

    func onInvalidLayout(_ handler: @escaping @MainActor @Sendable () -> Void) {
        renderEngine.onInvalidLayout { [weak self] in
            guard let self, self.isIOProcRunning else { return }
            if self.stop() { self.state = .error(self.currentOutputDevice, "Audio stream layout changed") }
            handler()
        }
    }

    // The renderer clears its ticket on success. Retain the granted generation for standby.
    private var authorizedVolumeSession: UInt64?
    func armVolumeCheck(_ ticket: UInt64) {
        authorizedVolumeSession = nil
        renderEngine.armVolumeCheck(ticket)
        invalidateGainIntent()
    }
    func onFirstSignal(_ handler: @escaping @MainActor @Sendable (UInt64) -> Void) {
        renderEngine.onFirstSignal(handler)
    }
    func authorizeVolume(_ ticket: UInt64) -> Bool {
        guard renderEngine.authorizeVolume(ticket) else { return false }
        // Retire any in-flight publication between revocation and the new grant too.
        invalidateGainIntent()
        authorizedVolumeSession = ticket
        return true
    }

    func requireAU(_ required: Bool) { renderEngine.requireAU(required); invalidateGainIntent() }
    func onRenderStatus(_ handler: @escaping @MainActor @Sendable () -> Void) {
        renderEngine.onRenderStatus(handler)
    }
    func setOnLiveMultichannelChanged(_ handler: @escaping @Sendable () -> Void) {
        renderEngine.setOnLiveMultichannelChanged(handler)
    }
    func setOnAutoClipGuardRequested(_ handler: @escaping @MainActor @Sendable (UInt64) -> Void) {
        renderEngine.setOnAutoClipGuardRequested(handler)
    }
    var isLiveMultichannelActive: Bool { isAtmos714Active && renderEngine.isLiveMultichannelDetected }
    var effectiveSpatialMode: SpatialMode { isSpatialSuppressedForAtmos ? .off : requestedSpatialMode }
    var activeMusicBRIRPreset: BRIRPreset? { musicBRIREngine?.preset }
    var activeAtmosBRIRPreset: BRIRPreset? { atmosBRIREngine?.preset }
    var currentTapTarget: TapTarget? { hardware.currentTarget }
    var isIOProcRunning: Bool { hardware.registered && renderEngine.isActive }
    var canConfigureWhileStopped: Bool { !hardware.registered && renderEngine.gate.drained }
    var isAUDetached: Bool { !renderEngine.hasAURenderBlock }

    func canKeepRooms(for request: RoomRequest, mode: SpatialMode) -> Bool {
        guard (musicBRIREngine != nil) == (request.music != nil),
              (atmosBRIREngine != nil) == (request.atmos != nil),
              musicBRIREngine?.matchesTimeline(rate: request.rate) != false,
              atmosBRIREngine?.matchesTimeline(rate: request.rate) != false else { return false }
        return !mode.usesSurroundHRTF || musicBRIREngine?.preset.format.hasSurroundChannels != false
    }

    func rejectRoomConfiguration(_ device: OutputDeviceInfo, reason: String) {
        if stop() { state = .error(device, "BRIR Error · \(reason)") }
    }

    func matchesMusicBRIR(filename: String?, sampleRate: Double, roomTail: BRIRRoomTail, autoLevel: Bool) -> Bool {
        matches(musicBRIREngine, filename, sampleRate, roomTail, autoLevel)
    }
    func matchesAtmosBRIR(filename: String?, sampleRate: Double, roomTail: BRIRRoomTail, autoLevel: Bool) -> Bool {
        matches(atmosBRIREngine, filename, sampleRate, roomTail, autoLevel)
    }
    private func matches(_ engine: MIMOConvolverEngine?, _ filename: String?, _ rate: Double,
                         _ tail: BRIRRoomTail, _ auto: Bool) -> Bool {
        guard let filename else { return engine == nil }
        guard let engine else { return false }
        return engine.preset.filename == filename && engine.matchesTimeline(rate: rate)
            && engine.roomTail == tail && engine.autoLevelApplied == auto
    }

    // MARK: - Session boundary

    @discardableResult func stop(keepCustomBRIRs: Bool = false) -> Bool {
        stopForConfiguration(preserveTap: false, keepBRIRs: keepCustomBRIRs)
    }

    /// A preserved muted Tap is not an IOProc lease. Close admission before stopping HAL;
    /// if HAL fails or the last callback has not exited, pin the entire graph and fail closed.
    func stopForConfiguration(preserveTap: Bool, keepBRIRs: Bool) -> Bool {
        revision &+= 1
        invalidateGainIntent()
        deferredSurroundDisposeTask?.cancel()
        deferredSurroundDisposeTask = nil
        renderEngine.gate.close()
        renderEngine.isActive = false
        do {
            do { try hardware.pause() }
            catch CoreAudioError.osStatus(let status, _) where status == kAudioHardwareBadDeviceError || status == kAudioHardwareBadObjectError {
                // A removed device may already have lost its registration. Still verify drain below.
            }
            guard renderEngine.gate.drained else { throw CoreAudioError.invalidPropertyData("IOProc still in flight") }
            try hardware.unregister()
            try hardware.destroyAggregate()
            if !preserveTap { try hardware.destroyTap() }
        } catch {
            state = .error(currentOutputDevice, error.localizedDescription)
            return false
        }
        // Settle a posted reset against its original owners before advancing session.
        renderEngine.finishParkedReset()
        renderEngine.gate.advanceSession()
        renderEngine.cancelPendingCrossfadesWhileStopped()
        if !preserveTap {
            disposeSurround()
            disposeDiscrete(keepAtmos: false)
            isAtmos714Active = false
        }
        if !keepBRIRs {
            setMusicBRIREngineWhileStopped(nil)
            setAtmosBRIREngineWhileStopped(nil)
        }
        state = currentOutputDevice.map { .paused($0) } ?? .idle
        return true
    }

    @discardableResult
    func start(mode: PipelineStartMode, explicitOutputDevice: OutputDeviceInfo? = nil,
               preserveTapIfPossible: Bool = false, waitForSignalOnFadeIn: Bool = false) -> PipelineState {
        let reuse: Bool
        switch mode {
        case .running, .runningAtmos714: reuse = preserveTapIfPossible
        default: reuse = false
        }
        guard stopForConfiguration(preserveTap: reuse, keepBRIRs: true) else { return state }
        do {
            let device: OutputDeviceInfo
            if case .runningAtmos714(let physical, _) = mode { device = physical }
            else { device = try explicitOutputDevice ?? CoreAudioHelpers.getDefaultOutputDeviceInfo() }
            currentOutputDevice = device
            let target: TapTarget
            switch mode {
            case .paused, .standby, .waitingForAudio:
                setMusicBRIREngineWhileStopped(nil)
                setAtmosBRIREngineWhileStopped(nil)
                switch mode {
                case .standby: state = .standby(device)
                case .waitingForAudio: state = .waitingForAudio(device)
                default: state = .paused(device)
                }
                return state
            case .running(let stereo):
                target = stereo
                isAtmos714Active = false
                disposeDiscrete(keepAtmos: false)
                setAtmosBRIREngineWhileStopped(nil)
            case .runningAtmos714(_, let virtual):
                target = .multichannelDevice(deviceUID: virtual.uid, sampleRate: device.sampleRate)
                isAtmos714Active = true
            }

            let rate = device.sampleRate
            if let engine = musicBRIREngine, !engine.matchesTimeline(rate: rate) { setMusicBRIREngineWhileStopped(nil) }
            if let engine = atmosBRIREngine, !engine.matchesTimeline(rate: rate) { setAtmosBRIREngineWhileStopped(nil) }
            musicBRIREngine?.resetState()
            atmosBRIREngine?.resetState()
            renderEngine.spatialMode = effectiveSpatialMode
            updateSurroundSampleRateInPlace(rate)
            renderEngine.setSampleRate(rate)
            renderEngine.prepareForFadeIn(waitForSignal: waitForSignalOnFadeIn)
            try hardware.prepare(target: target, deviceUID: device.uid, reuseTap: reuse, renderer: renderEngine)
            renderEngine.isActive = true
            renderEngine.gate.open()
            try hardware.start()
            state = .running(device)
        } catch {
            if stop() { state = .error(currentOutputDevice, error.localizedDescription) }
        }
        return state
    }

    func transitionToStandby(expectedRevision: UInt64, volumeSession: UInt64,
                             ifEligible: @escaping @MainActor () -> Bool,
                             finish: @escaping @MainActor () -> Void) async -> Bool {
        await transition(preserveTap: false, expectedRevision: expectedRevision, ifCurrent: {
            ifEligible() && self.isIOProcRunning && self.authorizedVolumeSession == volumeSession
        }, finish: finish)
    }

    /// Cancellation is optional before teardown, never after it. A synchronous restart
    /// takes over the cleanup obligation by advancing revision. Capture the ticket inside
    /// the serialized job, not after resuming the caller on the main actor.
    @discardableResult
    func transition(preserveTap: Bool, expectedRevision: UInt64? = nil,
                    ifCurrent: @escaping @MainActor () -> Bool = { true },
                    prepare: @escaping @MainActor () async -> Void = {},
                    finish: @escaping @MainActor () -> Void) async -> Bool {
        if let expectedRevision, expectedRevision != revision { return false }
        var completed = false
        await runSerialized {
            let before = self.revision
            guard ifCurrent(), before == self.revision else { return }
            if self.isIOProcRunning { await self.waitForMasterFadeOut() }
            // Queuing and fading can outlive the idle observation or the volume grant.
            let eligible = before == self.revision && !Task.isCancelled && ifCurrent()
            guard before == self.revision else { return }
            guard eligible, !Task.isCancelled else { self.renderEngine.cancelMasterFadeOut(); return }
            // Capture scope can change independently of the device and room timeline.
            guard self.stopForConfiguration(preserveTap: preserveTap, keepBRIRs: true) else { return }
            let ticket = self.revision
            await prepare()
            guard ticket == self.revision else { return }
            finish()
            // A no-op finish must not strand a muted Tap, even on cancellation.
            if self.revision == ticket && preserveTap { self.stop(keepCustomBRIRs: true) }
            completed = true
        }
        return completed
    }

    private func waitForMasterFadeOut() async {
        renderEngine.requestMasterFadeOut()
        for _ in 0..<28 {
            if renderEngine.isMasterFadedOut || !isIOProcRunning { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Synchronous stops can preempt a queued operation. Never let its continuation mutate a new session.
    private func runSerialized(mutatingWetChain: Bool = false, _ operation: @escaping @MainActor () async -> Void) async {
        let previous = operationQueueTail
        let version = revision
        let job = Task { @MainActor in
            await previous?.value
            guard !Task.isCancelled, self.revision == version else { return }
            if mutatingWetChain {
                self.gainMutationRevision = version
                self.invalidateGainIntent()
            }
            await operation()
            if mutatingWetChain {
                self.gainMutationRevision = nil
                if self.revision == version { self.invalidateGainIntent() }
            }
        }
        operationQueueTail = job
        await withTaskCancellationHandler {
            await job.value
        } onCancel: {
            job.cancel()
        }
    }

    /// Only the envelope may time out. A timeout waiting for exclusive access aborts the mutation.
    private func withRenderSuspendedSmooth(_ body: () -> Void) async {
        guard !Task.isCancelled else { return }
        if canConfigureWhileStopped { body(); return }
        guard isIOProcRunning else { return }
        let version = revision
        renderEngine.requestMasterFadeOut()
        for _ in 0..<18 {
            if renderEngine.isMasterMutedZero || revision != version { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        guard revision == version, isIOProcRunning else { return }
        renderEngine.gate.close()
        for _ in 0..<25 {
            if renderEngine.gate.drained || revision != version { break }
            try? await Task.sleep(for: .milliseconds(1))
        }
        guard revision == version, isIOProcRunning else { return }
        defer { renderEngine.gate.open() }
        guard renderEngine.gate.drained, !Task.isCancelled else {
            renderEngine.cancelMasterFadeOut()
            return
        }
        body()
        renderEngine.prepareForFadeIn(waitForSignal: false)
    }

    // MARK: - AU ownership

    @discardableResult
    func setAURenderBlockSmooth(_ unit: AUAudioUnit?, ifCurrent: @escaping @MainActor () -> Bool = { true }) async -> Bool {
        var committed = false
        await runSerialized(mutatingWetChain: true) {
            await self.withRenderSuspendedSmooth {
                guard ifCurrent(), unit?.renderResourcesAllocated != false else { return }
                self.renderEngine.setAURenderBlock(unit?.renderBlock, owner: unit)
                committed = true
            }
        }
        return committed
    }

    func setAURenderBlockWhileStopped(_ renderBlock: AURenderBlock?, owner: AUAudioUnit? = nil) {
        guard canConfigureWhileStopped else { return }
        renderEngine.setAURenderBlock(renderBlock, owner: owner)
    }

    /// False means the caller must keep the AU allocated. Do not reopen another job's suspension.
    func detachAU() -> Bool {
        invalidateGainIntent()
        if isAUDetached { return true }
        if canConfigureWhileStopped {
            renderEngine.setAURenderBlock(nil)
            return true
        }
        guard isIOProcRunning else { return false }
        let wasOpen = renderEngine.gate.close()
        do {
            try hardware.pause()
            guard renderEngine.gate.drained else { throw CoreAudioError.invalidPropertyData("AU still rendering") }
            renderEngine.setAURenderBlock(nil)
            renderEngine.prepareForFadeIn(waitForSignal: false)
            if wasOpen { renderEngine.gate.open() }
            try hardware.start()
            return true
        } catch {
            if stop() { state = .error(currentOutputDevice, error.localizedDescription) }
            return false
        }
    }

    // MARK: - BRIR publication

    func setMusicBRIREngineWhileStopped(_ engine: MIMOConvolverEngine?) {
        guard canConfigureWhileStopped else { return }
        musicBRIREngine = engine
        renderEngine.setMusicBRIREngine(engine)
        if engine != nil { disposeSurround() }
    }

    func setAtmosBRIREngineWhileStopped(_ engine: MIMOConvolverEngine?) {
        guard canConfigureWhileStopped else { return }
        atmosBRIREngine = engine
        renderEngine.setAtmosBRIREngine(engine)
    }

    func setMusicBRIREngineSmooth(_ engine: MIMOConvolverEngine?, updatedSpatialMode: SpatialMode? = nil) async {
        await setBRIREnginesBatchSmooth(music: engine, updateMusic: true, atmos: nil, updateAtmos: false,
                                         updatedSpatialMode: updatedSpatialMode)
    }

    func setAtmosBRIREngineSmooth(_ engine: MIMOConvolverEngine?) async {
        await setBRIREnginesBatchSmooth(music: nil, updateMusic: false, atmos: engine, updateAtmos: true)
    }

    func setBRIREnginesBatchSmooth(music: MIMOConvolverEngine?, updateMusic: Bool,
                                   atmos: MIMOConvolverEngine?, updateAtmos: Bool,
                                   updatedSpatialMode: SpatialMode? = nil) async {
        guard updateMusic || updateAtmos || updatedSpatialMode != nil else { return }
        await runSerialized(mutatingWetChain: true) {
            let rate = self.currentOutputDevice?.sampleRate ?? 48_000
            if self.isIOProcRunning {
                if updateMusic, let music, !music.matchesTimeline(rate: rate) { return }
                if updateAtmos, let atmos, !atmos.matchesTimeline(rate: rate) { return }
            }
            let canFade = self.isIOProcRunning && updatedSpatialMode == nil
                && (!updateMusic || (music != nil && self.musicBRIREngine != nil))
                && (!updateAtmos || (atmos != nil && self.atmosBRIREngine != nil))
            if canFade {
                await self.crossfade(music: updateMusic ? music : nil, atmos: updateAtmos ? atmos : nil)
                return
            }
            await self.withRenderSuspendedSmooth {
                if let updatedSpatialMode {
                    self.requestedSpatialMode = updatedSpatialMode
                    self.renderEngine.spatialMode = self.effectiveSpatialMode
                }
                if updateMusic {
                    self.musicBRIREngine = music
                    self.renderEngine.setMusicBRIREngine(music)
                    if music != nil { self.disposeSurround() }
                    else if self.isIOProcRunning { self.configureSurround(rate) }
                }
                if updateAtmos {
                    self.atmosBRIREngine = atmos
                    self.renderEngine.setAtmosBRIREngine(atmos)
                    if self.isIOProcRunning && self.isAtmos714Active { self.configureDiscrete(rate) }
                }
                if self.isIOProcRunning { self.renderEngine.alignDrainedEngines() }
            }
        }
    }

    private func crossfade(music: MIMOConvolverEngine?, atmos: MIMOConvolverEngine?) async {
        let version = revision
        guard await awaitRetirement(), version == revision, !Task.isCancelled else { return }
        let fadeMusic = music != nil && !isBypassed && effectiveSpatialMode != .off && !isLiveMultichannelActive
        let fadeAtmos = atmos != nil && !isBypassed && isLiveMultichannelActive
        if fadeMusic, let music { renderEngine.beginMusicBRIRCrossfade(to: music) }
        if fadeAtmos, let atmos { renderEngine.beginAtmosBRIRCrossfade(to: atmos) }
        // Remain cancellable through retirement and the final pre-publication guard.
        // Only the already-published fade is shielded from cancelled sleeps.
        if fadeMusic || fadeAtmos {
            await Task { @MainActor in
                await self.finishRoomFade(music, atmos, fadeMusic, fadeAtmos, version)
            }.value
        } else {
            await finishRoomFade(music, atmos, false, false, version)
        }
    }

    private func finishRoomFade(_ music: MIMOConvolverEngine?, _ atmos: MIMOConvolverEngine?,
                                _ fadeMusic: Bool, _ fadeAtmos: Bool, _ version: UInt64) async {
        for _ in 0..<18 {
            // After publication the candidate must be committed or cleared by a drained stop.
            if revision != version { return }
            if (!fadeMusic || renderEngine.isMusicBRIRCrossfadeDone) && (!fadeAtmos || renderEngine.isAtmosBRIRCrossfadeDone) { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        guard version == revision else { return }
        // A chain may have gone idle during the fade. Publishing is safe even then:
        // the outgoing owner remains pinned until the last actual reader leaves.
        if let music {
            renderEngine.commitMusicBRIRCrossfade(to: music)
            musicBRIREngine = music
        }
        if let atmos {
            renderEngine.commitAtmosBRIRCrossfade(to: atmos)
            atmosBRIREngine = atmos
        }
        _ = await awaitRetirement()
    }

    private func awaitRetirement() async -> Bool {
        for _ in 0..<16 {
            if renderEngine.collectRetiredEngines() { return true }
            try? await Task.sleep(for: .milliseconds(4))
        }
        // Backpressure, not permission to release. A later request or a drained stop retries.
        return renderEngine.collectRetiredEngines()
    }

    // MARK: - Built-in spatial engines

    func setSpatialMode(_ newMode: SpatialMode) {
        requestedSpatialMode = newMode
        applyEffectiveSpatialMode()
    }

    func setSpatialSuppressedForAtmos(_ suppressed: Bool) {
        guard suppressed != isSpatialSuppressedForAtmos else { return }
        isSpatialSuppressedForAtmos = suppressed
        applyEffectiveSpatialMode()
    }

    private func applyEffectiveSpatialMode() {
        defer { invalidateGainIntent() }
        deferredSurroundDisposeTask?.cancel()
        deferredSurroundDisposeTask = nil
        let mode = effectiveSpatialMode
        if musicBRIREngine != nil || !isIOProcRunning {
            renderEngine.spatialMode = mode
            if canConfigureWhileStopped && !mode.usesSurroundHRTF { disposeSurround() }
            return
        }
        if mode.usesSurroundHRTF {
            let rate = currentOutputDevice?.sampleRate ?? 48_000
            if surroundEngine == nil || abs(surroundSampleRate - rate) >= 0.5 {
                if let created = try? SurroundHRTFEngine(sampleRate: rate), renderEngine.setLiveSurroundEngine(created) {
                    surroundEngine = created
                    surroundSampleRate = rate
                }
            } else { renderEngine.setLiveSurroundEngine(surroundEngine) }
            renderEngine.spatialMode = mode
        } else {
            renderEngine.spatialMode = mode
            guard surroundEngine != nil else { return }
            deferredSurroundDisposeTask = Task { @MainActor [weak self] in
                guard let self else { return }
                for _ in 0..<12 {
                    if Task.isCancelled { return }
                    if self.renderEngine.isSurroundFadedOut { break }
                    try? await Task.sleep(for: .milliseconds(10))
                }
                guard !Task.isCancelled, !self.effectiveSpatialMode.usesSurroundHRTF else { return }
                self.disposeSurround()
                for _ in 0..<10 {
                    if Task.isCancelled || self.renderEngine.collectRetiredSurround() { return }
                    try? await Task.sleep(for: .milliseconds(10))
                }
            }
        }
    }

    func updateSurroundSampleRateInPlace(_ sampleRate: Double) {
        guard canConfigureWhileStopped else { return }
        if isAtmos714Active { configureDiscrete(sampleRate) }
        configureSurround(sampleRate)
    }

    private func configureSurround(_ rate: Double) {
        precondition(renderEngine.gate.drained)
        guard musicBRIREngine == nil, effectiveSpatialMode.usesSurroundHRTF else { disposeSurround(); return }
        do {
            if let existing = surroundEngine {
                if abs(surroundSampleRate - rate) >= 0.5 { try existing.updateSampleRate(rate) }
                else { existing.resetState() }
            } else { surroundEngine = try SurroundHRTFEngine(sampleRate: rate) }
            surroundSampleRate = rate
            renderEngine.setLiveSurroundEngine(surroundEngine)
        } catch { disposeSurround() }
    }

    private func disposeSurround() {
        guard renderEngine.setLiveSurroundEngine(nil) else { return }
        surroundEngine = nil
        surroundSampleRate = 0
    }

    private func configureDiscrete(_ rate: Double) {
        precondition(renderEngine.gate.drained)
        guard atmosBRIREngine == nil else { disposeDiscrete(keepAtmos: true); return }
        do {
            if let existing = discrete71Engine {
                if abs(discrete71SampleRate - rate) >= 0.5 { try existing.updateSampleRate(rate) }
                else { existing.resetState() }
            } else { discrete71Engine = try Discrete71HRTFEngine(sampleRate: rate) }
            discrete71SampleRate = rate
            renderEngine.setDiscreteAtmosMode(active: true, builtInEngine: discrete71Engine)
        } catch {
            // The Tap is still multichannel. Use the protected fold, not a stereo read.
            disposeDiscrete(keepAtmos: true)
        }
    }

    private func disposeDiscrete(keepAtmos: Bool) {
        renderEngine.setDiscreteAtmosMode(active: keepAtmos, builtInEngine: nil)
        discrete71Engine = nil
        discrete71SampleRate = 0
    }
}
