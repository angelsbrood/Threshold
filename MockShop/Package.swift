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
    targets: [
        // The demo endpoint. It's its own package because it isn't part of
        // Threshold, and no Threshold app links it.
        .target(name: "MockShop"),
    ]
)
