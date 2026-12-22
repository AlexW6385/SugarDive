// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SugarDive", platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Core"), .target(name: "Inference", dependencies: ["Core"]),
        .target(name: "Mac", dependencies: ["Core"]), .target(name: "Audio", dependencies: ["Core"]),
        .executableTarget(
            name: "SugarDive", dependencies: ["Core", "Inference", "Mac", "Audio"], path: "Sources/App"),
        .executableTarget(name: "SugarDiveBench", dependencies: ["Core", "Inference"]),
        .executableTarget(name: "Lab", dependencies: ["Core"]),
        .testTarget(name: "CoreTests", dependencies: ["Core", "Inference"]),
    ])
