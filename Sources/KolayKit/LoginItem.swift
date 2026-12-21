import AppKit
import ServiceManagement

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
