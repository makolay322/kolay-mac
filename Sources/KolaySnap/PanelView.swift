import KolayKit
import SwiftUI

final class SnapModel: ObservableObject {
    @Published var trusted = Accessibility.isTrusted
    @Published var modifiers = configuration.modifiers
    var snap: (Snap) -> Void = { _ in }
    var modifiersChanged: ([String]) -> Void = { _ in }

    func toggle(_ id: String) {
        if let index = modifiers.firstIndex(of: id) { modifiers.remove(at: index) } else { modifiers.append(id) }
        modifiersChanged(modifiers)
    }

    func shortcut(_ snap: Snap) -> String {
        Modifier.all.filter { modifiers.contains($0.id) }.map { $0.symbol + snap.arrow }.joined(separator: "  ")
    }
}

func panelContent(_ model: SnapModel) -> AnyView { AnyView(SnapPanel(model: model)) }

private struct SnapPanel: View {
    @ObservedObject var model: SnapModel

    var body: some View {
        if !model.trusted {
            Card {
                Label(L("Permission needed", "İzin gerekiyor"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Hint(L("macOS lets an app move windows only if you allow it under Accessibility.",
                       "macOS, pencereleri taşımak için Erişilebilirlik izni ister. Listede Kolay Snap'i aç."))
                Button(L("Open Accessibility settings", "Erişilebilirlik ayarlarını aç")) { Accessibility.openSettings() }
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ForEach([Snap.left, .full, .right], id: \.rawValue) { snap in
                    Button { model.snap(snap) } label: { SnapTile(snap: snap, shortcut: model.shortcut(snap)) }
                        .buttonStyle(.plain)
                }
            }
            .disabled(!model.trusted)
            .opacity(model.trusted ? 1 : 0.45)
            Hint(L("Moves the window you were just using.", "En son kullandığın pencereyi yerleştirir."))
        }
        Card {
            Text(L("Keyboard shortcut", "Klavye kısayolu"))
            HStack(spacing: 6) {
                ForEach(Modifier.all, id: \.id) { modifier in
                    ChoiceButton(modifier.symbol, caption: modifier.name, selected: model.modifiers.contains(modifier.id)) {
                        model.toggle(modifier.id)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Hint(hint)
        }
    }

    private var hint: String {
        if model.modifiers.isEmpty {
            return L("Shortcuts are off. Pick a key to use it with ← ↑ → ↩.", "Kısayollar kapalı. ← ↑ → ↩ ile kullanmak için bir tuş seç.")
        }
        if model.modifiers.contains("option") || model.modifiers.contains("command") {
            return L("Hold the key and press ← ↑ → or ↩. With ⌥ or ⌘, other apps lose these arrow and Return shortcuts (like ⌘↩ to send).",
                     "Tuşu basılı tutup ← ↑ → veya ↩ tuşuna bas. ⌥ ve ⌘ seçiliyken diğer uygulamalarda bu ok ve Enter kısayolları (ör. ⌘↩ ile gönderme) çalışmaz.")
        }
        return L("Hold the keys and press ← ↑ → or ↩. You can pick more than one.",
                 "Tuşları basılı tutup ← ↑ → veya ↩ tuşuna bas. Birden fazla seçebilirsin.")
    }
}

private struct SnapTile: View {
    let snap: Snap
    let shortcut: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: snap.symbol).font(.system(size: 26))
            Text(snap.title).font(.callout)
            Text(shortcut.isEmpty ? " " : shortcut).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
    }
}
