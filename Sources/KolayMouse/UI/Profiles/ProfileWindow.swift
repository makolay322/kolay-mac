// The profile window: mice on the left, one page of plain settings per mouse, and the
// complete LinearMouse settings behind "Advanced".

import KolayKit
import SwiftUI

final class ProfileWindowController: NSObject, NSWindowDelegate {
    static let shared = ProfileWindowController()

    private var window: NSWindow?
    private let navigation = ProfileNavigation()

    var isOpen: Bool { window?.isVisible == true || window?.isMiniaturized == true }

    /// Without a mouse, opens the page shown last.
    func show(_ mouse: Mouse? = nil) {
        MouseStore.shared.readDevices()
        if let mouse {
            MouseStore.shared.selection = mouse.id
            navigation.showsAdvanced = false
        }
        if window == nil {
            let host = NSHostingController(rootView: ProfileWindow(
                store: .shared, status: AppController.shared.status, navigation: navigation,
                openAdvanced: AdvancedSettings.open
            ))
            host.sizingOptions = .minSize
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.title = LinearMouse.appName
            window.setContentSize(NSSize(width: 800, height: 680))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        if Defaults[.showInDock] { NSApp.setActivationPolicy(.regular) }
        window?.bringToFront()
    }

    func windowWillClose(_: Notification) {
        if SettingsWindowController.shared.window?.isVisible != true { NSApp.setActivationPolicy(.accessory) }
    }
}

final class ProfileNavigation: ObservableObject {
    @Published var showsAdvanced = false
}

struct ProfileWindow: View {
    @ObservedObject var store: MouseStore
    @ObservedObject var status: AppStatus
    @ObservedObject var navigation: ProfileNavigation
    var openAdvanced: (AdvancedSettings, Mouse?) -> Void = { _, _ in }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let pause = status.pause { Card { PauseNotice(pause: pause) } }
                    if navigation.showsAdvanced {
                        AdvancedPage(store: store) { openAdvanced($0, $1) }
                    } else if let mouse = store.selected {
                        ProfilePage(store: store, mouse: mouse, canRecord: status.pause == nil) { page in
                            if let page { openAdvanced(page, mouse) } else { navigation.showsAdvanced = true }
                        }
                            .id(mouse.id)
                    } else {
                        Text(L("No mouse found yet. Connect one to give it a profile.",
                               "Henüz fare bulunamadı. Profil vermek için bir fare bağlayın."))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(minWidth: 520)
        }
        .frame(minHeight: 480)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            section(L("Mice", "Fareler"), store.mice.filter { !$0.isKeyboard })
            section(L("Keyboards with a pointer", "İmleci olan klavyeler"), store.mice.filter(\.isKeyboard))
            Spacer()
            Button { navigation.showsAdvanced = true } label: {
                Label(L("Advanced", "Gelişmiş"), systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(HoverRowStyle(isSelected: navigation.showsAdvanced))
        }
        .padding(10)
        .frame(width: 210)
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.03))
    }

    @ViewBuilder
    private func section(_ title: String, _ mice: [Mouse]) -> some View {
        if !mice.isEmpty {
            Text(title).font(.caption).foregroundStyle(.secondary).padding(.leading, 8).padding(.vertical, 4)
            ForEach(mice) { mouse in
                Button {
                    store.selection = mouse.id
                    navigation.showsAdvanced = false
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: mouse.symbol).frame(width: 20)
                            .foregroundStyle(mouse.isConnected ? Color.accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(mouse.name).lineLimit(1)
                            Text(mouse.status).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(HoverRowStyle(isSelected: !navigation.showsAdvanced && store.selection == mouse.id))
            }
        }
    }
}

// MARK: - Advanced

/// Places in LinearMouse's own settings window.
enum AdvancedSettings: CaseIterable, Identifiable {
    case scrolling, pointer, mappings, autoScroll, buttons, general

    var id: Self { self }

    var title: String {
        switch self {
        case .scrolling: L("Scrolling in detail", "Ayrıntılı kaydırma")
        case .pointer: L("Pointer in detail", "Ayrıntılı imleç")
        case .mappings: L("Button combinations and gestures", "Tuş birleşimleri ve hareketler")
        case .autoScroll: L("Autoscroll", "Otomatik kaydırma")
        case .buttons: L("Accidental double clicks", "İstemsiz çift tıklama")
        case .general: L("App settings", "Uygulama ayarları")
        }
    }

    var explanation: String {
        switch self {
        case .scrolling:
            L("Curves, sideways scrolling, fixed distance per step, ⌘⌥⌃⇧ while scrolling, Logitech high-resolution wheel.",
              "Eğriler, yatay kaydırma, adım başına sabit mesafe, ⌘⌥⌃⇧ ile kaydırma, Logitech yüksek çözünürlüklü tekerlek.")
        case .pointer:
            L("Exact acceleration and sensitivity, Logitech DPI, focus follows pointer, scroll by moving the mouse.",
              "Tam ivme ve hassasiyet değerleri, Logitech DPI, imlecin altındaki pencere, fareyi oynatarak kaydırma.")
        case .mappings:
            L("Long press, swipe while holding a button, two buttons together, wheel actions, shell commands.",
              "Uzun basma, tuşu basılı tutup kaydırma, iki tuşa birlikte basma, tekerlek eylemleri, kabuk komutları.")
        case .autoScroll:
            L("Click the wheel and move the mouse to scroll, as on Windows.",
              "Windows'taki gibi tekerleğe tıklayıp fareyi oynatarak kaydırma.")
        case .buttons:
            L("Ignores the second click of a worn-out button that fires twice.",
              "Eskiyip tek basışta iki kez tıklayan tuşun fazladan tıklamasını yok sayar.")
        case .general:
            L("Menu bar icon and battery, Dock, find the pointer, settings file, logs.",
              "Menü çubuğu simgesi ve pil, Dock, imleci bulma, ayar dosyası, günlükler.")
        }
    }

    var symbol: String {
        switch self {
        case .scrolling: "arrow.up.arrow.down"
        case .pointer: "cursorarrow"
        case .mappings: "hand.draw"
        case .autoScroll: "arrow.up.and.down.circle"
        case .buttons: "computermouse"
        case .general: "gearshape"
        }
    }

    /// Opens the existing settings, already set to `mouse`.
    static func open(_ page: AdvancedSettings, for mouse: Mouse?) {
        if let mouse, page != .general {
            Defaults[.selectedDevice] = mouse.identity.primary
            Defaults[.autoSwitchToActiveDevice] = false
        }
        SchemeState.shared.currentApp = nil
        SchemeState.shared.currentDisplay = nil
        let settings = SettingsState.shared
        settings.navigation = switch page {
        case .scrolling: .scrolling
        case .pointer: .pointer
        case .mappings, .autoScroll, .buttons: .buttons
        case .general: .general
        }
        settings.buttonsNavigationPath = switch page {
        case .mappings: [.buttonMappings]
        case .autoScroll: [.autoScroll]
        default: []
        }
        SettingsWindowController.shared.bringToFront()
    }
}

private struct AdvancedPage: View {
    @ObservedObject var store: MouseStore
    let open: (AdvancedSettings, Mouse?) -> Void

    var body: some View {
        Text(L("Advanced", "Gelişmiş")).font(.title2).fontWeight(.semibold)
        Text(L("Rarely needed settings. They open in a separate window, where the buttons at the top choose the mouse, and optionally one app or display the settings are for.",
               "Nadiren gereken ayarlar. Ayrı bir pencerede açılır; üstteki düğmelerle fareyi ve isterseniz ayarların geçerli olacağı tek bir uygulamayı ya da ekranı seçersiniz."))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Card {
            ForEach(AdvancedSettings.allCases) { page in
                Button { open(page, store.selected) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: page.symbol).font(.title3).frame(width: 26).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(page.title)
                            Text(page.explanation).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.forward.square").foregroundStyle(.tertiary)
                    }
                    .padding(6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(HoverRowStyle())
            }
        }
    }
}
