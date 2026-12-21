import AppKit
import SwiftUI

/// Menu bar shell shared by all Kolay apps: clicking the icon opens a small
/// Control Center style panel. The app supplies its main controls; the shell adds
/// the title row and a gear menu (settings, login item, updates, quit).
public final class PanelApp: NSObject, NSApplicationDelegate {
    public var onStart: () -> Void = {}
    public var onStop: () -> Void = {}
    /// Refresh state here; called right before the panel is shown.
    public var willOpen: () -> Void = {}
    public var content: () -> AnyView = { AnyView(EmptyView()) }
    /// Shown as "Settings…" in the gear menu when set.
    public var openSettings: (() -> Void)?
    /// Language of the shell's own labels, for apps with a language setting.
    public var turkish: () -> Bool = { isTurkish }

    public private(set) var statusItem: NSStatusItem?
    public let width: CGFloat

    private let symbol: String
    private let updater: Updater
    private let popover = NSPopover()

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
        popover.behavior = .transient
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
        willOpen()
        let host = NSHostingController(rootView: panel())
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    public func close() { popover.performClose(nil) }

    /// The whole panel; also used to render previews.
    public func panel() -> AnyView {
        AnyView(PanelFrame(shell: self, content: content()).frame(width: width))
    }

    fileprivate func checkForUpdates() {
        close()
        updater.check(interactive: true)
    }
}

private struct PanelFrame: View {
    let shell: PanelApp
    let content: AnyView

    private func L(_ en: String, _ tr: String) -> String { shell.turkish() ? tr : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(Bundle.main.name).font(.headline)
                Spacer()
                Menu {
                    if let settings = shell.openSettings {
                        Button(L("Settings…", "Ayarlar…")) { shell.close(); settings() }
                        Divider()
                    }
                    Toggle(L("Launch at login", "Oturum açılışında başlat"), isOn: Binding(
                        get: { LoginItem.isEnabled },
                        set: { LoginItem.set($0) }))
                    Button(L("Check for updates…", "Güncellemeleri denetle…")) { shell.checkForUpdates() }
                    Text(L("Version ", "Sürüm ") + Bundle.main.version)
                    Divider()
                    Button(L("Quit", "Çık")) { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "gearshape")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            content
        }
        .padding(14)
    }
}

/// A rounded group inside a panel.
public struct Card<Content: View>: View {
    private let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(10)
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

/// Window for the rarely used options; the same window is reused.
public final class SettingsWindow {
    private var window: NSWindow?
    public init() {}

    public func show(title: String, _ content: AnyView) {
        let host = NSHostingController(rootView: content)
        host.sizingOptions = .preferredContentSize
        let window = window ?? NSWindow(contentViewController: host)
        let isNew = self.window == nil
        self.window = window
        window.contentViewController = host
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.title = title
        if isNew { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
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
