import Foundation

public let isTurkish = Locale.preferredLanguages.first { $0.hasPrefix("tr") || $0.hasPrefix("en") }?.hasPrefix("tr") ?? false

public func L(_ en: String, _ tr: String) -> String { isTurkish ? tr : en }
