import AppKit
import ApplicationServices

public enum Accessibility {
    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Calls `ready` once the permission is granted, prompting for it if necessary.
    public static func whenTrusted(_ ready: @escaping () -> Void) {
        if AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) { return ready() }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            guard AXIsProcessTrusted() else { return }
            timer.invalidate()
            ready()
        }
    }

    public static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
