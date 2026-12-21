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
