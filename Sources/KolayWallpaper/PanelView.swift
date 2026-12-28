import KolayKit
import SwiftUI

struct PanelView: View {
    @ObservedObject var model: WallpaperModel

    var body: some View {
        HStack(spacing: 6) {
            choice(nil, L("Off", "Kapalı"))
            choice(Theme.system.id, Theme.system.name)
        }
        .fixedSize(horizontal: false, vertical: true)
        group(L("Light", "Açık"), Theme.light)
        group(L("Dark", "Koyu"), Theme.dark)
        Card {
            Toggle(isOn: $model.configuration.pauseOnBattery) {
                Text(L("Pause on battery", "Pildeyken duraklat")).frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small)
            Hint(L("Also stands still while the desktop is covered or the screen is locked.",
                   "Masaüstü örtülüyken ve ekran kilitliyken de durur."))
        }
    }

    private func choice(_ id: String?, _ name: String) -> some View {
        ChoiceButton(name, selected: model.configuration.theme == id) { model.configuration.theme = id }
    }

    @ViewBuilder private func group(_ title: String, _ themes: [Theme]) -> some View {
        Text(title).font(.headline)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(themes) { choice($0.id, $0.name) }
        }
    }
}
