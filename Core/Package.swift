// swift-tools-version: 6.4
import PackageDescription

// Milestone 10's core: Threshold as the mask, and nothing else (DESIGN-The-Loop). It stands beside the
// old one until it's proven on the demo sites, and then replaces it. So nothing here may depend on
// Orchestrator, Local, Outline, Outlined or Bench. At most 10,000 lines in Sources: scripts/core-lines.sh.
let package = Package(
    name: "Core",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "Mask", targets: ["Mask"]),
        .library(name: "Errands", targets: ["Errands"]),
        .library(name: "Scenes", targets: ["Scenes"]),
    ],
    dependencies: [
        .package(path: "../ThresholdKit"),
        .package(path: "../MockShop"),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk", exact: "0.12.1"),
    ],
    targets: [
        // The mask: a page as text, and the key that swaps private details for made-up ones, both ways.
        .target(name: "Mask"),
        // An errand from the ask to its last page: the real page in the room, and Claude's turns.
        .target(name: "Errands", dependencies: [
            "Mask",
            .product(name: "CleanRoom", package: "ThresholdKit"),
            .product(name: "Envelope", package: "ThresholdKit"),
            .product(name: "Fields", package: "ThresholdKit"),
            .product(name: "Handoff", package: "ThresholdKit"),
            .product(name: "Providers", package: "ThresholdKit"),
            .product(name: "MCP", package: "swift-sdk"),
        ]),
        // The scenario machine: people nobody is, and checks of the mask that share nothing with it.
        .target(name: "Scenes", dependencies: ["Mask"]),
        // Run with: swift test --package-path Core --scratch-path <a cache of your own>
        .testTarget(name: "MaskTests", dependencies: ["Mask"]),
        .testTarget(name: "ErrandsTests", dependencies: ["Errands", "Mask"]),
        .testTarget(name: "ScenesTests", dependencies: ["Scenes", "Mask", .product(name: "MockKit", package: "MockShop")]),
    ]
)
