// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "kolay-mac",
    platforms: [.macOS("14.4")],
    targets: [
        .target(name: "KolayKit"),
        .target(name: "KolaySnap", dependencies: ["KolayKit"]),
        .target(name: "KolayDisplay", dependencies: ["KolayKit"]),
        .target(name: "KolayMouse", dependencies: ["KolayKit"], exclude: ["NOTICE.md"]),
        .target(name: "KolayEQ", dependencies: ["KolayKit"]),
        .target(name: "KolayWallpaper", dependencies: ["KolayKit"]),
        .target(name: "KolayLink", dependencies: ["KolayKit"]),
        .executableTarget(name: "KolayMac", dependencies: ["KolayKit", "KolayDisplay", "KolayMouse", "KolaySnap", "KolayEQ", "KolayWallpaper", "KolayLink"]),
    ]
)
