// MIT License
// Copyright (c) 2021-2026 LinearMouse

import AppKit
import Foundation
import IOKit
import IOKit.hid
import IOKit.hidsystem

extension IOHIDValue {
    var timestamp: UInt64 {
        IOHIDValueGetTimeStamp(self)
    }

    var length: CFIndex {
        IOHIDValueGetLength(self)
    }

    var data: Data {
        Data(bytes: IOHIDValueGetBytePtr(self), count: length)
    }

    var integerValue: Int {
        IOHIDValueGetIntegerValue(self)
    }

    var element: IOHIDElement {
        IOHIDValueGetElement(self)
    }
}

extension IOKit.IOHIDValue: Swift.CustomStringConvertible {
    public var description: String {
        "timestamp: \(timestamp) length: \(length) data: \(data.map(\.self)) integerValue: \(integerValue) element=(\(element))"
    }
}
