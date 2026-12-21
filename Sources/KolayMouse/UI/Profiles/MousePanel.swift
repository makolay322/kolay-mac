import KolayKit
import SwiftUI

/// The menu bar panel: is the app working, which mice are there, what do they do.
struct MousePanel: View {
    @ObservedObject var store: MouseStore
    @ObservedObject var status: AppStatus
    var open: (Mouse) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Card {
                Toggle(isOn: Binding(get: { status.isEnabled }, set: { status.setEnabled($0) })) {
                    Text(L("Apply mouse profiles", "Fare profillerini uygula")).frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                if let pause = status.pause { PauseNotice(pause: pause) }
            }
            if mice.isEmpty {
                Card {
                    Text(L("No mouse found yet. Connect one to give it a profile.",
                           "Henüz fare bulunamadı. Profil vermek için bir fare bağlayın."))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(spacing: 4) { ForEach(mice, content: row) }
            }
        }
    }

    private var mice: [Mouse] { store.mice.filter { !$0.isKeyboard } }

    private func row(_ mouse: Mouse) -> some View {
        Button { open(mouse) } label: {
            HStack(spacing: 10) {
                Image(systemName: mouse.symbol)
                    .font(.system(size: 18))
                    .foregroundStyle(mouse.isConnected ? Color.white : .secondary)
                    .frame(width: 34, height: 34)
                    .background(mouse.isConnected ? Color.accentColor : Color.primary.opacity(0.1), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(mouse.name).fontWeight(.medium).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(mouse.status).font(.caption).foregroundStyle(.secondary).fixedSize()
                    }
                    Text(store.summary(of: mouse)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(6)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRowStyle())
        .help(L("Open this mouse's profile", "Bu farenin profilini aç"))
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
