import KolayKit
import SwiftUI

struct Configuration: Codable {
    /// nil: the wallpaper is left alone.
    var theme: String? = "kutup"
    var pauseOnBattery = true

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        theme = try values.decodeIfPresent(String.self, forKey: .theme)
        pauseOnBattery = try values.decodeIfPresent(Bool.self, forKey: .pauseOnBattery) ?? true
    }
}

final class WallpaperModel: ObservableObject {
    private let store = Settings("Kolay Wallpaper")
    let desktop = Desktop()
    @Published var configuration = Configuration() {
        didSet {
            store.save(configuration)
            push()
        }
    }

    init() {
        configuration = store.load(Configuration())
    }

    func push() {
        desktop.pauseOnBattery = configuration.pauseOnBattery
        desktop.theme = configuration.theme
    }
}

public enum WallpaperTool {
    public static let title = L("Wallpaper", "Duvar Kâğıdı")

    public static func module(_ shell: PanelApp) -> Module {
        let model = WallpaperModel()
        var module = Module("wallpaper", title, symbol: "photo") { AnyView(PanelView(model: model)) }
        module.start = {
            model.desktop.start()
            model.push()
        }
        module.stop = { model.desktop.stop() }
        return module
    }

    public static func render(to directory: URL) {
        Preview.render(AnyView(VStack(alignment: .leading, spacing: 8) { PanelView(model: WallpaperModel()) }
            .padding(12).frame(width: 380)), "wallpaper", to: directory)
    }
}
