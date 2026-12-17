// swift-tools-version: 6.4
import PackageDescription

// A fact a site's record holds, and a fact a person decided (milestone 9, A1 and A2): typed, with
// their strict JSON and canonical bytes. Its own package so that both the kit's sites (MockShop),
// whose records hold facts, and ThresholdKit, which signs and checks them, use one type, as
// ThresholdKit depends on MockShop. Foundation only: it builds for macOS, iOS and the guest.
let package = Package(
    name: "Facts",
    platforms: [
        .macOS("27.0"),
        .iOS("27.0"),
    ],
    products: [
        .library(name: "Facts", targets: ["Facts"]),
    ],
    targets: [
        .target(name: "Facts"),
    ]
)
