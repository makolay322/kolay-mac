import CoreGraphics
import KolayKit
import SwiftUI

func panelContent(_ controller: Controller) -> AnyView { AnyView(DisplayPanel(controller: controller)) }
func settingsContent(_ controller: Controller) -> AnyView { AnyView(DisplaySettings(controller: controller)) }

func percent(_ value: Int) -> String { L("\(value)%", "%\(value)") }

private struct DisplayPanel: View {
    @ObservedObject var controller: Controller

    var body: some View {
        if controller.configuration.mediaKeys && !controller.trusted {
            Card {
                Label(L("Permission needed for the keys", "Tuşlar için izin gerekiyor"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Hint(L("The brightness and volume keys work once Kolay Display is allowed under Accessibility.",
                       "Parlaklık ve ses tuşları, Erişilebilirlik listesinde Kolay Display açılınca çalışır."))
                Button(L("Open Accessibility settings", "Erişilebilirlik ayarlarını aç")) { Accessibility.openSettings() }
            }
        }
        if let screen = controller.screen {
            ScreenPicker(controller: controller, screen: screen)
            Card { LevelControls(controller: controller, screen: screen) }
            Card {
                ResolutionPicker(controller: controller, screen: screen)
                RatePicker(controller: controller, screen: screen)
                HiDPISwitch(controller: controller, screen: screen)
            }
        } else {
            Hint(L("No display found.", "Ekran bulunamadı."))
        }
    }
}

/// Name of the display, or a choice when there are several.
private struct ScreenPicker: View {
    @ObservedObject var controller: Controller
    let screen: Screen

    var body: some View {
        if controller.screens.count > 1 {
            Picker("", selection: Binding(get: { screen.id }, set: { controller.selected = $0 })) {
                ForEach(controller.screens) { Text($0.name).tag($0.id) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        } else {
            Hint(screen.name)
        }
    }
}

private struct LevelControls: View {
    @ObservedObject var controller: Controller
    let screen: Screen

    private func supported(_ control: Control) -> String? {
        screen.monitor.map { "\($0)-\(control.rawValue)" }.flatMap { controller.maxima[$0] == nil ? nil : $0 }
    }

    var body: some View {
        if let key = supported(.brightness) {
            MonitorSlider(controller: controller, control: .brightness, key: key)
        } else {
            Label(Control.brightness.title, systemImage: Control.brightness.symbol).foregroundStyle(.secondary)
            if screen.builtIn {
                Hint(L("macOS adjusts the built-in display.", "Dahili ekranın parlaklığını macOS ayarlar."))
            } else {
                Hint(L("This monitor does not answer. Turn on DDC/CI in the monitor's own menu, or connect it without an adapter.",
                       "Monitör yanıt vermiyor. Monitörün kendi menüsünden DDC/CI'yi aç ya da kabloyu adaptörsüz bağla."))
                Button(L("Try again", "Yeniden dene")) { controller.refresh() }
            }
        }
        if let key = supported(.volume) {
            MonitorSlider(controller: controller, control: .volume, key: key)
        }
        if let device = controller.output, controller.needsSoftwareVolume(device) {
            if controller.configuration.softwareVolume {
                StepSlider(L("Volume", "Ses") + " · " + device.name, icon: Control.volume.symbol, value: Binding(
                    get: { Int((controller.softwarePosition(device) * 100).rounded()) },
                    set: { controller.setSoftware(device, Double($0) / 100) }), in: 0...100, format: percent)
                Hint(L("The monitor has no volume control, so the Mac lowers the sound.",
                       "Monitörün ses ayarı yok; sesi Mac kısıyor."))
            } else {
                Label(Control.volume.title, systemImage: Control.volume.symbol).foregroundStyle(.secondary)
                Hint(L("The monitor has no volume control. The Mac can lower the sound instead.",
                       "Monitörün ses ayarı yok. İstersen sesi Mac kısabilir."))
                Button(L("Turn on software volume", "Yazılımla ses ayarını aç")) { controller.setSoftwareVolume(true) }
            }
        }
    }
}

private struct MonitorSlider: View {
    @ObservedObject var controller: Controller
    let control: Control
    let key: String

    var body: some View {
        let stops = controller.stops(key)
        let top = Double(max(controller.maxima[key] ?? 1, 1))
        StepSlider(control.title, icon: control.symbol,
                   value: Binding(get: { controller.stop(key) }, set: { controller.setStop(key, $0) }),
                   in: 0...(stops.count - 1),
                   format: { percent(Int((Double(stops[min($0, stops.count - 1)]) * 100 / top).rounded())) })
    }
}

private struct ResolutionPicker: View {
    @ObservedObject var controller: Controller
    let screen: Screen

    var body: some View {
        let sizes = screen.shortList, recommended = screen.recommended
        Text(L("Size of text and windows", "Yazı ve pencere boyutu"))
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(sizes, id: \.self) { size in
                ChoiceButton(size.title, caption: caption(size, sizes, recommended), selected: size == screen.size) {
                    guard size != screen.size, let mode = screen.mode(for: size) else { return }
                    controller.choose(screen.id, mode)
                }
            }
        }
    }

    private func caption(_ size: Screen.Size, _ sizes: [Screen.Size], _ recommended: Screen.Size?) -> String {
        if size == recommended { return L("Recommended", "Önerilen") }
        if size == sizes.first { return L("Largest text", "En büyük yazı") }
        if size == sizes.last { return L("Most space", "En geniş alan") }
        return " "
    }
}

private struct RatePicker: View {
    @ObservedObject var controller: Controller
    let screen: Screen

    var body: some View {
        let rates = screen.rates
        if !rates.isEmpty {
            Text(L("Refresh rate (Hz)", "Yenileme hızı (Hz)")).padding(.top, 4)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: min(max(rates.count, 1), 5)), spacing: 6) {
                ForEach(rates, id: \.number) { mode in
                    ChoiceButton("\(mode.hertz)", selected: mode.hertz == screen.current.hertz) {
                        if mode.hertz != screen.current.hertz { controller.choose(screen.id, mode) }
                    }
                }
            }
        }
    }
}

private struct HiDPISwitch: View {
    @ObservedObject var controller: Controller
    let screen: Screen

    var body: some View {
        let isOn = screen.current.resolution.hiDPI, others = screen.counterparts
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(L("Sharp text (HiDPI)", "Keskin yazı (HiDPI)"))
                Spacer()
                Toggle("", isOn: Binding(get: { isOn }, set: { on in
                    guard on != isOn, let mode = Modes.best(others, near: screen.current.hertz) else { return }
                    controller.choose(screen.id, mode)
                }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden()
                .disabled(others.isEmpty)
            }
            if others.isEmpty {
                Hint(isOn ? L("Always on at this size.", "Bu boyutta hep açık.")
                          : L("Not available at this size.", "Bu boyutta kullanılamıyor."))
            } else {
                Hint(L("Draws at double resolution, so letters look smoother.", "İki kat çözünürlükte çizer; harfler daha pürüzsüz görünür."))
            }
        }
        .padding(.top, 4)
    }
}

// MARK: settings

private struct DisplaySettings: View {
    @ObservedObject var controller: Controller

    private struct Entry: Identifiable {
        let id: String
        let control: Control
    }

    private var entries: [Entry] {
        guard let monitor = controller.screen?.monitor else { return [] }
        return Control.allCases.map { Entry(id: "\(monitor)-\($0.rawValue)", control: $0) }
            .filter { controller.maxima[$0.id] != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let screen = controller.screen { ScreenPicker(controller: controller, screen: screen) }
            if !entries.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("How the sliders respond", "Kaydırıcılar nasıl tepki versin?")).font(.headline)
                    Hint(L("Eyes and ears notice small changes most at low levels. A softer start gives finer steps there.",
                           "Göz ve kulak, düşük seviyelerdeki küçük değişimleri daha çok fark eder. Yumuşak başlangıç orada daha ince ayar sağlar."))
                    if entries.count > 1 {
                        Picker("", selection: $controller.edited) {
                            ForEach(entries) { Text($0.control.title).tag($0.control) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    if let entry = entries.first(where: { $0.control == controller.edited }) ?? entries.first {
                        CurveEditor(controller: controller, control: entry.control, key: entry.id)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Keys and sound", "Tuşlar ve ses")).font(.headline)
                Card {
                    SwitchRow(L("Brightness and volume keys control the monitor", "Parlaklık ve ses tuşları monitörü ayarlasın"),
                              L("Hold ⇧⌥ for the smallest step.", "En küçük adım için ⇧⌥ ile birlikte bas."),
                              isOn: Binding(get: { controller.configuration.mediaKeys }, set: {
                                  controller.configuration.mediaKeys = $0
                                  controller.save()
                              }))
                    Divider()
                    SwitchRow(L("Software volume", "Yazılımla ses ayarı"),
                              L("When the monitor has no volume control, the Mac lowers the sound instead.",
                                "Monitörün ses ayarı yoksa sesi Mac kısar."),
                              isOn: Binding(get: { controller.configuration.softwareVolume }, set: { controller.setSoftwareVolume($0) }))
                }
            }
            if let screen = controller.screen {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Other resolutions", "Diğer çözünürlükler")).font(.headline)
                    Card {
                        Picker(L("Resolution", "Çözünürlük"), selection: Binding(get: { screen.current.resolution }, set: { resolution in
                            let modes = screen.modes.filter { $0.resolution == resolution }
                            guard resolution != screen.current.resolution,
                                  let mode = Modes.best(modes, near: screen.current.hertz) else { return }
                            controller.choose(screen.id, mode)
                        })) {
                            ForEach(screen.allResolutions, id: \.self) { Text($0.title).tag($0) }
                        }
                        Hint(L("Everything the display accepts, including older shapes. The panel shows only the useful ones.",
                               "Ekranın kabul ettiği her şey, eski oranlar dahil. Panelde yalnız işe yarayanlar görünür."))
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 440)
    }
}

private struct SwitchRow: View {
    let title: String
    let hint: String
    @Binding var isOn: Bool

    init(_ title: String, _ hint: String, isOn: Binding<Bool>) {
        self.title = title
        self.hint = hint
        _isOn = isOn
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Hint(hint)
            }
            Spacer()
            Toggle(title, isOn: $isOn).toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
    }
}

private struct CurveEditor: View {
    @ObservedObject var controller: Controller
    let control: Control
    let key: String

    private static let presets: [(gamma: Double, en: String, tr: String)] = [
        (0.6, "Fast", "Hızlı"), (1.0, "Even", "Eşit"), (1.6, "Gentle", "Az yumuşak"),
        (2.2, "Soft", "Yumuşak"), (3.0, "Very soft", "Çok yumuşak"),
    ]

    var body: some View {
        let curve = controller.curve(key)
        let top = Int(controller.maxima[key] ?? 1)
        Card {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(control.title, systemImage: control.symbol)
                    Hint(explanation(curve.gamma))
                    Hint(L("\(controller.stops(key).count) slider steps (the monitor has \(top + 1)).",
                           "Kaydırıcıda \(controller.stops(key).count) adım var (monitörde \(top + 1))."))
                }
                Spacer(minLength: 0)
                CurvePreview(curve: curve, position: controller.configuration.positions[key] ?? 0)
                    .frame(width: 110, height: 66)
            }
            HStack(spacing: 6) {
                ForEach(Self.presets, id: \.gamma) { preset in
                    ChoiceButton(L(preset.en, preset.tr), selected: abs(curve.gamma - preset.gamma) < 0.05) {
                        controller.updateCurve(key) { $0.gamma = preset.gamma }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            StepSlider(L("Softness", "Yumuşaklık"), icon: "point.topleft.down.to.point.bottomright.curvepath", value: Binding(
                get: { Int((curve.gamma * 10).rounded()) },
                set: { step in
                    guard step != Int((curve.gamma * 10).rounded()) else { return controller.objectWillChange.send() }
                    controller.updateCurve(key) { $0.gamma = Double(step) / 10 }
                }), in: 4...40, format: { String(format: "%.1f", locale: Locale(identifier: L("en", "tr")), Double($0) / 10) })
            HStack(spacing: 16) {
                limit(L("Lowest", "En düşük"), "arrow.down.to.line", \.minimum, curve, top)
                limit(L("Highest", "En yüksek"), "arrow.up.to.line", \.maximum, curve, top)
            }
        }
    }

    private func limit(_ title: String, _ icon: String, _ field: WritableKeyPath<Curve, Double>, _ curve: Curve, _ top: Int) -> some View {
        let now = Int((curve[keyPath: field] * Double(top)).rounded())
        return StepSlider(title, icon: icon, value: Binding(get: { now }, set: { step in
            guard step != now else { return controller.objectWillChange.send() }
            controller.updateCurve(key) { $0[keyPath: field] = Double(step) / Double(max(top, 1)) }
        }), in: 0...top, format: { percent(Int((Double($0) * 100 / Double(max(top, 1))).rounded())) })
    }

    private func explanation(_ gamma: Double) -> String {
        if gamma < 0.95 { return L("Rises quickly at first, then slowly.", "Başta hızlı, sona doğru yavaş artar.") }
        if gamma <= 1.05 { return L("Every step is the same size.", "Her adım aynı büyüklükte.") }
        return L("Small steps at low levels, larger ones towards the top.", "Düşük seviyede küçük, yukarı doğru büyüyen adımlar.")
    }
}

/// Slider position from left to right, resulting level from bottom to top.
private struct CurvePreview: View {
    let curve: Curve
    let position: Double

    var body: some View {
        GeometryReader { area in
            let point = { (x: Double) in
                CGPoint(x: x * area.size.width, y: (1 - curve.level(x)) * area.size.height)
            }
            Path { path in
                path.move(to: point(0))
                for step in 1...40 { path.addLine(to: point(Double(step) / 40)) }
            }
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            Circle().fill(Color.accentColor).frame(width: 8, height: 8).position(point(position))
        }
        .padding(6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }
}

// MARK: previews

/// Draws the panel in the real, read-only state and with made-up displays. Never writes to hardware or settings.
func renderPreviews(_ controller: Controller, _ shell: PanelApp, to directory: URL) {
    shell.openSettings = {}
    let real = Controller()
    real.monitors = DDC.discover()
    real.reloadScreens()
    if let screen = real.screen {
        for size in screen.shortList {
            print(size.title, "->", screen.mode(for: size).map { "\($0.resolution.title) @ \($0.hertz)" } ?? "-",
                  "HiDPI:", screen.modes(size, hiDPI: true).map(\.hertz).sorted(),
                  "standard:", screen.modes(size, hiDPI: false).map(\.hertz).sorted())
        }
    }
    print("sizes:", real.screen?.shortList.map(\.title) ?? [], "recommended:", real.screen?.recommended?.title ?? "-")

    controller.configuration = Configuration()
    controller.configuration.curves["1-1-brightness"] = Curve(gamma: 1.6, minimum: 0, maximum: 1)
    controller.configuration.positions = ["1-1-brightness": 0.6, "1-1-volume": 0.35]
    controller.trusted = true
    controller.output = nil
    controller.maxima = ["1-1-brightness": 50, "1-1-volume": 100]
    let modes = real.screen?.modes ?? []
    let current = Choice(resolution: Resolution(width: 2048, height: 1152, hiDPI: true), hertz: 240)
    func sample(_ id: UInt32, _ name: String, _ monitor: String?, _ current: Choice) -> Screen {
        Screen(id: id, name: name, builtIn: false, monitor: monitor, current: current, modes: modes, millimetres: 601)
    }
    controller.screens = [sample(1, "Monitor", "1-1", current)]
    Preview.render(shell.panel(), "display-panel", to: directory)
    Preview.render(shell.panel(), "display-panel-dark", dark: true, to: directory)
    Preview.render(settingsContent(controller), "display-settings", to: directory)

    // Two displays, the selected one without DDC; sound goes to a display without volume control.
    controller.trusted = false
    controller.screens.append(sample(2, "TV", nil, Choice(resolution: Resolution(width: 2560, height: 1440, hiDPI: false), hertz: 120)))
    controller.selected = 2
    controller.output = OutputDevice(id: 0, uid: "sample", name: "TV", transport: 0x68646D69) // 'hdmi'
    controller.configuration.softwarePositions["sample"] = 0.7
    Preview.render(shell.panel(), "display-panel-no-ddc", to: directory)
}
