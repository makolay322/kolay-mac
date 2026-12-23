import CoreAudio
import Foundation
import os

private func address(_ selector: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                     _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
}

struct OutputDevice: Equatable {
    var id: AudioObjectID
    var uid: String
    var name: String
    var transport: UInt32

    var isDisplay: Bool {
        transport == kAudioDeviceTransportTypeHDMI || transport == kAudioDeviceTransportTypeDisplayPort
    }

    /// True when macOS itself can change the volume, so the app should not interfere.
    var hasSystemVolume: Bool {
        [kAudioObjectPropertyElementMain, 1].contains { element in
            var a = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, element)
            var settable = DarwinBoolean(false)
            return AudioObjectHasProperty(id, &a)
                && AudioObjectIsPropertySettable(id, &a, &settable) == noErr && settable.boolValue
        }
    }

    static var current: OutputDevice? {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &id) == noErr, id != 0 else { return nil }

        func string(_ selector: AudioObjectPropertySelector) -> String? {
            var a = address(selector)
            var value: Unmanaged<CFString>?
            var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr else { return nil }
            return value?.takeRetainedValue() as String?
        }
        var t = address(kAudioDevicePropertyTransportType)
        var transport = UInt32(0), transportSize = UInt32(4)
        AudioObjectGetPropertyData(id, &t, 0, nil, &transportSize, &transport)
        guard let uid = string(kAudioDevicePropertyDeviceUID), let name = string(kAudioObjectPropertyName) else { return nil }
        return OutputDevice(id: id, uid: uid, name: name.trimmingCharacters(in: .whitespaces), transport: transport)
    }

    static func onChange(_ handler: @escaping () -> Void) {
        // The process list: the equaliser starting or quitting changes what has to be tapped.
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices,
                         kAudioHardwarePropertyProcessObjectList] {
            var a = address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { _, _ in handler() }
        }
    }
}

/// Software volume for outputs without any volume control: taps the audio going to
/// the device, mutes the original and plays it back scaled by `gain`.
final class SoftwareVolume {
    /// Read by the audio thread.
    private let target = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    /// Diagnostics, written by the audio thread.
    let peak = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    let callbacks = UnsafeMutablePointer<Int>.allocate(capacity: 1)
    private(set) var device: OutputDevice?
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var source = AudioObjectID(kAudioObjectUnknown)

    init() {
        target.initialize(to: 1)
        peak.initialize(to: 0)
        callbacks.initialize(to: 0)
    }

    var gain: Float {
        get { target.pointee }
        set { target.pointee = min(1, max(0, newValue)) }
    }

    private static func processObject(_ pid: pid_t) -> AudioObjectID {
        var a = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = pid, object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return object
    }

    /// The process to tap: Kolay EQ when it equalises this output (it already mutes and replays every
    /// other app, so tapping them as well would double the sound), otherwise everything.
    static func equaliser(pids: [pid_t]) -> AudioObjectID {
        pids.map(processObject).first { $0 != kAudioObjectUnknown } ?? AudioObjectID(kAudioObjectUnknown)
    }

    func start(_ output: OutputDevice, only equaliser: AudioObjectID) -> Bool {
        if device == output && source == equaliser { return true }
        stop()
        let me = Self.processObject(getpid())
        guard me != kAudioObjectUnknown else { return false }
        let description = equaliser == kAudioObjectUnknown
            ? CATapDescription(__excludingProcesses: [NSNumber(value: me)], andDeviceUID: output.uid, withStream: 0)
            : CATapDescription(__processes: [NSNumber(value: equaliser)], andDeviceUID: output.uid, withStream: 0)
        description.name = "Kolay Display"
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { stop(); return false }
        let configuration: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Kolay Display",
            kAudioAggregateDeviceUIDKey: "io.github.makolay322.kolaydisplay." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output.uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output.uid]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                               kAudioSubTapDriftCompensationKey: true]],
        ]
        guard AudioHardwareCreateAggregateDevice(configuration as CFDictionary, &aggregate) == noErr else { stop(); return false }
        let target = target, peak = peak, callbacks = callbacks
        var last = target.pointee
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil) { _, input, _, output, _ in
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            let outputs = UnsafeMutableAudioBufferListPointer(output)
            for buffer in outputs { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
            // The tap is the last input buffer, after the device's own inputs.
            guard inputs.count > 0, let data = inputs[inputs.count - 1].mData else { return }
            let channels = Int(inputs[inputs.count - 1].mNumberChannels)
            guard channels > 0 else { return }
            let samples = data.assumingMemoryBound(to: Float.self)
            let frames = Int(inputs[inputs.count - 1].mDataByteSize) / (MemoryLayout<Float>.size * channels)
            let goal = target.pointee
            callbacks.pointee &+= 1
            for i in 0..<(frames * channels) { peak.pointee = max(peak.pointee, abs(samples[i])) }
            var channel = 0
            for buffer in outputs {
                let width = Int(buffer.mNumberChannels)
                guard width > 0, let data = buffer.mData else { continue }
                let out = data.assumingMemoryBound(to: Float.self)
                let count = min(frames, Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * width))
                for c in 0..<width {
                    if channel < channels {
                        // Ramp across the buffer so volume steps do not click.
                        for i in 0..<count {
                            let g = last + (goal - last) * Float(i) / Float(max(1, count))
                            out[i * width + c] = samples[i * channels + channel] * g
                        }
                    }
                    channel += 1
                }
            }
            last = goal
        }
        guard status == noErr, AudioDeviceStart(aggregate, proc) == noErr else { stop(); return false }
        device = output
        source = equaliser
        return true
    }

    func stop() {
        if let proc {
            AudioDeviceStop(aggregate, proc)
            AudioDeviceDestroyIOProcID(aggregate, proc)
        }
        proc = nil
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        aggregate = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
        source = AudioObjectID(kAudioObjectUnknown)
        device = nil
    }
}
