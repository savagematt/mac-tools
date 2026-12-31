// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MacTools",
    platforms: [.macOS("14.2")],
    targets: [
        .target(name: "Controllers"),
        .target(name: "DiskHistCore"),
        .target(name: "MicHistory"),
        .target(name: "Moonlight"),
        .executableTarget(name: "MacTools", dependencies: ["Controllers", "DiskHistCore", "MicHistory", "Moonlight"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ControllersTests", dependencies: ["Controllers"], exclude: ["Logs"]),
        .testTarget(name: "DiskHistCoreTests", dependencies: ["DiskHistCore"]),
        .testTarget(name: "MicHistoryTests", dependencies: ["MicHistory"]),
        .testTarget(name: "MoonlightTests", dependencies: ["Moonlight"]),
    ]
)
