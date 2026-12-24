import AppKit
import SwiftUI

/// One page of a panel.
public struct PanelTab {
    let id: String
    let title: String
    /// False for pages that scroll on their own and bring their own height.
    let scrolls: Bool
    let content: () -> AnyView

    public init(_ id: String, _ title: String, scrolls: Bool = true, content: @escaping () -> AnyView) {
        self.id = id
        self.title = title
        self.scrolls = scrolls
        self.content = content
    }
}

/// One tool of the app: a main page, optional extra pages and its part of the settings.
public struct Module {
    public let id: String
    public var title: String
    /// Its picture in the module switcher.
    public var symbol: String
    public var content: () -> AnyView
    public var extraTabs: [PanelTab] = []
    public var settings: (() -> AnyView)?
    /// Refresh state here; called right before the panel is shown.
    public var willOpen: () -> Void = {}
    /// True keeps the panel open although the pointer is elsewhere.
    public var holdsOpen: () -> Bool = { false }
    public var start: () -> Void = {}
    public var stop: () -> Void = {}
    /// For cleanup that cannot finish inside `stop`.
    public var shouldTerminate: ((NSApplication) -> NSApplication.TerminateReply)?

    public init(_ id: String, _ title: String, symbol: String, content: @escaping () -> AnyView) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.content = content
    }

    private static func key(_ id: String) -> String { "module.\(id)" }
    public static func isEnabled(_ id: String) -> Bool { UserDefaults.standard.object(forKey: key(id)) as? Bool ?? true }
    static func setEnabled(_ id: String, _ on: Bool) { UserDefaults.standard.set(on, forKey: key(id)) }
}

/// Which page is showing.
public final class PanelState: ObservableObject {
    @Published public var tab = ""
}

/// The menu bar shell. Every module lives in one panel, next to a settings page.
/// It closes when the pointer leaves it or on a click elsewhere.
public final class PanelApp: NSObject, NSApplicationDelegate {
    public static let settingsTab = "settings"
    /// One size for every page, so nothing moves when you switch between them.
    static var size: CGSize {
        CGSize(width: 380, height: min(540, (NSScreen.main?.visibleFrame.height ?? 800) - 100))
    }

    public var modules: [Module] = [] {
        didSet { if state.tab.isEmpty { state.tab = modules.first?.id ?? Self.settingsTab } }
    }
    /// Every module there is, for the switches on the settings page.
    public var switches: [(id: String, title: String)] = []
    public var onStart: () -> Void = {}

    public private(set) var statusItem: NSStatusItem?
    public let state = PanelState()

    private let updater: Updater
    private let popover = NSPopover()
    private var monitor: Any?
    private var timer: Timer?
    private var pointerWasInside = false
    private var outsideSince: Date?
    private var menusOpen = 0

    public init(updatePrefix: String = "mac") {
        updater = Updater(prefix: updatePrefix)
        super.init()
    }

    private var holdsOpen: Bool { modules.contains { $0.holdsOpen() } }

    public func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = self
        app.run()
        exit(0)
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = menuBarImage()
        item.button?.target = self
        item.button?.action = #selector(toggle)
        statusItem = item
        popover.behavior = .applicationDefined
        popover.animates = false
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.menusOpen += 1
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.menusOpen -= 1
        }
        LoginItem.enableOnFirstRun()
        onStart()
        modules.forEach { $0.start() }
        updater.start()
    }

    public func applicationWillTerminate(_ notification: Notification) { modules.forEach { $0.stop() } }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        modules.lazy.compactMap(\.shouldTerminate).first?(sender) ?? .terminateNow
    }

    /// Opening the app again (Finder, Spotlight) opens its panel.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }

    @objc private func toggle() {
        popover.isShown ? close() : show()
    }

    public func show() {
        guard let button = statusItem?.button, !popover.isShown else { return }
        modules.forEach { $0.willOpen() }
        let host = NSHostingController(rootView: panel(scrolls: true))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        watch()
    }

    public func close() {
        guard popover.isShown else { return }
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        timer?.invalidate()
        timer = nil
        popover.close()
        popover.contentViewController = nil
    }

    /// Closes on a click in another app, and shortly after the pointer has left.
    private func watch() {
        pointerWasInside = false
        outsideSince = nil
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, !holdsOpen, popover.contentViewController?.view.window?.attachedSheet == nil else { return }
            close()
        }
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in self?.checkPointer() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func checkPointer() {
        let pointer = NSEvent.mouseLocation
        // Includes the menu bar icon and whatever the panel has opened on top of itself.
        let inside = NSApp.windows.contains {
            $0.isVisible && !$0.ignoresMouseEvents && $0.frame.insetBy(dx: -12, dy: -12).contains(pointer)
        }
        if inside { pointerWasInside = true }
        let window = popover.contentViewController?.view.window
        // Keep it while something is in progress there.
        let busy = NSEvent.pressedMouseButtons != 0 || menusOpen > 0 || NSApp.modalWindow != nil
            || window?.attachedSheet != nil || window?.firstResponder is NSTextView || holdsOpen
        guard pointerWasInside, !inside, !busy else { return outsideSince = nil }
        if let outsideSince {
            if Date().timeIntervalSince(outsideSince) > 0.4 { close() }
        } else {
            outsideSince = Date()
        }
    }

    /// The whole panel; also used to render previews.
    public func panel(_ tab: String? = nil, scrolls: Bool = false) -> AnyView {
        if let tab { state.tab = tab }
        return AnyView(PanelFrame(shell: self, state: state, scrolls: scrolls))
    }

    /// The module that owns a page.
    fileprivate func module(of tab: String) -> Module? {
        modules.first { $0.id == tab || $0.extraTabs.contains { $0.id == tab } }
    }

    fileprivate func checkForUpdates() {
        close()
        updater.check(interactive: true)
    }

    fileprivate func setModule(_ id: String, _ on: Bool) {
        Module.setEnabled(id, on)
        Relaunch.now() // Modules start and stop with the app.
    }
}

/// The mark of the app icon in one colour, so that it follows the menu bar.
private func menuBarImage() -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
        NSColor.black.set()
        for (x, start) in [(CGFloat(6.8), CGFloat(180)), (11.2, 0)] {
            let half = NSBezierPath()
            half.appendArc(withCenter: NSPoint(x: x, y: 9), radius: 4.3, startAngle: start, endAngle: start + 180)
            half.lineWidth = 3
            half.stroke()
        }
        NSBezierPath(ovalIn: NSRect(x: 5.3, y: 12.3, width: 3, height: 3)).fill()
        NSBezierPath(ovalIn: NSRect(x: 9.7, y: 2.7, width: 3, height: 3)).fill()
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = Bundle.main.name
    return image
}

private struct PanelFrame: View {
    let shell: PanelApp
    @ObservedObject var state: PanelState
    let scrolls: Bool

    private var module: Module? { shell.module(of: state.tab) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(module?.title ?? L("Settings", "Ayarlar")).font(.title3.weight(.semibold))
                Spacer()
                Picker("", selection: Binding(get: { module?.id ?? PanelApp.settingsTab }, set: { state.tab = $0 })) {
                    ForEach(shell.modules, id: \.id) { entry in
                        Image(systemName: entry.symbol).accessibilityLabel(entry.title).help(entry.title).tag(entry.id)
                    }
                    Image(systemName: "gearshape").accessibilityLabel(L("Settings", "Ayarlar")).tag(PanelApp.settingsTab)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            if let module, !module.extraTabs.isEmpty {
                Picker("", selection: $state.tab) {
                    Text(module.title).tag(module.id)
                    ForEach(module.extraTabs, id: \.id) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .frame(maxWidth: .infinity)
            }
            page
        }
        .padding(12)
        // Previews draw the whole page; the real panel scrolls inside a fixed frame.
        .frame(width: PanelApp.size.width)
        .frame(minHeight: PanelApp.size.height, maxHeight: scrolls ? PanelApp.size.height : nil, alignment: .top)
    }

    @ViewBuilder private var page: some View {
        if let module {
            if let tab = module.extraTabs.first(where: { $0.id == state.tab }) {
                if tab.scrolls {
                    scrolled { column(tab.content()) }
                } else {
                    column(tab.content())
                }
            } else {
                scrolled { column(module.content()) }
            }
        } else {
            scrolled { settingsPage }
        }
    }

    private func column(_ content: AnyView) -> some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var settingsPage: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(shell.modules, id: \.id) { module in
                if let settings = module.settings {
                    Text(module.title).font(.headline)
                    settings()
                    Divider().padding(.vertical, 4)
                }
            }
            if !shell.switches.isEmpty {
                Text(L("Tools", "Araçlar")).font(.headline)
                Card {
                    ForEach(shell.switches, id: \.id) { entry in
                        Toggle(isOn: Binding(get: { Module.isEnabled(entry.id) }, set: { shell.setModule(entry.id, $0) })) {
                            Text(entry.title).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.switch).controlSize(.small)
                    }
                }
            }
            Card {
                Toggle(isOn: Binding(get: { LoginItem.isEnabled }, set: { LoginItem.set($0); state.objectWillChange.send() })) {
                    Text(L("Launch at login", "Oturum açılışında başlat")).frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small)
                HStack {
                    Button(L("Check for updates…", "Güncellemeleri denetle…")) { shell.checkForUpdates() }
                    Spacer()
                    Text(Bundle.main.version).font(.caption).foregroundStyle(.secondary)
                    Button(L("Quit", "Çık")) { NSApp.terminate(nil) }
                }
                .controlSize(.small)
            }
        }
    }
    @ViewBuilder private func scrolled<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if scrolls {
            ScrollView { content().frame(maxWidth: .infinity, alignment: .topLeading) }
                .frame(maxHeight: .infinity)
        } else {
            content()
        }
    }
}

/// A rounded group inside a panel.
public struct Card<Content: View>: View {
    private let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        VStack(alignment: .leading, spacing: 6) { content }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Slider that only lands on whole steps, so every position is a real value of
/// the thing it controls (for example the 0...50 brightness range of a monitor).
public struct StepSlider: View {
    private let title: String
    private let icon: String
    private let range: ClosedRange<Int>
    private let format: (Int) -> String
    private let onChange: (Int) -> Void
    @Binding private var value: Int

    public init(_ title: String, icon: String, value: Binding<Int>, in range: ClosedRange<Int>,
                format: ((Int) -> String)? = nil, onChange: @escaping (Int) -> Void = { _ in }) {
        self.title = title
        self.icon = icon
        _value = value
        self.range = range
        let span = max(range.upperBound - range.lowerBound, 1)
        self.format = format ?? { "%\(Int((Double($0 - range.lowerBound) * 100 / Double(span)).rounded()))" }
        self.onChange = onChange
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                Text(format(value)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding(
                get: { Double(value) },
                set: {
                    let step = min(max(Int($0.rounded()), range.lowerBound), range.upperBound)
                    let changed = step != value
                    value = step // also when unchanged, so the thumb returns to the step
                    if changed { onChange(step) }
                }), in: Double(range.lowerBound)...Double(max(range.upperBound, range.lowerBound + 1)))
        }
    }
}

/// Button for one of a few choices that are all visible at once.
public struct ChoiceButton: View {
    private let title: String
    private let caption: String?
    private let selected: Bool
    private let action: () -> Void

    public init(_ title: String, caption: String? = nil, selected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.caption = caption
        self.selected = selected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text(title).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                if let caption { Text(caption).font(.caption2).opacity(0.75).lineLimit(1).minimumScaleFactor(0.7) }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary),
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One line of help under a control.
public struct Hint: View {
    private let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Draws views into PNG files without showing anything on screen (`--render <dir>`).
public enum Preview {
    /// The directory after `--render`; also switches the labels to Turkish.
    public static var directory: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--render"), index + 1 < arguments.count else { return nil }
        UserDefaults.standard.setVolatileDomain(["AppleLanguages": ["tr"], "language": "tr"], forName: UserDefaults.argumentDomain)
        NSApplication.shared.setActivationPolicy(.prohibited)
        return URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    }

    public static func render(_ view: AnyView, _ name: String, dark: Bool = false, to directory: URL) {
        let host = NSHostingView(rootView: AnyView(view.background(Color(nsColor: .windowBackgroundColor))))
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        host.layoutSubtreeIfNeeded()
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2),
                                            pixelsHigh: Int(host.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0) else { return }
        bitmap.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let file = directory.appendingPathComponent(name + ".png")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try bitmap.representation(using: .png, properties: [:])?.write(to: file)
            print(file.path)
        } catch {
            print("\(file.path): \(error.localizedDescription)")
        }
    }
}
