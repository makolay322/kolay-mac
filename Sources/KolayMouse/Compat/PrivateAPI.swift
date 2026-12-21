// Swift declarations for the private macOS APIs that LinearMouse reaches through
// C headers (SwiftPM cannot mix C headers into a Swift target).
// Functions named `_c_…` bind the C symbol; anything returning a CF object goes
// through `Unmanaged` so that ownership is explicit.

import CoreGraphics
import Foundation
import IOKit
import IOKit.hid
import IOKit.hidsystem

// MARK: - IOHIDEvent

typealias IOHIDEvent = CFTypeRef
typealias IOHIDEventField = UInt32

let kIOHIDEventTypeKeyboard: UInt32 = 3
let kIOHIDEventTypeScroll: UInt32 = 6
let kIOHIDEventFieldScrollX: IOHIDEventField = kIOHIDEventTypeScroll << 16
let kIOHIDEventFieldScrollY: IOHIDEventField = kIOHIDEventTypeScroll << 16 | 1

@_silgen_name("CGEventCopyIOHIDEvent")
private func _c_CGEventCopyIOHIDEvent(_ event: CGEvent) -> Unmanaged<CFTypeRef>?

func CGEventCopyIOHIDEvent(_ event: CGEvent) -> IOHIDEvent? {
    _c_CGEventCopyIOHIDEvent(event)?.takeRetainedValue()
}

@_silgen_name("IOHIDEventGetSenderID")
func IOHIDEventGetSenderID(_ event: IOHIDEvent) -> UInt64

@_silgen_name("IOHIDEventGetType")
func IOHIDEventGetType(_ event: IOHIDEvent) -> UInt32

@_silgen_name("IOHIDEventGetFloatValue")
func IOHIDEventGetFloatValue(_ event: IOHIDEvent, _ field: IOHIDEventField) -> Double

@_silgen_name("IOHIDEventSetFloatValue")
func IOHIDEventSetFloatValue(_ event: IOHIDEvent, _ field: IOHIDEventField, _ value: Double)

// MARK: - IOHIDEventSystemClient

typealias IOHIDServiceClientBlock =
    @convention(block) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, IOHIDServiceClient?) -> Void
typealias IOHIDEventSystemClientEventBlock =
    @convention(block) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, IOHIDServiceClient?, IOHIDEvent?) -> Void
typealias IOHIDEventSystemClientPropertyChangedCallback =
    @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, CFString?, CFTypeRef?) -> Void

@_silgen_name("IOHIDEventSystemClientCreate")
private func _c_IOHIDEventSystemClientCreate(_ allocator: CFAllocator?) -> Unmanaged<IOHIDEventSystemClient>?

func IOHIDEventSystemClientCreate(_ allocator: CFAllocator?) -> IOHIDEventSystemClient? {
    _c_IOHIDEventSystemClientCreate(allocator)?.takeRetainedValue()
}

@_silgen_name("IOHIDEventSystemClientSetMatchingMultiple")
func IOHIDEventSystemClientSetMatchingMultiple(_ client: IOHIDEventSystemClient, _ matching: CFArray)

@_silgen_name("IOHIDEventSystemClientCopyServiceForRegistryID")
private func _c_IOHIDEventSystemClientCopyServiceForRegistryID(
    _ client: IOHIDEventSystemClient, _ registryID: UInt64
) -> Unmanaged<IOHIDServiceClient>?

func IOHIDEventSystemClientCopyServiceForRegistryID(
    _ client: IOHIDEventSystemClient, _ registryID: UInt64
) -> IOHIDServiceClient? {
    _c_IOHIDEventSystemClientCopyServiceForRegistryID(client, registryID)?.takeRetainedValue()
}

@_silgen_name("IOHIDEventSystemClientRegisterDeviceMatchingBlock")
func IOHIDEventSystemClientRegisterDeviceMatchingBlock(
    _ client: IOHIDEventSystemClient, _ block: @escaping IOHIDServiceClientBlock,
    _ target: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?
)

@_silgen_name("IOHIDEventSystemClientUnregisterDeviceMatchingBlock")
func IOHIDEventSystemClientUnregisterDeviceMatchingBlock(_ client: IOHIDEventSystemClient)

@_silgen_name("IOHIDEventSystemClientRegisterEventBlock")
func IOHIDEventSystemClientRegisterEventBlock(
    _ client: IOHIDEventSystemClient, _ block: @escaping IOHIDEventSystemClientEventBlock,
    _ target: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?
)

@_silgen_name("IOHIDEventSystemClientScheduleWithDispatchQueue")
func IOHIDEventSystemClientScheduleWithDispatchQueue(_ client: IOHIDEventSystemClient, _ queue: DispatchQueue)

@_silgen_name("IOHIDEventSystemClientUnscheduleFromDispatchQueue")
func IOHIDEventSystemClientUnscheduleFromDispatchQueue(_ client: IOHIDEventSystemClient, _ queue: DispatchQueue)

@_silgen_name("IOHIDEventSystemClientRegisterPropertyChangedCallback")
func IOHIDEventSystemClientRegisterPropertyChangedCallback(
    _ client: IOHIDEventSystemClient, _ property: CFString,
    _ callback: IOHIDEventSystemClientPropertyChangedCallback,
    _ target: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?
)

@_silgen_name("IOHIDServiceClientRegisterRemovalBlock")
func IOHIDServiceClientRegisterRemovalBlock(
    _ service: IOHIDServiceClient, _ block: @escaping IOHIDServiceClientBlock,
    _ target: UnsafeMutableRawPointer?, _ context: UnsafeMutableRawPointer?
)

// MARK: - Dock, symbolic hot keys, auxiliary keys

@_silgen_name("CoreDockSendNotification")
@discardableResult
func CoreDockSendNotification(_ notification: CFString, _ unknown: Int32) -> CGError

typealias CGSSymbolicHotKey = UInt32

struct CGSModifierFlags: RawRepresentable {
    var rawValue: UInt32
    init(rawValue: UInt32) { self.rawValue = rawValue }
    init(_ rawValue: UInt32) { self.rawValue = rawValue }
}

@_silgen_name("CGSGetSymbolicHotKeyValue")
func CGSGetSymbolicHotKeyValue(
    _ hotKey: CGSSymbolicHotKey, _ keyEquivalent: UnsafeMutablePointer<unichar>,
    _ virtualKeyCode: UnsafeMutablePointer<unichar>, _ modifiers: UnsafeMutablePointer<CGSModifierFlags>
) -> CGError

@_silgen_name("CGSIsSymbolicHotKeyEnabled")
func CGSIsSymbolicHotKeyEnabled(_ hotKey: CGSSymbolicHotKey) -> Bool

@_silgen_name("CGSSetSymbolicHotKeyEnabled")
@discardableResult
func CGSSetSymbolicHotKeyEnabled(_ hotKey: CGSSymbolicHotKey, _ enabled: Bool) -> CGError

/// The deprecated IOHIDPostEvent preserves IOHIDSystem's handling of auxiliary
/// keys, including Caps Lock and the global event flags.
@discardableResult
func KeyKitPostAuxControlButton(_ handle: io_connect_t, _ eventData: UnsafePointer<NXEventData>) -> kern_return_t {
    IOHIDPostEvent(
        handle, UInt32(NX_SYSDEFINED), IOGPoint(x: 0, y: 0), eventData,
        UInt32(kNXEventDataVersion), 0, IOOptionBits(kIOHIDSetGlobalEventFlags)
    )
}

// MARK: - Process information

struct ProcessLineage {
    var ppid: pid_t = 0
    var pgid: pid_t = 0
    var startTimeSeconds: UInt64 = 0
    var startTimeMicroseconds: UInt64 = 0
}

func getProcessInfo(_ pid: pid_t) -> ProcessLineage {
    var info = kinfo_proc()
    var length = MemoryLayout<kinfo_proc>.stride
    var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, 4, &info, &length, nil, 0) == 0, length > 0 else { return .init() }
    return .init(
        ppid: info.kp_eproc.e_ppid,
        pgid: info.kp_eproc.e_pgid,
        startTimeSeconds: UInt64(info.kp_proc.p_un.__p_starttime.tv_sec),
        startTimeMicroseconds: UInt64(info.kp_proc.p_un.__p_starttime.tv_usec)
    )
}
