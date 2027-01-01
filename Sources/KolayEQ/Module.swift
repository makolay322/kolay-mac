import AppKit
import CoreAudio
import Combine
import KolayKit
import UniformTypeIdentifiers

private let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
let profilesDir = applicationSupport.appendingPathComponent("Kolay EQ/Profiles", isDirectory: true)

final class Model: ObservableObject {
    let defaults = UserDefaults.standard
    let engine = Engine()
    @Published var errorText: String?
    @Published var devices: [OutputDevice] = []
    @Published var profiles: [String] = []
    /// Device the sound is being processed for right now.
    @Published var running: OutputDevice?
    @Published var profile = Profile()
    /// Asks for a profile file; set by the shell so that the panel closes first.
    var importFile: () -> Void = {}
    /// Opens the test window; set by the shell, like `importFile`.
    var openLab: () -> Void = {}
    /// Set while the test window is open; replaces the panel's settings.
    var trial: ((Double) -> Chain)?
    static let bassRange = -12.0...12.0
    static let preampRange = -20.0...20.0

    var enabled: Bool {
        get { defaults.object(forKey: "enabled") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "enabled") }
    }
    var deviceUID: String? {
        get { defaults.string(forKey: "device") }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "device") }
    }
    var profileName: String? {
        get { defaults.string(forKey: "profile") }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "profile") }
    }
    var bass: Double {
        get { defaults.double(forKey: "bass") }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "bass") }
    }
    var preamp: Double {
        get { defaults.double(forKey: "preamp") }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "preamp") }
    }

    func start() {
        // The app was called "Kolay EQ for Mac" up to 1.2.0; its profiles move along.
        try? FileManager.default.moveItem(at: applicationSupport.appendingPathComponent("Kolay EQ for Mac"),
                                          to: profilesDir.deletingLastPathComponent())
        try? FileManager.default.createDirectory(at: profilesDir, withIntermediateDirectories: true)
        if deviceUID == nil {
            deviceUID = OutputDevice.defaultUID()
        }
        profile = loadProfile()
        reloadLists()

        // Rebuild on device plug/unplug, sample rate change and wake from sleep.
        var devices = address(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devices, .main) { [weak self] _, _ in
            self?.sync()
        }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.sync() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            self?.engine.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.sync() }
        }
        sync()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [engine] in
            log.notice("check: callbacks=\(engine.callbacks.pointee) peak=\(engine.peak.pointee)")
        }
    }

    /// Reads the outputs and the profile folder again.
    func reloadLists() {
        let devices = OutputDevice.all(), profiles = profileNames()
        if devices != self.devices { self.devices = devices }
        if profiles != self.profiles { self.profiles = profiles }
    }

    /// Brings the engine in line with the settings; does nothing if already matching.
    func sync() {
        defer {
            SharedAudio.equaliserDevice = engine.device?.uid
            if running != engine.device { running = engine.device }
        }
        let all = OutputDevice.all()
        if all != devices { devices = all }
        guard enabled, let target = all.first(where: { $0.uid == deviceUID }) else {
            engine.stop()
            if errorText != nil { errorText = nil }
            return
        }
        if engine.device == target { return }
        do {
            applyFilters(sampleRate: target.sampleRate)
            try engine.start(target)
            errorText = nil
        } catch {
            if errorText != error.localizedDescription { errorText = error.localizedDescription }
            log.error("\(error.localizedDescription, privacy: .public)")
        }
    }

    func loadProfile() -> Profile {
        guard let name = profileName else { return Profile() }
        do {
            let url = profilesDir.appendingPathComponent(name + ".txt")
            return try Profile.parse(String(contentsOf: url, encoding: .utf8))
        } catch {
            alert(L("Could not load “\(name)”", "“\(name)” yüklenemedi"), error.localizedDescription)
            profileName = nil
            return Profile()
        }
    }

    func chain(_ sampleRate: Double? = nil) -> Chain {
        let rate = sampleRate ?? running?.sampleRate ?? 48000
        return trial?(rate) ?? Chain(profile: profile, bass: bass, preamp: preamp, sampleRate: rate)
    }

    func applyFilters(sampleRate: Double? = nil) {
        engine.processor.update(chain(sampleRate))
    }

    func profileNames() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: profilesDir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension.lowercased() == "txt" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Clamps to the range and rounds to 0.5 dB.
    func snap(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        (max(range.lowerBound, min(range.upperBound, value)) * 2).rounded() / 2
    }

    func setBass(_ value: Double) {
        guard value.isFinite else { return }
        let next = snap(value, Self.bassRange)
        guard next != bass else { return objectWillChange.send() }
        bass = next
        applyFilters()
    }

    func setPreamp(_ value: Double) {
        guard value.isFinite else { return }
        let next = snap(value, Self.preampRange)
        guard next != preamp else { return objectWillChange.send() }
        preamp = next
        applyFilters()
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        sync()
    }

    func chooseDevice(_ uid: String?) {
        deviceUID = uid
        sync()
    }

    /// Changes the bit depth or sample rate of the chosen output.
    func chooseFormat(_ format: OutputFormat) {
        guard let device = devices.first(where: { $0.uid == deviceUID }), device.format != format else { return }
        // The engine keeps running (and muting) until sync() sees the new format and rebuilds it.
        let status = format.apply(to: device.id)
        if status != noErr {
            alert(L("Could not change the output quality", "Çıkış kalitesi değiştirilemedi"), "\(status)")
        }
        // The device switches asynchronously.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            self.sync()
        }
    }

    func chooseProfile(_ name: String?) {
        profileName = name
        profile = loadProfile()
        applyFilters()
    }

    var language: String {
        get { defaults.string(forKey: "language") ?? "system" }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "language") }
    }

    func importProfiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                _ = try Profile.parse(text)
                let name = url.deletingPathExtension().lastPathComponent
                try text.write(to: profilesDir.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
                profileName = name
            } catch {
                alert(L("Could not load “\(url.lastPathComponent)”", "“\(url.lastPathComponent)” yüklenemedi"), error.localizedDescription)
            }
        }
        reloadLists()
        profile = loadProfile()
        applyFilters()
    }

    func openFolder() { NSWorkspace.shared.open(profilesDir) }

    func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}

public enum EQTool {
    public static var title: String { L("Sound", "Ses") }

    /// `--test file.txt...` verifies the filters without touching any audio device, then exits.
    public static func commandLine() {
        if CommandLine.arguments.dropFirst().first == "--test" {
            var failed = false
            let rate = 48000.0
            for path in CommandLine.arguments.dropFirst(2) {
                do {
                    let profile = try Profile.parse(String(contentsOfFile: path, encoding: .utf8))
                    for bass in [0.0, 6.0] {
                        let chain = Chain(profile: profile, bass: bass, sampleRate: rate)
                        let processor = Processor()
                        processor.update(chain)
                        processor.prepare()
                        // Feed sines and compare the measured gain with the theoretical curve.
                        var worst = 0.0
                        for f in [30.0, 100, 1000, 5000, 12000] {
                            processor.reset()
                            let n = 96000
                            let input = (0..<n).map { Float(0.5 * sin(2 * .pi * f * Double($0) / rate)) }
                            var output = [Float](repeating: 0, count: n)
                            processor.process(input, &output, frames: n, inStride: 1, outStride: 1, channel: 0)
                            let rms = output[(n / 2)...].reduce(0.0) { $0 + Double($1 * $1) } / Double(n / 2)
                            let measured = 20 * log10(rms.squareRoot() / (0.5 / 2.0.squareRoot()))
                            let expected = chain.preampDB + chain.biquads.reduce(0) { $0 + $1.magnitudeDB(f, sampleRate: rate) }
                            worst = max(worst, abs(measured - expected))
                        }
                        if worst > 0.1 { failed = true }
                        print(String(format: "%@ bass %+.0f: %d filters, preamp %.1f dB, max error %.3f dB",
                                     (path as NSString).lastPathComponent, bass, chain.biquads.count, chain.preampDB, worst))
                    }
                } catch {
                    failed = true
                    print("\(path): \(error.localizedDescription)")
                }
            }
            exit(failed ? 1 : 0)
        }
    }

    public static func module(_ shell: PanelApp) -> Module {
        let model = Model()
        var module = Module("eq", title, symbol: "slider.vertical.3") { panelContent(model) }
        module.settings = { settingsContent(model) }
        model.importFile = {
            shell.close()
            model.importProfiles()
        }
        model.openLab = {
            shell.close()
            LabWindow.show(model)
        }
        module.start = { model.start() }
        module.stop = { model.engine.stop() }
        module.willOpen = { model.reloadLists() }
        return module
    }

    public static func render(to directory: URL) {
        let model = Model()
        let shell = PanelApp()
        var module = Module("eq", title, symbol: "slider.vertical.3") { panelContent(model) }
        module.settings = { settingsContent(model) }
        shell.modules = [module]
        renderPreviews(model, shell, to: directory)
    }
}
