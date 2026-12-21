// MIT License
// Copyright (c) 2021-2026 LinearMouse

import AppKit
import CoreGraphics

class GestureEvent {
    let cgEvents: [CGEvent]

    init(cgEvents: [CGEvent]) {
        self.cgEvents = cgEvents
    }

    func post(tap: CGEventTapLocation) {
        for cgEvent in cgEvents {
            cgEvent.post(tap: tap)
        }
    }

    func send(to sink: (CGEvent) -> Void) {
        for cgEvent in cgEvents {
            sink(cgEvent)
        }
    }
}
