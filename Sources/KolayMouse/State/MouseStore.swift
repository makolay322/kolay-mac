// The mice shown in the panel and the profile window, and all changes to their profiles.

import Combine
import Foundation
import KolayKit

/// A mouse seen before. Names live here, not in settings.json, which stays a LinearMouse file.
struct KnownMouse: Codable, Equatable {
    var identity: MouseIdentity
    /// Name reported by the device.
    var deviceName: String
    /// Name chosen by the user.
    var name: String?
}

extension Defaults.Keys {
    static let knownMice = Key<[KnownMouse]>("knownMice", default: [])
}

struct Mouse: Identifiable, Equatable {
    var identity: MouseIdentity
    var name: String
    var isConnected = false
    /// The mouse used last.
    var isActive = false
    var battery: Int?
    /// Keyboards with a pointer describe themselves as mice too.
    var isKeyboard = false

    var id: String { Self.id(of: identity.primary) }

    static func id(of matcher: DeviceMatcher) -> String {
        [matcher.vendorID.map(String.init), matcher.productID.map(String.init), matcher.productName, matcher.serialNumber]
            .map { $0 ?? "-" }.joined(separator: "/")
    }

    private var deviceName: String { identity.primary.productName ?? name }

    /// Scrolls by touch: no wheel, no middle or side buttons.
    var isMagicMouse: Bool {
        deviceName.localizedCaseInsensitiveContains("magic mouse")
            || [0x4C, 0x5AC].contains(identity.primary.vendorID) && [0x323, 0x30D, 0x269].contains(identity.primary.productID)
    }

    var isNaga: Bool { deviceName.localizedCaseInsensitiveContains("naga") }

    var symbol: String { isKeyboard ? "keyboard" : isMagicMouse ? "magicmouse" : "computermouse" }

    /// Receivers and saved profiles do not always carry a usable name.
    static func readableName(_ name: String?, vendorID: Int?) -> String {
        let vendor: String? = switch vendorID {
        case 0x46D: "Logitech"
        case 0x68E, 0x1532: "Razer"
        case 0x4C, 0x5AC: "Apple"
        case 0x45E: "Microsoft"
        default: nil
        }
        let name = name?.trimmingCharacters(in: .whitespaces) ?? ""
        guard name.isEmpty || name.localizedCaseInsensitiveContains("receiver") else { return name }
        let mouse = [vendor, L("mouse", "fare")].compactMap { $0 }.joined(separator: " ")
        return name.isEmpty ? mouse : mouse + L(" (USB)", " (USB)")
    }
}

/// Everything the views need to know about whether the app is working.
final class AppStatus: ObservableObject {
    struct Pause {
        var reason: String
        var actionTitle: String?
        var action: () -> Void = {}
    }

    @Published var isEnabled = true
    @Published var pause: Pause?
    var setEnabled: (Bool) -> Void = { _ in }
}

final class MouseStore: ObservableObject {
    static let shared = MouseStore(live: true)

    @Published private(set) var mice = [Mouse]()
    @Published var selection: String?

    private let configurationState = ConfigurationState.shared
    private var connected: [Mouse]
    private var known: [KnownMouse]
    private let isLive: Bool
    private var subscriptions = Set<AnyCancellable>()

    /// Fixed devices for previews and tests; nothing is stored.
    convenience init(connected: [Mouse]) {
        self.init(live: false, connected: connected)
    }

    private init(live: Bool, connected: [Mouse] = []) {
        isLive = live
        self.connected = connected
        known = live ? Defaults[.knownMice] : []
        configurationState.$configuration
            // Unlike the run loop scheduler, this also delivers while a slider is dragged.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.rebuild() }
            .store(in: &subscriptions)
        if live {
            DevicePickerState.shared.objectWillChange
                .debounce(for: 0.1, scheduler: RunLoop.main)
                .sink { [weak self] _ in self?.readDevices() }
                .store(in: &subscriptions)
            readDevices()
        } else {
            rebuild()
        }
    }

    // MARK: Devices

    func readDevices() {
        guard isLive else { return }
        connected = DevicePickerState.shared.devices.filter(\.isMouse).flatMap { model -> [Mouse] in
            guard let device = model.deviceRef.value else { return [] }
            let isMouse = SideKeyRouter.isMouse(
                primaryUsagePage: device.pointerDevice.primaryUsagePage,
                primaryUsage: device.pointerDevice.primaryUsage,
                name: device.name
            )
            return model.pickerEntries.map { entry in
                Mouse(
                    identity: .init(entry.isPhysicalDevice ? [entry.matcher] : [entry.matcher, DeviceMatcher(of: device)]),
                    name: Mouse.readableName(entry.name, vendorID: entry.matcher.vendorID),
                    isConnected: true,
                    isActive: entry.isActive,
                    battery: entry.batteryLevel,
                    isKeyboard: !isMouse
                )
            }
        }
        for mouse in connected where !mouse.isKeyboard {
            if let index = knownIndex(of: mouse.identity) {
                known[index].identity = mouse.identity
                known[index].deviceName = mouse.name
            } else {
                known.append(.init(identity: mouse.identity, deviceName: mouse.name))
            }
        }
        saveKnown()
        rebuild()
    }

    private func rebuild() {
        let configuration = configurationState.configuration
        var result = [Mouse]()
        func add(_ mouse: Mouse) {
            if !result.contains(where: { $0.id == mouse.id }) { result.append(mouse) }
        }
        for var mouse in connected {
            if let name = knownIndex(of: mouse.identity).flatMap({ known[$0].name }) { mouse.name = name }
            add(mouse)
        }
        for item in known where item.name != nil || configuration.hasOwnProfile(item.identity, others: []) {
            add(Mouse(identity: item.identity, name: item.name ?? item.deviceName))
        }
        // Profiles from the file for mice that were not connected since.
        for scheme in configuration.schemes where scheme.isDeviceSpecific {
            guard let condition = scheme.if?.first?.device, condition.category?.contains(.mouse) ?? true,
                  !result.contains(where: { $0.identity.satisfies(condition) }) else { continue }
            add(Mouse(
                identity: .init([condition]),
                name: Mouse.readableName(condition.productName, vendorID: condition.vendorID)
            ))
        }
        result = result.filter { !$0.isKeyboard } + result.filter(\.isKeyboard)
        let previous = selected
        if result != mice { mice = result } else { objectWillChange.send() }
        // A saved mouse gets a more precise identity once it connects.
        if selected == nil, let previous {
            selection = mice.first { $0.identity.satisfies(previous.identity.primary.condition) }?.id
        }
        if selected == nil { selection = (mice.first(where: \.isActive) ?? mice.first)?.id }
    }

    /// A profile saved without a serial number belongs to the first matching mouse.
    private func knownIndex(of identity: MouseIdentity) -> Int? {
        known.firstIndex { $0.identity.primary == identity.primary }
            ?? known.firstIndex { $0.identity.primary.condition.isSatisfied(by: identity.primary) }
    }

    private func saveKnown() {
        if isLive, Defaults[.knownMice] != known { Defaults[.knownMice] = known }
    }

    // MARK: Profiles

    var selected: Mouse? { mice.first { $0.id == selection } }

    private func others(than mouse: Mouse) -> [MouseIdentity] {
        mice.filter { $0.id != mouse.id }.map(\.identity)
    }

    func profile(of mouse: Mouse) -> Scheme { configurationState.configuration.profile(of: mouse.identity) }

    func edit(_ mouse: Mouse, _ change: (_ own: inout Scheme, _ inherited: Scheme) -> Void) {
        update { $0.editProfile(of: mouse.identity, others: others(than: mouse), change) }
    }

    func copyProfile(from source: Mouse, to mouse: Mouse) {
        update { $0.copyProfile(from: source.identity, to: mouse.identity, others: others(than: mouse)) }
    }

    func reset(_ mouse: Mouse) {
        // Without a profile, only its name keeps a disconnected mouse in the list.
        if !mouse.isConnected { rename(mouse, to: mouse.name) }
        update { $0.resetProfile(of: mouse.identity, others: others(than: mouse)) }
    }

    func rename(_ mouse: Mouse, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let index = knownIndex(of: mouse.identity) ?? {
            known.append(.init(identity: mouse.identity, deviceName: mouse.name))
            return known.count - 1
        }()
        known[index].name = name.isEmpty ? nil : name
        saveKnown()
        rebuild()
    }

    /// Removes a mouse that is not connected, with its profile.
    func forget(_ mouse: Mouse) {
        known.removeAll { $0.identity.primary == mouse.identity.primary }
        saveKnown()
        update { $0.resetProfile(of: mouse.identity, others: others(than: mouse)) }
        rebuild()
    }

    func hasOwnProfile(_ mouse: Mouse) -> Bool {
        configurationState.configuration.hasOwnProfile(mouse.identity, others: others(than: mouse))
    }

    func hasConditionalSettings(_ mouse: Mouse) -> Bool {
        configurationState.configuration.hasConditionalSchemes(for: mouse.identity)
    }

    private func update(_ change: (inout Configuration) -> Void) {
        var configuration = configurationState.configuration
        change(&configuration)
        // Assigning also schedules the save.
        if configuration != configurationState.configuration { configurationState.configuration = configuration }
    }
}

// MARK: - Plain-language texts

extension MouseStore {
    /// Direction of System Settings › Mouse › Natural scrolling. Profiles store "reversed".
    static var systemScrollsNaturally: Bool {
        UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
    }

    func scrollsNaturally(_ mouse: Mouse) -> Bool {
        Self.systemScrollsNaturally != (profile(of: mouse).scrolling.reverse.vertical ?? false)
    }

    func summary(of mouse: Mouse) -> String {
        let profile = profile(of: mouse)
        var parts = [String]()
        if profile.scrolling.reverse.vertical != nil {
            parts.append(scrollsNaturally(mouse) ? L("Natural scrolling", "Doğal yön") : L("Classic scrolling", "Klasik yön"))
        }
        if profile.isSmoothing { parts.append(profile.scrollFeel?.title ?? L("Custom smoothness", "Özel akıcılık")) }
        if abs(profile.scrollSpeed - 1) > 0.01 { parts.append(L("Scroll ", "Kaydırma ") + profile.scrollSpeedText) }
        if profile.pointer.disableAcceleration == true { parts.append(L("No acceleration", "İvmesiz")) }
        if profile.pointerTrackingSpeed != nil { parts.append(L("Own pointer speed", "Ayrı imleç hızı")) }
        let count = profile.assignedButtons.count + profile.combinedMappingCount
        if count > 0 { parts.append(L("\(count) buttons", "\(count) tuş atanmış")) }
        if parts.isEmpty {
            return hasOwnProfile(mouse) ? L("Custom settings", "Özel ayarlar") : L("macOS defaults", "macOS varsayılanları")
        }
        return parts.joined(separator: " · ")
    }
}

extension Mouse {
    var status: String {
        guard isConnected else { return L("Not connected", "Bağlı değil") }
        return L("Connected", "Bağlı") + (battery.map { " · \(formattedPercent($0))" } ?? "")
    }
}

extension ScrollFeel {
    var title: String {
        switch self {
        case .system: L("Standard", "Standart")
        case .light: L("Slightly smooth", "Hafif akıcı")
        case .fluid: L("Smooth", "Akıcı")
        case .long: L("Very smooth", "Çok akıcı")
        }
    }

    var explanation: String {
        switch self {
        case .system: L("Moves in steps, as macOS does", "macOS gibi, adım adım")
        case .light: L("Soft steps, stops quickly", "Yumuşak adım, çabuk durur")
        case .fluid: L("Glides like a trackpad", "Trackpad gibi süzülür")
        case .long: L("Glides on for longer", "Daha uzun süzülür")
        }
    }
}

extension Scheme {
    var scrollSpeedText: String {
        "\(scrollSpeed.formatted(.number.precision(.fractionLength(0 ... 2))))×"
    }
}
