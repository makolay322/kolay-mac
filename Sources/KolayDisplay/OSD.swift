import AppKit

/// Small overlay showing the level that was just changed.
final class OSD {
    private var panel: NSPanel?
    private let icon = NSImageView()
    private let fill = NSView()
    private static let barWidth: CGFloat = 172
    private var hide: DispatchWorkItem?

    func show(symbol: String, value: Double, on display: CGDirectDisplayID) {
        let panel = panel ?? makePanel()
        self.panel = panel
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .medium))
        fill.frame.size.width = Self.barWidth * min(1, max(0, value))
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display
        } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.minY + 90))
        }
        panel.orderFrontRegardless()
        hide?.cancel()
        let work = DispatchWorkItem { panel.orderOut(nil) }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 44),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let background = NSVisualEffectView(frame: panel.contentLayoutRect)
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 14
        background.layer?.masksToBounds = true
        icon.frame = NSRect(x: 12, y: 10, width: 30, height: 24)
        let track = NSView(frame: NSRect(x: 52, y: 19, width: Self.barWidth, height: 6))
        track.wantsLayer = true
        track.layer?.backgroundColor = NSColor.tertiaryLabelColor.cgColor
        track.layer?.cornerRadius = 3
        track.layer?.masksToBounds = true
        fill.frame = NSRect(x: 0, y: 0, width: 0, height: 6)
        fill.wantsLayer = true
        fill.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        track.addSubview(fill)
        background.addSubview(icon)
        background.addSubview(track)
        panel.contentView = background
        return panel
    }
}
