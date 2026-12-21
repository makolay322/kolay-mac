// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "kolay-mac",
    platforms: [.macOS("14.4")],
    targets: [
        .target(name: "KolayKit"),
        .executableTarget(name: "KolaySnap", dependencies: ["KolayKit"]),
        .executableTarget(name: "KolayDisplay", dependencies: ["KolayKit"]),
        .executableTarget(name: "KolayMouse", dependencies: ["KolayKit"], exclude: ["NOTICE.md"]),
        .executableTarget(name: "KolayEQ", dependencies: ["KolayKit"]),
    ]
)
