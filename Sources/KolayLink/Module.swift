import AppKit
import Carbon.HIToolbox
import KolayKit
import SwiftUI

private let signature = OSType(0x4B4C4C4B) // "KLLK"
private var shortcutPressed: () -> Void = {}

/// ⌃⌥C queues the clipboard for the phone, wherever the user is.
private func installShortcut() {
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
        var id = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                          MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard id.signature == signature else { return OSStatus(eventNotHandledErr) }
        shortcutPressed()
        return noErr
    }, 1, &spec, nil, nil)
    var reference: EventHotKeyRef?
    let status = RegisterEventHotKey(UInt32(kVK_ANSI_C), UInt32(controlKey | optionKey),
                                     EventHotKeyID(signature: signature, id: 1),
                                     GetApplicationEventTarget(), 0, &reference)
    if status != noErr { NSLog("hot key failed: \(status)") }
}

public enum LinkTool {
    public static let title = "Link"

    public static func selfTest() { Proto.selfTest() }

    @MainActor
    public static func module(_ shell: PanelApp) -> Module {
        let model = LinkModel()
        var module = Module("link", title, symbol: "iphone") { AnyView(PanelView(model: model)) }
        model.showCode = {
            shell.state.tab = "link"
            shell.show()
        }
        module.willOpen = { MainActor.assumeIsolated { model.checkNotifications() } }
        module.holdsOpen = { MainActor.assumeIsolated { model.pairing != .closed } }
        module.start = {
            MainActor.assumeIsolated {
                shortcutPressed = {
                    MainActor.assumeIsolated {
                        model.sendClipboard()
                        if model.status == .clipQueued { NSSound(named: "Pop")?.play() } else { NSSound.beep() }
                    }
                }
                installShortcut()
                model.start()
            }
        }
        module.stop = { MainActor.assumeIsolated { model.stop() } }
        return module
    }

    @MainActor
    public static func render(to directory: URL) {
        let model = LinkModel()
        let shell = PanelApp()
        shell.modules = [Module("link", title, symbol: "iphone") { AnyView(PanelView(model: model)) }]
        Preview.render(shell.panel(), "link-panel", to: directory)
    }
}
