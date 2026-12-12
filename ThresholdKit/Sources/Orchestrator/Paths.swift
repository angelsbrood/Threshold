import Foundation

/// Where Threshold keeps its images, rooms and provider configuration: Application Support,
/// outside iCloud and on the same APFS volume, so room disks stay copy-on-write clones.
/// threshold-dev and Threshold for macOS share it, since neither is sandboxed.
public enum ThresholdPaths {
    public static let root = URL.applicationSupportDirectory.appending(path: "Threshold")
    public static let images = root.appending(path: "images")
    public static let rooms = root.appending(path: "rooms")
    /// The mock shop's logs, and `running.json` while `shop start` runs.
    public static let shop = root.appending(path: "shop")
    /// One folder per run: its request log, frame log, shop log and report.
    public static let runs = root.appending(path: "runs")
    /// Threshold's own Claude Code configuration directory (`CLAUDE_CONFIG_DIR`). Its sign-in
    /// is Claude Code's, made through Anthropic's flow; Threshold never reads it.
    public static let claudeConfig = root.appending(path: "claude-config")
    /// Milestone 5's ledger of Claude requests (decision 5): one line per request, from the eval
    /// and from runs alike, so every pass counts against the same cap.
    public static let claudeUse = root.appending(path: "claude-use.jsonl")
    /// The disclosure ledger (milestone 7, A6): one line per task, who learned what by class,
    /// never by value.
    public static let ledger = root.appending(path: "ledger.jsonl")

    /// The installed Claude Code binary, resolved from its launcher symlink to the versioned
    /// file, so an update mid-run can't swap it.
    public static var claudeExecutable: URL {
        URL(filePath: NSHomeDirectory()).appending(path: ".local/bin/claude").resolvingSymlinksInPath()
    }

    /// A UTC time for a file or folder name, such as 2026-12-02T18-04-05Z.
    public static func stamp(_ date: Date = Date()) -> String {
        Date.ISO8601FormatStyle().format(date).replacingOccurrences(of: ":", with: "-")
    }
}
