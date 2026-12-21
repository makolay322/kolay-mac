import CoreGraphics
import Foundation
import IOKit

/// VCP codes used by the app.
enum VCP: UInt8 {
    case brightness = 0x10
    case volume = 0x62
}

/// DDC/CI over the Apple Silicon display I2C service (private IOAVService API, looked up at run time).
final class DDC {
    private typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias Transfer = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(iokit, name).map { unsafeBitCast($0, to: T.self) }
    }
    private static let create = symbol("IOAVServiceCreateWithService", Create.self)
    private static let write = symbol("IOAVServiceWriteI2C", Transfer.self)
    private static let read = symbol("IOAVServiceReadI2C", Transfer.self)

    private let service: CFTypeRef
    let vendor: UInt32
    let product: UInt32
    let name: String
    /// All I2C traffic is serialised here; monitors cannot take commands in parallel.
    private static let queue = DispatchQueue(label: "ddc")
    private var pending: [UInt8: UInt16] = [:]

    private init(service: CFTypeRef, vendor: UInt32, product: UInt32, name: String) {
        self.service = service
        self.vendor = vendor
        self.product = product
        self.name = name
    }

    /// External displays reachable over DDC, identified by the attributes of the
    /// framebuffer that precedes each AV service in the registry.
    static func discover() -> [DDC] {
        guard let create else { return [] }
        var iterator = io_iterator_t()
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        defer { IOObjectRelease(root) }
        guard IORegistryEntryCreateIterator(root, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }

        var found: [DDC] = []
        var attributes: [String: Any] = [:]
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            if let display = property(entry, "DisplayAttributes") as? [String: Any],
               let product = display["ProductAttributes"] as? [String: Any] {
                attributes = product
            }
            guard IOObjectConformsTo(entry, "DCPAVServiceProxy") != 0,
                  property(entry, "Location") as? String == "External",
                  let service = create(nil, entry)?.takeRetainedValue() else { continue }
            found.append(DDC(service: service,
                             vendor: (attributes["LegacyManufacturerID"] as? NSNumber)?.uint32Value ?? 0,
                             product: (attributes["ProductID"] as? NSNumber)?.uint32Value ?? 0,
                             name: attributes["ProductName"] as? String ?? ""))
            attributes = [:]
        }
        return found
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private func send(_ payload: [UInt8]) -> Bool {
        guard let write = Self.write else { return false }
        var packet = [0x80 | UInt8(payload.count)] + payload
        packet.append(packet.reduce(0x6E ^ 0x51, ^))
        var ok = false
        for _ in 0..<2 {
            usleep(10_000)
            let status = packet.withUnsafeMutableBytes { write(service, 0x37, 0x51, $0.baseAddress!, UInt32($0.count)) }
            ok = ok || status == KERN_SUCCESS
        }
        return ok
    }

    /// Current and maximum value, or nil if the monitor does not support the control.
    func read(_ vcp: VCP) -> (current: UInt16, max: UInt16)? {
        Self.queue.sync {
            guard let read = Self.read else { return nil }
            for _ in 0..<4 {
                guard send([0x01, vcp.rawValue]) else { continue }
                usleep(50_000)
                var reply = [UInt8](repeating: 0, count: 11)
                let status = reply.withUnsafeMutableBytes { read(service, 0x37, 0x51, $0.baseAddress!, UInt32($0.count)) }
                let checksum = reply.dropLast().reduce(UInt8(0x50), ^)
                guard status == KERN_SUCCESS, reply[2] == 0x02, reply[4] == vcp.rawValue, checksum == reply[10] else { continue }
                if reply[3] != 0 { return nil }
                let maximum = UInt16(reply[6]) << 8 | UInt16(reply[7])
                guard maximum > 0 else { return nil }
                return (UInt16(reply[8]) << 8 | UInt16(reply[9]), maximum)
            }
            return nil
        }
    }

    /// Asynchronous; while a slider is dragged only the newest value is sent.
    func write(_ vcp: VCP, _ value: UInt16) {
        let code = vcp.rawValue
        Self.queue.async {
            let idle = self.pending.isEmpty
            self.pending[code] = value
            guard idle else { return }
            Self.queue.asyncAfter(deadline: .now() + 0.03) {
                for (code, value) in self.pending {
                    _ = self.send([0x03, code, UInt8(value >> 8), UInt8(value & 0xFF)])
                }
                self.pending = [:]
            }
        }
    }
}
