import AppKit
import IOKit.ps
import WebKit

/// One click-through window per screen, above the system wallpaper and below the desktop icons.
final class Desktop: NSObject, WKNavigationDelegate {
    private var windows: [NSWindow] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var powerSource: CFRunLoopSource?
    private var asleep = false
    private var locked = false
    var theme: String? { didSet { if theme != oldValue { apply() } } }
    var pauseOnBattery = true { didSet { update() } }

    private static var page: URL? { Bundle.main.url(forResource: "wallpaper", withExtension: "html") }

    func start() {
        observe(.default, NSApplication.didChangeScreenParametersNotification) { $0.rebuild() }
        observe(.default, NSWindow.didChangeOcclusionStateNotification) { $0.update() }
        observe(.default, NSNotification.Name.NSProcessInfoPowerStateDidChange) { $0.update() }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.asleep = true; $0.update() }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.asleep = false; $0.update() }
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, NSNotification.Name("com.apple.screenIsLocked")) { $0.locked = true; $0.update() }
        observe(distributed, NSNotification.Name("com.apple.screenIsUnlocked")) { $0.locked = false; $0.update() }
        let source = IOPSNotificationCreateRunLoopSource({ context in
            Unmanaged<Desktop>.fromOpaque(context!).takeUnretainedValue().update()
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
        powerSource = source
        rebuild()
    }

    func stop() {
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        if let powerSource { CFRunLoopSourceInvalidate(powerSource) }
        powerSource = nil
        close()
    }

    private func observe(_ center: NotificationCenter, _ name: NSNotification.Name, _ action: @escaping (Desktop) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            if let self { action(self) }
        }
        observers.append((center, token))
    }

    private func close() {
        windows.forEach { $0.orderOut(nil); $0.contentView = nil }
        windows = []
    }

    private func rebuild() {
        close()
        guard let theme, let page = Self.page else { return }
        windows = NSScreen.screens.map { screen in
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)))
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            window.ignoresMouseEvents = true
            window.hasShadow = false
            window.backgroundColor = .black
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.userContentController.addUserScript(
                WKUserScript(source: "goster('\(theme)')", injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            let web = WKWebView(frame: CGRect(origin: .zero, size: screen.frame.size), configuration: configuration)
            web.navigationDelegate = self
            web.loadFileURL(page, allowingReadAccessTo: page)
            window.contentView = web
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            return window
        }
    }

    private func apply() {
        guard let theme, !windows.isEmpty else { return rebuild() }
        windows.forEach { ($0.contentView as? WKWebView)?.evaluateJavaScript("goster('\(theme)')") }
        update()
    }

    private var onBattery: Bool {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        return IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue
    }

    /// Scenes stand still while nobody can see them, and to save the battery.
    private func update() {
        let saving = pauseOnBattery && (onBattery || ProcessInfo.processInfo.isLowPowerModeEnabled)
        for window in windows {
            let paused = asleep || locked || saving || !window.occlusionState.contains(.visible)
            (window.contentView as? WKWebView)?.evaluateJavaScript("dur(\(paused))")
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { update() }

    /// The web process can be taken away under memory pressure.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { rebuild() }
}
