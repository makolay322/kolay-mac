// MIT License
// Copyright (c) 2021-2026 LinearMouse

import AppKit
import Foundation
import IOKit
import IOKit.hid
import IOKit.hidsystem

extension IOHIDElement {
    var usagePage: UInt32 {
        IOHIDElementGetUsagePage(self)
    }

    var usage: UInt32 {
        IOHIDElementGetUsage(self)
    }
}

extension IOKit.IOHIDElement: Swift.CustomStringConvertible {
    public var description: String {
        String(format: "usagePage: %02X usage: %02X", usagePage, usage)
    }
}
