// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentMeter",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MeterCore", path: "Core"),
        .testTarget(name: "MeterTests", dependencies: ["MeterCore"], path: "Tests")
    ]
)
