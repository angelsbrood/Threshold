// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "ThresholdKit",
    platforms: [
        .macOS("27.0"),
        // Threshold for iPhone links only the targets that build for iOS (Envelope, Fields,
        // Grants, Household, Link, Phases, Scanning and Wording), and its Live Activity's extension only Phases,
        // so the rest never enter their build graphs.
        .iOS("27.0"),
    ],
    products: [
        .library(name: "Envelope", targets: ["Envelope"]),
        .library(name: "Fields", targets: ["Fields"]),
        .library(name: "Household", targets: ["Household"]),
        .library(name: "Phases", targets: ["Phases"]),
        .library(name: "Grants", targets: ["Grants"]),
        .library(name: "CleanRoom", targets: ["CleanRoom"]),
        .library(name: "Providers", targets: ["Providers"]),
        .library(name: "Loop", targets: ["Loop"]),
        .library(name: "Handoff", targets: ["Handoff"]),
        .library(name: "Scanning", targets: ["Scanning"]),
        .library(name: "Invariants", targets: ["Invariants"]),
        .library(name: "Orchestrator", targets: ["Orchestrator"]),
        .library(name: "Link", targets: ["Link"]),
        .library(name: "LinkCA", targets: ["LinkCA"]),
        .library(name: "Local", targets: ["Local"]),
        .library(name: "Baseline", targets: ["Baseline"]),
        .library(name: "Stats", targets: ["Stats"]),
        .library(name: "Bench", targets: ["Bench"]),
        .library(name: "Outline", targets: ["Outline"]),
        .library(name: "Outlined", targets: ["Outlined"]),
        .library(name: "Wording", targets: ["Wording"]),
    ],
    dependencies: [
        // The demo endpoint, which Orchestrator starts for each run. Threshold for macOS links it
        // through Orchestrator while the mock shop is the only endpoint (the person, 2026-12-05).
        .package(path: "../MockShop"),
        // A fact a site's record holds and a fact a person decided (milestone 9, A2): their own
        // package, which the kit's sites in MockShop use too. Fields re-exports it.
        .package(path: "../Facts"),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk", exact: "0.12.1"),
        .package(url: "https://github.com/hummingbird-project/hummingbird", from: "2.29.0"),
        // Already resolved through Hummingbird; named here because Providers uses them directly.
        .package(url: "https://github.com/apple/swift-nio", from: "2.105.3"),
        .package(url: "https://github.com/apple/swift-http-types", from: "1.8.0"),
        // Also through Hummingbird; named here because the inert MCP server quiets Hummingbird's
        // logger and stops gracefully, as the mock shop does.
        .package(url: "https://github.com/apple/swift-log", from: "1.17.2"),
        .package(url: "https://github.com/swift-server/swift-service-lifecycle", from: "2.13.0"),
        // The link's certificate authority (LinkCA, macOS only): building and signing X.509
        // certificates, as Reach's reachd does.
        .package(url: "https://github.com/apple/swift-certificates", from: "1.21.2"),
        // The local layer (milestone 4): Clef through oMLX's `/v1/systemone` and the cascade to
        // Inkling (DecisionFoundationModels), and Inkling's chat completions (OMLXFoundationModels).
        // Pinned: their behavior is part of what the evaluation measures.
        .package(url: "https://github.com/angelsbrood/DecisionFoundationModels.git", exact: "0.1.0"),
        .package(url: "https://github.com/angelsbrood/OMLXFoundationModels.git", exact: "0.2.0"),
    ],
    targets: [
        // Framing for the door, the DevTools relay and the link, each with its own
        // vocabulary. Foundation only: the guest helper builds it for Linux, and the
        // iPhone app for iOS.
        .target(name: "Envelope"),

        // What a release names and holds: autofill fields, the request, the approval's
        // record, the synthetic profile, the phone's checks. Foundation and CryptoKit only:
        // both ends of the link use it. Its facts are Facts', which it re-exports.
        .target(name: "Fields", dependencies: [.product(name: "Facts", package: "Facts")]),

        // The phone's vault as compartments (milestone 5, item 1): context entries, delivery
        // profiles, the directory, the written-entry check, and the vault's logic over the
        // Keychain, which the iPhone app supplies. Builds for iOS.
        .target(name: "Household", dependencies: ["Fields"]),

        // A task's phase, as the surfaces outside the app show it (milestone 6, item 7): the Live
        // Activity's state, which the Mac pushes and the iPhone's extension draws. No
        // dependencies, so the extension links nothing else.
        .target(name: "Phases"),

        // Grants (milestone 6): one narrow capability on a broad source for one task, its typed
        // answer with no text, and the broker's log of counts. Foundation only, so the iPhone app
        // builds it, and the Mac checks what comes back with the same types.
        .target(name: "Grants", dependencies: ["Fields"]),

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
        .target(name: "Handoff", dependencies: ["Fields", "Household", "Providers", "CleanRoom", "Link"]),

        // Byte scans for values that must not be somewhere: one pass for many patterns.
        // Optimized even in Debug builds: a room's clone holds about 2.6 GB of data, which
        // it reads in under a second optimized and in about 17 s without.
        .target(name: "Scanning", swiftSettings: [.unsafeFlags(["-O"])]),

        // THRESHOLD.md section 6's invariants as checks: pure functions over a run's
        // records, so each can be tested against a planted violation.
        .target(name: "Invariants", dependencies: ["Fields", "Providers", "Loop", "Handoff", "CleanRoom", "Scanning", "Link"]),

        // One task, end to end: the shop, a fresh room, the loop, the handoff, and the report
        // with every check. threshold-dev's `run` and Threshold for macOS both run it.
        .target(
            name: "Orchestrator",
            dependencies: [
                "Fields", "Household", "CleanRoom", "Providers", "Loop", "Handoff", "Scanning", "Invariants", "Link", "Local", "Grants", "Outline", "Outlined", "Stats",
                .product(name: "MockShop", package: "MockShop"),
                .product(name: "MockEndpoint", package: "MockShop"),
                .product(name: "MockBooking", package: "MockShop"),
                .product(name: "MockMessages", package: "MockShop"),
                .product(name: "MockKit", package: "MockShop"),
                .product(name: "MCP", package: "swift-sdk"),
            ]
        ),

        // The link between the Mac and the iPhone, ported from Reach (angelsbrood/Reach
        // b36e9e2): its frames, QUIC with mutual TLS pinned to Threshold's own CA, Bonjour,
        // the roads, the session host and client, and the link log. Apple's frameworks only,
        // so the iPhone app gains no package dependency.
        .target(name: "Link", dependencies: ["Envelope", "Fields", "Household", "Phases", "Grants"]),

        // The Mac's certificate authority for the link: its key in the Secure Enclave, the
        // listener's leaf and the phone's. macOS only (the iPhone never issues).
        .target(name: "LinkCA", dependencies: ["Link", .product(name: "X509", package: "swift-certificates")]),

        // The local layer: the brief writer and the judge, their scripted stand-ins, and the wire
        // every request to oMLX passes (its endpoint, its cache header, the tripwire, a log by
        // shape). macOS only in practice: the iPhone app links none of it.
        .target(
            name: "Local",
            dependencies: [
                "Providers", "Link", "Fields", "Household",
                .product(name: "DecisionFoundationModels", package: "DecisionFoundationModels"),
                .product(name: "OMLXFoundationModels", package: "OMLXFoundationModels"),
                // The tool set's arguments, for the local executor (milestone 7, A3).
                .product(name: "MCP", package: "swift-sdk"),
            ]
        ),
        // Claude with the local layer's spec, through the Claude Code route, as the baseline
        // (milestone 4, item 5). threshold-dev's eval links it, and nothing else: no run can
        // take Claude for its local layer.
        .target(name: "Baseline", dependencies: ["Local", "Providers", .product(name: "MCP", package: "swift-sdk")]),
        // Milestone 5's exact statistics: Wilson, Clopper–Pearson, exact McNemar, Holm and a
        // bootstrap clustered by template. Foundation only.
        .target(name: "Stats"),
        // The evaluation harness (milestone 5, item 4): the sets and their splits, the seal, the
        // pin, the pre-registration, results written as they come, and the scores. Only
        // threshold-dev links it.
        .target(name: "Bench", dependencies: ["Fields", "Local", "Providers", "Household", "Stats", "Grants", .product(name: "MockShop", package: "MockShop"),
                                       .product(name: "MockBooking", package: "MockShop"), .product(name: "MockMessages", package: "MockShop"),
                                       .product(name: "MockKit", package: "MockShop")]),

        // The outline (milestone 8, track C): what an agent sees of a page behind a sign-in, as a
        // value that holds no string, its committed word lists, its layout and its renderer.
        // CoreGraphics and CoreText only; the iPhone app never links it.
        .target(name: "Outline"),
        // The outlined site (milestone 8, track C): the screen an agent drives there, which draws
        // the outline and maps each action to the real page in Threshold's room, over the pipe.
        .target(name: "Outlined", dependencies: ["Outline", "Loop", "CleanRoom", "Envelope", "Fields"]),
        // The phone's words about a task (milestone 9, C1): each fact's canonical renderings, the
        // check that a text shows every fact once and invents nothing, the "label: value" fallback,
        // and the writer on Apple's on-device model. Fields, Foundation, NaturalLanguage and
        // FoundationModels only, so the iPhone app builds it and threshold-dev measures it.
        .target(name: "Wording", dependencies: ["Fields"]),

        // Tests that need no VM. Run with: swift test --package-path ThresholdKit --scratch-path ~/Library/Caches/threshold-spm/ThresholdKit
        // Commitments of facts the tests share. Only test targets depend on it.
        .target(name: "CommitmentSamples", dependencies: ["Fields"], path: "Tests/CommitmentSamples"),
        .testTarget(name: "CleanRoomTests", dependencies: ["CleanRoom", "Scanning"]),
        .testTarget(name: "EnvelopeTests", dependencies: ["Envelope"]),
        .testTarget(name: "FieldsTests", dependencies: ["CommitmentSamples", "Fields"]),
        .testTarget(name: "HouseholdTests", dependencies: ["Household", "Fields"]),
        .testTarget(name: "GrantsTests", dependencies: ["Grants"]),
        .testTarget(name: "ProvidersTests", dependencies: ["Providers", "Envelope", .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "LoopTests", dependencies: ["Loop", "Providers", "Envelope", .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "HandoffTests", dependencies: ["CleanRoom", "CommitmentSamples", "Handoff", "Fields", "Household", "Providers", "Link", "Envelope"]),
        .testTarget(name: "ScanningTests", dependencies: ["Scanning"]),
        .testTarget(name: "InvariantsTests", dependencies: ["CommitmentSamples", "Invariants", "Fields", "Household", "Providers", "Loop", "Handoff", "CleanRoom", "Scanning", "Link"]),
        .testTarget(name: "OrchestratorTests", dependencies: ["CommitmentSamples", "Orchestrator", "Bench", "Handoff", "Fields", "Household", "Loop", "Local", "Providers", "Link", "Envelope", "Grants", "Wording",
                                                             .product(name: "MockShop", package: "MockShop"),
                                                             .product(name: "MockEndpoint", package: "MockShop"),
                                                             .product(name: "MockBooking", package: "MockShop"),
                                                             .product(name: "MockMessages", package: "MockShop"),
                                                             .product(name: "MockKit", package: "MockShop")]),
        .testTarget(name: "LocalTests", dependencies: ["CommitmentSamples", "Local", "Fields", "Household", "Providers", "Handoff",
                                                       .product(name: "DecisionFoundationModels", package: "DecisionFoundationModels"),
                                                       .product(name: "OMLXFoundationModels", package: "OMLXFoundationModels"),
                                                       .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "StatsTests", dependencies: ["Stats"]),
        .testTarget(name: "OutlineTests", dependencies: ["Outline"]),
        .testTarget(name: "OutlinedTests", dependencies: ["Outlined", "Outline", "Loop", "Envelope", "Fields", "CleanRoom", "Handoff", "Orchestrator"]),
        .testTarget(name: "WordingTests", dependencies: ["Wording", "Fields"]),
        .testTarget(name: "BenchTests", dependencies: ["Bench", "Local", "Providers", "Household", "Fields", "Stats", "Orchestrator", "Handoff",
                                                       .product(name: "MockShop", package: "MockShop"),
                                                       .product(name: "MockBooking", package: "MockShop"), .product(name: "MockMessages", package: "MockShop"),
                                                       .product(name: "MockKit", package: "MockShop"),
                                                       .product(name: "DecisionFoundationModels", package: "DecisionFoundationModels")]),
        .testTarget(name: "BaselineTests", dependencies: ["Baseline", "Local", "Providers", .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "LinkTests", dependencies: ["CommitmentSamples", "Link", "LinkCA", "Envelope", "Fields", "Household", "Phases", "Grants", .product(name: "X509", package: "swift-certificates")]),
        // Run in the iOS Simulator by `scripts/build.sh link-sim`, against `threshold-dev link
        // serve --test` on the Mac. Without its material (TEST_RUNNER_LINK_*), every test skips.
        .testTarget(name: "LinkSimulatorTests", dependencies: ["Link"]),
    ]
)
