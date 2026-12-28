// swift-tools-version: 6.4
import PackageDescription

// Runs one errand of milestone 10's core on a demo site, keeps its record, and checks it. Built and signed by Tools/errand/build.zsh.
// Never on Orchestrator, Local, Outline, Outlined or Bench: the new core has to stand without them.
let package = Package(
    name: "errand",
    platforms: [.macOS("27.0")],
    dependencies: [
        .package(path: "../../Core"),
        .package(path: "../../ThresholdKit"),
        .package(path: "../../MockShop"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
        // For the tool's own demo site; already resolved through MockShop.
        .package(url: "https://github.com/hummingbird-project/hummingbird", from: "2.29.0"),
    ],
    targets: [
        .executableTarget(name: "errand", dependencies: [
            .product(name: "Errands", package: "Core"),
            .product(name: "Mask", package: "Core"),
            .product(name: "CleanRoom", package: "ThresholdKit"),
            .product(name: "Providers", package: "ThresholdKit"),
            .product(name: "MockKit", package: "MockShop"),
            .product(name: "MockEndpoint", package: "MockShop"),
            .product(name: "Hummingbird", package: "hummingbird"),
            .product(name: "ArgumentParser", package: "swift-argument-parser"),
        ]),
    ]
)
