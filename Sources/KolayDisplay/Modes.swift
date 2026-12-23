import CoreGraphics
import Foundation

struct Resolution: Hashable, Codable {
    let width: Int
    let height: Int
    let hiDPI: Bool

    var title: String { "\(width) × \(height)" + (hiDPI ? "  HiDPI" : "") }
}

struct Mode: Equatable {
    let number: Int32
    let resolution: Resolution
    let hertz: Int
    let depth: UInt32
}

/// What the user last chose for a display; re-applied when it reconnects.
struct Choice: Codable, Equatable {
    var resolution: Resolution
    var hertz: Int
}

/// Display modes through the private CoreGraphics services calls. The public API
/// hides scaled HiDPI modes above half the panel size (e.g. 2048×1152 on a 1440p monitor).
enum Modes {
    private typealias Count = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Int32>) -> Int32
    private typealias Describe = @convention(c) (CGDirectDisplayID, Int32, UnsafeMutableRawPointer, Int32) -> Int32
    private typealias Configure = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Int32) -> Int32

    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(dlopen(nil, RTLD_NOW), name).map { unsafeBitCast($0, to: T.self) }
    }
    private static let count = symbol("CGSGetNumberOfDisplayModes", Count.self)
    private static let describe = symbol("CGSGetDisplayModeDescriptionOfLength", Describe.self)
    private static let configure = symbol("CGSConfigureDisplayMode", Configure.self)

    private static func publicModes(_ display: CGDirectDisplayID) -> [CGDisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        return CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []
    }

    /// Modes macOS offers, plus the hidden HiDPI modes with the panel's aspect ratio.
    static func all(_ display: CGDirectDisplayID) -> [Mode] {
        guard let count, let describe else { return [] }
        let listed = publicModes(display)
        let usable = Set(listed.filter { $0.isUsableForDesktopGUI() }.map(\.ioDisplayModeID))
        // 0x02000000 is kDisplayModeNativeFlag.
        let native = listed.filter { $0.ioFlags & 0x0200_0000 != 0 }.max { $0.pixelWidth < $1.pixelWidth }
        var total: Int32 = 0
        _ = count(display, &total)
        var best: [String: Mode] = [:]
        // Layout: number, flags, width, height, depth (UInt32 each) … UInt16 Hz at 0xBE, Float scale at 0xD0.
        var buffer = [UInt8](repeating: 0, count: 0xD4)
        for index in 0..<total {
            let candidate: Mode = buffer.withUnsafeMutableBytes { raw in
                _ = describe(display, index, raw.baseAddress!, 0xD4)
                func word(_ offset: Int) -> UInt32 { raw.load(fromByteOffset: offset, as: UInt32.self) }
                let resolution = Resolution(width: Int(word(8)), height: Int(word(12)),
                                            hiDPI: raw.load(fromByteOffset: 0xD0, as: Float.self) > 1)
                return Mode(number: Int32(word(0)), resolution: resolution,
                            hertz: Int(raw.load(fromByteOffset: 0xBE, as: UInt16.self)), depth: word(16))
            }
            let size = candidate.resolution
            let hidden = size.hiDPI && size.width >= 1024 && native.map {
                size.width <= $0.pixelWidth && abs(size.width * $0.pixelHeight - size.height * $0.pixelWidth) < $0.pixelWidth
            } == true
            guard usable.contains(candidate.number) || hidden else { continue }
            let key = "\(size.width)x\(size.height)\(size.hiDPI)@\(candidate.hertz)"
            if best[key] == nil || candidate.depth > best[key]!.depth { best[key] = candidate }
        }
        return Array(best.values)
    }

    static func current(_ display: CGDirectDisplayID) -> Choice? {
        CGDisplayCopyDisplayMode(display).map {
            Choice(resolution: Resolution(width: $0.width, height: $0.height, hiDPI: $0.pixelWidth > $0.width),
                   hertz: Int($0.refreshRate.rounded()))
        }
    }

    /// Highest rate not above the preferred one, otherwise the highest available.
    static func best(_ modes: [Mode], near hertz: Int) -> Mode? {
        let below = modes.filter { $0.hertz <= hertz }
        return (below.isEmpty ? modes : below).max { $0.hertz < $1.hertz }
    }

    static func set(_ display: CGDirectDisplayID, _ mode: Mode) {
        guard let configure else { return }
        var configuration: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&configuration) == .success else { return }
        guard configure(configuration, display, mode.number) == 0 else {
            CGCancelDisplayConfiguration(configuration)
            return
        }
        let status = CGCompleteDisplayConfiguration(configuration, .permanently)
        if status != .success { NSLog("mode change failed: \(status.rawValue)") }
    }
}

/// A connected display as shown in the panel.
struct Screen: Identifiable {
    struct Size: Hashable {
        let width: Int
        let height: Int
        var title: String { "\(width) × \(height)" }
    }

    let id: CGDirectDisplayID
    let name: String
    let builtIn: Bool
    /// "<vendor>-<product>" of the DDC monitor behind this display, if reachable.
    let monitor: String?
    let current: Choice
    let modes: [Mode]
    /// Physical width, 0 if unknown.
    let millimetres: Double
    private(set) var recommended: Size?
    /// At most six sizes in the panel's shape, well spread; always has the current and recommended one.
    private(set) var shortList: [Size] = []

    init(id: CGDirectDisplayID, name: String, builtIn: Bool, monitor: String?, current: Choice, modes: [Mode], millimetres: Double) {
        self.id = id
        self.name = name
        self.builtIn = builtIn
        self.monitor = monitor
        self.current = current
        self.modes = modes
        self.millimetres = millimetres
        recommended = findRecommended()
        shortList = findShortList()
    }

    var size: Size { Size(width: current.resolution.width, height: current.resolution.height) }

    func modes(_ size: Size, hiDPI: Bool) -> [Mode] {
        modes.filter { $0.resolution == Resolution(width: size.width, height: size.height, hiDPI: hiDPI) }
    }

    /// Modes that only differ from the current one in HiDPI.
    var counterparts: [Mode] { modes(size, hiDPI: !current.resolution.hiDPI) }

    /// Fastest first.
    var rates: [Mode] {
        modes(size, hiDPI: current.resolution.hiDPI).filter { $0.hertz > 0 }.sorted { $0.hertz > $1.hertz }
    }

    /// Mode for a new size. Sharp text is preferred unless it was switched off for the
    /// current size or would cost refresh rate.
    func mode(for size: Size) -> Mode? {
        let standard = !current.resolution.hiDPI && !counterparts.isEmpty
        let found = [!standard, standard].compactMap { Modes.best(modes(size, hiDPI: $0), near: current.hertz) }
        guard found.count == 2, found[0].hertz < min(found[1].hertz, current.hertz) else { return found.first }
        return found[1]
    }

    /// Sharp size whose text comes out closest to its usual physical size (about 95 points per inch;
    /// on built-in panels exactly half the pixels).
    private func findRecommended() -> Size? {
        let sharp = modes.filter(\.resolution.hiDPI).map(\.resolution)
        let ideal: Double
        if builtIn { ideal = Double(modes.map { $0.resolution.width * ($0.resolution.hiDPI ? 2 : 1) }.max() ?? 0) / 2 }
        else if millimetres > 0 { ideal = millimetres / 25.4 * 95 }
        else { return nil }
        return sharp.filter { matchesPanel(Size(width: $0.width, height: $0.height)) }
            .min { abs(Double($0.width) - ideal) < abs(Double($1.width) - ideal) }
            .map { Size(width: $0.width, height: $0.height) }
    }

    private func matchesPanel(_ size: Size) -> Bool {
        guard let widest = modes.map(\.resolution).max(by: { $0.width < $1.width }) else { return false }
        return abs(size.width * widest.height - size.height * widest.width) <= widest.width
    }

    private func findShortList() -> [Size] {
        let keep = Set([size, recommended].compactMap { $0 })
        let all = Set(modes.map { Size(width: $0.resolution.width, height: $0.resolution.height) })
        var list = all.filter { keep.contains($0) || ($0.width >= 1024 && matchesPanel($0)) }.sorted { $0.width < $1.width }
        while list.count > 6 {
            // Drop the size that is closest to its smaller neighbour.
            let candidates = list.indices.dropFirst().dropLast().filter { !keep.contains(list[$0]) }
            guard let drop = candidates.min(by: {
                Double(list[$0].width) / Double(list[$0 - 1].width) < Double(list[$1].width) / Double(list[$1 - 1].width)
            }) else { break }
            list.remove(at: drop)
        }
        return list
    }

    /// Every resolution the display offers, largest first.
    var allResolutions: [Resolution] {
        Set(modes.map(\.resolution)).sorted { ($0.width, $0.height, $0.hiDPI ? 1 : 0) > ($1.width, $1.height, $1.hiDPI ? 1 : 0) }
    }
}
