import AppKit
import KolayKit
import SwiftUI
import UniformTypeIdentifiers

struct PanelView: View {
    @ObservedObject var model: LinkModel

    var body: some View {
        if !model.listening {
            Card {
                Label(L("Link cannot listen on the network.", "Link ağı dinleyemiyor."),
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
        if model.pairing != .closed {
            pairingCard
        } else if model.configuration.phone == nil {
            Card {
                Text(L("Share the clipboard, files and notifications with an Android phone running Kolay Link. Both must be on the same network.",
                       "Kolay Link yüklü bir Android telefonla pano, dosya ve bildirim paylaş. İkisi aynı ağda olmalı."))
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("Add device…", "Cihaz ekle…")) { model.openPairing() }
            }
        } else {
            paired
        }
        if let text = model.status.text {
            Hint(text)
        }
        if model.configuration.phone != nil, !model.notificationsAllowed {
            Card {
                Hint(L("Allow notifications for Kolay Mac to see the phone's notifications.",
                       "Telefon bildirimlerini görmek için Kolay Mac'e bildirim izni ver."))
                Button(L("Open Notification settings", "Bildirim ayarlarını aç")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                }
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder private var paired: some View {
        Card {
            HStack {
                Label(model.configuration.phoneName.isEmpty ? L("Phone", "Telefon") : model.configuration.phoneName,
                      systemImage: "iphone")
                Spacer()
                Button(L("Unpair", "Eşleşmeyi kaldır")) { model.forget() }.controlSize(.small)
            }
            if let address { Hint(address) }
        }
        Button { model.sendClipboard() } label: {
            Label(L("Send clipboard  ⌃⌥C", "Panoyu gönder  ⌃⌥C"), systemImage: "doc.on.clipboard")
                .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        VStack(spacing: 6) {
            Image(systemName: "arrow.up.doc").font(.title2)
            Text(L("Drop one file here", "Bir dosyayı buraya bırak"))
            Button(L("Choose file…", "Dosya seç…")) { chooseFile() }.controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(.quaternary.opacity(model.dropping ? 1 : 0.5), in: RoundedRectangle(cornerRadius: 10))
        .onDrop(of: [.fileURL], isTargeted: $model.dropping) { providers in
            guard providers.count == 1, let provider = providers.first else {
                model.report(.fileRefused)
                return false
            }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in model.queue(url) }
            }
            return true
        }
        Hint(L("Queued text and files wait two minutes. Files from the phone land in Downloads.",
               "Bekleyen metin ve dosya iki dakika tutulur. Telefondan gelen dosyalar İndirilenler'e iner."))
    }

    @ViewBuilder private var pairingCard: some View {
        Card {
            switch model.pairing {
            case .code(let code, let phone):
                Text(L("Does \(phone) show the same code?", "\(phone) aynı kodu gösteriyor mu?"))
                Text(code.prefix(3) + " " + code.suffix(3))
                    .font(.system(size: 34, weight: .semibold, design: .monospaced))
                    .frame(maxWidth: .infinity)
                HStack {
                    Button(L("It differs", "Farklı")) { model.answer(false) }
                    Spacer()
                    Button(L("Same code", "Kod aynı")) { model.answer(true) }.buttonStyle(.borderedProminent)
                }
            case .waiting:
                Text(L("Confirm on the phone too.", "Telefonda da onayla."))
                ProgressView().controlSize(.small)
            default:
                Text(L("On the phone, open Link and pick this Mac.", "Telefonda Link'i aç ve bu Mac'i seç."))
                    .fixedSize(horizontal: false, vertical: true)
                Text(model.name).font(.headline)
                if let address { Hint(address) }
                HStack {
                    ProgressView().controlSize(.small)
                    Spacer()
                    Button(L("Cancel", "Vazgeç")) { model.closePairing() }.controlSize(.small)
                }
            }
        }
    }

    /// For typing into the phone when it cannot find the Mac by itself.
    private var address: String? {
        guard let port = model.port else { return nil }
        let addresses = localAddresses().map { port == Proto.defaultPort ? $0 : "\($0):\(port)" }
        guard !addresses.isEmpty else { return nil }
        return L("Manual address: ", "Elle adres: ") + addresses.joined(separator: ", ")
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { model.queue(url) }
    }
}

/// IPv4 addresses of the interfaces that are up, without loopback and self-assigned ones.
private func localAddresses() -> [String] {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return [] }
    defer { freeifaddrs(list) }
    var result: [String] = []
    for pointer in sequence(first: list, next: { $0?.pointee.ifa_next }) {
        guard let entry = pointer?.pointee, let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
              entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0,
                          NI_NUMERICHOST) == 0 else { continue }
        let text = String(cString: host)
        if !text.hasPrefix("169.254.") { result.append(text) }
    }
    return result
}
