import AppKit
import KolayKit

enum MediaKey: Int {
    case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7
}

/// Intercepts the volume and brightness keys. The handler returns true to
/// swallow the key, false to leave it to macOS.
final class MediaKeys {
    private var tap: CFMachPort?
    var handler: (MediaKey, _ fine: Bool) -> Bool = { _, _ in false }
    private var swallowed: Set<Int> = []

    func start() {
        guard tap == nil else { return }
        let mask = CGEventMask(1 << 14) // NSEvent.EventType.systemDefined
        let callback: CGEventTapCallBack = { _, type, event, context in
            let keys = Unmanaged<MediaKeys>.fromOpaque(context!).takeUnretainedValue()
            return keys.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: callback,
                                userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return NSLog("media key tap failed") }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard let ns = NSEvent(cgEvent: event), ns.type == .systemDefined, ns.subtype.rawValue == 8 else { return false }
        let code = (ns.data1 & 0xFFFF0000) >> 16
        let down = (ns.data1 & 0xFF00) >> 8 == 0x0A
        guard let key = MediaKey(rawValue: code) else { return false }
        if !down { return swallowed.remove(code) != nil }
        let fine = ns.modifierFlags.contains([.shift, .option])
        guard handler(key, fine) else { return false }
        swallowed.insert(code)
        return true
    }
}
