import AppKit
import ApplicationServices
import Carbon.HIToolbox
import KolayKit

enum Snap: UInt32, CaseIterable {
    case left = 1, right, full

    var keyCodes: [Int] {
        switch self {
        case .left: return [kVK_LeftArrow]
        case .right: return [kVK_RightArrow]
        case .full: return [kVK_UpArrow, kVK_Return, kVK_ANSI_KeypadEnter]
        }
    }

    var title: String {
        switch self {
        case .left: return L("Left half", "Sol yarı")
        case .right: return L("Right half", "Sağ yarı")
        case .full: return L("Maximize", "Büyüt")
        }
    }

    var symbol: String {
        switch self {
        case .left: return "rectangle.lefthalf.filled"
        case .right: return "rectangle.righthalf.filled"
        case .full: return "rectangle.fill"
        }
    }

    var arrow: String {
        switch self {
        case .left: return "←"
        case .right: return "→"
        case .full: return "↑/↩"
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
    let name: String
    let carbon: Int

    static let all = [
        Modifier(id: "option", symbol: "⌥", name: "Option", carbon: optionKey),
        Modifier(id: "command", symbol: "⌘", name: "Command", carbon: cmdKey),
        Modifier(id: "controlOption", symbol: "⌃⌥", name: "Control Option", carbon: controlKey | optionKey),
    ]
}

struct Configuration: Codable {
    var modifiers = ["controlOption"]
}

private let store = Settings("Kolay Snap")
var configuration = store.load(Configuration())
var hotKeys: [EventHotKeyRef] = []

func registerHotKeys() {
    hotKeys.forEach { UnregisterEventHotKey($0) }
    hotKeys = []
    for (index, modifier) in Modifier.all.enumerated() where configuration.modifiers.contains(modifier.id) {
        for snap in Snap.allCases {
            for (variant, keyCode) in snap.keyCodes.enumerated() {
                var reference: EventHotKeyRef?
                // The handler reads the action from the last digit.
                let id = EventHotKeyID(signature: OSType(0x4B4C5953), id: UInt32(index * 100 + variant * 10) + snap.rawValue)
                let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifier.carbon), id,
                                                 GetApplicationEventTarget(), 0, &reference)
                if status == noErr, let reference { hotKeys.append(reference) } else { NSLog("hot key failed: \(status)") }
            }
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

/// The app the user was working in; while our own panel has the focus, the one before it.
var previousApp: NSRunningApplication?

func trackPreviousApp() {
    func remember(_ app: NSRunningApplication?) {
        if let app, app.processIdentifier != getpid() { previousApp = app }
    }
    remember(NSWorkspace.shared.frontmostApplication)
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                      object: nil, queue: .main) { note in
        remember(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
    }
}

func targetApp() -> NSRunningApplication? {
    let front = NSWorkspace.shared.frontmostApplication
    return front?.processIdentifier == getpid() ? previousApp : front ?? previousApp
}

func focusedWindow() -> (app: AXUIElement, window: AXUIElement)? {
    guard let front = targetApp() else { return nil }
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
        // Other modules have shortcuts too; theirs pass on.
        guard id.signature == OSType(0x4B4C5953) else { return OSStatus(eventNotHandledErr) }
        if let snap = Snap(rawValue: id.id % 10) { apply(snap) }
        return noErr
    }, 1, &spec, nil, nil)
}

public enum SnapTool {
    public static let title = L("Window", "Pencere")

    public static func selfTest() {
        let area = CGRect(x: 0, y: 25, width: 2049, height: 1100)
        precondition(Snap.left.frame(in: area).maxX == Snap.right.frame(in: area).minX)
        precondition(Snap.right.frame(in: area).maxX == area.maxX)
        precondition(Snap.full.frame(in: area) == area)
        print("window frames: ok")
    }

    public static func module(_ shell: PanelApp) -> Module {
        let model = SnapModel()
        var module = Module("snap", title, symbol: "rectangle.lefthalf.filled") { panelContent(model) }
        model.snap = { snap in
            guard Accessibility.isTrusted else { return Accessibility.openSettings() }
            let target = targetApp()
            shell.close()
            apply(snap)
            // Hand the keyboard back to the app whose window was moved.
            target?.activate()
        }
        model.modifiersChanged = {
            configuration.modifiers = $0
            store.save(configuration)
            registerHotKeys()
        }
        module.willOpen = { model.trusted = Accessibility.isTrusted }
        module.start = {
            trackPreviousApp()
            installHandler()
            registerHotKeys()
            Accessibility.whenTrusted { model.trusted = true }
        }
        return module
    }

    public static func render(to directory: URL) {
        let model = SnapModel()
        let shell = PanelApp()
        shell.modules = [Module("snap", title, symbol: "rectangle.lefthalf.filled") { panelContent(model) }]
        model.trusted = true
        Preview.render(shell.panel(), "snap-panel", to: directory)
        Preview.render(shell.panel(), "snap-panel-dark", dark: true, to: directory)
        model.trusted = false
        model.modifiers = Modifier.all.map(\.id)
        Preview.render(shell.panel(), "snap-panel-no-permission", to: directory)
    }
}
