import Foundation
import KolayKit
import SwiftUI

/// Localised text looked up in `turkishStrings` (generated from LinearMouse's
/// string catalogue), so that no resource bundle is needed. Shadows SwiftUI's
/// type of the same name, which only searches `.lproj` folders.
struct LocalizedStringKey: ExpressibleByStringInterpolation, Equatable, Hashable {
    let text: String

    init(stringLiteral value: String) { text = localized(value) }
    init(_ value: String) { text = localized(value) }
    init(verbatim value: String) { text = value }
    init(stringInterpolation: StringInterpolation) {
        text = String(format: localized(stringInterpolation.key), arguments: stringInterpolation.arguments)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.text == rhs.text }
    func hash(into hasher: inout Hasher) { hasher.combine(text) }

    struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var arguments = [CVarArg]()

        init(literalCapacity _: Int, interpolationCount _: Int) {}
        mutating func appendLiteral(_ literal: String) { key += literal.replacingOccurrences(of: "%", with: "%%") }
        mutating func appendInterpolation(_ value: String) { append("%@", value as NSString) }
        mutating func appendInterpolation(_ value: Int) { append("%lld", value) }
        mutating func appendInterpolation(_ value: Double) { append("%lf", value) }

        private mutating func append(_ specifier: String, _ value: CVarArg) {
            key += specifier
            arguments.append(value)
        }
    }
}

private let englishStrings = [
    "%d line(s)": "%d lines",
    "%.1f pixel(s)": "%.1f pixels",
    "Reverting in %lld second(s) unless you keep this setting.": "Reverting in %lld seconds unless you keep this setting.",
]

private func localized(_ key: String) -> String { L(englishStrings[key] ?? key, turkishStrings[key] ?? key) }

/// `T("…")` in views replaces SwiftUI's implicit localisation of literals.
func T(_ key: LocalizedStringKey) -> String { key.text }

/// Shadows Foundation's function for the ported code.
func NSLocalizedString(_ key: String, bundle _: Bundle = .main, comment _: String) -> String { localized(key) }

extension Text {
    @_disfavoredOverload
    init(_ key: LocalizedStringKey) { self.init(verbatim: key.text) }
}
