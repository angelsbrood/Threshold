// swift-tools-version: 6.4
import PackageDescription

// Cross-compiled on the Mac for the guest with Swift's Static Linux SDK:
// scripts/build.sh guest
let package = Package(
    name: "GuestHelper",
    // Ignored on Linux. It matches ThresholdKit's floor so editors on the Mac
    // can resolve the package.
    platforms: [
        .macOS("27.0"),
    ],
    dependencies: [
        .package(path: "../../ThresholdKit"),
    ],
    targets: [
        .executableTarget(
            name: "threshold-guest",
            dependencies: [
                .product(name: "Envelope", package: "ThresholdKit"),
            ]
        ),
    ]
)
