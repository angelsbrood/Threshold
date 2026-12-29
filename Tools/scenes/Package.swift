// swift-tools-version: 6.4
import PackageDescription

// Runs the scenario machine of milestone 10's core: invented households through the key, with checks that share nothing with it.
let package = Package(
    name: "scenes",
    platforms: [.macOS("27.0")],
    dependencies: [
        .package(path: "../../Core"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
    ],
    targets: [
        // Labels beside made-up stand-ins: here only until one of the two is chosen.
        .target(name: "Labels", dependencies: [.product(name: "Scenes", package: "Core"), .product(name: "Mask", package: "Core")]),
        .testTarget(name: "LabelsTests", dependencies: ["Labels", .product(name: "Scenes", package: "Core"), .product(name: "Mask", package: "Core")]),
        .executableTarget(name: "scenes", dependencies: [
            "Labels",
            .product(name: "Scenes", package: "Core"),
            .product(name: "Mask", package: "Core"),
            .product(name: "Errands", package: "Core"),
            .product(name: "ArgumentParser", package: "swift-argument-parser"),
        ]),
    ]
)
