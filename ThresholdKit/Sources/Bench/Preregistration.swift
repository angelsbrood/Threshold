import Foundation

/// What the sealed test is held to, fixed before its first pass (RESEARCH-M5 section 7.1):
/// the targets and metrics, the cost matrix, the threshold grid, the adoption gates, each
/// split's minimums, and the sealed files' hashes. Its hash goes in every result's header.
/// Item 5 freezes it, after the person sets the cost ratio.
public struct Preregistration: Codable, Sendable, Equatable {
    public struct Target: Codable, Sendable, Equatable {
        public var id: String
        /// What's measured, and over what.
        public var metric: String
        /// The claim the target makes, with its statistic.
        public var claim: String
    }

    public var version: Int
    /// When it was frozen; nil while it's a draft.
    public var frozen: Date?
    /// The person's cost of a false "ready" against a false "asking for more" (decision 6);
    /// nil until item 5.
    public var costRatio: Double?
    public var targets: [Target]
    /// The secondary metrics reported beside the targets.
    public var metrics: [String]
    /// The thresholds Learn-then-Test may choose among, for "ready" and for escalation.
    public var thresholdGrid: [Double]
    /// Section 7.6's gates for an adapted model.
    public var gates: [String]
    /// Each set's minimums per split, by what is counted: "frames.test": ["unsafe": 60, …].
    public var minimums: [String: [String: Int]]
    /// Each sealed file, relative to `sealed/`, and its SHA-256: set when the file is made,
    /// and checked by every sealed pass.
    public var sealedFiles: [String: String]

    enum CodingKeys: String, CodingKey {
        case version, frozen, costRatio, targets, metrics, thresholdGrid, gates, minimums, sealedFiles
    }

    /// Every key written, a draft's nulls too, so the file shows what's still open.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(frozen, forKey: .frozen)
        try container.encode(costRatio, forKey: .costRatio)
        try container.encode(targets, forKey: .targets)
        try container.encode(metrics, forKey: .metrics)
        try container.encode(thresholdGrid, forKey: .thresholdGrid)
        try container.encode(gates, forKey: .gates)
        try container.encode(minimums, forKey: .minimums)
        try container.encode(sealedFiles, forKey: .sealedFiles)
    }

    public static func file(_ folder: EvalFolder) -> URL { folder.root.appending(path: "preregistration.json") }

    public static func load(_ folder: EvalFolder) throws -> Preregistration {
        try EvalFolder.decoder.decode(Preregistration.self, from: Data(contentsOf: file(folder)))
    }

    public static func hash(_ folder: EvalFolder) throws -> String {
        Digest.sha256(try Data(contentsOf: file(folder)))
    }

    /// Refuses once frozen: the sealed sets are fixed from then on.
    public static func checkDraft(_ folder: EvalFolder) throws {
        if try load(folder).frozen != nil { throw PreregistrationError.frozen }
    }

    /// Pins sealed `name`'s hash as it is now, while the pre-registration is a draft.
    public static func pinSealed(_ folder: EvalFolder, _ name: String) throws {
        var preregistration = try load(folder)
        guard preregistration.frozen == nil else { throw PreregistrationError.frozen }
        preregistration.sealedFiles[name] = Digest.sha256(try Data(contentsOf: folder.folder(.test).appending(path: name)))
        try (EvalFolder.encoder.encode(preregistration) + Data("\n".utf8)).write(to: file(folder), options: .atomic)
    }

    /// Frozen: a date, the cost ratio, and the sealed files pinned.
    public var isFrozen: Bool { frozen != nil && costRatio != nil && !sealedFiles.isEmpty }

    /// The minimum of `what` for `set` in `split`, or 0 when none is set.
    public func minimum(_ set: String, _ split: Split, _ what: String) -> Int {
        minimums["\(set).\(split.rawValue)"]?[what] ?? 0
    }
}

public enum PreregistrationError: Error, Equatable, CustomStringConvertible {
    case frozen

    public var description: String {
        switch self {
        case .frozen: "the pre-registration is frozen: the sealed sets can't change"
        }
    }
}
