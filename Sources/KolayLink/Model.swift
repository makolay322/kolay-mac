import AppKit
import KolayKit
import Network
import UserNotifications

struct Configuration: Codable {
    /// Public parts only; this Mac's private key stays in the keychain.
    var certificate: Data?
    var phone: Data?
    var phoneName = ""
}

private let store = Settings("Kolay Link")

/// A yes or no that is given once: by the user, the phone or a timeout.
@MainActor
final class Decision {
    private var result: Bool?
    private var waiter: CheckedContinuation<Bool, Never>?

    func resolve(_ value: Bool) {
        guard result == nil else { return }
        result = value
        waiter?.resume(returning: value)
        waiter = nil
    }

    func value() async -> Bool {
        if let result { return result }
        return await withCheckedContinuation { waiter = $0 }
    }
}

enum Pairing: Equatable {
    case closed
    /// "Add device" is open and no phone has come yet.
    case open
    case connecting
    case code(String, phone: String)
    case waiting
}

enum Report: Equatable {
    case none, paired, clipQueued, clipDelivered, clipReceived, clipEmpty, clipTooLong
    case fileQueued, fileDelivered, fileRefused, failed
    case receiving(String), received(String)

    var text: String? {
        switch self {
        case .none: return nil
        case .paired: return L("Phone paired.", "Telefon eşleşti.")
        case .clipQueued: return L("Text is ready. Tap “Get from Mac” on the phone.", "Metin hazır. Telefonda “Mac'ten al”a dokun.")
        case .clipDelivered: return L("The phone got the text.", "Telefon metni aldı.")
        case .clipReceived: return L("Text copied from the phone; cleared in 30 s.", "Telefondan metin panoya alındı; 30 sn sonra silinir.")
        case .clipEmpty: return L("There is no text on the clipboard.", "Panoda metin yok.")
        case .clipTooLong: return L("The text is longer than 256 KB.", "Metin 256 KB'tan uzun.")
        case .fileQueued: return L("File is ready. Tap “Get file” on the phone.", "Dosya hazır. Telefonda “Dosya al”a dokun.")
        case .fileDelivered: return L("The phone got the file.", "Telefon dosyayı aldı.")
        case .fileRefused: return L("This item cannot be sent. Pick one ordinary file.", "Bu öğe gönderilemez. Tek, normal bir dosya seç.")
        case .failed: return L("The transfer failed.", "Aktarım tamamlanamadı.")
        case .receiving(let name): return L("Receiving \(name)…", "\(name) alınıyor…")
        case .received(let name): return L("Saved to Downloads: \(name)", "İndirilenler'e kaydedildi: \(name)")
        }
    }
}

@MainActor
final class LinkModel: NSObject, ObservableObject {
    /// How long a queued text or file waits for the phone.
    private static let life: TimeInterval = 120

    @Published private(set) var configuration = store.load(Configuration())
    @Published private(set) var pairing = Pairing.closed
    @Published private(set) var status = Report.none
    @Published private(set) var port: UInt16?
    @Published private(set) var listening = true
    @Published private(set) var notificationsAllowed = true
    /// A file is being dragged over the panel.
    @Published var dropping = false
    /// Brings the panel to the front when a code has to be compared.
    var showCode: () -> Void = {}

    let name = String((Host.current().localizedName ?? "Mac").prefix(32))
    private(set) var certificate = Data()
    private var identity: Identity?
    private var listener: NWListener?
    private var connections = 0
    private var decision: Decision?
    private var pairingTimer: Task<Void, Never>?
    private var text: (id: String, text: String, until: Date)?
    private var file: (item: Outgoing, until: Date)?
    private var clearTimer: Timer?
    private var copiedChange: Int?

    var pinned: Data? { configuration.phone }

    // MARK: - Listening

    /// The port is open only while a phone is paired or "Add device" is open.
    func refresh() {
        guard configuration.phone != nil || pairing != .closed else {
            listener?.cancel()
            listener = nil
            port = nil
            return
        }
        if listener == nil { listen(on: Proto.defaultPort) }
    }

    private func listen(on wanted: UInt16) {
        do {
            if identity == nil {
                let loaded = try Identity.load(configuration.certificate,
                                               keyFile: store.directory.appendingPathComponent("key"))
                identity = loaded
                certificate = loaded.certificate
                if configuration.certificate != loaded.certificate {
                    // A new key: the phone pinned the old one and has to pair again.
                    configuration.certificate = loaded.certificate
                    store.save(configuration)
                }
            }
            let tls = NWProtocolTLS.Options()
            let options = tls.securityProtocolOptions
            guard let local = sec_identity_create(identity!.identity) else { throw Proto.Failure("identity") }
            sec_protocol_options_set_local_identity(options, local)
            sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
            sec_protocol_options_set_peer_authentication_required(options, true)
            sec_protocol_options_set_tls_resumption_enabled(options, false)
            // Any certificate passes the handshake; the pin is compared byte for byte afterwards.
            sec_protocol_options_set_verify_block(options, { _, _, done in done(true) }, .global())
            let parameters = NWParameters(tls: tls)
            parameters.allowLocalEndpointReuse = true

            let listener = try NWListener(using: parameters, on: wanted == 0 ? .any : NWEndpoint.Port(rawValue: wanted)!)
            listener.service = NWListener.Service(name: name, type: Proto.service,
                                                  txtRecord: NWTXTRecord(["v": "1"]))
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                MainActor.assumeIsolated {
                    guard let self, let listener, listener === self.listener else { return }
                    switch state {
                    case .ready:
                        self.listening = true
                        self.port = listener.port?.rawValue
                    case .failed(let error):
                        NSLog("link: listener failed: \(error)")
                        listener.cancel()
                        self.listener = nil
                        if error == .posix(.EADDRINUSE), wanted != 0 { return self.listen(on: 0) }
                        self.listening = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.refresh() }
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] new in
                MainActor.assumeIsolated {
                    guard let self, self.connections < 8 else { return new.cancel() }
                    self.connections += 1
                    let session = Session(connection: Connection(new), model: self)
                    Task.detached {
                        await session.run()
                        await MainActor.run { self.connections -= 1 }
                    }
                }
            }
            self.listener = listener
            listener.start(queue: .main)
        } catch {
            NSLog("link: cannot listen: \(error)")
            listening = false
        }
    }

    // MARK: - Pairing

    func openPairing() {
        guard pairing == .closed else { return }
        status = .none
        pairing = .open
        askForNotifications()
        refresh()
        pairingTimer = Task {
            try? await Task.sleep(for: .seconds(120))
            if !Task.isCancelled, pairing == .open { closePairing() }
        }
    }

    func closePairing() {
        decision?.resolve(false)
        decision = nil
        pairingTimer?.cancel()
        pairing = .closed
        refresh()
    }

    /// nil lets the phone go on; otherwise the code of the refusal.
    func beginPairing() -> String? {
        switch pairing {
        case .closed: return "not_pairing"
        case .open:
            pairing = .connecting
            return nil
        default: return "busy"
        }
    }

    func ask(_ code: String, _ phone: String) -> Decision {
        let decision = Decision()
        guard pairing == .connecting else {
            decision.resolve(false)
            return decision
        }
        self.decision = decision
        pairing = .code(code, phone: phone)
        showCode()
        return decision
    }

    func answer(_ same: Bool) { decision?.resolve(same) }
    func waitingForPhone() { pairing = .waiting }

    func endPairing() {
        // A phone that gave up before the code leaves the window open for another try.
        if pairing == .connecting { pairing = .open } else if pairing != .closed { closePairing() }
    }

    func paired(_ phone: Data, _ name: String) {
        drop()
        configuration.phone = phone
        configuration.phoneName = name
        store.save(configuration)
        status = .paired
        // macOS asks about Downloads at first use; better now than while the phone waits for a file.
        Task.detached {
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            _ = try? FileManager.default.contentsOfDirectory(atPath: downloads.path)
        }
    }

    func forget() {
        drop()
        configuration.phone = nil
        configuration.phoneName = ""
        store.save(configuration)
        status = .none
        refresh()
    }

    /// Queued items belong to one pairing.
    private func drop() {
        text = nil
        file = nil
    }

    // MARK: - Clipboard

    /// Queues the Mac's clipboard text for the phone to fetch.
    func sendClipboard() {
        guard configuration.phone != nil else { return }
        guard let copied = NSPasteboard.general.string(forType: .string), !copied.isEmpty else { return status = .clipEmpty }
        guard Proto.validText(copied) else { return status = .clipTooLong }
        let id = UUID().uuidString
        text = (id, copied, Date() + Self.life)
        status = .clipQueued
        expire { if self.text?.id == id { self.text = nil } else { return false }; return true }
    }

    var pendingText: (id: String, text: String)? {
        guard let text, text.until > Date() else { return nil }
        return (text.id, text.text)
    }

    func delivered(text id: String) {
        if text?.id == id { text = nil }
        status = .clipDelivered
    }

    /// Text from the phone: marked as sensitive and cleared again after 30 seconds.
    func received(_ incoming: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        let item = NSPasteboardItem()
        item.setString(incoming, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        pasteboard.writeObjects([item])
        copiedChange = pasteboard.changeCount
        status = .clipReceived
        clearTimer?.invalidate()
        let timer = Timer(timeInterval: 30, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearCopied() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clearTimer = timer
    }

    /// Only if the clipboard still holds what we put there.
    func clearCopied() {
        if let copiedChange, NSPasteboard.general.changeCount == copiedChange { NSPasteboard.general.clearContents() }
        copiedChange = nil
        clearTimer?.invalidate()
    }

    // MARK: - Files

    func queue(_ url: URL) {
        guard configuration.phone != nil else { return }
        do {
            let item = try Outgoing(url)
            file = (item, Date() + Self.life)
            status = .fileQueued
            expire { if self.file?.item.id == item.id { self.file = nil } else { return false }; return true }
        } catch {
            status = .fileRefused
        }
    }

    var pendingFile: Outgoing? {
        guard let file, file.until > Date() else { return nil }
        return file.item
    }

    func delivered(file id: String) {
        if file?.item.id == id { file = nil }
        status = .fileDelivered
    }

    func received(file: URL) {
        status = .received(file.lastPathComponent)
        // Makes the Downloads stack in the Dock notice it.
        DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: file.path)
        post(title: L("File from the phone", "Telefondan dosya"), subtitle: nil, body: file.lastPathComponent)
    }

    func report(_ report: Report) { status = report }

    /// Forgets a queued item after two minutes and clears its line on the panel.
    private func expire(_ remove: @escaping () -> Bool) {
        Task {
            try? await Task.sleep(for: .seconds(Self.life))
            if remove() { status = .none }
        }
    }

    // MARK: - Notifications

    /// User notifications need an app bundle; a bare binary has none.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    func start() {
        center?.delegate = self
        if configuration.phone != nil { askForNotifications() }
        refresh()
    }

    func askForNotifications() {
        center?.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            Task { @MainActor in self?.notificationsAllowed = granted }
        }
    }

    func checkNotifications() {
        center?.getNotificationSettings { [weak self] settings in
            let denied = settings.authorizationStatus == .denied
            Task { @MainActor in self?.notificationsAllowed = !denied }
        }
    }

    func notify(package: String, title: String, body: String) {
        post(title: title.isEmpty ? package : title, subtitle: title.isEmpty ? nil : package, body: body)
    }

    private func post(title: String, subtitle: String?, body: String) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        if let subtitle { content.subtitle = subtitle }
        content.body = body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func stop() {
        clearCopied()
        listener?.cancel()
        listener = nil
    }
}

extension LinkModel: UNUserNotificationCenterDelegate {
    /// Also shown while the panel has the focus.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }
}
