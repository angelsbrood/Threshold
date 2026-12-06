import Foundation

/// This repository, for the files a dev build reads from it (the image configuration, the build script).
enum Repository {
    /// …/Tools/threshold-dev/Sources/threshold-dev/Repository.swift, five folders below the root.
    static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
}
