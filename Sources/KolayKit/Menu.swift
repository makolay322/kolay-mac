import AppKit
import ServiceManagement

/// Menu item that runs a closure.
public final class ActionItem: NSMenuItem {
    private let handler: () -> Void

    public init(_ title: String, checked: Bool = false, enabled: Bool = true, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: enabled ? #selector(run) : nil, keyEquivalent: "")
        target = self
        state = checked ? .on : .off
        isEnabled = enabled
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run() { handler() }
}

/// Labelled slider usable as a menu item. `value` is 0...1.
public final class SliderItem: NSMenuItem {
    private let handler: (Double) -> Void
    private let label = NSTextField(labelWithString: "")
    private let format: (Double) -> String

    public init(value: Double, format: @escaping (Double) -> String, _ handler: @escaping (Double) -> Void) {
        self.handler = handler
        self.format = format
        super.init(title: "", action: nil, keyEquivalent: "")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 44))
        label.stringValue = format(value)
        label.font = .menuFont(ofSize: 12)
        label.frame = NSRect(x: 16, y: 24, width: 228, height: 16)
        let slider = NSSlider(value: value, minValue: 0, maxValue: 1, target: self, action: #selector(changed(_:)))
        slider.isContinuous = true
        slider.frame = NSRect(x: 16, y: 4, width: 228, height: 20)
        box.addSubview(label)
        box.addSubview(slider)
        view = box
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func changed(_ slider: NSSlider) {
        label.stringValue = format(slider.doubleValue)
        handler(slider.doubleValue)
    }
}

public extension NSMenu {
    @discardableResult
    func add(_ item: NSMenuItem) -> NSMenuItem { addItem(item); return item }

    func addSeparator() { addItem(.separator()) }

    func addHeader(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        addItem(item)
    }

    @discardableResult
    func addSubmenu(_ title: String, _ build: (NSMenu) -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.autoenablesItems = false
        build(menu)
        item.submenu = menu
        addItem(item)
        return item
    }
}

/// Menu bar shell shared by all Kolay apps: the app fills the top of the menu,
/// the shell appends login item, updates and quit.
public final class MenuBarApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    public var onStart: () -> Void = {}
    public var onStop: () -> Void = {}
    public var build: (NSMenu) -> Void = { _ in }

    private let symbol: String
    public private(set) var statusItem: NSStatusItem?
    private let updater: Updater

    public init(symbol: String, updatePrefix: String) {
        self.symbol = symbol
        updater = Updater(prefix: updatePrefix)
        super.init()
    }

    public func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = self
        app.run()
        exit(0)
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: Bundle.main.name)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        statusItem = item
        LoginItem.enableOnFirstRun()
        onStart()
        updater.start()
    }

    public func applicationWillTerminate(_ notification: Notification) { onStop() }

    /// Opening the app again (Finder, Spotlight) opens its menu.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusItem?.button?.performClick(nil)
        return false
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        build(menu)
        menu.addSeparator()
        menu.add(ActionItem(L("Launch at login", "Oturum açılışında başlat"), checked: LoginItem.isEnabled) {
            LoginItem.set(!LoginItem.isEnabled)
        })
        menu.add(ActionItem(L("Check for updates…", "Güncellemeleri denetle…")) { [updater] in
            updater.check(interactive: true)
        })
        menu.addHeader("\(Bundle.main.name) \(Bundle.main.version)")
        menu.add(ActionItem(L("Quit", "Çıkış")) { NSApp.terminate(nil) })
    }
}

public extension Bundle {
    var name: String { infoDictionary?["CFBundleName"] as? String ?? "Kolay" }
    var version: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
}

public enum LoginItem {
    public static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    public static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("login item: \(error)")
        }
    }

    static func enableOnFirstRun() {
        guard Bundle.main.bundleIdentifier != nil, !UserDefaults.standard.bool(forKey: "loginItemInitialised") else { return }
        UserDefaults.standard.set(true, forKey: "loginItemInitialised")
        set(true)
    }
}
