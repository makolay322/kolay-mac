import Foundation
import KolayKit

public enum MouseTool {
    public static var title: String { L("Mouse", "Fare") }

    /// `--devices` and `--self-test` exit when done.
    public static func commandLine() {
        if CommandLine.arguments.contains("--devices") { exit(listDevices()) }
        if CommandLine.arguments.contains("--self-test") { exit(SelfTest.run()) }
    }

    public static func module(_ shell: PanelApp) -> Module { AppController.shared.module(shell) }

    public static func render(to directory: URL) { _ = renderPreviews(to: directory.path) }
}
