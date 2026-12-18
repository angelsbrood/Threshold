import CryptoKit
import Foundation

/// A sealed pass, opened by `Seal.open` alone: the only way to read the test split for a
/// measurement.
public struct SealedPass: Sendable, Equatable {
    public let configurationHash: String
    public let out: String
    /// The pre-registration the pass is held to, and its hash.
    public let preregistrationHash: String
    let log: URL
}

/// The seal on the test split (RESEARCH-M5 section 7.1, PLAN-M5 decision 8). A sealed pass
/// opens only when:
/// - the pre-registration is frozen, and the sealed files are the ones it pins, each there;
/// - a pass that seats Claude is under a pre-registration whose cap allows Claude (v3's is 0);
/// - for a pass with local models, oMLX's files are the pinned ones;
/// - this configuration has no sealed pass logged, unless it's resuming its own: one at
///   another build (milestone 8, A6) is the same configuration, so a rebuild doesn't reopen it;
/// - under pre-registration v4 and later, the configuration names a build from a commit with
///   nothing uncommitted beside it, and its toolchain.
/// Every pass is logged in `sealed/passes.jsonl`, when it starts and when it ends.
public enum Seal {
    public struct Entry: Codable, Sendable, Equatable {
        public var time: Date
        /// started or finished.
        public var event: String
        public var configurationHash: String
        public var configuration: Configuration
        public var out: String
        public var preregistrationHash: String
        public var items: Int?
    }

    public static func logFile(_ folder: EvalFolder) -> URL {
        folder.folder(.test).appending(path: "passes.jsonl")
    }

    /// Opens a sealed pass of `configuration` writing to `out`. `pin` is oMLX's files as they
    /// are now, or nil for a pass with no local model. `seatsClaude` says whether any of the
    /// pass's seats is Claude's.
    public static func open(_ configuration: Configuration, folder: EvalFolder, out: URL, resume: Bool, pin: OMLXPin?, sets: EvalSets = .m5,
                            seatsClaude: Bool = false) throws -> SealedPass {
        guard folder.sealedPresent else { throw SealError.noSealedSets }
        let preregistration = try Preregistration.load(folder, sets)
        guard preregistration.isFrozen else { throw SealError.notFrozen }
        if seatsClaude, preregistration.claudeCap == 0 { throw SealError.claudeSeated }
        for (name, hash) in preregistration.sealedFiles.sorted(by: { $0.key < $1.key }) {
            let url = folder.folder(.test).appending(path: name)
            guard FileManager.default.fileExists(atPath: url.path) else { throw SealError.sealedFileMissing(name) }
            guard let data = try? Data(contentsOf: url) else { throw SealError.sealedFileUnreadable(name) }
            guard Digest.sha256(data) == hash else { throw SealError.sealedFileChanged(name) }
        }
        if let pin {
            guard let pinned = try OMLXPin.load(folder) else { throw SealError.noPin }
            let differences = pinned.differences(from: pin)
            guard differences.isEmpty else { throw SealError.pinMismatch(differences) }
        }
        if preregistration.version >= 4, !BuildSource.isMeasurable(configuration.build) {
            throw SealError.buildUnmeasurable(configuration.build)
        }
        // v4's knobs (A7): only a pass the freeze recorded, from the development pass that ran it.
        if preregistration.version >= 4, !(preregistration.configurations ?? [:]).values.contains(configuration.knobsHash) {
            throw SealError.knobsNotPreregistered
        }
        return try start(configuration, out: out, resume: resume, log: logFile(folder), preregistrationHash: try Preregistration.hash(folder, sets))
    }

    /// Logs a pass of `configuration` as started in `log`, once: another of the same measured
    /// configuration is refused, unless it's resuming its own folder at its own build.
    static func start(_ configuration: Configuration, out: URL, resume: Bool, log: URL, preregistrationHash: String) throws -> SealedPass {
        let hash = configuration.hash, measured = configuration.measuredHash
        if let earlier = try read(log).first(where: { $0.configuration.measuredHash == measured && $0.event == "started" }) {
            guard resume, earlier.out == out.path else { throw SealError.alreadyRun(earlier.time) }
            guard earlier.configuration.build == configuration.build else { throw SealError.resumedAtAnotherBuild(earlier.configuration.build) }
        }
        try append(Entry(time: Date(), event: "started", configurationHash: hash, configuration: configuration, out: out.path,
                         preregistrationHash: preregistrationHash), to: log)
        return SealedPass(configurationHash: hash, out: out.path, preregistrationHash: preregistrationHash, log: log)
    }

    /// The unseen domains' log (milestone 9, G5): in their own folder, beside the files.
    public static func unseenLog(_ unseen: URL) -> URL { unseen.appending(path: "passes.jsonl") }

    /// Opens a pass of the unseen domains (milestone 9, G5) in their own folder `unseen`, reading
    /// `read` there (each `scenarios/<id>.json` or `households/<id>.json`). It opens only when:
    /// - the pre-registration is v5 or later and frozen, and its unseen block is pinned;
    /// - the files read are the block's pins exactly, none unpinned and none left unread, each as
    ///   it was pinned;
    /// - a pass that seats Claude asks no more of it than the block's cap;
    /// - for a pass with local models, oMLX's files are the pinned ones;
    /// - the configuration names a measurable build, and its knobs are ones the freeze recorded,
    ///   unless it's the scripted stand-in's plumbing (`plumbing`), which measures nothing;
    /// - this configuration has no pass of the domains logged, unless it's resuming its own.
    /// It's logged in the folder's `passes.jsonl`, when it starts and when it ends.
    public static func openUnseen(_ configuration: Configuration, folder: EvalFolder, unseen: URL, read: [String], out: URL, resume: Bool, pin: OMLXPin?,
                                  sets: EvalSets, claudeCap: Int?, plumbing: Bool) throws -> SealedPass {
        let preregistration = try Preregistration.load(folder, sets)
        guard preregistration.version >= 5, let block = preregistration.unseen else { throw SealError.unseenNotPinned }
        guard preregistration.isFrozen else { throw SealError.unseenNotFrozen(sets.file("preregistration.json")) }
        guard !block.files.isEmpty else { throw SealError.unseenNotPinned }
        let pinned = Set(block.files.keys), names = Set(read)
        let unpinned = names.subtracting(pinned).sorted(), unread = pinned.subtracting(names).sorted()
        guard unpinned.isEmpty else { throw SealError.unseenUnpinned(unpinned) }
        guard unread.isEmpty else { throw SealError.unseenUnread(unread) }
        for (name, hash) in block.files.sorted(by: { $0.key < $1.key }) {
            guard let data = try? Data(contentsOf: unseen.appending(path: name)) else { throw SealError.unseenMissing(name) }
            guard Digest.sha256(data) == hash else { throw SealError.unseenChanged(name) }
        }
        if let claudeCap, claudeCap > block.claudeCap { throw SealError.unseenCapOver(claudeCap, block.claudeCap) }
        if let pin {
            guard let pinnedOMLX = try OMLXPin.load(folder) else { throw SealError.noPin }
            let differences = pinnedOMLX.differences(from: pin)
            guard differences.isEmpty else { throw SealError.pinMismatch(differences) }
        }
        guard BuildSource.isMeasurable(configuration.build) else { throw SealError.buildUnmeasurable(configuration.build) }
        if !plumbing, !(preregistration.configurations ?? [:]).values.contains(configuration.knobsHash) { throw SealError.knobsNotPreregistered }
        return try start(configuration, out: out, resume: resume, log: unseenLog(unseen), preregistrationHash: try Preregistration.hash(folder, sets))
    }

    /// A sealed pass of scenarios (item B9) reads the sealed split's `scenarios/`, and there
    /// only families its pre-registration pins: one written after the pins, or a folder
    /// elsewhere, would be measured unpinned. `names` are the files it read. Checked before the
    /// seal opens, so a refusal doesn't use up the configuration's one pass.
    public static func checkFamilies(_ names: [String], in scenarios: URL, folder: EvalFolder, sets: EvalSets) throws {
        let sealed = folder.folder(.test).appending(path: "scenarios")
        guard scenarios.resolvingSymlinksInPath().standardizedFileURL.path == sealed.resolvingSymlinksInPath().standardizedFileURL.path else {
            throw SealError.familiesElsewhere(scenarios.path)
        }
        let pinned = Set(try Preregistration.load(folder, sets).sealedFiles.keys)
        let unpinned = names.map { "scenarios/\($0)" }.filter { !pinned.contains($0) }.sorted()
        guard unpinned.isEmpty else { throw SealError.familiesUnpinned(unpinned) }
    }

    /// Logs the pass's end, with how many items it measured.
    public static func finish(_ pass: SealedPass, configuration: Configuration, items: Int) throws {
        try append(Entry(time: Date(), event: "finished", configurationHash: pass.configurationHash, configuration: configuration, out: pass.out,
                         preregistrationHash: pass.preregistrationHash, items: items), to: pass.log)
    }

    public static func log(_ folder: EvalFolder) throws -> [Entry] { try read(logFile(folder)) }

    /// A log's entries, none when it isn't there.
    public static func read(_ log: URL) throws -> [Entry] {
        guard let data = try? Data(contentsOf: log) else { return [] }
        return try data.split(separator: UInt8(ascii: "\n")).map { try EvalFolder.decoder.decode(Entry.self, from: Data($0)) }
    }

    static func append(_ entry: Entry, to url: URL) throws {
        let line = try ResultsLog<Entry>.encoded(entry)
        if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
        try handle.synchronize()
    }
}

public enum SealError: Error, Equatable, CustomStringConvertible {
    case noSealedSets
    case notFrozen
    case sealedFileChanged(String)
    case sealedFileMissing(String)
    case sealedFileUnreadable(String)
    case claudeSeated
    case familiesElsewhere(String)
    case familiesUnpinned([String])
    case noPin
    case pinMismatch([String])
    case alreadyRun(Date)
    case buildUnmeasurable(String?)
    case resumedAtAnotherBuild(String?)
    case knobsNotPreregistered
    case unseenNotPinned
    /// The pre-registration file the unseen domains' pass is under, by name in Eval/.
    case unseenNotFrozen(String)
    case unseenUnpinned([String])
    case unseenUnread([String])
    case unseenMissing(String)
    case unseenChanged(String)
    case unseenCapOver(Int, Int)

    public var description: String {
        switch self {
        case .noSealedSets: "there are no sealed sets on this Mac (Eval/sealed/)"
        case .notFrozen: "the pre-registration isn't frozen (Eval/preregistration.json): no sealed pass before it is"
        case .sealedFileChanged(let name): "sealed/\(name) isn't the file the pre-registration pins"
        case .sealedFileMissing(let name): "sealed/\(name) is missing: the pre-registration pins it, so no sealed pass starts without it"
        case .sealedFileUnreadable(let name): "sealed/\(name) can't be read: the pre-registration pins it, so no sealed pass starts without reading it"
        case .claudeSeated: "the pre-registration allows Claude no requests (its cap is 0), so a sealed pass that seats Claude isn't run"
        case .familiesElsewhere(let path): "a sealed pass reads the families in the sealed split's scenarios/, not \(path)"
        case .familiesUnpinned(let names): "the pre-registration doesn't pin \(names.map { "sealed/\($0)" }.joined(separator: ", ")): a family written after the pins isn't measured"
        case .noPin: "oMLX has no pin (Eval/omlx-pin.json): run `threshold-dev local pin` at the person's moment"
        case .pinMismatch(let what): "oMLX's files aren't the pinned ones: \(what.joined(separator: "; "))"
        case .alreadyRun(let date): "this configuration had its sealed pass on \(date.formatted(.iso8601)); each sees the test once"
        case .buildUnmeasurable(let build):
            "the pre-registration (v4 or later) puts the build in the configuration, and \(build.map { "\"\($0)\"" } ?? "an unrecorded build") "
                + "can't name it: build with `scripts/build.sh host` from a commit with nothing uncommitted"
        case .knobsNotPreregistered:
            "the pre-registration (v4 or later) holds no pass with these knobs: a sealed pass runs a configuration the freeze recorded from its development pass"
        case .resumedAtAnotherBuild(let build):
            "this sealed pass started at \(build.map { "build \($0)" } ?? "no recorded build"): it carries on only at the build it started at"
        case .unseenNotPinned: "the pre-registration (v5 or later) has no pinned unseen domains: they're pinned after the freeze, by the session that writes them"
        case .unseenNotFrozen(let file): "the pre-registration (Eval/\(file)) isn't frozen: no pass of the unseen domains before it is"
        case .unseenUnpinned(let names): "the unseen block doesn't pin \(names.joined(separator: ", ")): a file written after the pins isn't measured"
        case .unseenUnread(let names): "the unseen block pins \(names.joined(separator: ", ")), which this pass doesn't read: it reads every pinned domain"
        case .unseenMissing(let name): "\(name) is missing from the unseen domains' folder: the block pins it"
        case .unseenChanged(let name): "\(name) isn't the file the unseen block pins"
        case .unseenCapOver(let cap, let block): "--claude-cap \(cap) is over the unseen block's cap of \(block) Claude requests"
        }
    }
}
