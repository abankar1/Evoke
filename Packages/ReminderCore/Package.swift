// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReminderCore",
    platforms: [.iOS("26.1"), .macOS("15.0")],
    products: [
        .library(name: "ReminderCore", targets: ["ReminderCore"]),
    ],
    targets: [
        .target(name: "ReminderCore"),
        .testTarget(name: "ReminderCoreTests", dependencies: ["ReminderCore"]),
    ]
)
