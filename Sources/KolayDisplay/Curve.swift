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

    /// Value sent to a monitor whose control goes from 0 to `top`.
    func value(_ position: Double, top: Int) -> Int { Int(level(position) * Double(top) + 0.5) }

    /// The monitor values a slider stops at, lowest first. Follows the curve but
    /// leaves out positions that would send the same value twice.
    func stops(top: Int) -> [Int] {
        let count = max(1, value(1, top: top) - value(0, top: top))
        return (0...count).reduce(into: []) { stops, index in
            let next = value(Double(index) / Double(count), top: top)
            if stops.last != next { stops.append(next) }
        }
    }

    /// Index in `stops` closest to a slider position.
    func stop(at position: Double, top: Int) -> Int {
        let now = value(position, top: top), all = stops(top: top)
        return all.indices.min { abs(all[$0] - now) < abs(all[$1] - now) } ?? 0
    }

    /// Slider position of a stop.
    func position(stop: Int, top: Int) -> Double {
        let all = stops(top: top)
        return position(level: Double(all[min(max(stop, 0), all.count - 1)]) / Double(max(top, 1)))
    }

    /// Slider position moved by `amount` of the travel, so that softness applies to
    /// keys too. Lands on a monitor value and always changes it by at least one.
    func step(from position: Double, by amount: Double, top: Int) -> Double {
        let now = value(position, top: top)
        var next = value(min(1, max(0, position + amount)), top: top)
        if next == now { next = min(value(1, top: top), max(value(0, top: top), now + (amount > 0 ? 1 : -1))) }
        return self.position(level: Double(next) / Double(max(top, 1)))
    }
}
