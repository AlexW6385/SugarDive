// swift-tools-version: 5.9
import PackageDescription

var targets: [Target] = [
    .target(name: "Core"), .target(name: "Inference", dependencies: ["Core"]),
    .testTarget(name: "CoreTests", dependencies: ["Core", "Inference"]),
]
// Core and Inference stay portable so the logic tests also run without macOS.
#if os(macOS)
    targets += [
        .target(name: "Mac", dependencies: ["Core"]), .target(name: "Audio", dependencies: ["Core"]),
        .executableTarget(
            name: "SugarDive", dependencies: ["Core", "Inference", "Mac", "Audio"], path: "Sources/App"),
        .executableTarget(name: "SugarDiveBench", dependencies: ["Core", "Inference"]),
        .executableTarget(name: "Lab", dependencies: ["Core"]),
        .testTarget(name: "MacTests", dependencies: ["Core", "Mac"]),
    ]
#endif

let package = Package(name: "SugarDive", platforms: [.macOS(.v14)], targets: targets)
