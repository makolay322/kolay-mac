import AppKit
import Security

/// Self-updater backed by GitHub Releases. Each app publishes releases tagged
/// `<prefix>-v<version>` carrying a zip of the app bundle. A downloaded bundle is
/// installed only if it satisfies the running app's designated requirement, i.e.
/// it has the same identifier and is signed with the same certificate.
public final class Updater {
    static let repository = "makolay322/kolay-mac"

    struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private let prefix: String
    private var timer: Timer?
    private var busy = false

    public init(prefix: String) { self.prefix = prefix }

    public func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.check(interactive: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            self?.check(interactive: false)
        }
    }

    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        candidate.compare(current, options: .numeric) == .orderedDescending
    }

    public func check(interactive: Bool) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                if let (version, url) = try await latest(), Self.isNewer(version, than: Bundle.main.version) {
                    NSLog("updating to \(version)")
                    try await install(url)
                } else if interactive {
                    alert(L("You're up to date", "Güncelsiniz"), "\(Bundle.main.name) \(Bundle.main.version)")
                }
            } catch {
                NSLog("update failed: \(error.localizedDescription)")
                if interactive { alert(L("Update failed", "Güncelleme başarısız"), error.localizedDescription) }
            }
        }
    }

    @MainActor private func alert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func latest() async throws -> (String, URL)? {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repository)/releases?per_page=100")!)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure(L("GitHub did not answer", "GitHub yanıt vermedi"))
        }
        let tag = prefix + "-v"
        return try JSONDecoder().decode([Release].self, from: data)
            .filter { !$0.draft && !$0.prerelease && $0.tag_name.hasPrefix(tag) }
            .compactMap { release in
                release.assets.first { $0.name.hasSuffix(".zip") }
                    .map { (String(release.tag_name.dropFirst(tag.count)), $0.browser_download_url) }
            }
            .max { Self.isNewer($1.0, than: $0.0) }
    }

    private func install(_ url: URL) async throws {
        let files = FileManager.default
        let target = Bundle.main.bundleURL
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? files.removeItem(at: work) }

        let (download, _) = try await URLSession.shared.download(from: url)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", download.path, work.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0,
              let app = try files.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "app" })
        else { throw Failure(L("The download is not a valid app", "İndirilen dosya geçerli bir uygulama değil")) }

        try verify(app)
        _ = try files.replaceItemAt(target, withItemAt: app)

        await MainActor.run { Relaunch.now() }
    }

    private func verify(_ app: URL) throws {
        var me: SecCode?
        var myStatic: SecStaticCode?
        var requirement: SecRequirement?
        var candidate: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &myStatic) == errSecSuccess, let myStatic,
              SecCodeCopyDesignatedRequirement(myStatic, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &candidate) == errSecSuccess, let candidate,
              SecStaticCodeCheckValidity(candidate, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate),
                                         requirement) == errSecSuccess
        else { throw Failure(L("Signature check failed; update rejected", "İmza doğrulanamadı; güncelleme reddedildi")) }
        let version = Bundle(url: app)?.version ?? "0"
        guard Self.isNewer(version, than: Bundle.main.version) else {
            throw Failure(L("The download is not newer", "İndirilen sürüm daha yeni değil"))
        }
    }
}

public enum Relaunch {
    /// Quits and opens the app again once this process has gone.
    public static func now() {
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"",
                              "relaunch", "\(getpid())", Bundle.main.bundlePath]
        try? relaunch.run()
        NSApp.terminate(nil)
    }
}
