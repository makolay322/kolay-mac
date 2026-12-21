import AppKit
import KolayKit
import SwiftUI

/// `--render <folder>`: draws the panel and the profile window to PNG files with sample
/// mice. Works on a temporary copy of the settings; touches no device and saves nothing.
func renderPreviews(to path: String?) -> Int32 {
    guard let path else {
        print("usage: --render <folder>")
        return 2
    }
    let folder = URL(fileURLWithPath: path)
    // `L` reads the preferred languages; this only lasts for this process.
    UserDefaults.standard.setVolatileDomain(
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            .merging(["AppleLanguages": ["tr"], "AppleLocale": "tr_TR"]) { _, new in new },
        forName: UserDefaults.argumentDomain
    )
    NSApplication.shared.setActivationPolicy(.prohibited)

    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("kolay-mouse-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: copy) }
        let state = ConfigurationState.shared
        if FileManager.default.fileExists(atPath: state.configurationPath.path) {
            try FileManager.default.copyItem(at: state.configurationPath, to: copy)
            state.configuration = try Configuration.load(from: copy)
        }

        let naga = Mouse(
            identity: .init([.init(vendorID: 0x68E, productID: 0xB5, productName: "Naga V2 HS", serialNumber: nil, category: [.mouse])]),
            name: "Naga V2 HS", isConnected: true, isActive: true, battery: 80
        )
        let magic = Mouse(
            identity: .init([.init(vendorID: 0x4C, productID: 0x323, productName: "Magic Mouse", serialNumber: nil, category: [.mouse])]),
            name: "Magic Mouse", isConnected: true, battery: 64
        )
        let store = MouseStore(connected: [naga, magic])
        let status = AppStatus()
        let navigation = ProfileNavigation()
        let shell = PanelApp(symbol: "computermouse", updatePrefix: "mouse", width: 330)
        shell.openSettings = {}
        shell.content = { AnyView(MousePanel(store: store, status: status)) }

        func save(_ view: some View, _ name: String, dark: Bool = false) throws {
            try render(view, dark: dark).write(to: folder.appendingPathComponent(name + ".png"))
            print(folder.appendingPathComponent(name + ".png").path)
        }
        func window(height: CGFloat) -> some View {
            ProfileWindow(store: store, status: status, navigation: navigation).frame(width: 800, height: height)
        }

        try save(shell.panel(), "panel")
        try save(shell.panel(), "panel-dark", dark: true)
        store.selection = naga.id
        try save(window(height: 1260), "profile-naga-as-saved")

        // Assign some keys, so that the pictures show a profile in use.
        for (keyCode, action) in [
            (0x12, ButtonAction.arg0(.mouseButtonBack)), (0x13, .arg0(.mouseButtonForward)),
            (0x14, .arg1(.keyPress([.command, .c]))), (0x15, .arg1(.keyPress([.command, .v]))),
            (0x17, .arg0(.missionControl)), (0x18, .arg0(.mediaPlayPause))
        ] {
            store.edit(naga) { $0.setAction(action, ofButton: SideKey.buttonNumber(keyCode: CGKeyCode(keyCode))!, inherited: $1) }
        }
        store.edit(magic) { own, inherited in
            own.scrolling.reverse.vertical = false
            own.setPointerTrackingSpeed(1.5, inherited: inherited)
        }
        try save(window(height: 1260), "profile-naga")
        try save(window(height: 1260), "profile-naga-dark", dark: true)
        store.selection = magic.id
        try save(window(height: 1000), "profile-magic-mouse")
        navigation.showsAdvanced = true
        try save(window(height: 680), "advanced")
        try save(ActionChooser(
            title: "Yan tuş 1", defaultTitle: "Rakamını yaz (varsayılan)", current: .arg0(.mouseButtonBack)
        ) { _ in }, "action-chooser")

        status.pause = .init(
            reason: "İzin bekleniyor: Sistem Ayarları › Erişilebilirlik altında Kolay Mouse'a izin verin.",
            actionTitle: "Sistem Ayarları'nı aç"
        )
        let disconnected = MouseStore(connected: [magic])
        shell.content = { AnyView(MousePanel(store: disconnected, status: status)) }
        try save(shell.panel(), "panel-no-permission-naga-disconnected")
        return 0
    } catch {
        print("render failed: \(error)")
        return 1
    }
}

/// Draws in a window that is never shown.
private func render(_ view: some View, dark: Bool) throws -> Data {
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
    let window = NSWindow(contentRect: .init(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = appearance
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    // Lets SwiftUI finish its updates.
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
    host.layoutSubtreeIfNeeded()
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2), pixelsHigh: Int(host.bounds.height * 2),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    ) else { throw CocoaError(.fileWriteUnknown) }
    bitmap.size = host.bounds.size
    host.cacheDisplay(in: host.bounds, to: bitmap)
    guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return data
}
