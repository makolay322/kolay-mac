// Not part of LinearMouse: mouse side keys that arrive as keyboard events.
//
// Gaming mice such as the Razer Naga send their side grid as ordinary key presses.
// Those keys are represented as mouse buttons above the 32 a mouse can have, so
// that every button feature (chords, long press, swipes, autoscroll triggers) and the
// unchanged configuration schema work with them.
//
// A key event is only touched when its hardware sender is a mouse and some mapping
// uses that key; anything the mappings do not claim continues as the original key.

import AppKit
import IOKit
import IOKit.hid

enum SideKey {
    /// CGEvent keeps button numbers in a signed byte and hardware uses 0...31, which leaves
    /// 96 numbers for 128 key codes. Left out: modifiers and volume keys (not delivered as
    /// key presses), unassigned codes, JIS/ISO extras, Escape, Help, Clear and keypad =.
    private static let excludedKeyCodes: Set<CGKeyCode> = [
        10, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 66, 68, 70, 71, 72, 73, 74, 77, 81,
        93, 94, 95, 102, 104, 108, 110, 112, 114, 127
    ]
    private static let keyCodes = (0 ..< 128).map { CGKeyCode($0) }.filter { !excludedKeyCodes.contains($0) }
    private static let firstButton = 32

    static func buttonNumber(keyCode: CGKeyCode) -> Int? {
        keyCodes.firstIndex(of: keyCode).map { firstButton + $0 }
    }

    static func keyCode(buttonNumber: Int) -> CGKeyCode? {
        let index = buttonNumber - firstButton
        return keyCodes.indices.contains(index) ? keyCodes[index] : nil
    }

    /// "Side Key 1" for buttons in the side key range, in the current keyboard layout.
    static func name(buttonNumber: Int) -> String? {
        guard let keyCode = keyCode(buttonNumber: buttonNumber) else { return nil }
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true)?
            .keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &characters)
        let text = String(utf16CodeUnits: characters, count: length)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return String(format: L10n.sideKey, text.isEmpty ? "#\(keyCode)" : text.uppercased())
    }

    /// Key codes that any trigger in the configuration refers to.
    static func keyCodes(in configuration: Configuration) -> Set<CGKeyCode> {
        var result = Set<CGKeyCode>()
        // Walking the JSON covers every place a trigger can appear.
        func visit(_ value: Any, isButton: Bool) {
            if let object = value as? [String: Any] {
                for (key, value) in object {
                    visit(value, isButton: ["button", "simultaneous", "whileHeld"].contains(key))
                }
            } else if let array = value as? [Any] {
                array.forEach { visit($0, isButton: isButton) }
            } else if isButton, let number = value as? Int, let keyCode = keyCode(buttonNumber: number) {
                result.insert(keyCode)
            }
        }
        for scheme in configuration.schemes {
            for part in [
                try? JSONEncoder().encode(scheme.buttons), try? JSONEncoder().encode(scheme.pointer)
            ] {
                if let part, let json = try? JSONSerialization.jsonObject(with: part) { visit(json, isButton: false) }
            }
        }
        return result
    }

    /// The mouse event that stands in for a key event while it runs through the pipeline.
    static func mouseEvent(for keyEvent: CGEvent) -> CGEvent? {
        guard let number = buttonNumber(keyCode: CGKeyCode(truncatingIfNeeded: keyEvent.getIntegerValueField(.keyboardEventKeycode))),
              let button = CGMouseButton(rawValue: UInt32(number)),
              let event = CGEvent(
                  mouseEventSource: nil,
                  mouseType: keyEvent.type == .keyDown ? .otherMouseDown : .otherMouseUp,
                  mouseCursorPosition: keyEvent.location,
                  mouseButton: button
              ) else {
            return nil
        }
        event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(number))
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.flags = keyEvent.flags
        event.timestamp = keyEvent.timestamp
        return event
    }

    /// Turns a side key's stand-in back into its key, e.g. when a buffered press matched
    /// no mapping and is replayed. Other events are returned unchanged.
    static func restoringKey(_ event: CGEvent) -> CGEvent {
        guard event.type == .otherMouseDown || event.type == .otherMouseUp,
              let keyCode = keyCode(buttonNumber: Int(event.getIntegerValueField(.mouseEventButtonNumber))),
              let key = CGEvent(
                  keyboardEventSource: nil,
                  virtualKey: keyCode,
                  keyDown: event.type == .otherMouseDown
              ) else {
            return event
        }
        key.flags = event.flags
        key.isLinearMouseSyntheticEvent = true
        return key
    }

    private enum L10n {
        static let sideKey = NSLocalizedString("Side Key %@", comment: "")
    }
}

extension CGEvent {
    func postRestoringSideKey(tap: CGEventTapLocation) {
        SideKey.restoringKey(self).post(tap: tap)
    }
}

/// Finds the mouse that sent a key event and routes the key. Event thread only.
final class SideKeyRouter {
    enum Decision {
        /// Deliver the original key event.
        case passKey
        /// A mapping claimed the key.
        case swallow
        /// Remapped to a regular mouse button: deliver this event instead.
        case replace(CGEvent)
    }

    private struct Sender {
        weak var device: Device?
        var checkedAt: TimeInterval
    }

    private var senders = [UInt64: Sender]()
    private var heldKeys = Set<CGKeyCode>()

    func reset() {
        senders.removeAll()
        heldKeys.removeAll()
    }

    func route(_ event: CGEvent, transform: (CGEvent) -> CGEvent?) -> Decision {
        let keyCode = CGKeyCode(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let isDown = event.type == .keyDown
        if isDown, event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            return heldKeys.contains(keyCode) ? .swallow : .passKey
        }
        // A release belongs to the pipeline only if it saw the press.
        guard isDown || heldKeys.remove(keyCode) != nil,
              let mouseEvent = SideKey.mouseEvent(for: event) else {
            return .passKey
        }

        if let sessionID = SettingsState.shared.buttonMappingRecordingSessionID {
            if isDown { heldKeys.insert(keyCode) }
            Self.record(keyCode, modifierFlags: event.flags, isPressed: isDown, sessionID: sessionID)
            return .swallow
        }

        guard let result = transform(mouseEvent) else {
            if isDown { heldKeys.insert(keyCode) }
            return .swallow
        }
        let number = Int(result.getIntegerValueField(.mouseEventButtonNumber))
        guard SideKey.keyCode(buttonNumber: number) == nil else { return .passKey }
        if isDown { heldKeys.insert(keyCode) }
        return .replace(result)
    }

    /// The mouse behind a key event, or nil for real keyboards and injected events.
    func device(for event: CGEvent) -> Device? {
        guard !event.isLinearMouseSyntheticEvent, let hidEvent = CGEventCopyIOHIDEvent(event) else { return nil }
        let senderID = IOHIDEventGetSenderID(hidEvent)
        guard senderID != 0 else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        if let sender = senders[senderID] {
            if let device = sender.device { return device }
            // Not a mouse, or its pointer interface has not appeared yet.
            if now - sender.checkedAt < 5 { return nil }
        }
        let device = findDevice(senderID: senderID)
        senders[senderID] = Sender(device: device, checkedAt: now)
        return device
    }

    private func findDevice(senderID: UInt64) -> Device? {
        let manager = DeviceManager.shared
        let candidate = manager.identifiedDevice(for: senderID) ?? {
            // USB mice expose the keys on a separate interface of the same physical device.
            // The built-in keyboard and trackpad identify as 0:0, which says nothing.
            guard let sender = Self.identity(ofService: senderID), sender.vendor != 0, sender.location != nil else {
                return nil
            }
            return manager.identifiedDevice { device in
                device.vendorID == sender.vendor && device.productID == sender.product
                    && device.pointerDevice.locationID == sender.location
            }
        }()
        guard let candidate, candidate.category == .mouse, Self.isMouse(
            primaryUsagePage: candidate.pointerDevice.primaryUsagePage,
            primaryUsage: candidate.pointerDevice.primaryUsage,
            name: candidate.name
        ) else {
            return nil
        }
        return candidate
    }

    /// Keyboards that also expose a pointer must keep all their keys. They
    /// describe themselves as a keyboard first; Naga mice are exempt whatever they report.
    static func isMouse(primaryUsagePage: Int?, primaryUsage: Int?, name: String) -> Bool {
        if name.localizedCaseInsensitiveContains("naga") { return true }
        return primaryUsagePage == kHIDPage_GenericDesktop
            && (primaryUsage == kHIDUsage_GD_Mouse || primaryUsage == kHIDUsage_GD_Pointer)
    }

    private static func identity(ofService registryID: UInt64) -> (vendor: Int, product: Int, location: Int?)? {
        guard let matching = IORegistryEntryIDMatching(registryID) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func number(_ key: String) -> Int? {
            IORegistryEntrySearchCFProperty(
                service, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            ) as? Int
        }
        guard let vendor = number(kIOHIDVendorIDKey), let product = number(kIOHIDProductIDKey) else { return nil }
        return (vendor, product, number(kIOHIDLocationIDKey))
    }

    private static func record(
        _ keyCode: CGKeyCode, modifierFlags: CGEventFlags, isPressed: Bool, sessionID: UUID
    ) {
        guard let number = SideKey.buttonNumber(keyCode: keyCode) else { return }
        DispatchQueue.main.async {
            guard SettingsState.shared.isCurrentButtonMappingRecordingSession(sessionID) else { return }
            SettingsState.shared.recordedButtonMappingEvent = .init(
                recordingSessionID: sessionID,
                button: .mouse(number),
                scroll: nil,
                modifierFlags: modifierFlags,
                isPressed: isPressed
            )
        }
    }
}
