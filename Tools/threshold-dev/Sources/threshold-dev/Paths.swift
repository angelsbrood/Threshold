import Foundation

/// Where Threshold keeps its images, rooms and provider configuration: Application Support,
/// outside iCloud and on the same APFS volume, so room disks stay copy-on-write clones.
enum ThresholdPaths {
    static let root = URL.applicationSupportDirectory.appending(path: "Threshold")
    static let images = root.appending(path: "images")
    static let rooms = root.appending(path: "rooms")
    /// The mock shop's logs, and `running.json` while `shop start` runs.
    static let shop = root.appending(path: "shop")
    /// One folder per `run`: its request log, frame log, shop log and report.
    static let runs = root.appending(path: "runs")
    /// Threshold's own Claude Code configuration directory (`CLAUDE_CONFIG_DIR`). Its sign-in
    /// is Claude Code's, made through Anthropic's flow; Threshold never reads it.
    static let claudeConfig = root.appending(path: "claude-config")

    /// The installed Claude Code binary, resolved from its launcher symlink to the versioned
    /// file, so an update mid-run can't swap it.
    static var claudeExecutable: URL {
        URL(filePath: NSHomeDirectory()).appending(path: ".local/bin/claude").resolvingSymlinksInPath()
    }

    /// A UTC time for a file or folder name, such as 2026-12-02T18-04-05Z.
    static func stamp(_ date: Date = Date()) -> String {
        Date.ISO8601FormatStyle().format(date).replacingOccurrences(of: ":", with: "-")
    }
}

/// This repository, for the files a dev build reads from it (the image configuration, the build script).
enum Repository {
    /// …/Tools/threshold-dev/Sources/threshold-dev/Paths.swift, five folders below the root.
    static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
}
