// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GeniferCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "GeniferCore",
            targets: ["GeniferCore"]
        )
    ],
    targets: [
        .target(
            name: "GeniferCore",
            path: "Sources/GeniferCore"
        ),
        .testTarget(
            name: "GeniferCoreTests",
            dependencies: ["GeniferCore"],
            path: "Tests/GeniferCoreTests"
        )
    ]
)
