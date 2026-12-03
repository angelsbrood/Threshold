import Foundation

/// Where Threshold keeps its images, rooms and provider configuration: Application Support,
/// outside iCloud and on the same APFS volume, so room disks stay copy-on-write clones.
enum ThresholdPaths {
    static let root = URL.applicationSupportDirectory.appending(path: "Threshold")
    static let images = root.appending(path: "images")
    static let rooms = root.appending(path: "rooms")
    /// The mock shop's logs, and `running.json` while `shop start` runs.
    static let shop = root.appending(path: "shop")
}

/// This repository, for the files a dev build reads from it (the image configuration, the build script).
enum Repository {
    /// …/Tools/threshold-dev/Sources/threshold-dev/Paths.swift, five folders below the root.
    static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
}
