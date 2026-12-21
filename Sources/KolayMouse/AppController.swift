// Lifecycle (ported from LinearMouse's AppDelegate, MIT License) and the panel.

import AppKit
import Combine
import KolayKit
import os.log
import SwiftUI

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
    private weak var shell: PanelApp?
    let status = AppStatus()

    func attach(to app: PanelApp) {
        shell = app
        app.onStart = { [unowned self] in start() }
        app.willOpen = { [unowned self] in
            updateStatus()
            MouseStore.shared.readDevices()
        }
        app.mainTitle = L("Mouse", "Fare")
        app.content = { [unowned self, unowned app] in
            AnyView(MousePanel(store: .shared, status: status) { page, mouse in
                AdvancedSettings.select(page, for: mouse)
                app.state.tab = "advanced"
            })
        }
        app.extraTabs = [PanelTab("advanced", L("Advanced", "Gelişmiş"), scrolls: false) {
            AnyView(AdvancedPage().onAppear {
                // Start with the mouse shown on the main page; the chosen page stays.
                AdvancedSettings.use(MouseStore.shared.selected)
            })
        }]
        // A recording waits for input that may come from outside the panel.
        app.holdsOpen = { SettingsState.shared.buttonMappingRecordingSession != nil }
        status.setEnabled = { [unowned self] in setEnabled($0) }
    }

    // MARK: Start

    private func start() {
        // The shell handles launch; from here on this object also handles quitting
        // (asynchronous cleanup) and reopening (profile window).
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
        updateStatus()
        observeStatusItem()

        Accessibility.whenTrusted {} // Prompts once; the timer below does the waiting.
        waitForPermission()

        if CommandLine.arguments.contains("--show") { showPanel() }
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
            return L("Turned off: every mouse behaves as macOS sets it.", "Kapalı: bütün fareler macOS ayarlarıyla çalışıyor.")
        }
        if eventTapFailed {
            return L("Kolay Mouse could not access the mouse. Restarting it usually helps.",
                     "Kolay Mouse fareye erişemedi. Yeniden başlatmak genelde çözer.")
        }
        if !admission.permitted {
            return L("Waiting for permission: allow Kolay Mouse under Accessibility in System Settings.",
                     "İzin bekleniyor: Sistem Ayarları › Erişilebilirlik altında Kolay Mouse'a izin verin.")
        }
        return nil
    }

    private func updateStatus() {
        status.isEnabled = admission.enabled
        status.pause = pauseReason.map { reason in
            if admission.linearMouseRunning || !admission.enabled { return .init(reason: reason) }
            return eventTapFailed
                ? .init(reason: reason, actionTitle: L("Restart", "Yeniden başlat")) { Application.restart() }
                : .init(reason: reason, actionTitle: L("Open System Settings", "Sistem Ayarları'nı aç")) { Accessibility.openSettings() }
        }
    }

    private func reconcile() {
        guard ready else { return }
        updateStatus()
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

    // MARK: Main menu

    /// Never visible, but text fields need the Edit menu for ⌘C/⌘V.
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
        return main
    }

    // MARK: Status item

    private var statusItem: NSStatusItem? { shell?.statusItem }

    private func showPanel() {
        statusItem?.isVisible = true // The panel hangs from the icon.
        DispatchQueue.main.async { [weak self] in self?.shell?.show() }
    }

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
    /// Opening the app again shows the panel; the icon may be hidden by preference.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        showPanel()
        return false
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
