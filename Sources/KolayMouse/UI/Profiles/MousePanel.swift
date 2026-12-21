// The panel pages of Kolay Mouse: one page of plain settings per mouse, and the
// complete LinearMouse settings as "Advanced".

import KolayKit
import SwiftUI

/// Main page: is the app working, which mouse, what does it do.
struct MousePanel: View {
    @ObservedObject var store: MouseStore
    @ObservedObject var status: AppStatus
    var openAdvanced: (AdvancedSettings, Mouse?) -> Void = { _, _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Card {
                Toggle(isOn: Binding(get: { status.isEnabled }, set: { status.setEnabled($0) })) {
                    Text(L("Apply mouse profiles", "Fare profillerini uygula")).frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small)
                if let pause = status.pause { PauseNotice(pause: pause) }
            }
            if let mouse = store.selected ?? store.mice.first {
                if store.mice.count > 1 {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: min(store.mice.count, 3)), spacing: 6) {
                        ForEach(store.mice) { other in
                            ChoiceButton(other.name, caption: other.status, selected: other.id == mouse.id) {
                                store.selection = other.id
                            }
                        }
                    }
                }
                ProfilePage(store: store, mouse: mouse, canRecord: status.pause == nil) { page in
                    openAdvanced(page ?? .scrolling, mouse)
                }
                .id(mouse.id)
            } else {
                Hint(L("No mouse found yet. Connect one to give it a profile.",
                       "Henüz fare bulunamadı. Profil vermek için bir fare bağlayın."))
            }
        }
    }
}

struct PauseNotice: View {
    let pause: AppStatus.Pause

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(pause.reason).font(.callout).fixedSize(horizontal: false, vertical: true)
                if let title = pause.actionTitle { Button(title, action: pause.action) }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Advanced

/// Places in the LinearMouse settings.
enum AdvancedSettings {
    case scrolling, pointer, mappings, autoScroll, buttons, general

    /// Makes the advanced settings apply to `mouse`.
    static func use(_ mouse: Mouse?) {
        guard let mouse else { return }
        Defaults[.selectedDevice] = mouse.identity.primary
        Defaults[.autoSwitchToActiveDevice] = false
    }

    /// Sets the advanced page up for `mouse`.
    static func select(_ page: AdvancedSettings, for mouse: Mouse?) {
        if page != .general { use(mouse) }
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
    }
}

struct AdvancedPage: View {
    @ObservedObject private var settings = SettingsState.shared

    private var page: SettingsState.Navigation { settings.navigation ?? .scrolling }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("", selection: Binding(get: { page }, set: { settings.navigation = $0 })) {
                Text(L("Scrolling", "Kaydırma")).tag(SettingsState.Navigation.scrolling)
                Text(L("Pointer", "İmleç")).tag(SettingsState.Navigation.pointer)
                Text(L("Buttons", "Tuşlar")).tag(SettingsState.Navigation.buttons)
                Text(L("App", "Uygulama")).tag(SettingsState.Navigation.general)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if page != .general {
                // Which mouse, and optionally which app or display, the settings are for.
                HStack(spacing: 6) {
                    if page == .buttons, !settings.buttonsNavigationPath.isEmpty {
                        Button { settings.buttonsNavigationPath.removeLast() } label: { Image(systemName: "chevron.left") }
                            .controlSize(.small)
                            .accessibilityLabel(L("Back", "Geri"))
                    }
                    Spacer()
                    DeviceIndicator()
                    AppIndicator()
                    DisplayIndicator()
                }
            }
            Group {
                switch page {
                case .scrolling: ScrollingSettings()
                case .pointer: PointerSettings()
                case .buttons: ButtonsSettings()
                case .general: GeneralSettings()
                }
            }
            .frame(height: min(500, (NSScreen.main?.visibleFrame.height ?? 800) - 190))
        }
    }
}
