import AppKit
import ApplicationServices
import Carbon.HIToolbox
import KolayKit

enum Snap: UInt32, CaseIterable {
    case left = 1, right, full

    var keyCode: Int {
        switch self {
        case .left: return kVK_LeftArrow
        case .right: return kVK_RightArrow
        case .full: return kVK_UpArrow
        }
    }

    var title: String {
        switch self {
        case .left: return L("Snap left", "Sola yasla")
        case .right: return L("Snap right", "Sağa yasla")
        case .full: return L("Fill screen", "Tam ekran")
        }
    }

    var arrow: String {
        switch self {
        case .left: return "←"
        case .right: return "→"
        case .full: return "↑"
        }
    }

    /// Target frame inside `area` (top-left origin coordinates).
    func frame(in area: CGRect) -> CGRect {
        let half = (area.width / 2).rounded()
        switch self {
        case .left: return CGRect(x: area.minX, y: area.minY, width: half, height: area.height)
        case .right: return CGRect(x: area.minX + half, y: area.minY, width: area.width - half, height: area.height)
        case .full: return area
        }
    }
}

struct Modifier {
    let id: String
    let symbol: String
    let carbon: Int

    static let all = [
        Modifier(id: "option", symbol: "⌥", carbon: optionKey),
        Modifier(id: "command", symbol: "⌘", carbon: cmdKey),
        Modifier(id: "controlOption", symbol: "⌃⌥", carbon: controlKey | optionKey),
    ]
}

struct Configuration: Codable {
    var modifiers = ["controlOption"]
}

var configuration = Settings.load(Configuration())
var hotKeys: [EventHotKeyRef] = []

func registerHotKeys() {
    hotKeys.forEach { UnregisterEventHotKey($0) }
    hotKeys = []
    for (index, modifier) in Modifier.all.enumerated() where configuration.modifiers.contains(modifier.id) {
        for snap in Snap.allCases {
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x4B4C5953), id: UInt32(index) * 10 + snap.rawValue)
            let status = RegisterEventHotKey(UInt32(snap.keyCode), UInt32(modifier.carbon), id,
                                             GetApplicationEventTarget(), 0, &reference)
            if status == noErr, let reference { hotKeys.append(reference) } else { NSLog("hot key failed: \(status)") }
        }
    }
}

func axValue<T>(_ element: AXUIElement, _ attribute: String, _ type: AXValueType, _ initial: T) -> T? {
    var raw: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success,
          let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
    var value = initial
    return AXValueGetValue(raw as! AXValue, type, &value) ? value : nil
}

func focusedWindow() -> (app: AXUIElement, window: AXUIElement)? {
    guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
    let app = AXUIElementCreateApplication(front.processIdentifier)
    var raw: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &raw) == .success,
          let raw else { return nil }
    return (app, raw as! AXUIElement)
}

/// Converts between Cocoa (bottom-left) and Accessibility (top-left) coordinates.
func flipped(_ rect: CGRect) -> CGRect {
    let height = NSScreen.screens.first?.frame.maxY ?? 0
    return CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
}

func apply(_ snap: Snap) {
    guard Accessibility.isTrusted else { return Accessibility.openSettings() }
    guard let (app, window) = focusedWindow(),
          let origin = axValue(window, kAXPositionAttribute, .cgPoint, CGPoint.zero),
          let size = axValue(window, kAXSizeAttribute, .cgSize, CGSize.zero) else { return }
    let current = CGRect(origin: origin, size: size)
    func overlap(_ screen: NSScreen) -> CGFloat {
        let shared = flipped(screen.frame).intersection(current)
        return shared.isNull ? 0 : shared.width * shared.height
    }
    guard let screen = NSScreen.screens.max(by: { overlap($0) < overlap($1) }) else { return }
    var target = snap.frame(in: flipped(screen.visibleFrame))

    // Browsers animate (and misplace) windows while this is on.
    var enhanced: CFTypeRef?
    let wasEnhanced = AXUIElementCopyAttributeValue(app, "AXEnhancedUserInterface" as CFString, &enhanced) == .success
        && (enhanced as? Bool) == true
    if wasEnhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
    defer { if wasEnhanced { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) } }

    let position = AXValueCreate(.cgPoint, &target.origin)!
    let extent = AXValueCreate(.cgSize, &target.size)!
    AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
    AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
    AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
}

func installHandler() {
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
        var id = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                          MemoryLayout<EventHotKeyID>.size, nil, &id)
        if let snap = Snap(rawValue: id.id % 10) { apply(snap) }
        return noErr
    }, 1, &spec, nil, nil)
}

if CommandLine.arguments.contains("--self-test") {
    let area = CGRect(x: 0, y: 25, width: 2049, height: 1100)
    precondition(Snap.left.frame(in: area).maxX == Snap.right.frame(in: area).minX)
    precondition(Snap.right.frame(in: area).maxX == area.maxX)
    precondition(Snap.full.frame(in: area) == area)
    print("ok")
    exit(0)
}

let shell = MenuBarApp(symbol: "rectangle.lefthalf.filled", updatePrefix: "snap")
shell.onStart = {
    installHandler()
    registerHotKeys()
    Accessibility.whenTrusted { NSLog("accessibility granted") }
}
shell.build = { menu in
    if !Accessibility.isTrusted {
        menu.add(ActionItem(L("⚠️ Grant Accessibility permission…", "⚠️ Erişilebilirlik izni ver…")) { Accessibility.openSettings() })
        menu.addSeparator()
    }
    let prefix = Modifier.all.filter { configuration.modifiers.contains($0.id) }.map(\.symbol)
    for snap in Snap.allCases {
        let keys = prefix.map { $0 + snap.arrow }.joined(separator: " / ")
        menu.add(ActionItem("\(snap.title)   \(keys)") {
            // Let the menu close so the previous app is focused again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { apply(snap) }
        })
    }
    menu.addSubmenu(L("Shortcut keys", "Kısayol tuşları")) { sub in
        for modifier in Modifier.all {
            sub.add(ActionItem("\(modifier.symbol) + ← → ↑", checked: configuration.modifiers.contains(modifier.id)) {
                if let index = configuration.modifiers.firstIndex(of: modifier.id) {
                    configuration.modifiers.remove(at: index)
                } else {
                    configuration.modifiers.append(modifier.id)
                }
                Settings.save(configuration)
                registerHotKeys()
            })
        }
    }
}
shell.run()
