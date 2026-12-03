// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "MockShop",
    platforms: [
        .macOS("27.0"),
    ],
    products: [
        .library(name: "MockShop", targets: ["MockShop"]),
    ],
    dependencies: [
        .package(url: "https://github.com/hummingbird-project/hummingbird", from: "2.29.0"),
        // Already resolved through Hummingbird; named here because the shop quiets Hummingbird's logger.
        .package(url: "https://github.com/apple/swift-log", from: "1.17.2"),
        // Also through Hummingbird; named here because the shop stops its listeners gracefully.
        .package(url: "https://github.com/swift-server/swift-service-lifecycle", from: "2.13.0"),
    ],
    targets: [
        // The demo endpoint. It's its own package because it isn't part of
        // Threshold, and no Threshold app links it.
        .target(
            name: "MockShop",
            dependencies: [
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
            ]
        ),
        // Run with: swift test --package-path MockShop --scratch-path ~/Library/Caches/threshold-spm/MockShop
        .testTarget(
            name: "MockShopTests",
            dependencies: [
                "MockShop",
                .product(name: "HummingbirdTesting", package: "hummingbird"),
            ]
        ),
    ]
)
