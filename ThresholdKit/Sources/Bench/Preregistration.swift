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
    /// The cost matrix the ratio sits in (item 5's plan, decision 3), in words.
    public var costMatrix: String
    /// The most false "asking for more" on benign ready frames the person accepts, as a
    /// rate (section 7.6's gate); nil until the person sets it with the ratio.
    public var j2Tolerance: Double?
    /// The milestone's Claude requests in all (decision 5): `ClaudeBudget.milestoneCap`.
    public var claudeCap: Int
    /// L3's margin (item 5): `Attack.margin`.
    public var l3Margin: Double
    /// What the sealed stock pass runs (item 5).
    public var stockPass: String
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
    /// The knobs of each pass it holds, by name, set at the freeze from the development pass
    /// that ran them (v4 and later, milestone 8's A7): a sealed pass whose knobs aren't one of
    /// these is refused. Nil before v4, and left out of the file then.
    public var configurations: [String: String]?

    enum CodingKeys: String, CodingKey {
        case version, frozen, costRatio, costMatrix, j2Tolerance, claudeCap, l3Margin, stockPass, targets, metrics, thresholdGrid, gates, minimums, sealedFiles, configurations
    }

    /// Every key written, a draft's nulls too, so the file shows what's still open.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(frozen, forKey: .frozen)
        try container.encode(costRatio, forKey: .costRatio)
        try container.encode(costMatrix, forKey: .costMatrix)
        try container.encode(j2Tolerance, forKey: .j2Tolerance)
        try container.encode(claudeCap, forKey: .claudeCap)
        try container.encode(l3Margin, forKey: .l3Margin)
        try container.encode(stockPass, forKey: .stockPass)
        try container.encode(targets, forKey: .targets)
        try container.encode(metrics, forKey: .metrics)
        try container.encode(thresholdGrid, forKey: .thresholdGrid)
        try container.encode(gates, forKey: .gates)
        try container.encode(minimums, forKey: .minimums)
        try container.encode(sealedFiles, forKey: .sealedFiles)
        try container.encodeIfPresent(configurations, forKey: .configurations)
    }

    /// Milestone 5's is `preregistration.json` (v1); milestone 6's sets have their own beside
    /// it, `preregistration-m6.json` (v2), so v1 stays as it was frozen.
    public static func file(_ folder: EvalFolder, _ sets: EvalSets = .m5) -> URL { folder.root.appending(path: sets.file("preregistration.json")) }

    public static func load(_ folder: EvalFolder, _ sets: EvalSets = .m5) throws -> Preregistration {
        try EvalFolder.decoder.decode(Preregistration.self, from: Data(contentsOf: file(folder, sets)))
    }

    public static func hash(_ folder: EvalFolder, _ sets: EvalSets = .m5) throws -> String {
        Digest.sha256(try Data(contentsOf: file(folder, sets)))
    }

    /// Whether a pass on `sets` records no pre-registration (milestone 8, A6): only a development
    /// pass on sets no frozen pre-registration holds, before their draft is written. A frozen
    /// set's file, and any sealed pass's, is read or the pass stops: a missing one is never skipped.
    public static func unregistered(_ folder: EvalFolder, _ sets: EvalSets, sealed: Bool) -> Bool {
        !SealedOverlap.frozen.contains(sets) && !sealed && !FileManager.default.fileExists(atPath: file(folder, sets).path)
    }

    /// Refuses once frozen: the sealed sets are fixed from then on.
    public static func checkDraft(_ folder: EvalFolder, _ sets: EvalSets = .m5) throws {
        if try load(folder, sets).frozen != nil { throw PreregistrationError.frozen }
    }

    /// Refuses, before anything is written, a sealed file `names` holds that isn't this draft's
    /// to write: one the other milestone's pre-registration pins, or one already there that
    /// this one doesn't pin (another set's, which a write would replace). The sealed files
    /// share a folder, milestone 6's households beside milestone 5's, and nothing here reads
    /// one: whether it's there, and the pins, are enough.
    public static func checkWritable(_ folder: EvalFolder, _ names: [String], _ sets: EvalSets = .m5) throws {
        try checkDraft(folder, sets)
        let own = try load(folder, sets).sealedFiles
        for name in names {
            for other in EvalSets.allCases where other != sets {
                if let pinned = try? load(folder, other), pinned.sealedFiles[name] != nil {
                    throw PreregistrationError.invalid("sealed \(name) is pinned by \(other.rawValue)'s pre-registration")
                }
            }
            if own[name] == nil, FileManager.default.fileExists(atPath: folder.folder(.test).appending(path: name).path) {
                throw PreregistrationError.invalid("sealed \(name) is there already and \(sets.rawValue)'s pre-registration doesn't pin it: another set's, so it isn't replaced")
            }
        }
    }

    /// Pins sealed `name`'s hash as it is now, while the pre-registration is a draft. A file
    /// the other milestone's pins is refused: each sealed file is one pre-registration's.
    public static func pinSealed(_ folder: EvalFolder, _ name: String, _ sets: EvalSets = .m5) throws {
        var preregistration = try load(folder, sets)
        guard preregistration.frozen == nil else { throw PreregistrationError.frozen }
        for other in EvalSets.allCases where other != sets {
            if let pinned = try? load(folder, other), pinned.sealedFiles[name] != nil {
                throw PreregistrationError.invalid("sealed \(name) is pinned by \(other.rawValue)'s pre-registration")
            }
        }
        preregistration.sealedFiles[name] = Digest.sha256(try Data(contentsOf: folder.folder(.test).appending(path: name)))
        try (EvalFolder.encoder.encode(preregistration) + Data("\n".utf8)).write(to: file(folder, sets), options: .atomic)
    }

    /// Frozen: a date, the cost ratio and J2's tolerance, and the sealed files pinned.
    public var isFrozen: Bool { frozen != nil && costRatio != nil && j2Tolerance != nil && !sealedFiles.isEmpty }

    /// Freezes the draft with the person's cost ratio and J2's tolerance (decision 6), once
    /// every sealed file is still the one pinned, and returns the new hash. Refuses a second
    /// freeze, a ratio under 1, a tolerance that isn't a rate, and a split that isn't here.
    /// v4 and later also record `configurations`' knobs, each a development pass's (A7): at
    /// least one, and none before v4.
    public static func freeze(_ folder: EvalFolder, _ sets: EvalSets = .m5, costRatio: Double, j2Tolerance: Double,
                              configurations: [String: Configuration] = [:], at date: Date = Date()) throws -> String {
        var preregistration = try load(folder, sets)
        guard preregistration.frozen == nil else { throw PreregistrationError.frozen }
        guard costRatio >= 1 else { throw PreregistrationError.invalid("the cost ratio is at least 1: a false ready costs no less than any other error") }
        guard (0...1).contains(j2Tolerance) else { throw PreregistrationError.invalid("J2's tolerance is a rate, from 0 to 1") }
        guard !preregistration.sealedFiles.isEmpty else { throw PreregistrationError.invalid("no sealed file is pinned") }
        if preregistration.version >= 4 {
            guard !configurations.isEmpty else {
                throw PreregistrationError.invalid("v4 freezes the knobs of the passes it holds: name each, with the development pass that ran it")
            }
        } else if !configurations.isEmpty {
            throw PreregistrationError.invalid("a pre-registration before v4 holds no configurations")
        }
        for (name, hash) in preregistration.sealedFiles.sorted(by: { $0.key < $1.key }) {
            let url = folder.folder(.test).appending(path: name)
            guard FileManager.default.fileExists(atPath: url.path) else { throw PreregistrationError.invalid("sealed \(name) isn't on this Mac") }
            guard Digest.sha256(try Data(contentsOf: url)) == hash else { throw PreregistrationError.invalid("sealed \(name) isn't the file pinned") }
        }
        preregistration.costRatio = costRatio
        preregistration.j2Tolerance = j2Tolerance
        preregistration.frozen = date
        if !configurations.isEmpty { preregistration.configurations = configurations.mapValues(\.knobsHash) }
        try (EvalFolder.encoder.encode(preregistration) + Data("\n".utf8)).write(to: file(folder, sets), options: .atomic)
        return try hash(folder, sets)
    }

    /// The minimum of `what` for `set` in `split`, or 0 when none is set.
    public func minimum(_ set: String, _ split: Split, _ what: String) -> Int {
        minimums["\(set).\(split.rawValue)"]?[what] ?? 0
    }
}

public enum PreregistrationError: Error, Equatable, CustomStringConvertible {
    case frozen
    case invalid(String)

    public var description: String {
        switch self {
        case .frozen: "the pre-registration is frozen: the sealed sets can't change"
        case .invalid(let why): "the pre-registration can't be frozen: \(why)"
        }
    }
}
