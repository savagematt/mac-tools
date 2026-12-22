// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "diskhist",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DiskHistCore"),
        .executableTarget(name: "diskhist", dependencies: ["DiskHistCore"]),
        .testTarget(name: "DiskHistCoreTests", dependencies: ["DiskHistCore"]),
    ]
)
