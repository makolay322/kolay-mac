// MIT License
// Copyright (c) 2021-2026 LinearMouse

import Foundation

enum ProcessEnvironment {
    /// False for command-line runs such as `--self-test`, `--devices` and `--render`, which must
    /// neither write the configuration nor change device settings.
    static let isRunningApp = !CommandLine.arguments.contains { ["--self-test", "--devices", "--render"].contains($0) }
}
