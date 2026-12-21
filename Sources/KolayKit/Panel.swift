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

/// Which page is showing.
public final class PanelState: ObservableObject {
    @Published public var tab = PanelApp.mainTab
    @Published fileprivate var height: CGFloat = 0
}

/// Menu bar shell shared by all Kolay apps. Everything lives in one panel: the main
/// page, optional extra pages and a settings page. It closes when the pointer leaves
/// it, on a click elsewhere, or when the panel of another Kolay app opens.
public final class PanelApp: NSObject, NSApplicationDelegate {
    public static let mainTab = "main"
    public static let settingsTab = "settings"
    private static let opened = Notification.Name("io.github.makolay322.kolay.panelOpened")

    public var onStart: () -> Void = {}
    public var onStop: () -> Void = {}
    /// Refresh state here; called right before the panel is shown.
    public var willOpen: () -> Void = {}
    public var mainTitle = ""
    public var mainScrolls = true
    public var content: () -> AnyView = { AnyView(EmptyView()) }
    public var extraTabs: [PanelTab] = []
    /// The app's part of the settings page, above login item, updates and quit.
    public var settings: (() -> AnyView)?
    public var settingsScrolls = true
    /// True keeps the panel open although the pointer is elsewhere.
    public var holdsOpen: () -> Bool = { false }
    /// Language of the shell's own labels, for apps with a language setting.
    public var turkish: () -> Bool = { isTurkish }

    public private(set) var statusItem: NSStatusItem?
    public let width: CGFloat
    public let state = PanelState()

    private let symbol: String
    private let updater: Updater
    private let popover = NSPopover()
    private var monitor: Any?
    private var timer: Timer?
    private var pointerWasInside = false
    private var outsideSince: Date?
    private var menusOpen = 0

    public init(symbol: String, updatePrefix: String, width: CGFloat = 300) {
        self.symbol = symbol
        self.width = width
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
        item.button?.target = self
        item.button?.action = #selector(toggle)
        statusItem = item
        popover.behavior = .applicationDefined
        popover.animates = false
        DistributedNotificationCenter.default().addObserver(forName: Self.opened, object: nil, queue: .main) { [weak self] note in
            if note.object as? String != Bundle.main.bundleIdentifier { self?.close() }
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.menusOpen += 1
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.menusOpen -= 1
        }
        LoginItem.enableOnFirstRun()
        onStart()
        updater.start()
    }

    public func applicationWillTerminate(_ notification: Notification) { onStop() }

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
        state.tab = Self.mainTab
        willOpen()
        let host = NSHostingController(rootView: panel(scrolls: true))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        DistributedNotificationCenter.default().postNotificationName(Self.opened, object: Bundle.main.bundleIdentifier,
                                                                     deliverImmediately: true)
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
            guard let self, !holdsOpen(), popover.contentViewController?.view.window?.attachedSheet == nil else { return }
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
            || window?.attachedSheet != nil || window?.firstResponder is NSTextView || holdsOpen()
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
        return AnyView(PanelFrame(shell: self, state: state, scrolls: scrolls).frame(width: width))
    }

    fileprivate var tabs: [PanelTab] {
        [PanelTab(Self.mainTab, mainTitle, scrolls: mainScrolls, content: content)] + extraTabs
    }

    fileprivate func checkForUpdates() {
        close()
        updater.check(interactive: true)
    }
}

private struct PanelFrame: View {
    let shell: PanelApp
    @ObservedObject var state: PanelState
    let scrolls: Bool

    private func L(_ en: String, _ tr: String) -> String { shell.turkish() ? tr : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(Bundle.main.name).font(.headline)
                Spacer()
                Picker("", selection: $state.tab) {
                    ForEach(shell.tabs, id: \.id) { Text($0.title).tag($0.id) }
                    Image(systemName: "gearshape").accessibilityLabel(L("Settings", "Ayarlar")).tag(PanelApp.settingsTab)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            page
        }
        .padding(12)
    }

    @ViewBuilder private var page: some View {
        if state.tab == PanelApp.settingsTab {
            if shell.settingsScrolls {
                scrolled { settingsPage }
            } else {
                settingsPage
            }
        } else if let tab = shell.tabs.first(where: { $0.id == state.tab }) {
            if tab.scrolls {
                scrolled { column(tab.content()) }
            } else {
                column(tab.content())
            }
        }
    }

    private func column(_ content: AnyView) -> some View {
        VStack(alignment: .leading, spacing: 8) { content }
    }

    private var settingsPage: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let settings = shell.settings { settings() }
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

    /// As tall as the content, but never taller than the screen.
    @ViewBuilder private func scrolled<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if scrolls {
            let limit = (NSScreen.main?.visibleFrame.height ?? 800) - 100
            ScrollView {
                content().background(GeometryReader { area in
                    Color.clear.preference(key: HeightKey.self, value: area.size.height)
                })
            }
            .frame(height: state.height > 0 ? min(state.height, limit) : min(500, limit))
            .onPreferenceChange(HeightKey.self) { height in
                if abs(state.height - height) > 0.5 { DispatchQueue.main.async { state.height = height } }
            }
        } else {
            content()
        }
    }
}

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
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
