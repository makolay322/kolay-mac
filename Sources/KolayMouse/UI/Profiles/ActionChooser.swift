// What a mouse button should do, picked from a plain list instead of nested menus.

import KolayKit
import SwiftUI

typealias ButtonAction = Scheme.Buttons.Mapping.Action

struct ActionChoice: Identifiable {
    var action: ButtonAction
    var title: String
    var symbol: String

    var id: String { action.description + title }

    init(_ action: ButtonAction.Arg0, _ title: String, _ symbol: String) {
        self.action = .arg0(action)
        self.title = title
        self.symbol = symbol
    }

    init(_ keys: [Key], _ title: String, _ symbol: String) {
        action = .arg1(.keyPress(keys))
        self.title = title
        self.symbol = symbol
    }

    static let groups: [(title: String, choices: [ActionChoice])] = [
        (L("Browsing", "Gezinme"), [
            .init(.mouseButtonBack, L("Back", "Geri"), "chevron.left"),
            .init(.mouseButtonForward, L("Forward", "İleri"), "chevron.right"),
            .init([.command, .w], L("Close tab or window", "Sekmeyi veya pencereyi kapat"), "xmark"),
            .init([.command, .t], L("New tab", "Yeni sekme"), "plus.square.on.square"),
            .init([.command, .r], L("Reload page", "Sayfayı yenile"), "arrow.clockwise")
        ]),
        (L("Editing", "Düzenleme"), [
            .init([.command, .c], L("Copy", "Kopyala"), "doc.on.doc"),
            .init([.command, .v], L("Paste", "Yapıştır"), "doc.on.clipboard"),
            .init([.command, .x], L("Cut", "Kes"), "scissors"),
            .init([.command, .z], L("Undo", "Geri al"), "arrow.uturn.backward"),
            .init([.command, .shift, .z], L("Redo", "Yinele"), "arrow.uturn.forward"),
            .init([.enter], L("Return", "Enter"), "return")
        ]),
        (L("Windows and desktops", "Pencereler ve masaüstleri"), [
            .init(.missionControl, L("Show all windows", "Tüm pencereleri göster"), "rectangle.3.group"),
            .init(.appExpose, L("Windows of this app", "Bu uygulamanın pencereleri"), "macwindow.on.rectangle"),
            .init(.showDesktop, L("Show desktop", "Masaüstünü göster"), "menubar.dock.rectangle"),
            .init(.missionControlSpaceLeft, L("Desktop on the left", "Soldaki masaüstü"), "arrow.left.square"),
            .init(.missionControlSpaceRight, L("Desktop on the right", "Sağdaki masaüstü"), "arrow.right.square"),
            .init(.launchpad, L("Apps (Launchpad)", "Uygulamalar (Launchpad)"), "square.grid.3x3"),
            .init(.windowMinimize, L("Minimise window", "Pencereyi küçült"), "minus.square")
        ]),
        (L("Sound and media", "Ses ve medya"), [
            .init(.mediaPlayPause, L("Play / pause", "Oynat / duraklat"), "playpause"),
            .init(.mediaNext, L("Next track", "Sonraki parça"), "forward.end"),
            .init(.mediaPrevious, L("Previous track", "Önceki parça"), "backward.end"),
            .init(.mediaVolumeUp, L("Volume up", "Sesi aç"), "speaker.plus"),
            .init(.mediaVolumeDown, L("Volume down", "Sesi kıs"), "speaker.minus"),
            .init(.mediaMute, L("Mute", "Sessiz"), "speaker.slash")
        ]),
        (L("Mouse", "Fare"), [
            .init(.mouseButtonMiddle, L("Middle click", "Orta tık"), "computermouse"),
            .init(.mouseButtonLeftDouble, L("Double click", "Çift tık"), "cursorarrow.click.2"),
            .init(.mouseButtonRight, L("Right click", "Sağ tık"), "cursorarrow.click"),
            .init(.smartZoom, L("Smart zoom", "Akıllı yakınlaştırma"), "plus.magnifyingglass")
        ])
    ]

    static func title(of action: ButtonAction) -> String {
        if action == .arg0(.none) { return L("Does nothing", "Hiçbir şey yapmaz") }
        return groups.lazy.flatMap(\.choices).first { $0.action == action }?.title ?? action.description
    }
}

struct ActionChooser: View {
    let title: String
    let defaultTitle: String
    let current: ButtonAction?
    let choose: (ButtonAction?) -> Void

    @ViewState private var keys = [Key]()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.headline).padding([.horizontal, .top], 14).padding(.bottom, 8)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    row(defaultTitle, "arrow.uturn.left", isCurrent: current == nil) { choose(nil) }
                    row(L("Do nothing", "Hiçbir şey yapma"), "nosign", isCurrent: current == .arg0(.none)) {
                        choose(.arg0(.none))
                    }
                    ForEach(ActionChoice.groups, id: \.title) { group in
                        Text(group.title).font(.caption).foregroundStyle(.secondary)
                            .padding(.top, 10).padding(.leading, 6)
                        ForEach(group.choices) { choice in
                            row(choice.title, choice.symbol, isCurrent: current == choice.action) { choose(choice.action) }
                        }
                    }
                }
                .padding(8)
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Or press your own keyboard shortcut:", "Ya da kendi klavye kısayolunuzu kaydedin:"))
                    .font(.callout).foregroundStyle(.secondary)
                KeyboardShortcutRecorder(keys: Binding(get: { keys }, set: {
                    keys = $0
                    if !$0.isEmpty { choose(.arg1(.keyPress($0))) }
                }))
            }
            .padding(14)
        }
        .frame(width: 310, height: 440)
    }

    private func row(_ title: String, _ symbol: String, isCurrent: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 20).foregroundStyle(.secondary)
                Text(title)
                Spacer(minLength: 0)
                if isCurrent { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .padding(.vertical, 4).padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRowStyle(isSelected: isCurrent))
    }
}

/// A full-width row that lights up under the pointer.
struct HoverRowStyle: ButtonStyle {
    var isSelected = false

    func makeBody(configuration: ButtonStyleConfiguration) -> some View { Row(configuration: configuration, isSelected: isSelected) }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        let isSelected: Bool
        @ViewState private var isHovered = false

        var body: some View {
            configuration.label
                .background(
                    Color.primary.opacity(configuration.isPressed ? 0.14 : isSelected ? 0.1 : isHovered ? 0.06 : 0),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .onHover { isHovered = $0 }
        }
    }
}
