import Foundation

/// JSON settings stored in ~/Library/Application Support/<folder>/settings.json.
/// The folders keep the names of the separate apps the modules came from.
public struct Settings {
    private let folder: String
    public init(_ folder: String) { self.folder = folder }

    public var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent(folder)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public var file: URL { directory.appendingPathComponent("settings.json") }

    public func load<T: Decodable>(_ fallback: T) -> T {
        guard let data = try? Data(contentsOf: file) else { return fallback }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            NSLog("settings ignored: \(error)")
            try? FileManager.default.copyItem(at: file, to: file.appendingPathExtension("invalid"))
            return fallback
        }
    }

    public func save<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(value).write(to: file, options: .atomic)
        } catch {
            NSLog("settings not saved: \(error)")
        }
    }
}
