import AppKit
import CoreAudio
import KolayKit

enum Control: String, CaseIterable {
    case brightness, volume

    var vcp: VCP { self == .brightness ? .brightness : .volume }
    var title: String { self == .brightness ? L("Brightness", "Parlaklık") : L("Volume", "Ses") }
    var symbol: String { self == .brightness ? "sun.max.fill" : "speaker.wave.2.fill" }
}

struct Configuration: Codable {
    /// Keyed by "<vendor>-<product>-<control>".
    var curves: [String: Curve] = [:]
    var positions: [String: Double] = [:]
    var softwarePositions: [String: Double] = [:]
    var mediaKeys = true
    /// Keyed by "<vendor>-<product>".
    var modes: [String: Choice] = [:]
    var softwareVolume = true
}

final class Controller {
    var configuration = Settings.load(Configuration())
    var monitors: [DDC] = []
    /// DDC maximum per control key; a missing entry means unsupported.
    var maxima: [String: UInt16] = [:]
    var muted: [String: Double] = [:]
    let software = SoftwareVolume()
    let keys = MediaKeys()
    let osd = OSD()
    private var saveWork: DispatchWorkItem?

    func key(_ monitor: DDC, _ control: Control) -> String { "\(monitor.vendor)-\(monitor.product)-\(control.rawValue)" }

    func save() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [configuration] in Settings.save(configuration) }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func refresh() {
        monitors = DDC.discover()
        maxima = [:]
        for monitor in monitors {
            for control in Control.allCases {
                guard let value = monitor.read(control.vcp) else { continue }
                let key = key(monitor, control)
                maxima[key] = value.max
                // The monitor is the truth: it may have been changed with its own buttons.
                let curve = configuration.curves[key] ?? Curve()
                let level = Double(value.current) / Double(value.max)
                let stored = configuration.positions[key]
                if stored == nil || abs(curve.level(stored!) - level) > 0.5 / Double(value.max) + 0.005 {
                    configuration.positions[key] = curve.position(level: level)
                }
            }
        }
        updateSoftwareVolume()
    }

    private var connected: Set<CGDirectDisplayID> = []

    private func identity(_ display: CGDirectDisplayID) -> String {
        "\(CGDisplayVendorNumber(display))-\(CGDisplayModelNumber(display))"
    }

    /// Puts the chosen mode back on displays that have just appeared.
    func restoreModes() {
        let now = Set(displays())
        for display in now.subtracting(connected) {
            guard let choice = configuration.modes[identity(display)], Modes.current(display) != choice,
                  let mode = Modes.all(display).first(where: { $0.resolution == choice.resolution && $0.hertz == choice.hertz })
            else { continue }
            Modes.set(display, mode)
        }
        connected = now
    }

    private func choose(_ display: CGDirectDisplayID, _ mode: Mode) {
        Modes.set(display, mode)
        configuration.modes[identity(display)] = Choice(resolution: mode.resolution, hertz: mode.hertz)
        save()
    }

    func displayID(_ monitor: DDC) -> CGDirectDisplayID {
        displays().first { CGDisplayVendorNumber($0) == monitor.vendor && CGDisplayModelNumber($0) == monitor.product }
            ?? CGMainDisplayID()
    }

    func displays() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &count)
        return Array(ids.prefix(Int(count)))
    }

    // MARK: levels

    func position(_ monitor: DDC, _ control: Control) -> Double {
        configuration.positions[key(monitor, control)] ?? 0
    }

    func set(_ monitor: DDC, _ control: Control, _ position: Double) {
        let key = key(monitor, control)
        guard let maximum = maxima[key] else { return }
        let position = min(1, max(0, position))
        configuration.positions[key] = position
        monitor.write(control.vcp, UInt16((configuration.curves[key] ?? Curve()).level(position) * Double(maximum) + 0.5))
        save()
    }

    func curve(_ key: String) -> Curve { configuration.curves[key] ?? Curve() }

    // MARK: audio

    /// The DDC monitor that plays the current audio output, if any.
    func audioMonitor(_ device: OutputDevice) -> DDC? {
        guard device.isDisplay else { return nil }
        let capable = monitors.filter { maxima[key($0, .volume)] != nil }
        return capable.first { $0.name == device.name } ?? (capable.count == 1 && monitors.count == 1 ? capable.first : nil)
    }

    func needsSoftwareVolume(_ device: OutputDevice) -> Bool {
        device.isDisplay && !device.hasSystemVolume && audioMonitor(device) == nil
    }

    func softwarePosition(_ device: OutputDevice) -> Double { configuration.softwarePositions[device.uid] ?? 1 }

    func setSoftware(_ device: OutputDevice, _ position: Double) {
        let position = min(1, max(0, position))
        configuration.softwarePositions[device.uid] = position
        updateSoftwareVolume()
        save()
    }

    func updateSoftwareVolume() {
        guard configuration.softwareVolume, let device = OutputDevice.current, needsSoftwareVolume(device) else {
            return software.stop()
        }
        let position = softwarePosition(device)
        // At full volume nothing needs to be processed.
        guard position < 0.999 else { return software.stop() }
        // Perceived loudness is closer to the square than to the linear amplitude.
        software.gain = Float(position * position)
        let equaliser = NSRunningApplication
            .runningApplications(withBundleIdentifier: "io.github.makolay322.kolayeq").map(\.processIdentifier)
        if !software.start(device, only: SoftwareVolume.equaliser(pids: equaliser)) {
            NSLog("software volume could not start")
        }
    }

    // MARK: media keys

    func handle(_ key: MediaKey, fine: Bool) -> Bool {
        guard configuration.mediaKeys else { return false }
        let step = fine ? 1.0 / 64 : 1.0 / 16
        switch key {
        case .brightnessUp, .brightnessDown:
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            let id = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                ?? CGMainDisplayID()
            guard CGDisplayIsBuiltin(id) == 0,
                  let monitor = monitors.first(where: { displayID($0) == id && maxima[self.key($0, .brightness)] != nil })
            else { return false }
            set(monitor, .brightness, position(monitor, .brightness) + (key == .brightnessUp ? step : -step))
            osd.show(symbol: Control.brightness.symbol, value: position(monitor, .brightness), on: id)
            return true
        case .volumeUp, .volumeDown, .mute:
            guard let device = OutputDevice.current else { return false }
            let delta = key == .volumeUp ? step : -step
            if let monitor = audioMonitor(device), !device.hasSystemVolume {
                let next = change(position(monitor, .volume), by: delta, key: key, id: device.uid)
                set(monitor, .volume, next)
                osd.show(symbol: next == 0 ? "speaker.slash.fill" : Control.volume.symbol, value: next, on: displayID(monitor))
                return true
            }
            if configuration.softwareVolume && needsSoftwareVolume(device) {
                let next = change(softwarePosition(device), by: delta, key: key, id: device.uid)
                setSoftware(device, next)
                osd.show(symbol: next == 0 ? "speaker.slash.fill" : Control.volume.symbol, value: next, on: CGMainDisplayID())
                return true
            }
            return false
        }
    }

    private func change(_ current: Double, by delta: Double, key: MediaKey, id: String) -> Double {
        if key == .mute {
            if let previous = muted.removeValue(forKey: id), current == 0 { return previous }
            muted[id] = current
            return 0
        }
        let base = muted.removeValue(forKey: id).flatMap { current == 0 ? $0 : nil } ?? current
        return min(1, max(0, base + delta))
    }

    // MARK: menu

    func build(_ menu: NSMenu) {
        if !Accessibility.isTrusted && configuration.mediaKeys {
            menu.add(ActionItem(L("⚠️ Grant Accessibility for the media keys…", "⚠️ Medya tuşları için Erişilebilirlik izni ver…")) {
                Accessibility.openSettings()
            })
        }
        for display in displays() { buildDisplay(display, menu) }

        if let device = OutputDevice.current, needsSoftwareVolume(device), configuration.softwareVolume {
            menu.addSeparator()
            menu.add(SliderItem(value: softwarePosition(device),
                                format: { L("Software volume", "Yazılımsal ses") + " (\(device.name))  \(Int(($0 * 100).rounded()))%" },
                                { [unowned self] in setSoftware(device, $0) }))
        }
        menu.addSeparator()
        menu.add(ActionItem(L("Use volume and brightness keys", "Ses ve parlaklık tuşlarını kullan"), checked: configuration.mediaKeys) { [unowned self] in
            configuration.mediaKeys.toggle()
            save()
        })
        menu.add(ActionItem(L("Software volume when the monitor has none", "Monitörde ses ayarı yoksa yazılımla kıs"),
                            checked: configuration.softwareVolume) { [unowned self] in
            configuration.softwareVolume.toggle()
            updateSoftwareVolume()
            save()
        })
    }

    private func buildDisplay(_ display: CGDirectDisplayID, _ menu: NSMenu) {
        guard let current = Modes.current(display) else { return }
        let name = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display
        }?.localizedName ?? L("Display", "Ekran")
        menu.addSeparator()
        menu.addHeader("\(name) — \(current.resolution.title) @ \(current.hertz) Hz")

        let grouped = Dictionary(grouping: Modes.all(display), by: \.resolution)
        let ordered = grouped.keys.sorted { ($0.width, $0.height) > ($1.width, $1.height) }
        menu.addSubmenu(L("Resolution", "Çözünürlük")) { sub in
            for hiDPI in [true, false] {
                let group = ordered.filter { $0.hiDPI == hiDPI }
                if group.isEmpty { continue }
                sub.addHeader(hiDPI ? "HiDPI" : L("Standard", "Standart"))
                for resolution in group {
                    sub.add(ActionItem(resolution.title, checked: resolution == current.resolution) { [unowned self] in
                        if let mode = Modes.best(grouped[resolution]!, near: current.hertz) { choose(display, mode) }
                    })
                }
            }
        }
        menu.addSubmenu(L("Refresh rate", "Yenileme hızı")) { sub in
            for mode in (grouped[current.resolution] ?? []).sorted(by: { $0.hertz > $1.hertz }) where mode.hertz > 0 {
                sub.add(ActionItem("\(mode.hertz) Hz", checked: mode.hertz == current.hertz) { [unowned self] in
                    choose(display, mode)
                })
            }
        }
        let size = current.resolution
        if let other = grouped[Resolution(width: size.width, height: size.height, hiDPI: !size.hiDPI)] {
            menu.add(ActionItem("HiDPI", checked: size.hiDPI) { [unowned self] in
                if let mode = Modes.best(other, near: current.hertz) { choose(display, mode) }
            })
        }

        guard let monitor = monitors.first(where: { displayID($0) == display }) else { return }
        for control in Control.allCases {
            let key = key(monitor, control)
            guard let maximum = maxima[key] else { continue }
            menu.add(SliderItem(value: position(monitor, control), format: { [unowned self] position in
                "\(control.title)  \(Int((position * 100).rounded()))%   (DDC \(Int(curve(key).level(position) * Double(maximum) + 0.5))/\(maximum))"
            }, { [unowned self] in set(monitor, control, $0) }))
        }
        menu.addSubmenu(L("Response curves", "Eğri ayarı")) { sub in
            for control in Control.allCases where maxima[key(monitor, control)] != nil {
                buildCurve(sub, monitor, control)
            }
        }
    }

    private func buildCurve(_ menu: NSMenu, _ monitor: DDC, _ control: Control) {
        let key = key(monitor, control)
        let curve = curve(key)
        let update = { [unowned self] (change: (inout Curve) -> Void) in
            var next = self.curve(key)
            change(&next)
            next.maximum = max(next.maximum, next.minimum + 0.05)
            configuration.curves[key] = next
            set(monitor, control, position(monitor, control))
        }
        menu.addSubmenu("\(control.title)  (γ \(String(format: "%.1f", curve.gamma)))") { sub in
            for (gamma, title) in [(0.6, L("Fast start", "Hızlı başlangıç")), (1.0, L("Linear", "Doğrusal")),
                                   (1.6, L("Gentle", "Yumuşak")), (2.2, L("Medium", "Orta")),
                                   (3.0, L("Steep", "Sert"))] {
                sub.add(ActionItem("\(title)  γ \(String(format: "%.1f", gamma))", checked: curve.gamma == gamma) {
                    update { $0.gamma = gamma }
                })
            }
            sub.addSeparator()
            sub.add(SliderItem(value: (curve.gamma - 0.4) / 3.6,
                               format: { L("Acceleration", "İvme") + String(format: "  γ %.2f", 0.4 + $0 * 3.6) },
                               { value in update { $0.gamma = 0.4 + value * 3.6 } }))
            sub.add(SliderItem(value: curve.minimum,
                               format: { L("Lowest level", "En düşük seviye") + "  \(Int(($0 * 100).rounded()))%" },
                               { value in update { $0.minimum = min(value, 0.95) } }))
            sub.add(SliderItem(value: curve.maximum,
                               format: { L("Highest level", "En yüksek seviye") + "  \(Int(($0 * 100).rounded()))%" },
                               { value in update { $0.maximum = value } }))
        }
    }

    func start() {
        // Remember the mode in use the first time a display is seen.
        for display in displays() where configuration.modes[identity(display)] == nil {
            configuration.modes[identity(display)] = Modes.current(display)
        }
        save()
        restoreModes()
        refresh()
        OutputDevice.onChange { [unowned self] in updateSoftwareVolume() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [unowned self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.restoreModes(); self.refresh() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { [unowned self] _ in
            software.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.connected = []; self.restoreModes(); self.refresh() }
        }
        keys.handler = { [unowned self] in handle($0, fine: $1) }
        Accessibility.whenTrusted { [unowned self] in keys.start() }
    }
}

// `--status` prints what the app can see and changes nothing.
if CommandLine.arguments.contains("--status") {
    let controller = Controller()
    for monitor in DDC.discover() {
        print("monitor \(monitor.name) \(monitor.vendor)-\(monitor.product)")
        for control in Control.allCases {
            print("  \(control.rawValue):", monitor.read(control.vcp).map { "\($0.current)/\($0.max)" } ?? "unsupported")
        }
    }
    for display in controller.displays() {
        guard let mode = Modes.current(display) else { continue }
        print("display \(display): \(mode.resolution.title) @ \(mode.hertz) Hz, \(Modes.all(display).count) modes")
    }
    if let device = OutputDevice.current {
        print("audio: \(device.name), system volume \(device.hasSystemVolume), display output \(device.isDisplay)")
    }
    let curve = Curve(gamma: 2.2, minimum: 0.1, maximum: 0.9)
    precondition(abs(curve.position(level: curve.level(0.37)) - 0.37) < 1e-9)
    exit(0)
}

// `--test-hardware` changes brightness, volume and refresh rate briefly, reads them back and restores.
if CommandLine.arguments.contains("--test-hardware") {
    var failed = false
    func check(_ name: String, _ ok: Bool) {
        print(ok ? "ok  " : "FAIL", name)
        failed = failed || !ok
    }
    for monitor in DDC.discover() {
        for control in Control.allCases {
            guard let before = monitor.read(control.vcp) else { continue }
            let other = before.current >= before.max / 2 ? before.current - 5 : before.current + 5
            monitor.write(control.vcp, other)
            usleep(500_000)
            check("\(control.rawValue) \(before.current) -> \(other)", monitor.read(control.vcp)?.current == other)
            monitor.write(control.vcp, before.current)
            usleep(500_000)
            check("\(control.rawValue) restored", monitor.read(control.vcp)?.current == before.current)
        }
    }
    for display in Controller().displays() {
        guard let start = Modes.current(display) else { continue }
        let modes = Modes.all(display)
        func switchTo(_ resolution: Resolution, _ hertz: Int) {
            guard let mode = modes.first(where: { $0.resolution == resolution && $0.hertz == hertz }) else {
                return check("available: \(resolution.title) @ \(hertz) Hz", false)
            }
            Modes.set(display, mode)
            sleep(3)
            check("\(resolution.title) @ \(hertz) Hz", Modes.current(display) == Choice(resolution: resolution, hertz: hertz))
        }
        switchTo(Resolution(width: 1920, height: 1080, hiDPI: false), 120)
        switchTo(Resolution(width: 1920, height: 1080, hiDPI: false), 240)
        switchTo(Resolution(width: 1280, height: 720, hiDPI: true), start.hertz)
        switchTo(start.resolution, start.hertz)
    }
    exit(failed ? 1 : 0)
}

// `--test-tap` runs the software volume on the current output for three seconds (needs audio capture permission).
if CommandLine.arguments.contains("--test-tap") {
    let software = SoftwareVolume()
    guard let device = OutputDevice.current else { exit(1) }
    software.gain = 0.25
    let started = software.start(device, only: AudioObjectID(kAudioObjectUnknown))
    Thread.sleep(forTimeInterval: 3)
    let report = "started \(started) on \(device.name), callbacks \(software.callbacks.pointee), peak \(software.peak.pointee)\n"
    software.stop()
    print(report, terminator: "")
    try? report.write(to: Settings.directory.appendingPathComponent("tap-test.txt"), atomically: true, encoding: .utf8)
    exit(started ? 0 : 1)
}

let controller = Controller()
let shell = MenuBarApp(symbol: "display", updatePrefix: "display")
shell.onStart = { controller.start() }
shell.onStop = { controller.software.stop() }
shell.build = { controller.build($0) }
shell.run()
