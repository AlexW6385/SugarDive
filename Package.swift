// swift-tools-version: 5.9
import PackageDescription

var targets: [Target] = [
    .target(name: "Core"),
    .testTarget(name: "CoreTests", dependencies: ["Core"]),
]
// Core stays portable, so everything about understanding and flow is also tested without a Mac.
#if os(macOS)
    targets += [
        .target(name: "Mac", dependencies: ["Core"]), .target(name: "Sherpa"),
        .target(name: "Audio", dependencies: ["Core", "Sherpa"]),
        .target(name: "Inference", dependencies: ["Core"]),
        .executableTarget(
            name: "SugarDive", dependencies: ["Core", "Mac", "Audio", "Inference"], path: "Sources/App"),
        .executableTarget(name: "Lab"),
        .testTarget(name: "MacTests", dependencies: ["Core", "Mac", "Audio"]),
    ]
#endif

let package = Package(name: "SugarDive", platforms: [.macOS(.v14)], targets: targets)
