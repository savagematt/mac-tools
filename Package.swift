// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MacTools",
    platforms: [.macOS("14.2")],
    targets: [
        .target(name: "DiskHistCore"),
        .target(name: "MicHistory"),
        .target(name: "Moonlight"),
        .executableTarget(name: "MacTools", dependencies: ["DiskHistCore", "MicHistory", "Moonlight"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "DiskHistCoreTests", dependencies: ["DiskHistCore"]),
        .testTarget(name: "MicHistoryTests", dependencies: ["MicHistory"]),
        .testTarget(name: "MoonlightTests", dependencies: ["Moonlight"]),
    ]
)
