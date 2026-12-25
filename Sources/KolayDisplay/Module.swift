import AppKit
import Combine
import CoreAudio
import KolayKit

enum Control: String, CaseIterable {
    case brightness, volume

    var vcp: VCP { self == .brightness ? .brightness : .volume }
    var title: String { self == .brightness ? L("Brightness", "Parlaklık") : L("Volume", "Ses") }
    var symbol: String { self == .brightness ? "sun.max.fill" : "speaker.wave.2.fill" }
}

private let store = Settings("Kolay Display")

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

final class Controller: ObservableObject {
    @Published var configuration = store.load(Configuration())
    var monitors: [DDC] = []
    /// DDC maximum per control key; a missing entry means unsupported.
    @Published var maxima: [String: UInt16] = [:]
    @Published var screens: [Screen] = []
    @Published var selected: CGDirectDisplayID?
    @Published var output: OutputDevice?
    /// Control whose curve is shown in the settings window.
    @Published var edited = Control.brightness
    @Published var trusted = Accessibility.isTrusted
    var muted: [String: Double] = [:]
    /// DDC maxima seen since launch, used while a monitor is silent.
    private var known: [String: UInt16] = [:]
    private var retry: DispatchWorkItem?
    private var generation = 0
    private var refreshing = false
    private var asleep = false
    /// Controls set from here since the last refresh started.
    private var touched: Set<String> = []
    let software = SoftwareVolume()
    let keys = MediaKeys()
    let osd = OSD()
    private var saveWork: DispatchWorkItem?

    func key(_ monitor: DDC, _ control: Control) -> String { "\(monitor.vendor)-\(monitor.product)-\(control.rawValue)" }

    func save() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [configuration] in store.save(configuration) }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Looks for monitors again, reading them in the background. Waking up, a monitor may stay
    /// silent for several seconds: what it could do before is kept, and it is asked again later.
    func refresh(attempt: Int = 0) {
        retry?.cancel()
        retry = nil
        generation += 1
        let mine = generation
        refreshing = true
        touched = []
        DispatchQueue.global(qos: .userInitiated).async {
            let readings = DDC.discover().map { monitor in
                (monitor, Control.allCases.map { ($0, monitor.read($0.vcp)) })
            }
            DispatchQueue.main.async {
                guard mine == self.generation else { return }
                self.apply(readings, attempt: attempt)
            }
        }
    }

    private func apply(_ readings: [(DDC, [(Control, (current: UInt16, max: UInt16)?)])], attempt: Int) {
        refreshing = false
        monitors = readings.map { $0.0 }
        var found: [String: UInt16] = [:]
        var answered: Set<CGDirectDisplayID> = []
        for (monitor, values) in readings {
            for (control, value) in values {
                let key = key(monitor, control)
                guard let value else {
                    found[key] = known[key]
                    continue
                }
                if control == .brightness { answered.insert(displayID(monitor)) }
                found[key] = value.max
                known[key] = value.max
                // The monitor is the truth: it may have been changed with its own buttons.
                // Unless it was set from here while being read.
                let curve = configuration.curves[key] ?? Curve()
                let level = Double(value.current) / Double(value.max)
                let stored = configuration.positions[key]
                if !touched.contains(key),
                   stored == nil || abs(curve.level(stored!) - level) > 0.5 / Double(value.max) + 0.005 {
                    configuration.positions[key] = curve.position(level: level)
                }
            }
        }
        maxima = found
        updateSoftwareVolume()
        reloadScreens()
        let delays: [Double] = [2, 3, 5, 10, 20]
        let silent = displays().contains { CGDisplayIsBuiltin($0) == 0 && !answered.contains($0) }
        if attempt < delays.count && silent {
            let work = DispatchWorkItem { [unowned self] in refresh(attempt: attempt + 1) }
            retry = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delays[attempt], execute: work)
        }
    }

    /// Looks again unless that is already going on.
    func refreshIfIdle() {
        if !refreshing && retry == nil { refresh() }
    }

    /// Keeps the modes in use when the displays go to sleep, wherever they were chosen.
    private func rememberModes() {
        guard !asleep else { return }
        asleep = true
        for display in displays() {
            if let mode = Modes.current(display) { configuration.modes[identity(display)] = mode }
        }
        save()
    }

    /// The display the panel is about: the chosen one, else the first with DDC, else the first.
    var screen: Screen? {
        screens.first { $0.id == selected } ?? screens.first { $0.monitor != nil } ?? screens.first
    }

    /// Reads names, modes and the audio output again; changes nothing.
    func reloadScreens() {
        trusted = Accessibility.isTrusted
        output = OutputDevice.current
        screens = displays().compactMap { id in
            guard let current = Modes.current(id) else { return nil }
            let name = NSScreen.screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
            }?.localizedName ?? L("Display", "Ekran")
            return Screen(id: id, name: name, builtIn: CGDisplayIsBuiltin(id) != 0,
                          monitor: monitors.first { displayID($0) == id }.map { "\($0.vendor)-\($0.product)" },
                          current: current, modes: Modes.all(id), millimetres: CGDisplayScreenSize(id).width)
        }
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

    func choose(_ display: CGDirectDisplayID, _ mode: Mode) {
        Modes.set(display, mode)
        configuration.modes[identity(display)] = Choice(resolution: mode.resolution, hertz: mode.hertz)
        save()
        reloadScreens()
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
        touched.insert(key)
        monitor.write(control.vcp, UInt16((configuration.curves[key] ?? Curve()).level(position) * Double(maximum) + 0.5))
        save()
    }

    /// The monitor value as a part of its range, as the slider shows it.
    func fraction(_ monitor: DDC, _ control: Control) -> Double {
        let key = key(monitor, control), top = Int(maxima[key] ?? 0)
        return Double(curve(key).value(position(monitor, control), top: top)) / Double(max(top, 1))
    }

    func curve(_ key: String) -> Curve { configuration.curves[key] ?? Curve() }

    /// `key` is "<vendor>-<product>-<control>", as in the settings.
    /// Sets a monitor value; the monitor is only contacted when it changes.
    func setValue(_ key: String, _ value: Int) {
        let top = Int(maxima[key] ?? 0), curve = curve(key)
        guard top > 0, value != curve.value(configuration.positions[key] ?? 0, top: top), let (monitor, control) = target(key)
        else { return objectWillChange.send() }
        set(monitor, control, curve.position(level: Double(value) / Double(top)))
    }

    private func target(_ key: String) -> (DDC, Control)? {
        for monitor in monitors {
            for control in Control.allCases where self.key(monitor, control) == key { return (monitor, control) }
        }
        return nil
    }

    /// Changes a response curve. The level stays where it is unless it falls outside the new limits.
    func updateCurve(_ key: String, _ change: (inout Curve) -> Void) {
        let level = curve(key).level(configuration.positions[key] ?? 0)
        var next = curve(key)
        change(&next)
        next.minimum = min(next.minimum, 0.95)
        next.maximum = max(next.maximum, next.minimum + 0.05)
        configuration.curves[key] = next
        if let (monitor, control) = target(key) { set(monitor, control, next.position(level: level)) }
        save()
    }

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

    func setSoftwareVolume(_ on: Bool) {
        configuration.softwareVolume = on
        updateSoftwareVolume()
        save()
    }

    func updateSoftwareVolume() {
        SharedAudio.gain.pointee = 1
        guard configuration.softwareVolume, let device = OutputDevice.current, needsSoftwareVolume(device) else {
            return software.stop()
        }
        let position = softwarePosition(device)
        // Perceived loudness is closer to the square than to the linear amplitude.
        let gain = Float(position * position)
        // While the equaliser has this output, it sets the volume; a second tap would fight it.
        if SharedAudio.equaliserDevice == device.uid {
            SharedAudio.gain.pointee = gain
            return software.stop()
        }
        // At full volume nothing needs to be processed.
        guard position < 0.999 else { return software.stop() }
        software.gain = gain
        if !software.start(device, only: AudioObjectID(kAudioObjectUnknown)) {
            NSLog("software volume could not start")
        }
    }

    // MARK: media keys

    func handle(_ key: MediaKey, fine: Bool) -> Bool {
        guard configuration.mediaKeys else { return false }
        let up = key == .brightnessUp || key == .volumeUp
        switch key {
        case .brightnessUp, .brightnessDown:
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            let id = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                ?? CGMainDisplayID()
            guard CGDisplayIsBuiltin(id) == 0,
                  let monitor = monitors.first(where: { displayID($0) == id && maxima[self.key($0, .brightness)] != nil })
            else {
                if CGDisplayIsBuiltin(id) == 0 { DispatchQueue.main.async { self.refreshIfIdle() } }
                return false
            }
            let brightness = self.key(monitor, .brightness)
            set(monitor, .brightness, moved(position(monitor, .brightness), up: up, fine: fine,
                                            curve: curve(brightness), top: Int(maxima[brightness] ?? 0)))
            osd.show(symbol: Control.brightness.symbol, value: fraction(monitor, .brightness), on: id)
            return true
        case .volumeUp, .volumeDown, .mute:
            guard let device = OutputDevice.current else { return false }
            if let monitor = audioMonitor(device), !device.hasSystemVolume {
                let volume = self.key(monitor, .volume)
                let next = change(position(monitor, .volume), key: key, id: device.uid) {
                    moved($0, up: up, fine: fine, curve: curve(volume), top: Int(maxima[volume] ?? 0))
                }
                set(monitor, .volume, next)
                osd.show(symbol: next == 0 ? "speaker.slash.fill" : Control.volume.symbol, value: fraction(monitor, .volume), on: displayID(monitor))
                return true
            }
            if configuration.softwareVolume && needsSoftwareVolume(device) {
                let next = change(softwarePosition(device), key: key, id: device.uid) {
                    moved($0, up: up, fine: fine, curve: Curve(), top: 100)
                }
                setSoftware(device, next)
                osd.show(symbol: next == 0 ? "speaker.slash.fill" : Control.volume.symbol, value: next, on: CGMainDisplayID())
                return true
            }
            return false
        }
    }

    /// One key press: a sixteenth of the slider's travel, or one monitor value when `fine`.
    private func moved(_ position: Double, up: Bool, fine: Bool, curve: Curve, top: Int) -> Double {
        curve.step(from: position, by: (up ? 1 : -1) * (fine ? 0.0001 : 1.0 / 16), top: top)
    }

    private func change(_ current: Double, key: MediaKey, id: String, _ move: (Double) -> Double) -> Double {
        if key == .mute {
            if let previous = muted.removeValue(forKey: id), current == 0 { return previous }
            muted[id] = current
            return 0
        }
        let base = muted.removeValue(forKey: id).flatMap { current == 0 ? $0 : nil } ?? current
        return move(base)
    }

    func start() {
        // Remember the mode in use the first time a display is seen.
        for display in displays() where configuration.modes[identity(display)] == nil {
            configuration.modes[identity(display)] = Modes.current(display)
        }
        save()
        restoreModes()
        refresh()
        OutputDevice.onChange { [unowned self] in
            updateSoftwareVolume()
            let current = OutputDevice.current
            if current != output { output = current }
        }
        NotificationCenter.default.addObserver(
            forName: SharedAudio.equaliserChanged, object: nil, queue: nil
        ) { [unowned self] _ in updateSoftwareVolume() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [unowned self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.restoreModes(); self.refresh() }
        }
        // Both when the Mac wakes and when only the displays were asleep.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [unowned self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    self.asleep = false
                    self.connected = []
                    self.restoreModes()
                    self.software.stop() // Rebuilt by the refresh.
                    self.refresh()
                }
            }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [unowned self] _ in
                rememberModes()
            }
        }
        keys.handler = { [unowned self] in handle($0, fine: $1) }
        Accessibility.whenTrusted { [unowned self] in
            keys.start()
            trusted = true
        }
    }
}

public enum DisplayTool {
    public static let title = L("Display", "Ekran")

    /// `--status`, `--test-hardware` and `--test-tap`; each exits when done.
    public static func commandLine() {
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
            // Every slider stop sends a different value, reaches both ends and survives a round trip.
            for top in [1, 50, 100, 255] {
                for gamma in [0.4, 0.6, 1, 1.4930836397058824, 1.6, 2.2, 3, 4] {
                    for (low, high) in [(0.0, 1.0), (0.1, 0.9), (0.95, 1.0)] {
                        let curve = Curve(gamma: gamma, minimum: low, maximum: high)
                        let stops = curve.stops(top: top)
                        precondition(zip(stops, stops.dropFirst()).allSatisfy { $0 < $1 })
                        precondition(stops.first == curve.value(0, top: top) && stops.last == curve.value(1, top: top))
                        for index in stops.indices {
                            let position = curve.position(stop: index, top: top)
                            precondition(curve.value(position, top: top) == stops[index] && curve.stop(at: position, top: top) == index)
                        }
                    }
                }
            }
            precondition(Curve().stops(top: 50) == Array(0...50))
            // Key presses follow the curve: they never stall, and soft curves start with single values.
            for gamma in [0.4, 1.0, 3.0] {
                let curve = Curve(gamma: gamma)
                for direction in [1.0, -1.0] {
                    var position = direction > 0 ? 0.0 : 1.0, seen = [curve.value(position, top: 50)]
                    while seen.last != (direction > 0 ? 50 : 0) && seen.count < 60 {
                        position = curve.step(from: position, by: direction / 16, top: 50)
                        precondition(curve.value(position, top: 50) != seen.last)
                        seen.append(curve.value(position, top: 50))
                    }
                    precondition(seen.count < 60)
                    if gamma == 3 && direction > 0 { print("soft key steps (of 50):", seen) }
                }
            }
            print("slider stops: ok")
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
            try? report.write(to: store.directory.appendingPathComponent("tap-test.txt"), atomically: true, encoding: .utf8)
            exit(started ? 0 : 1)
        }
    }

    public static func module(_ shell: PanelApp) -> Module {
        let controller = Controller()
        var module = Module("display", title, symbol: "display") { panelContent(controller) }
        module.settings = { settingsContent(controller) }
        module.start = { controller.start() }
        module.stop = {
            controller.software.stop()
            store.save(controller.configuration) // A delayed save may still be waiting.
        }
        module.willOpen = {
            controller.reloadScreens()
            if let screen = controller.screen, !screen.builtIn,
               screen.monitor.map({ controller.maxima["\($0)-brightness"] == nil }) ?? true {
                controller.refreshIfIdle()
            }
        }
        return module
    }

    public static func render(to directory: URL) {
        let controller = Controller()
        let shell = PanelApp()
        var module = Module("display", title, symbol: "display") { panelContent(controller) }
        module.settings = { settingsContent(controller) }
        shell.modules = [module]
        renderPreviews(controller, shell, to: directory)
    }
}
