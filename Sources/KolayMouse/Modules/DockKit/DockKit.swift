// MIT License
// Copyright (c) 2021-2026 LinearMouse

import AppKit
import Foundation

func launchpad() {
    CoreDockSendNotification("com.apple.launchpad.toggle" as CFString, 0)
}

func missionControl() {
    CoreDockSendNotification("com.apple.expose.awake" as CFString, 0)
}

func showDesktop() {
    CoreDockSendNotification("com.apple.showdesktop.awake" as CFString, 0)
}

func appExpose() {
    CoreDockSendNotification("com.apple.expose.front.awake" as CFString, 0)
}
