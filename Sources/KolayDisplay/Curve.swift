import Foundation

/// Maps a slider position (0...1) to a level between `minimum` and `maximum`
/// along a power curve. Gamma above 1 gives fine steps at the low end and
/// increasingly larger ones towards the top.
struct Curve: Codable, Equatable {
    var gamma = 1.0
    var minimum = 0.0
    var maximum = 1.0

    func level(_ position: Double) -> Double {
        let p = min(1, max(0, position))
        return minimum + (maximum - minimum) * pow(p, gamma)
    }

    func position(level: Double) -> Double {
        guard maximum > minimum else { return 0 }
        let normalised = min(1, max(0, (level - minimum) / (maximum - minimum)))
        return pow(normalised, 1 / gamma)
    }
}
