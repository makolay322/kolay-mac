import Foundation

/// Fixed identity, so that command-line runs without a bundle behave the same.
enum LinearMouse {
    static let appBundleIdentifier = "io.github.makolay322.kolaymouse"
    static let appName = "Kolay Mouse"
    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// LinearMouse's configuration schema that this port reads and writes.
    static let schemaVersion = "0.13.0"
}
