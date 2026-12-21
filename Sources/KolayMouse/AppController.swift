// Lifecycle (ported from LinearMouse's AppDelegate, MIT License) and the menu.

import AppKit
import Combine
import KolayKit
import os.log

extension Defaults.Keys {
    static let processingEnabled = Key<Bool>("processingEnabled", default: true)
}

struct AppLifecycleAdmission {
    enum Target: Equatable { case running, suspended, stopped }

    var enabled = true
    var linearMouseRunning = false
    var permitted = false
    var sessionActive = true
    var sleeping = false
    var terminating = false

    var target: Target {
        if terminating || !enabled || linearMouseRunning || !permitted || !sessionActive { return .stopped }
        return sleeping ? .suspended : .running
    }
}

final class AppController: NSObject {
    static let shared = AppController()

    private static let log = OSLog(subsystem: LinearMouse.appBundleIdentifier, category: "AppController")
    private static let linearMouseIdentifier = "com.lujjjh.LinearMouse"

    private var admission = AppLifecycleAdmission()
    private var ready = false
    private var permissionTimer: Timer?
    private var eventTapFailed = false
    private var terminationRequest: BoundedCleanupRequest?
    private var cleanedUp = false
    private var subscriptions = Set<AnyCancellable>()
    private weak var shell: MenuBarApp?

    func attach(to app: MenuBarApp) {
        shell = app
        app.onStart = { [unowned self] in start() }
        app.build = { [unowned self] in buildMenu($0) }
    }

    // MARK: Start

    private func start() {
        // The shell handles launch; from here on this object also handles quitting
        // (asynchronous cleanup) and reopening (settings window).
        NSApp.delegate = self
        NSApp.mainMenu = Self.makeMainMenu()

        ConfigurationState.shared.load()
        ConfigurationState.shared.startHotReload()
        Notifier.shared.setup()
        KeyboardSettingsSnapshot.shared.refresh()
        ModifierActionsTransformer.zoomShortcutResolver.refresh()

        admission.enabled = Defaults[.processingEnabled]
        observeWorkspace()
        updateLinearMouseConflict()
        ready = true
        observeStatusItem()

        Accessibility.whenTrusted {} // Prompts once; the timer below does the waiting.
        waitForPermission()

        if CommandLine.arguments.contains("--show") { SettingsWindowController.shared.bringToFront() }
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        func on(_ name: Notification.Name, _ handler: @escaping (AppController) -> Void) {
            center.addObserver(forName: name, object: nil, queue: .main) { [unowned self] _ in handler(self) }
        }
        on(NSWorkspace.sessionDidResignActiveNotification) { $0.admission.sessionActive = false; $0.reconcile() }
        on(NSWorkspace.sessionDidBecomeActiveNotification) {
            $0.admission.sessionActive = true
            KeyboardSettingsSnapshot.shared.refresh()
            ModifierActionsTransformer.zoomShortcutResolver.refresh()
            $0.reconcile()
        }
        on(NSWorkspace.willSleepNotification) { $0.admission.sleeping = true; $0.reconcile() }
        on(NSWorkspace.didWakeNotification) { $0.admission.sleeping = false; $0.reconcile() }
        on(NSWorkspace.didLaunchApplicationNotification) { $0.updateLinearMouseConflict() }
        // LinearMouse restores the devices while quitting; leave it a moment before taking over.
        on(NSWorkspace.didTerminateApplicationNotification) { controller in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { controller.updateLinearMouseConflict() }
        }
    }

    private func updateLinearMouseConflict() {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: Self.linearMouseIdentifier)
            .contains { !$0.isTerminated }
        guard running != admission.linearMouseRunning else { return }
        admission.linearMouseRunning = running
        reconcile()
    }

    // MARK: Permission

    /// Called when the event tap could not be created or access was revoked. The tap must
    /// go away at once: macOS holds back input for a tap whose process lost its permission.
    func eventAccessUnavailable(eventTapFailed: Bool) {
        os_log("Event access unavailable (tap failed: %{public}d)", log: Self.log, type: .error, eventTapFailed)
        self.eventTapFailed = eventTapFailed
        admission.permitted = false
        reconcile()
        waitForPermission()
    }

    private func waitForPermission() {
        guard permissionTimer == nil else { return }
        checkPermission()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.checkPermission() }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    private func checkPermission() {
        AccessibilityPermission.check { [weak self] snapshot in
            // A failed tap despite the permission needs a restart; do not retry forever.
            guard let self, !eventTapFailed, snapshot.enabled, !admission.permitted else { return }
            permissionTimer?.invalidate()
            permissionTimer = nil
            admission.permitted = true
            reconcile()
        }
    }

    // MARK: Processing

    /// Why devices are not available in the settings window, if they are not.
    var pauseReason: String? {
        guard ready else { return nil }
        if admission.linearMouseRunning {
            return L("Paused: LinearMouse is running. Quit it to use Kolay Mouse.",
                     "Duraklatıldı: LinearMouse çalışıyor. Kolay Mouse için LinearMouse'tan çıkın.")
        }
        if !admission.enabled {
            return L("Kolay Mouse is turned off in the menu bar menu.", "Kolay Mouse menü çubuğu menüsünden kapatılmış.")
        }
        if !admission.permitted {
            return L("Kolay Mouse needs Accessibility access in System Settings.",
                     "Kolay Mouse için Sistem Ayarları'nda Erişilebilirlik izni gerekiyor.")
        }
        return nil
    }

    private func reconcile() {
        guard ready else { return }
        SchemeState.shared.objectWillChange.send()
        switch admission.target {
        case .running:
            DeviceManager.shared.resumeFromSleep { [weak self] in
                guard let self else { return }
                guard admission.target == .running else { return reconcile() }
                DeviceManager.shared.start()
                BatteryDeviceMonitor.shared.enable()
                GlobalEventTap.shared.start()
            }
        case .suspended:
            BatteryDeviceMonitor.shared.disable()
            GlobalEventTap.shared.stop()
            DeviceManager.shared.suspendForSleep()
        case .stopped:
            stopProcessing()
        }
    }

    /// Releases the event tap first, then restores every changed device property.
    private func stopProcessing(completion: (() -> Void)? = nil) {
        GlobalEventTap.shared.stop()
        BatteryDeviceMonitor.shared.disable()
        DeviceManager.shared.stop(logitechTeardownPolicy: .restore, completion: completion)
    }

    private func setEnabled(_ enabled: Bool) {
        Defaults[.processingEnabled] = enabled
        admission.enabled = enabled
        reconcile()
    }

    // MARK: Menu

    private func buildMenu(_ menu: NSMenu) {
        if admission.linearMouseRunning {
            menu.addHeader(L("Paused: LinearMouse is running", "Duraklatıldı: LinearMouse çalışıyor"))
            menu.addHeader(L("Quit LinearMouse to use Kolay Mouse", "Kolay Mouse için LinearMouse'tan çıkın"))
            menu.addSeparator()
        }
        if eventTapFailed {
            menu.add(ActionItem(L("Mouse access failed: restart Kolay Mouse", "Fare erişimi başarısız: Kolay Mouse'u yeniden başlat")) {
                Application.restart()
            })
            menu.addSeparator()
        } else if !admission.permitted {
            menu.add(ActionItem(L("Allow Accessibility access…", "Erişilebilirlik izni ver…")) { Accessibility.openSettings() })
            menu.addSeparator()
        }

        menu.add(ActionItem(L("Enabled", "Etkin"), checked: admission.enabled) { [unowned self] in
            setEnabled(!admission.enabled)
        })
        let settings = ActionItem(L("Settings…", "Ayarlar…")) {
            SchemeState.shared.currentApp = nil
            SchemeState.shared.currentDisplay = nil
            SettingsWindowController.shared.bringToFront()
        }
        settings.keyEquivalent = ","
        menu.add(settings)
        if let application = NSWorkspace.shared.frontmostApplication,
           application.processIdentifier != getpid(),
           let name = application.localizedName ?? application.bundleIdentifier {
            menu.add(ActionItem(String(format: NSLocalizedString("Configure for %@…", comment: ""), name)) {
                SchemeState.shared.currentApp = application.bundleIdentifier.map { .bundle($0) }
                    ?? application.executableURL.map { .executableName($0.lastPathComponent) }
                SettingsWindowController.shared.bringToFront()
            })
        }

        let batteries = BatteryDeviceMonitor.shared.devices
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if !batteries.isEmpty {
            menu.addSeparator()
            menu.addHeader(NSLocalizedString("Batteries", comment: ""))
            batteries.forEach { menu.addHeader("\($0.name) – \(formattedPercent($0.batteryLevel))") }
        }

        menu.addSeparator()
        menu.addSubmenu(NSLocalizedString("Config", comment: "")) { submenu in
            submenu.add(ActionItem(NSLocalizedString("Reload", comment: "")) { ConfigurationState.shared.reloadFromDisk() })
            submenu.add(ActionItem(NSLocalizedString("Reveal in Finder", comment: "")) {
                ConfigurationState.shared.revealInFinder()
            })
        }
    }

    /// The window is reachable without a visible main menu, but text fields need
    /// the Edit menu for ⌘C/⌘V and the window needs ⌘W.
    private static func makeMainMenu() -> NSMenu {
        func submenu(_ title: String, _ items: [(String, Selector, String)]) -> NSMenuItem {
            let menu = NSMenu(title: title)
            for (title, action, key) in items { menu.addItem(withTitle: title, action: action, keyEquivalent: key) }
            let item = NSMenuItem()
            item.submenu = menu
            return item
        }
        let main = NSMenu()
        main.addItem(submenu(LinearMouse.appName, [
            (L("Hide", "Gizle"), #selector(NSApplication.hide(_:)), "h"),
            (L("Quit", "Çıkış"), #selector(NSApplication.terminate(_:)), "q")
        ]))
        main.addItem(submenu(L("Edit", "Düzen"), [
            (L("Undo", "Geri Al"), Selector(("undo:")), "z"),
            (L("Redo", "Yinele"), Selector(("redo:")), "Z"),
            (L("Cut", "Kes"), #selector(NSText.cut(_:)), "x"),
            (L("Copy", "Kopyala"), #selector(NSText.copy(_:)), "c"),
            (L("Paste", "Yapıştır"), #selector(NSText.paste(_:)), "v"),
            (L("Select All", "Tümünü Seç"), #selector(NSText.selectAll(_:)), "a")
        ]))
        main.addItem(submenu(L("Window", "Pencere"), [
            (L("Close", "Kapat"), #selector(NSWindow.performClose(_:)), "w"),
            (L("Minimise", "Küçült"), #selector(NSWindow.performMiniaturize(_:)), "m")
        ]))
        return main
    }

    // MARK: Status item

    private var statusItem: NSStatusItem? { shell?.statusItem }

    private func observeStatusItem() {
        Defaults.observe(.menuBarVisibilityMode) { [weak self] _ in self?.updateStatusItem() }
        Defaults.observe(.menuBarBatteryDisplayMode) { [weak self] _ in self?.updateStatusItem() }
        Publishers.Merge3(
            BatteryDeviceMonitor.shared.$devices.map { _ in },
            DeviceState.shared.$currentDeviceRef.map { _ in },
            DeviceManager.shared.$lastActiveDeviceRef.map { _ in }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] in self?.updateStatusItem() }
        .store(in: &subscriptions)
    }

    private func updateStatusItem() {
        guard let statusItem else { return }
        let device = DeviceManager.shared.lastActiveDeviceRef?.value ?? DeviceState.shared.currentDeviceRef?.value
        let level = device.flatMap { BatteryDeviceMonitor.shared.currentDeviceBatteryLevel(for: $0) }
        let title = Self.batteryTitle(level: level, mode: Defaults[.menuBarBatteryDisplayMode])

        let visible = switch Defaults[.menuBarVisibilityMode] {
        case .always: true
        case .whenAttentionNeeded: title != nil
        case .never: false
        }
        if statusItem.isVisible != visible { statusItem.isVisible = visible }
        statusItem.length = title == nil ? NSStatusItem.squareLength : NSStatusItem.variableLength
        statusItem.button?.title = title.map { " \($0)" } ?? ""
        statusItem.button?.imagePosition = title == nil ? .imageOnly : .imageLeft
    }

    static func batteryTitle(level: Int?, mode: MenuBarBatteryDisplayMode) -> String? {
        guard let threshold = mode.threshold, let level, level <= threshold else { return nil }
        return formattedPercent(level)
    }
}

// MARK: - Quitting and reopening

extension AppController: NSApplicationDelegate {
    /// Opening the app again shows the settings; the menu may be hidden by preference.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows visible: Bool) -> Bool {
        if !visible { SettingsWindowController.shared.bringToFront() }
        return visible
    }

    /// Restoring Logitech hardware is asynchronous, so quitting waits for it, bounded in time.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if cleanedUp { return .terminateNow }
        // Logout and restart must not be cancelled, so those wait inside `terminate`. Any other
        // quit is repeated once clean: the updater quits from a main-queue block, and waiting
        // there would keep the main queue from delivering the completion.
        let isQuitEvent = NSAppleEventManager.shared().currentAppleEvent?.eventID == AEEventID(kAEQuitApplication)
        guard terminationRequest == nil else { return isQuitEvent ? .terminateLater : .terminateCancel }

        admission.terminating = true
        permissionTimer?.invalidate()
        let request = BoundedCleanupRequest { [weak self] outcome in
            if outcome == .timedOut { os_log("Timed out restoring devices", log: Self.log, type: .error) }
            self?.cleanedUp = true
            if isQuitEvent {
                sender.reply(toApplicationShouldTerminate: true)
            } else {
                sender.terminate(nil)
            }
        }
        terminationRequest = request
        stopProcessing { request.complete() }
        return isQuitEvent ? .terminateLater : .terminateCancel
    }
}
