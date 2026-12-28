import Foundation

/// Two languages, picked at call time. The "language" setting wins; "system" follows the
/// first of the Mac's preferred languages that the app speaks.
public func L(_ en: String, _ tr: String) -> String { usesTurkish ? tr : en }

private var usesTurkish: Bool {
    switch UserDefaults.standard.string(forKey: "language") {
    case "en": return false
    case "tr": return true
    default: return Locale.preferredLanguages.first { $0.hasPrefix("tr") || $0.hasPrefix("en") }?.hasPrefix("tr") == true
    }
}
