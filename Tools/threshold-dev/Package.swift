// swift-tools-version: 6.4
import PackageDescription

// Signed with the virtualization entitlement after building: scripts/build.sh host
let package = Package(
    name: "threshold-dev",
    platforms: [
        .macOS("27.0"),
    ],
    dependencies: [
        .package(path: "../../ThresholdKit"),
        .package(path: "../../MockShop"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
    ],
    targets: [
        .executableTarget(
            name: "threshold-dev",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "CleanRoom", package: "ThresholdKit"),
                .product(name: "Providers", package: "ThresholdKit"),
                .product(name: "Loop", package: "ThresholdKit"),
                .product(name: "MockShop", package: "MockShop"),
            ]
        ),
    ]
)
