import Foundation

public let isTurkish = Locale.preferredLanguages.first?.hasPrefix("tr") ?? false

public func L(_ en: String, _ tr: String) -> String { isTurkish ? tr : en }
