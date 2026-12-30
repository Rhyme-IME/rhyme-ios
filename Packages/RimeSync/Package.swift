// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RimeSync",
    platforms: [.iOS("26.0"), .macOS(.v14)],
    products: [.library(name: "RimeSync", targets: ["RimeSync"])],
    targets: [
        .target(name: "RimeSync"),
        .testTarget(name: "RimeSyncTests", dependencies: ["RimeSync"]),
    ]
)
