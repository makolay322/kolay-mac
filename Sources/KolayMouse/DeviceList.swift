import Foundation
import IOKit
import IOKit.hid
import IOKit.hidsystem

/// `--devices`: lists pointer devices from their published properties. Unlike the app it
/// neither opens the devices (which needs Input Monitoring) nor writes to them.
func listDevices() -> Int32 {
    let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else {
        print("HID services unavailable")
        return 1
    }
    let pointers = services.filter { service in
        IOHIDServiceClientConformsTo(service, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Mouse)) != 0
            || IOHIDServiceClientConformsTo(service, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Pointer)) != 0
    }
    for service in pointers {
        guard let registryID = IOHIDServiceClientGetRegistryID(service) as? UInt64,
              let matching = IORegistryEntryIDMatching(registryID) else { continue }
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard entry != 0 else { continue }
        defer { IOObjectRelease(entry) }
        // A simple client may not read every property, so ask the registry.
        func property<T>(_ key: String) -> T? {
            IORegistryEntrySearchCFProperty(
                entry, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            ) as? T
        }
        func hex(_ value: Int?) -> String { value.map { String(format: "%04x", $0) } ?? "----" }

        let vendor: Int? = property(kIOHIDVendorIDKey)
        let product: Int? = property(kIOHIDProductIDKey)
        let name = (property(kIOHIDProductKey) as String? ?? "(unknown)").trimmingCharacters(in: .whitespaces)
        let isTouchPad = IOHIDServiceClientConformsTo(
            service, UInt32(kHIDPage_Digitizer), UInt32(kHIDUsage_Dig_TouchPad)
        ) != 0
        let category = Device.category(vendorID: vendor, productID: product, isTouchPad: isTouchPad)
        let sideKeys = category == .mouse && SideKeyRouter.isMouse(
            primaryUsagePage: property(kIOHIDPrimaryUsagePageKey),
            primaryUsage: property(kIOHIDPrimaryUsageKey),
            name: name
        )
        print("""
        \(name) [\(hex(vendor)):\(hex(product))] \(category)
            transport: \(property(kIOHIDTransportKey) as String? ?? "-"), \
        buttons: \((property("HIDPointerButtonCount") as Int?).map(String.init) ?? "-"), \
        resolution: \((property("HIDPointerResolution") as Int?).map { String($0 / 65_536) } ?? "default"), \
        keys usable as side keys: \(sideKeys ? "yes" : "no (keyboard or trackpad)")
        """)
    }
    print("\(pointers.count) pointer device(s)")
    return pointers.isEmpty ? 1 : 0
}
