// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EvokeCore",
    platforms: [.iOS("17.0"), .macOS("15.0")],
    products: [
        .library(name: "EvokeCore", targets: ["EvokeCore"]),
    ],
    targets: [
        .target(name: "EvokeCore"),
        .testTarget(name: "EvokeCoreTests", dependencies: ["EvokeCore"]),
    ]
)
