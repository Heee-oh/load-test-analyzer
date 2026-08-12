// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "LoadTestAnalyzer",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "LoadTestCore", targets: ["LoadTestCore"]),
        .executable(name: "LoadTestAnalyzer", targets: ["LoadTestAnalyzer"])
    ],
    targets: [
        .target(name: "LoadTestCore"),
        .executableTarget(
            name: "LoadTestAnalyzer",
            dependencies: ["LoadTestCore"]
        ),
        .testTarget(
            name: "LoadTestCoreTests",
            dependencies: ["LoadTestCore"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "LoadTestAnalyzerTests",
            dependencies: ["LoadTestAnalyzer", "LoadTestCore"]
        )
    ],
    swiftLanguageModes: [.v5]
)
