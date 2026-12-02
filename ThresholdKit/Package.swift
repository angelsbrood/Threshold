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
    ],
    targets: [
        // Framing on the virtio socket. Foundation only: the guest helper
        // builds this same target for Linux.
        .target(name: "Envelope"),

        // VM lifecycle through Virtualization, and the host end of the socket.
        .target(name: "CleanRoom", dependencies: ["Envelope"]),

        // The tool set, and the OpenAI and Claude adapters.
        .target(name: "Providers"),

        // Orchestration: the task's loop, its history and the request it composes each step.
        .target(name: "Loop", dependencies: ["CleanRoom", "Providers"]),
    ]
)
