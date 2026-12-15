import CoreAudio
import Foundation

enum CoreAudioError: LocalizedError, Sendable {
    case osStatus(OSStatus, String)
    case missingProperty(String)
    case invalidPropertyData(String)

    var errorDescription: String? {
        switch self {
        case .osStatus(let status, let context):
            return "\(context) failed (OSStatus \(status))"
        case .missingProperty(let name):
            return "Missing Core Audio property: \(name)"
        case .invalidPropertyData(let name):
            return "Invalid Core Audio property data: \(name)"
        }
    }
}

struct OutputDeviceInfo: Sendable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let sampleRate: Double
    let availableSampleRates: [Double]

    var formattedSampleRate: String {
        let khz = sampleRate / 1000.0
        if abs(khz.rounded() - khz) < 0.01 {
            return "\(Int(khz.rounded())) kHz"
        }
        return String(format: "%.1f kHz", khz)
    }
}

enum CoreAudioHelpers {
    static let systemObjectID = AudioObjectID(kAudioObjectSystemObject)

    static func getDefaultOutputDeviceID() throws -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(systemObjectID, &address, 0, nil, &size, &deviceID)
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Get default output device")
        }
        guard deviceID != kAudioObjectUnknown else {
            throw CoreAudioError.missingProperty("kAudioHardwarePropertyDefaultOutputDevice")
        }
        return deviceID
    }

    static func getDefaultOutputDeviceInfo() throws -> OutputDeviceInfo {
        let deviceID = try getDefaultOutputDeviceID()
        return try getOutputDeviceInfo(for: deviceID)
    }

    static func getOutputDeviceInfo(for deviceID: AudioDeviceID) throws -> OutputDeviceInfo {
        let uid = try getDeviceUID(deviceID)
        let name = (try? getDeviceName(deviceID)) ?? "Unknown Output"
        let sampleRate = try getNominalSampleRate(deviceID)
        let availableRates = (try? getAvailableNominalSampleRates(deviceID)) ?? [sampleRate]
        return OutputDeviceInfo(
            id: deviceID,
            uid: uid,
            name: name,
            sampleRate: sampleRate,
            availableSampleRates: availableRates
        )
    }

    static func setDefaultOutputDevice(_ deviceID: AudioDeviceID) throws {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var target = deviceID
        let status = AudioObjectSetPropertyData(
            systemObjectID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &target
        )
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Set default output device")
        }
    }

    static func getAllDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObjectID, &address, 0, nil, &size) == noErr,
              size > 0
        else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: kAudioObjectUnknown, count: count)
        let status = ids.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return kAudioHardwareUnspecifiedError }
            return AudioObjectGetPropertyData(systemObjectID, &address, 0, nil, &size, base)
        }
        return status == noErr ? ids : []
    }

    static func findDeviceID(uid targetUID: String) -> AudioDeviceID? {
        for id in getAllDeviceIDs() {
            if (try? getDeviceUID(id)) == targetUID {
                return id
            }
        }
        return nil
    }

    static func getChannelCount(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr,
              size > 0
        else {
            return 0
        }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, raw) == noErr else {
            return 0
        }
        let abl = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return abl.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func getOutputVolumeScalar(_ deviceID: AudioDeviceID) -> Float32? {
        for element in [kAudioObjectPropertyElementMain, AudioObjectPropertyElement(1)] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: element
            )
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
            if status == noErr {
                return value
            }
        }
        return nil
    }

    static func getOutputVolumeDecibels(_ deviceID: AudioDeviceID) -> Float32? {
        for element in [kAudioObjectPropertyElementMain, AudioObjectPropertyElement(1)] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeDecibels,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: element
            )
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
            if status == noErr {
                return value
            }
        }
        return nil
    }

    static func setOutputVolumeScalar(_ value: Float32, on deviceID: AudioDeviceID) {
        var clamped = max(0.0, min(1.0, value))
        var mainAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let mainStatus = AudioObjectSetPropertyData(
            deviceID,
            &mainAddr,
            0,
            nil,
            UInt32(MemoryLayout<Float32>.size),
            &clamped
        )
        if mainStatus == noErr {
            return
        }
        // Fallback for USB DACs exposing per-channel volume on elements 1 & 2 instead of element 0.
        for element in [AudioObjectPropertyElement(1), AudioObjectPropertyElement(2)] {
            var chAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: element
            )
            _ = AudioObjectSetPropertyData(
                deviceID,
                &chAddr,
                0,
                nil,
                UInt32(MemoryLayout<Float32>.size),
                &clamped
            )
        }
    }

    static func setInputVolumeScalar(_ value: Float32, on deviceID: AudioDeviceID) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var clamped = max(0.0, min(1.0, value))
        _ = AudioObjectSetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<Float32>.size),
            &clamped
        )
    }

    static func getOutputMute(_ deviceID: AudioDeviceID) -> Bool? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted)
        return status == noErr ? (muted != 0) : nil
    }

    static func setOutputMute(_ muted: Bool, on deviceID: AudioDeviceID) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = muted ? 1 : 0
        _ = AudioObjectSetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &value
        )
    }

    static func setInputMute(_ muted: Bool, on deviceID: AudioDeviceID) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = muted ? 1 : 0
        _ = AudioObjectSetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &value
        )
    }

    /// Writes an explicit N-channel AudioChannelLayout (matching device total channel count)
    /// mapping channels 1..12 to Apple's official `kAudioChannelLayoutTag_Atmos_7_1_4` sequence:
    /// L(1), R(2), C(3), LFE(4), Ls(5), Rs(6), Rls(33), Rrs(34), Vhl(13), Vhr(15), Ltr(52), Rtr(54),
    /// and channels 13..N to Unused. Validated on BlackHole 16ch (`status == noErr`, 12ch discrete).
    static func setAtmos714ChannelLayout(on deviceID: AudioDeviceID) throws {
        let totalChannels = max(12, getChannelCount(deviceID, scope: kAudioObjectPropertyScopeOutput))
        var labels: [AudioChannelLabel] = [
            kAudioChannelLabel_Left,               // Ch 1 (1)
            kAudioChannelLabel_Right,              // Ch 2 (2)
            kAudioChannelLabel_Center,             // Ch 3 (3)
            kAudioChannelLabel_LFEScreen,          // Ch 4 (4)
            kAudioChannelLabel_LeftSurround,       // Ch 5 (5)
            kAudioChannelLabel_RightSurround,      // Ch 6 (6)
            kAudioChannelLabel_RearSurroundLeft,   // Ch 7 (33)
            kAudioChannelLabel_RearSurroundRight,  // Ch 8 (34)
            kAudioChannelLabel_LeftTopFront,       // Ch 9 (13 / Vhl)
            kAudioChannelLabel_RightTopFront,      // Ch 10 (15 / Vhr)
            kAudioChannelLabel_LeftTopRear,        // Ch 11 (52 / Ltr)
            kAudioChannelLabel_RightTopRear        // Ch 12 (54 / Rtr)
        ]
        while labels.count < totalChannels {
            labels.append(kAudioChannelLabel_Unused)
        }

        let headerSize = MemoryLayout<AudioChannelLayout>.offset(of: \AudioChannelLayout.mChannelDescriptions)!
        let totalSize = headerSize + labels.count * MemoryLayout<AudioChannelDescription>.stride
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: totalSize,
            alignment: MemoryLayout<AudioChannelLayout>.alignment
        )
        defer { raw.deallocate() }
        memset(raw, 0, totalSize)

        let layoutPtr = raw.assumingMemoryBound(to: AudioChannelLayout.self)
        layoutPtr.pointee.mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions
        layoutPtr.pointee.mChannelBitmap = AudioChannelBitmap(rawValue: 0)
        layoutPtr.pointee.mNumberChannelDescriptions = UInt32(labels.count)

        for (index, label) in labels.enumerated() {
            let descPtr = raw.advanced(by: headerSize + index * MemoryLayout<AudioChannelDescription>.stride)
                .assumingMemoryBound(to: AudioChannelDescription.self)
            descPtr.pointee.mChannelLabel = label
            descPtr.pointee.mChannelFlags = AudioChannelFlags(rawValue: 0)
            descPtr.pointee.mCoordinates = (0, 0, 0)
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyPreferredChannelLayout,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(totalSize), raw)
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Set Atmos 7.1.4 preferred channel layout")
        }
    }

    static func getDeviceUID(_ deviceID: AudioDeviceID) throws -> String {
        try getCFStringProperty(
            objectID: deviceID,
            selector: kAudioDevicePropertyDeviceUID,
            scope: kAudioObjectPropertyScopeGlobal
        )
    }

    static func getDeviceName(_ deviceID: AudioDeviceID) throws -> String {
        try getCFStringProperty(
            objectID: deviceID,
            selector: kAudioObjectPropertyName,
            scope: kAudioObjectPropertyScopeGlobal
        )
    }

    static func getTapUID(_ tapID: AudioObjectID) throws -> String {
        try getCFStringProperty(
            objectID: tapID,
            selector: kAudioTapPropertyUID,
            scope: kAudioObjectPropertyScopeGlobal
        )
    }

    static func getNominalSampleRate(_ deviceID: AudioDeviceID) throws -> Double {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Get nominal sample rate")
        }
        return rate
    }

    static func setNominalSampleRate(_ rate: Double, on deviceID: AudioDeviceID) throws {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var targetRate = Float64(rate)
        let size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &targetRate)
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Set nominal sample rate to \(Int(rate)) Hz")
        }
    }

    static func getAvailableNominalSampleRates(_ deviceID: AudioDeviceID) throws -> [Double] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size)
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Get available sample rates size")
        }
        let count = Int(size) / MemoryLayout<AudioValueRange>.size
        guard count > 0 else { return [] }

        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: count)
        status = ranges.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return kAudioHardwareUnspecifiedError }
            return AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, baseAddress)
        }
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Get available sample rates")
        }

        let standardRates: [Double] = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000, 352_800, 384_000]
        var rates = Set<Double>()
        for range in ranges {
            if abs(range.mMaximum - range.mMinimum) < 0.5 {
                rates.insert(range.mMinimum)
            } else {
                for candidate in standardRates where candidate >= range.mMinimum && candidate <= range.mMaximum {
                    rates.insert(candidate)
                }
            }
        }
        return rates.sorted()
    }

    static func getProcessObjectList() throws -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(systemObjectID, &address, 0, nil, &size)
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Get process object list size")
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        guard count > 0 else { return [] }

        var processIDs = [AudioObjectID](repeating: kAudioObjectUnknown, count: count)
        status = processIDs.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return kAudioHardwareUnspecifiedError }
            return AudioObjectGetPropertyData(systemObjectID, &address, 0, nil, &size, baseAddress)
        }
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Get process object list")
        }
        return processIDs
    }

    static func getProcessBundleID(_ processObjectID: AudioObjectID) -> String? {
        try? getCFStringProperty(
            objectID: processObjectID,
            selector: kAudioProcessPropertyBundleID,
            scope: kAudioObjectPropertyScopeGlobal
        )
    }

    static func getProcessPID(_ processObjectID: AudioObjectID) -> pid_t? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        let status = AudioObjectGetPropertyData(processObjectID, &address, 0, nil, &size, &pid)
        return status == noErr ? pid : nil
    }

    static func getProcessObjectID(forPID pid: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var targetPID = pid
        var objectID = AudioObjectID(kAudioObjectUnknown)
        var outSize = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            systemObjectID,
            &address,
            UInt32(MemoryLayout<pid_t>.size),
            &targetPID,
            &outSize,
            &objectID
        )
        guard status == noErr, objectID != kAudioObjectUnknown else {
            return nil
        }
        return objectID
    }

    static func isProcessRunningOutput(_ processObjectID: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(processObjectID, &address, 0, nil, &size, &running)
        return status == noErr && running != 0
    }

    static func getAllAudioProcesses() -> [AudioProcessInfo] {
        guard let objectIDs = try? getProcessObjectList() else { return [] }
        return objectIDs.compactMap { objID in
            let pid = getProcessPID(objID) ?? 0
            let bundleID = getProcessBundleID(objID) ?? ""
            let running = isProcessRunningOutput(objID)
            return AudioProcessInfo(
                objectID: objID,
                pid: pid,
                bundleID: bundleID,
                isRunningOutput: running
            )
        }
    }

    static func findProcessObjectID(bundleID: String) throws -> AudioObjectID? {
        let processes = try getProcessObjectList()
        var firstMatch: AudioObjectID?
        for processID in processes {
            guard getProcessBundleID(processID) == bundleID else { continue }
            if isProcessRunningOutput(processID) {
                return processID
            }
            if firstMatch == nil {
                firstMatch = processID
            }
        }
        return firstMatch
    }

    static func getBufferFrameSize(_ deviceID: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var frames: UInt32 = 512
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &frames)
        return status == noErr ? frames : 512
    }

    private static func getCFStringProperty(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope
    ) throws -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var unmanagedString: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &unmanagedString)
        guard status == noErr else {
            throw CoreAudioError.osStatus(status, "Get CFString property \(selector)")
        }
        guard let cfString = unmanagedString?.takeRetainedValue() else {
            throw CoreAudioError.invalidPropertyData("CFString property \(selector)")
        }
        return cfString as String
    }
}
