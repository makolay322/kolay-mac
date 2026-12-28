import CoreAudio

/// Bit depth and sample rate of a device's first output stream, as in Audio MIDI Setup.
struct OutputFormat: Hashable {
    var bits: Int
    var rate: Double

    private static func property(_ selector: AudioObjectPropertySelector,
                                 _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func stream(of device: AudioObjectID) -> AudioStreamID? {
        var a = property(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &a, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, &ids) == noErr else { return nil }
        return ids.first
    }

    private static func physical(_ stream: AudioStreamID) -> AudioStreamBasicDescription? {
        var a = property(kAudioStreamPropertyPhysicalFormat), value = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        return AudioObjectGetPropertyData(stream, &a, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func available(_ stream: AudioStreamID) -> [AudioStreamBasicDescription] {
        var a = property(kAudioStreamPropertyAvailablePhysicalFormats), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(stream, &a, 0, nil, &size) == noErr else { return [] }
        var ranged = [AudioStreamRangedDescription](repeating: AudioStreamRangedDescription(),
                                                    count: Int(size) / MemoryLayout<AudioStreamRangedDescription>.size)
        guard AudioObjectGetPropertyData(stream, &a, 0, nil, &size, &ranged) == noErr,
              let current = physical(stream) else { return [] }
        let usual = [44100.0, 48000, 88200, 96000, 176400, 192000, 352800, 384000]
        // Same channel layout only, so a stereo choice never turns into surround or the reverse.
        return ranged.filter { $0.mFormat.mFormatID == kAudioFormatLinearPCM
            && $0.mFormat.mChannelsPerFrame == current.mChannelsPerFrame }
            .flatMap { entry -> [AudioStreamBasicDescription] in
                let range = entry.mSampleRateRange
                let rates = range.mMinimum == range.mMaximum ? [range.mMinimum]
                    : usual.filter { $0 >= range.mMinimum && $0 <= range.mMaximum }
                return rates.map { var f = entry.mFormat; f.mSampleRate = $0; return f }
            }
    }

    /// The current format and every one the device offers.
    static func read(_ device: AudioObjectID) -> (current: OutputFormat?, all: [OutputFormat]) {
        guard let stream = stream(of: device) else { return (nil, []) }
        let make = { (f: AudioStreamBasicDescription) in OutputFormat(bits: Int(f.mBitsPerChannel), rate: f.mSampleRate) }
        return (physical(stream).map(make), Array(Set(available(stream).map(make))))
    }

    /// Switches the device; macOS remembers the choice. The change takes effect shortly after.
    @discardableResult
    func apply(to device: AudioObjectID) -> OSStatus {
        guard let stream = Self.stream(of: device) else { return kAudioHardwareBadStreamError }
        let matches = Self.available(stream).filter { Int($0.mBitsPerChannel) == bits && $0.mSampleRate == rate }
        // Prefer the ordinary shared format over an exclusive (non mixable) one.
        guard var format = matches.first(where: { $0.mFormatFlags & kAudioFormatFlagIsNonMixable == 0 }) ?? matches.first
        else { return kAudioDeviceUnsupportedFormatError }
        var a = Self.property(kAudioStreamPropertyPhysicalFormat)
        return AudioObjectSetPropertyData(stream, &a, 0, nil, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &format)
    }
}
