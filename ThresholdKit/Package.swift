// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "ThresholdKit",
    platforms: [
        .macOS("27.0"),
        // Threshold for iPhone links only the targets that build for iOS (Envelope and
        // Fields), so the rest never enter its build graph.
        .iOS("27.0"),
    ],
    products: [
        .library(name: "Envelope", targets: ["Envelope"]),
        .library(name: "Fields", targets: ["Fields"]),
        .library(name: "CleanRoom", targets: ["CleanRoom"]),
        .library(name: "Providers", targets: ["Providers"]),
        .library(name: "Loop", targets: ["Loop"]),
        .library(name: "Handoff", targets: ["Handoff"]),
        .library(name: "Scanning", targets: ["Scanning"]),
        .library(name: "Invariants", targets: ["Invariants"]),
        .library(name: "Orchestrator", targets: ["Orchestrator"]),
    ],
    dependencies: [
        // The demo endpoint, which Orchestrator starts for each run. Threshold for macOS links it
        // through Orchestrator while the mock shop is the only endpoint (the person, 2026-12-05).
        .package(path: "../MockShop"),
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
        // Framing for the door, the DevTools relay and the link, each with its own
        // vocabulary. Foundation only: the guest helper builds it for Linux, and the
        // iPhone app for iOS.
        .target(name: "Envelope"),

        // What a release names and holds: autofill fields, the request, the approval's
        // record, the synthetic profile. Foundation only: both ends of the link use it.
        .target(name: "Fields"),

        // VM lifecycle through Virtualization, and the host end of the socket.
        .target(name: "CleanRoom", dependencies: ["Envelope", "Scanning"]),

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
        .target(name: "Handoff", dependencies: ["Fields", "Providers", "CleanRoom"]),

        // Byte scans for values that must not be somewhere: one pass for many patterns.
        // Optimized even in Debug builds: a room's clone holds about 2.6 GB of data, which
        // it reads in under a second optimized and in about 17 s without.
        .target(name: "Scanning", swiftSettings: [.unsafeFlags(["-O"])]),

        // THRESHOLD.md section 6's invariants as checks: pure functions over a run's
        // records, so each can be tested against a planted violation.
        .target(name: "Invariants", dependencies: ["Fields", "Providers", "Loop", "Handoff", "CleanRoom", "Scanning"]),

        // One task, end to end: the shop, a fresh room, the loop, the handoff, and the report
        // with every check. threshold-dev's `run` and Threshold for macOS both run it.
        .target(
            name: "Orchestrator",
            dependencies: [
                "Fields", "CleanRoom", "Providers", "Loop", "Handoff", "Scanning", "Invariants",
                .product(name: "MockShop", package: "MockShop"),
                .product(name: "MCP", package: "swift-sdk"),
            ]
        ),

        // Tests that need no VM. Run with: swift test --package-path ThresholdKit --scratch-path ~/Library/Caches/threshold-spm/ThresholdKit
        .testTarget(name: "CleanRoomTests", dependencies: ["CleanRoom", "Scanning"]),
        .testTarget(name: "EnvelopeTests", dependencies: ["Envelope"]),
        .testTarget(name: "FieldsTests", dependencies: ["Fields"]),
        .testTarget(name: "ProvidersTests", dependencies: ["Providers", "Envelope", .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "LoopTests", dependencies: ["Loop", "Providers", "Envelope", .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "HandoffTests", dependencies: ["Handoff", "Fields", "Providers"]),
        .testTarget(name: "ScanningTests", dependencies: ["Scanning"]),
        .testTarget(name: "InvariantsTests", dependencies: ["Invariants", "Fields", "Providers", "Loop", "Handoff", "CleanRoom", "Scanning"]),
        .testTarget(name: "OrchestratorTests", dependencies: ["Orchestrator", "Handoff", "Fields", "Loop"]),
    ]
)
