// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MouseBench",
    platforms: [.macOS("15.0")],
    products: [
        .library(name: "MouseBenchCore", targets: ["MouseBenchCore"]),
        .executable(name: "MouseBench", targets: ["MouseBenchApp"]),
    ],
    targets: [
        .target(name: "MouseBenchCore"),
        .executableTarget(
            name: "MouseBenchApp",
            dependencies: ["MouseBenchCore"],
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .testTarget(
            name: "MouseBenchCoreTests",
            dependencies: ["MouseBenchCore"]
        ),
    ]
)
