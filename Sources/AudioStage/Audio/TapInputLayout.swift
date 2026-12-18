import CoreAudio

/// Aggregate contains exactly one physical subdevice and one private Tap. Resolve on
/// the control thread, never find a candidate by scanning live PCM on the audio thread.
struct TapInputLayout: Sendable {
    let widths: [UInt32]
    let offset: Int
    let planes: Int
    let channels: Int

    init?(aggregate: [UInt32], physical: [UInt32], channels: Int, planar: Bool) {
        guard [2, 8, 12, 16].contains(channels), !(planar && channels == 8),
              !physical.contains(UInt32(planar ? 1 : channels)) else { return nil }
        let span = planar ? channels : 1
        guard aggregate.count == physical.count + span, aggregate.allSatisfy({ $0 > 0 }) else { return nil }
        let expected = Array(repeating: UInt32(planar ? 1 : channels), count: span)
        var match: Int?
        for start in 0...physical.count {
            let range = start..<(start + span)
            guard aggregate[range].elementsEqual(expected) else { continue }
            var remainder = aggregate
            remainder.removeSubrange(range)
            guard remainder == physical else { continue }
            guard match == nil else { return nil }
            match = start
        }
        guard let match else { return nil }
        self.widths = aggregate
        self.offset = match
        self.planes = span
        self.channels = channels
    }

    /// Negative means a changed or invalid layout. A zero-frame cycle is harmless.
    @inline(__always) func frames(_ list: UnsafeMutableAudioBufferListPointer) -> Int {
        guard list.count == widths.count else { return -1 }
        for i in 0..<list.count where list[i].mNumberChannels != widths[i] { return -1 }
        var count = -1
        for i in offset..<(offset + planes) {
            let buffer = list[i]
            let stride = Int(buffer.mNumberChannels) * MemoryLayout<Float>.stride
            let bytes = Int(buffer.mDataByteSize)
            guard bytes.isMultiple(of: stride), count < 0 || count == bytes / stride else { return -1 }
            if bytes > 0 {
                guard let data = buffer.mData, Int(bitPattern: data).isMultiple(of: MemoryLayout<Float>.alignment) else { return -1 }
            }
            count = bytes / stride
        }
        return count
    }

    @MainActor static func resolve(aggregate: AudioDeviceID, outputUID: String, tap: AudioObjectID,
                                   target: TapTarget) throws -> Self {
        let invalid = CoreAudioError.invalidPropertyData("Cannot uniquely verify Process Tap layout")
        guard let physical = CoreAudioHelpers.findDeviceID(uid: outputUID),
              try CoreAudioHelpers.getDeviceUID(physical) == outputUID else { throw invalid }
        var format = AudioStreamBasicDescription()
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var size = UInt32(MemoryLayout.size(ofValue: format))
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr,
              size == MemoryLayout.size(ofValue: format), format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              format.mBitsPerChannel == 32 else { throw invalid }
        let planar = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let channels = Int(format.mChannelsPerFrame)
        if case .multichannelDevice = target {
            guard channels == 16 || channels == 12 || (!planar && channels == 8) else { throw invalid }
        } else if channels != 2 { throw invalid }
        guard Int(format.mBytesPerFrame) == (planar ? 1 : channels) * 4,
              let verified = Self(aggregate: try widths(of: aggregate), physical: try widths(of: physical),
                                  channels: channels, planar: planar) else { throw invalid }
        return verified
    }

    @MainActor private static func widths(of device: AudioDeviceID) throws -> [UInt32] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let invalid = CoreAudioError.invalidPropertyData("Invalid input stream configuration")
        let header = MemoryLayout<AudioBufferList>.offset(of: \.mBuffers)!
        guard AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr,
              Int(size) >= header, size <= 65536 else { throw invalid }
        let capacity = size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: max(Int(size), MemoryLayout<AudioBufferList>.size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, raw) == noErr,
              size <= capacity, Int(size) >= header else { throw invalid }
        let count = Int(raw.load(as: UInt32.self))
        guard count <= (Int(size) - header) / MemoryLayout<AudioBuffer>.stride else { throw invalid }
        return (0..<count).map { raw.load(fromByteOffset: header + $0 * MemoryLayout<AudioBuffer>.stride, as: UInt32.self) }
    }
}
