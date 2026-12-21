import KolayKit
import SwiftUI

/// The profile of one mouse. Every change goes through `MouseStore.edit` for this mouse only.
struct ProfilePage: View {
    @ObservedObject var store: MouseStore
    let mouse: Mouse
    /// Recording a button needs a running event tap.
    let canRecord: Bool
    /// Without a page, shows the overview.
    let openAdvanced: (AdvancedSettings?) -> Void

    private enum Question: String, Identifiable {
        case reset, forget
        var id: Self { self }
    }

    @ViewState private var newName: String?
    @ViewState private var question: Question?
    @ViewState private var isCopying = false
    /// The button whose action is being chosen.
    @ViewState private var choosing: Int?
    /// Buttons pressed under "Add another button" without an action yet.
    @ViewState private var addedButtons = [Int]()
    @ViewState private var isRecording = false

    private var profile: Scheme { store.profile(of: mouse) }

    var body: some View {
        header
        scrolling
        pointer
        if showsSideKeys { sideKeys }
        buttons
        footer
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: mouse.symbol)
                .font(.system(size: 24)).foregroundStyle(mouse.isConnected ? Color.white : .secondary)
                .frame(width: 46, height: 46)
                .background(mouse.isConnected ? Color.accentColor : Color.primary.opacity(0.1), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                if let name = newName {
                    TextField(L("Name", "Ad"), text: Binding(get: { name }, set: { newName = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                        .onSubmit(saveName)
                        .onExitCommand { newName = nil }
                } else {
                    HStack(spacing: 6) {
                        Text(mouse.name).font(.title2).fontWeight(.semibold).lineLimit(1)
                        Button { newName = mouse.name } label: { Image(systemName: "pencil") }
                            .buttonStyle(.borderless)
                            .help(L("Rename", "Yeniden adlandır"))
                    }
                }
                Text(mouse.status + " · " + store.summary(of: mouse)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if newName != nil { Button(L("Save", "Kaydet"), action: saveName) }
        }
    }

    private func saveName() {
        if let newName { store.rename(mouse, to: newName) }
        newName = nil
    }

    // MARK: Scrolling

    private var scrolling: some View {
        SettingsCard(L("Scrolling", "Kaydırma"), symbol: "arrow.up.arrow.down") {
            Setting(L("Direction", "Yön"),
                    mouse.isMagicMouse
                        ? L("Which way the page moves when you swipe down.", "Parmağınızı aşağı kaydırınca sayfa ne yöne gitsin?")
                        : L("Which way the page moves when you roll the wheel towards you.", "Tekerleği kendinize doğru çevirince sayfa ne yöne gitsin?")) {
                HStack(spacing: 8) {
                    let isNatural = store.scrollsNaturally(mouse)
                    ChoiceTile(L("Classic", "Klasik"), L("Page goes down, as on Windows", "Sayfa aşağı iner, Windows gibi"),
                               symbol: "arrow.down.doc", isSelected: !isNatural) { setNatural(false) }
                    ChoiceTile(L("Natural", "Doğal"), L("Page goes up, as on iPhone", "Sayfa yukarı çıkar, iPhone gibi"),
                               symbol: "hand.draw", isSelected: isNatural) { setNatural(true) }
                }
            }
            Divider()
            if mouse.isMagicMouse, !profile.isSmoothing {
                Text(L("Magic Mouse already scrolls smoothly, so there is no smoothness to choose.",
                       "Magic Mouse zaten akıcı kaydırır; ayrıca akıcılık seçmeye gerek yok."))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Setting(L("Smoothness", "Akıcılık"),
                        L("Turns the jumps of the wheel into fluid movement.", "Tekerleğin sıçramalarını akıcı harekete çevirir.")) {
                    HStack(spacing: 8) {
                        ForEach(ScrollFeel.allCases) { feel in
                            ChoiceTile(feel.title, feel.explanation, isSelected: profile.scrollFeel == feel) {
                                let effective = profile
                                guard effective.scrollFeel != feel else { return }
                                store.edit(mouse) { own, _ in own.setScrollFeel(feel, effective: effective) }
                            }
                        }
                    }
                    if profile.scrollFeel == nil {
                        HStack(spacing: 4) {
                            Text(L("Your own fine-tuned setting is in use.", "Kendi ince ayarınız kullanılıyor."))
                                .foregroundStyle(.secondary)
                            Button(L("Show", "Göster")) { openAdvanced(.scrolling) }.buttonStyle(.link)
                        }
                        .font(.callout)
                    }
                }
            }
            Divider()
            StepSlider(
                L("Speed", "Hız"), icon: "speedometer",
                value: step(of: profile.scrollSpeed, in: ProfileScale.scrollSpeeds) { speed in
                    let effective = profile
                    store.edit(mouse) { own, _ in own.setScrollSpeed(speed, effective: effective) }
                },
                in: 0 ... ProfileScale.scrollSpeeds.count - 1,
                format: { _ in
                    let speed = profile.scrollSpeed
                    return abs(speed - 1) < 0.005 ? L("Normal", "Normal") : profile.scrollSpeedText
                }
            )
        }
    }

    private func setNatural(_ natural: Bool) {
        guard natural != store.scrollsNaturally(mouse) else { return }
        store.edit(mouse) { own, _ in own.scrolling.reverse.vertical = natural != MouseStore.systemScrollsNaturally }
    }

    // MARK: Pointer

    private var pointer: some View {
        SettingsCard(L("Pointer", "İmleç"), symbol: "cursorarrow") {
            SwitchRow(L("Acceleration", "İvme"),
                      L("Moving the mouse quickly takes the pointer further. Gamers usually turn this off.",
                        "Fareyi hızlı çekince imleç daha uzağa gider. Oyuncular genelde kapatır."),
                      isOn: Binding(
                          get: { profile.pointer.disableAcceleration != true },
                          set: { isOn in store.edit(mouse) { own, _ in own.pointer.disableAcceleration = !isOn } }
                      ))
            Divider()
            SwitchRow(L("Own speed for this mouse", "Bu fareye özel hız"),
                      L("When off, the pointer speed from System Settings applies.",
                        "Kapalıyken Sistem Ayarları'ndaki imleç hızı geçerlidir."),
                      isOn: Binding(
                          get: { profile.pointerTrackingSpeed != nil },
                          set: { isOn in setPointerSpeed(isOn ? Self.systemPointerSpeed : nil) }
                      ))
            if let speed = profile.pointerTrackingSpeed {
                StepSlider(
                    L("Speed", "Hız"), icon: "speedometer",
                    value: step(of: speed, in: ProfileScale.pointerSpeeds) { setPointerSpeed($0) },
                    in: 0 ... ProfileScale.pointerSpeeds.count - 1,
                    format: { index in
                        // Finer or higher values come from the advanced settings.
                        abs(ProfileScale.pointerSpeeds[index] - speed) < 0.001
                            ? "\(index + 1) / \(ProfileScale.pointerSpeeds.count)"
                            : L("Custom: ", "Özel: ") + speed.formatted(.number.precision(.fractionLength(0 ... 2)))
                    }
                )
            }
        }
    }

    private func setPointerSpeed(_ speed: Double?) {
        store.edit(mouse) { $0.setPointerTrackingSpeed(speed, inherited: $1) }
    }

    private static var systemPointerSpeed: Double {
        let value = UserDefaults.standard.object(forKey: "com.apple.mouse.scaling") as? Double ?? Device.fallbackPointerAcceleration
        return ProfileScale.pointerSpeeds[ProfileScale.nearestIndex(of: value, in: ProfileScale.pointerSpeeds)]
    }

    private func step(of value: Double, in steps: [Double], _ set: @escaping (Double) -> Void) -> Binding<Int> {
        Binding(get: { ProfileScale.nearestIndex(of: value, in: steps) }, set: { set(steps[$0]) })
    }

    // MARK: Side keys

    /// The Naga's side grid types the number row: 1…9, 0, - and =.
    private static let sideKeyCodes: [CGKeyCode] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19, 0x1D, 0x1B, 0x18]
    private static let sideButtons = sideKeyCodes.compactMap(SideKey.buttonNumber)

    private var showsSideKeys: Bool {
        mouse.isNaga || profile.assignedButtons.contains(where: Self.sideButtons.contains)
    }

    private var sideKeys: some View {
        SettingsCard(L("Side keys", "Yan tuşlar"), symbol: "square.grid.3x3") {
            Text(L("Click a key to choose what it does. A key without an action types its number as usual. Your keyboard is not affected.",
                   "Ne yapacağını seçmek için bir tuşa tıklayın. Atanmayan tuş her zamanki gibi rakamını yazar. Klavyeniz etkilenmez."))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Array(Self.sideButtons.enumerated()), id: \.element) { index, button in
                    let action = profile.action(ofButton: button)
                    Button { choosing = button } label: {
                        HStack(spacing: 8) {
                            Text("\(index + 1)").font(.headline).monospacedDigit().frame(width: 22)
                                .foregroundStyle(action == nil ? Color.secondary : .accentColor)
                            Text(actionTitle(button, default: L("Not assigned", "Atanmadı")))
                                .foregroundStyle(action == nil ? .secondary : .primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(HoverRowStyle())
                    .popover(isPresented: isChoosing(button)) {
                        chooser(button, name: L("Side key \(index + 1)", "Yan tuş \(index + 1)"),
                                default: L("Type its number (default)", "Rakamını yaz (varsayılan)"))
                    }
                }
            }
        }
    }

    // MARK: Buttons

    private var otherButtons: [Int] {
        let usual = mouse.isMagicMouse ? [1] : mouse.isNaga ? [1, 2] : [1, 2, 3, 4]
        return Set(usual + profile.assignedButtons + addedButtons)
            .subtracting(showsSideKeys ? Self.sideButtons : []).sorted()
    }

    private var buttons: some View {
        SettingsCard(L("Buttons", "Tuşlar"), symbol: "computermouse") {
            ForEach(otherButtons, id: \.self) { button in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Self.name(ofButton: button))
                        if profile.hasGestures(onButton: button) {
                            Text(L("Also has long press or swipe actions", "Uzun basma veya kaydırma eylemi de var"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button { choosing = button } label: {
                        Text(actionTitle(button, default: L("Normal function", "Normal işlevi"))).frame(minWidth: 130)
                    }
                    .popover(isPresented: isChoosing(button)) {
                        chooser(button, name: Self.name(ofButton: button),
                                default: L("Normal function (default)", "Normal işlevi (varsayılan)"))
                    }
                }
            }
            HStack {
                if isRecording {
                    ButtonRecorder { button in
                        isRecording = false
                        guard let button, button > 0 else { return }
                        if !Self.sideButtons.contains(button) || !showsSideKeys { addedButtons.append(button) }
                        DispatchQueue.main.async { choosing = button }
                    }
                    Text(L("Now press the button on the mouse.", "Şimdi faredeki tuşa basın.")).foregroundStyle(.secondary)
                } else {
                    Button(L("Add another button…", "Başka tuş ekle…")) { isRecording = true }
                        .disabled(!canRecord)
                }
                Spacer()
            }
            if profile.combinedMappingCount > 0 {
                HStack(spacing: 4) {
                    Text(L("\(profile.combinedMappingCount) more: combinations or gestures.",
                           "Ayrıca \(profile.combinedMappingCount) tuş birleşimi veya hareket var."))
                        .foregroundStyle(.secondary)
                    Button(L("Show", "Göster")) { openAdvanced(.mappings) }.buttonStyle(.link)
                }
                .font(.callout)
            }
            Divider()
            if !mouse.isMagicMouse {
                SwitchRow(L("Back and forward everywhere", "Geri ve ileri her yerde çalışsın"),
                          L("Safari and Finder ignore these buttons on their own; this makes them work there too.",
                            "Safari ve Finder bu tuşları normalde yok sayar; açınca orada da çalışır."),
                          isOn: Binding(
                              get: { ![nil, Scheme.Buttons.UniversalBackForward.none].contains(profile.buttons.universalBackForward) },
                              set: { isOn in store.edit(mouse) { own, _ in own.buttons.universalBackForward = isOn ? .both : Scheme.Buttons.UniversalBackForward.none } }
                          ))
            }
            SwitchRow(L("Swap left and right buttons", "Sol ve sağ tuşu değiştir"),
                      L("For using the mouse with the left hand.", "Fareyi sol elle kullananlar için."),
                      isOn: Binding(
                          get: { profile.buttons.switchPrimaryButtonAndSecondaryButtons == true },
                          set: { isOn in store.edit(mouse) { own, _ in own.buttons.switchPrimaryButtonAndSecondaryButtons = isOn } }
                      ))
        }
    }

    static func name(ofButton number: Int) -> String {
        switch number {
        case 1: L("Right button", "Sağ tuş")
        case 2: L("Wheel click (middle button)", "Tekerleğe basma (orta tuş)")
        case 3: L("Side button: back", "Yan tuş: geri")
        case 4: L("Side button: forward", "Yan tuş: ileri")
        default: SideKey.name(buttonNumber: number) ?? L("Button \(number + 1)", "\(number + 1). tuş")
        }
    }

    private func actionTitle(_ button: Int, default title: String) -> String {
        profile.action(ofButton: button).map(ActionChoice.title) ?? title
    }

    private func isChoosing(_ button: Int) -> Binding<Bool> {
        Binding(get: { choosing == button }, set: { if !$0, choosing == button { choosing = nil } })
    }

    private func chooser(_ button: Int, name: String, default title: String) -> some View {
        ActionChooser(title: name, defaultTitle: title, current: profile.action(ofButton: button)) { action in
            store.edit(mouse) { $0.setAction(action, ofButton: button, inherited: $1) }
            choosing = nil
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.hasConditionalSettings(mouse) {
                Text(L("Some apps or displays have their own settings for this mouse; see Advanced.",
                       "Bazı uygulama veya ekranlarda bu fare için ayrı ayarlar var; Gelişmiş'e bakın."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                if !copySources.isEmpty {
                    Button(L("Copy from another mouse…", "Başka fareden kopyala…")) { isCopying = true }
                        .popover(isPresented: Binding(get: { isCopying }, set: { isCopying = $0 }), content: copyList)
                }
                Button(L("Reset…", "Sıfırla…")) { question = .reset }
                    .disabled(!store.hasOwnProfile(mouse))
                if !mouse.isConnected {
                    Button(L("Remove from list…", "Listeden kaldır…")) { question = .forget }
                }
                Spacer()
                Button(L("Advanced…", "Gelişmiş…")) { openAdvanced(nil) }
            }
        }
        .alert(item: $question) { question in
            switch question {
            case .reset:
                Alert(
                    title: Text(L("Reset the profile of “\(mouse.name)”?", "“\(mouse.name)” profili sıfırlansın mı?")),
                    message: Text(L("This mouse goes back to the macOS defaults. Other mice stay as they are.",
                                    "Bu fare macOS varsayılanlarına döner. Diğer fareler değişmez.")),
                    primaryButton: .destructive(Text(L("Reset", "Sıfırla"))) { store.reset(mouse) },
                    secondaryButton: .cancel(Text(L("Cancel", "Vazgeç")))
                )
            case .forget:
                Alert(
                    title: Text(L("Remove “\(mouse.name)”?", "“\(mouse.name)” kaldırılsın mı?")),
                    message: Text(L("Its profile is deleted. It appears again when you connect it.",
                                    "Profili silinir. Fareyi bağlarsanız yeniden görünür.")),
                    primaryButton: .destructive(Text(L("Remove", "Kaldır"))) { store.forget(mouse) },
                    secondaryButton: .cancel(Text(L("Cancel", "Vazgeç")))
                )
            }
        }
    }

    private var copySources: [Mouse] { store.mice.filter { $0.id != mouse.id && !$0.isKeyboard } }

    private func copyList() -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Replaces this mouse's settings with those of:", "Bu farenin ayarlarının yerine şunun ayarları gelir:"))
                .font(.callout).foregroundStyle(.secondary)
            ForEach(copySources) { source in
                Button {
                    isCopying = false
                    store.copyProfile(from: source, to: mouse)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: source.symbol).frame(width: 20)
                        VStack(alignment: .leading) {
                            Text(source.name)
                            Text(store.summary(of: source)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(HoverRowStyle())
            }
        }
        .padding(12)
        .frame(width: 300)
    }
}

/// Waits for one button press, using the recorder of the advanced settings.
private struct ButtonRecorder: View {
    let finished: (Int?) -> Void
    @ViewState private var mapping = Scheme.Buttons.Mapping()
    @ObservedObject private var settings = SettingsState.shared

    var body: some View {
        ButtonMappingButtonRecorder(mapping: $mapping, autoStartRecording: true)
            .frame(width: 150)
            .onChange(of: settings.buttonMappingRecordingSession) { old, new in
                if old != nil, new == nil { finished(mapping.button?.mouseButtonNumber) }
            }
    }
}

// MARK: - Building blocks

private struct SettingsCard<Content: View>: View {
    let title: String
    let symbol: String
    let content: Content

    init(_ title: String, symbol: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.headline)
            Card { content }
        }
    }
}

private struct Setting<Content: View>: View {
    let title: String
    let explanation: String
    let content: Content

    init(_ title: String, _ explanation: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.explanation = explanation
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(explanation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            content
        }
    }
}

private struct SwitchRow: View {
    let title: String
    let explanation: String
    let isOn: Binding<Bool>

    init(_ title: String, _ explanation: String, isOn: Binding<Bool>) {
        self.title = title
        self.explanation = explanation
        self.isOn = isOn
    }

    var body: some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(explanation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
    }
}

/// One of a few choices that are all visible at once.
private struct ChoiceTile: View {
    let title: String
    let explanation: String
    let symbol: String?
    let isSelected: Bool
    let select: () -> Void

    init(_ title: String, _ explanation: String, symbol: String? = nil, isSelected: Bool, _ select: @escaping () -> Void) {
        self.title = title
        self.explanation = explanation
        self.symbol = symbol
        self.isSelected = isSelected
        self.select = select
    }

    var body: some View {
        Button(action: select) {
            HStack(alignment: .top, spacing: 8) {
                if let symbol { Image(systemName: symbol).foregroundStyle(isSelected ? Color.accentColor : .secondary) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium)
                    Text(explanation).font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
