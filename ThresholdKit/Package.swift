// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "ThresholdKit",
    platforms: [
        .macOS("27.0"),
    ],
    products: [
        .library(name: "Envelope", targets: ["Envelope"]),
        .library(name: "CleanRoom", targets: ["CleanRoom"]),
        .library(name: "Providers", targets: ["Providers"]),
        .library(name: "Loop", targets: ["Loop"]),
        .library(name: "Handoff", targets: ["Handoff"]),
    ],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk", exact: "0.12.1"),
        .package(url: "https://github.com/hummingbird-project/hummingbird", from: "2.29.0"),
        // Already resolved through Hummingbird; named here because Providers uses them directly.
        .package(url: "https://github.com/apple/swift-nio", from: "2.105.3"),
        .package(url: "https://github.com/apple/swift-http-types", from: "1.8.0"),
        // Also through Hummingbird; named here because the inert MCP server quiets Hummingbird's
        // logger and stops gracefully, as the mock shop does.
        .package(url: "https://github.com/apple/swift-log", from: "1.17.2"),
        .package(url: "https://github.com/swift-server/swift-service-lifecycle", from: "2.13.0"),
    ],
    targets: [
        // Framing on the virtio socket. Foundation only: the guest helper
        // builds this same target for Linux.
        .target(name: "Envelope"),

        // VM lifecycle through Virtualization, and the host end of the socket.
        .target(name: "CleanRoom", dependencies: ["Envelope"]),

        // The tool set, and the OpenAI and Claude adapters.
        .target(
            name: "Providers",
            dependencies: [
                "Envelope",
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOFoundationCompat", package: "swift-nio"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
            ]
        ),

        // Orchestration: the task's loop, its history and the request it composes each step.
        .target(name: "Loop", dependencies: ["Envelope", "CleanRoom", "Providers"]),

        // The handoff: autofill tokens, the field plan, authorization and release, and the
        // gate that seals the provider, and the filler, which drives the browser over a
        // DevTools session (CleanRoom). Its tests need no VM.
        .target(name: "Handoff", dependencies: ["Providers", "CleanRoom"]),

        // Tests that need no VM. Run with: swift test --package-path ThresholdKit --scratch-path ~/Library/Caches/threshold-spm/ThresholdKit
        .testTarget(name: "CleanRoomTests", dependencies: ["CleanRoom"]),
        .testTarget(name: "EnvelopeTests", dependencies: ["Envelope"]),
        .testTarget(name: "ProvidersTests", dependencies: ["Providers", "Envelope", .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "LoopTests", dependencies: ["Loop", "Providers", "Envelope", .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "HandoffTests", dependencies: ["Handoff", "Providers"]),
    ]
)
