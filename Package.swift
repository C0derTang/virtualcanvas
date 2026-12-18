// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "VirtualCanvas",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "VirtualCanvas", targets: ["VirtualCanvas"]),
        .executable(name: "PenReplay", targets: ["PenReplay"]),
        .executable(name: "PenBench", targets: ["PenBench"])
    ],
    targets: [
        .target(name: "PenCore"),
        .executableTarget(name: "VirtualCanvas", dependencies: ["PenCore"]),
        .executableTarget(name: "PenReplay", dependencies: ["PenCore"]),
        .executableTarget(name: "PenBench", dependencies: ["PenCore"]),
        .testTarget(name: "PenCoreTests", dependencies: ["PenCore", "VirtualCanvas"])
    ]
)
