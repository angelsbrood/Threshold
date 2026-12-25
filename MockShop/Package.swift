// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "MockShop",
    platforms: [
        .macOS("27.0"),
    ],
    products: [
        .library(name: "MockShop", targets: ["MockShop"]),
        .library(name: "MockEndpoint", targets: ["MockEndpoint"]),
        .library(name: "MockBooking", targets: ["MockBooking"]),
        .library(name: "MockMessages", targets: ["MockMessages"]),
        .library(name: "MockKit", targets: ["MockKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/hummingbird-project/hummingbird", from: "2.29.0"),
        .package(url: "https://github.com/apple/swift-nio", from: "2.105.3"),
        // Already resolved through Hummingbird; named here because the shop quiets Hummingbird's logger.
        .package(url: "https://github.com/apple/swift-log", from: "1.17.2"),
        // A fact's types and the strict decoding a site's file is read with (milestone 9, A2): the
        // kit's records hold facts, the same ones Threshold signs and the phone shows.
        .package(path: "../Facts"),
        // Also through Hummingbird; named here because the shop stops its listeners gracefully.
        .package(url: "https://github.com/swift-server/swift-service-lifecycle", from: "2.13.0"),
    ],
    targets: [
        // What the demo endpoints share (milestone 6 breadth): the `MockEndpoint` protocol, the
        // listeners, the request log and the signals. They're their own package because they
        // aren't part of Threshold: Threshold for macOS links them through ThresholdKit's
        // Orchestrator, which starts them for each run (the person, 2026-12-05).
        .target(
            name: "MockEndpoint",
            dependencies: [
                .product(name: "Hummingbird", package: "hummingbird"),
                // A listener with a WebSocket of its own (milestone 9).
                .product(name: "HummingbirdCore", package: "hummingbird"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
            ]
        ),
        // The shop, shop.threshold.test: an order.
        .target(
            name: "MockShop",
            dependencies: [
                "MockEndpoint",
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
            ]
        ),
        // book.threshold.test: a booking (milestone 6 breadth).
        .target(
            name: "MockBooking",
            dependencies: [
                "MockEndpoint",
                .product(name: "Hummingbird", package: "hummingbird"),
            ]
        ),
        // talk.threshold.test: a message (milestone 6 breadth).
        .target(
            name: "MockMessages",
            dependencies: [
                "MockEndpoint",
                .product(name: "Hummingbird", package: "hummingbird"),
            ]
        ),
        // The scenario kit (milestone 7, items B1 and B2; version 2, milestone 9, A2): sites built
        // from data, on the endpoint library, so a new domain needs a site's file rather than Swift.
        .target(
            name: "MockKit",
            dependencies: [
                "MockEndpoint",
                .product(name: "Facts", package: "Facts"),
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "NIOEmbedded", package: "swift-nio"),
            ]
        ),
        // Run with: swift test --package-path MockShop --scratch-path ~/Library/Caches/threshold-spm/MockShop
        .testTarget(
            name: "MockShopTests",
            dependencies: [
                "MockShop",
                "MockEndpoint",
                "MockBooking",
                "MockMessages",
                "MockKit",
                .product(name: "HummingbirdTesting", package: "hummingbird"),
            ]
        ),
    ]
)
