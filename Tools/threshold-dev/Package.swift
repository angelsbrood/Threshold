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
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk", exact: "0.12.1"),
    ],
    targets: [
        .executableTarget(
            name: "threshold-dev",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "CleanRoom", package: "ThresholdKit"),
                .product(name: "Envelope", package: "ThresholdKit"),
                .product(name: "Providers", package: "ThresholdKit"),
                .product(name: "Loop", package: "ThresholdKit"),
                .product(name: "Handoff", package: "ThresholdKit"),
                .product(name: "Fields", package: "ThresholdKit"),
                .product(name: "Grants", package: "ThresholdKit"),
                .product(name: "Household", package: "ThresholdKit"),
                .product(name: "Invariants", package: "ThresholdKit"),
                .product(name: "Scanning", package: "ThresholdKit"),
                .product(name: "Orchestrator", package: "ThresholdKit"),
                .product(name: "Link", package: "ThresholdKit"),
                .product(name: "LinkCA", package: "ThresholdKit"),
                .product(name: "Local", package: "ThresholdKit"),
                .product(name: "Baseline", package: "ThresholdKit"),
                .product(name: "Bench", package: "ThresholdKit"),
                .product(name: "Stats", package: "ThresholdKit"),
                .product(name: "Outline", package: "ThresholdKit"),
                .product(name: "Outlined", package: "ThresholdKit"),
                .product(name: "Wording", package: "ThresholdKit"),
                .product(name: "MockShop", package: "MockShop"),
                .product(name: "MockEndpoint", package: "MockShop"),
                .product(name: "MockBooking", package: "MockShop"),
                .product(name: "MockMessages", package: "MockShop"),
                .product(name: "MockKit", package: "MockShop"),
                .product(name: "MCP", package: "swift-sdk"),
            ]
        ),
    ]
)
