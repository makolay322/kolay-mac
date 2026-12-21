import Foundation

/// JSON settings stored in ~/Library/Application Support/<app name>/settings.json.
public enum Settings {
    public static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent(Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "Kolay")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public static var file: URL { directory.appendingPathComponent("settings.json") }

    public static func load<T: Decodable>(_ fallback: T) -> T {
        guard let data = try? Data(contentsOf: file) else { return fallback }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            NSLog("settings ignored: \(error)")
            try? FileManager.default.copyItem(at: file, to: file.appendingPathExtension("invalid"))
            return fallback
        }
    }

    public static func save<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(value).write(to: file, options: .atomic)
        } catch {
            NSLog("settings not saved: \(error)")
        }
    }
}
