import AppKit
import KolayDisplay
import KolayEQ
import KolayKit
import KolayLink
import KolayMouse
import KolaySnap
import KolayWallpaper

/// The apps this one replaces.
let separateApps = ["kolaydisplay", "kolaymouse", "kolaysnap", "kolayeq"].map { "io.github.makolay322." + $0 }

/// Takes over the preferences the separate apps kept in their own domains.
func importPreferences() {
    let defaults = UserDefaults.standard
    guard Bundle.main.bundleIdentifier != nil, !defaults.bool(forKey: "preferencesImported") else { return }
    for identifier in separateApps {
        for (key, value) in defaults.persistentDomain(forName: identifier) ?? [:]
        where !key.hasPrefix("NS") && key != "loginItemInitialised" && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }
    defaults.set(true, forKey: "preferencesImported")
}

/// Two apps must not work on the same mouse, keys and audio; gives the old ones time to tidy up.
func quitSeparateApps() {
    let running = separateApps.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
    running.forEach { $0.terminate() }
    let deadline = Date(timeIntervalSinceNow: 5)
    while running.contains(where: { !$0.isTerminated }) && Date() < deadline {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    }
}

if CommandLine.arguments.contains("--self-test") {
    LinkTool.selfTest()
    SnapTool.selfTest()
}
DisplayTool.commandLine()
EQTool.commandLine()
MouseTool.commandLine()

if Preview.directory == nil { importPreferences() }

let tools: [(id: String, title: String, module: (PanelApp) -> Module)] = [
    ("display", DisplayTool.title, DisplayTool.module),
    ("mouse", MouseTool.title, MouseTool.module),
    ("snap", SnapTool.title, SnapTool.module),
    ("eq", EQTool.title, EQTool.module),
    ("wallpaper", WallpaperTool.title, WallpaperTool.module),
    ("link", LinkTool.title, { shell in MainActor.assumeIsolated { LinkTool.module(shell) } }),
]
let shell = PanelApp()
shell.switches = tools.map { ($0.id, $0.title) }
shell.modules = tools.filter { Module.isEnabled($0.id) }.map { $0.module(shell) }
if let directory = Preview.directory {
    DisplayTool.render(to: directory)
    SnapTool.render(to: directory)
    EQTool.render(to: directory)
    MouseTool.render(to: directory)
    WallpaperTool.render(to: directory)
    MainActor.assumeIsolated { LinkTool.render(to: directory) }
    // The whole app's own page, with every tool on.
    shell.modules = tools.map { $0.module(shell) }
    Preview.render(shell.panel(PanelApp.settingsTab), "app-settings", to: directory)
    exit(0)
}

shell.onStart = {
    quitSeparateApps()
    if CommandLine.arguments.contains("--show") { DispatchQueue.main.async { shell.show() } }
}
shell.run()
