import CryptoKit
import Foundation

/// What a pass's results begin with: everything that makes two passes comparable, so a resumed
/// pass can prove it's the same one, and a sealed result carries the pre-registration it was
/// held to.
public struct ResultHeader: Codable, Sendable, Equatable {
    public var configuration: Configuration
    public var split: Split
    public var sealed: Bool
    /// SHA-256 of the set files the pass reads, in name order.
    public var setHash: String
    /// SHA-256 of `Eval/preregistration.json` as it was.
    public var preregistrationHash: String
    /// oMLX's pinned files as checked before the pass; nil for passes with no local model.
    public var pin: OMLXPin?
    public var started: Date
    /// The commit the binary was built from (`BuildSource`), "+uncommitted" when tracked files
    /// differed from it; nil when unrecorded. Outside the configuration, so it changes no hash
    /// or pin, and outside `sameAs`, so a rebuild can carry a stopped pass on.
    public var source: String? = nil

    public init(configuration: Configuration, split: Split, sealed: Bool, setHash: String, preregistrationHash: String, pin: OMLXPin?,
                started: Date = Date(), source: String? = nil) {
        self.configuration = configuration
        self.split = split
        self.sealed = sealed
        self.setHash = setHash
        self.preregistrationHash = preregistrationHash
        self.pin = pin
        self.started = started
        self.source = source
    }

    /// The same pass, whenever it started and whichever build carried it on.
    public func sameAs(_ other: ResultHeader) -> Bool {
        var mine = self, theirs = other
        mine.started = .distantPast
        theirs.started = .distantPast
        mine.source = nil
        theirs.source = nil
        // The build in a v4 configuration is the source again: a development pass carries on
        // across a rebuild, and the seal holds a sealed one to its own build.
        mine.configuration.build = nil
        theirs.configuration.build = nil
        return mine == theirs
    }

    /// The header of `folder`'s results, whatever their lines hold.
    public static func read(in folder: URL) throws -> ResultHeader {
        let data = try Data(contentsOf: folder.appending(path: "results.jsonl"))
        guard let first = data.split(separator: UInt8(ascii: "\n")).first else { throw ResultsError.noHeader }
        return try EvalFolder.decoder.decode(ResultHeader.self, from: Data(first))
    }

    /// "build 9e450c7", or "build unrecorded" for a header from before builds were recorded or a
    /// binary built outside build.sh.
    public var sourceLine: String { "build \(source ?? "unrecorded")" }

    /// The note for a resumed pass whose binary isn't the one it began on, or nil when it is.
    public func resumed(on now: String?) -> String? {
        now == source ? nil : "resumed on \(ResultHeader(configuration: configuration, split: split, sealed: sealed, setHash: setHash, preregistrationHash: preregistrationHash, pin: pin, source: now).sourceLine); the pass began on \(sourceLine), so its lines span two builds"
    }
}

/// What a pass ran: the measurement, the models and their wording. Its hash names it in the
/// sealed-pass log, so a configuration sees the test once.
public struct Configuration: Codable, Sendable, Equatable {
    /// briefs, judgments or draws.
    public var kind: String
    /// scripted, redactor, omlx or claude, and how its passes are set ("Clef alone", …).
    public var local: String
    public var models: [String]
    /// SHA-256 of the spec's words the models are given: for oMLX's models, of each request as
    /// oMLX would get it (`RequestSkeleton`), so its schema's order and placement count too.
    public var specHash: String
    /// Anything else that changes an answer: thresholds, a stand-in's mode.
    public var options: [String: String]
    /// The build that ran it, commit and toolchain (`BuildSource`), under pre-registration v4 and
    /// later (milestone 8, A6): a code change is a new configuration. Left out of the encoding
    /// when nil, so every earlier configuration keeps its hash.
    public var build: String?

    public init(kind: String, local: String, models: [String] = [], specHash: String, options: [String: String] = [:], build: String? = nil) {
        self.kind = kind
        self.local = local
        self.models = models
        self.specHash = specHash
        self.options = options
        self.build = build
    }

    public var hash: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return Digest.hex(SHA256.hash(data: (try? encoder.encode(self)) ?? Data()))
    }

    /// What the pass's knobs are (milestone 8, A7): the configuration less its build and, for a
    /// scenarios pass, less what its set and its pace are (the scenarios' texts in the spec hash,
    /// their count, rooms at once, a sample). A development pass and a sealed pass of the same
    /// knobs share it; v4's freeze records it and the seal holds a sealed pass to it.
    public var knobsHash: String {
        var knobs = self
        knobs.build = nil
        if kind == "scenarios" {
            knobs.specHash = ""
            for key in Self.paceAndSet { knobs.options[key] = nil }
        }
        return knobs.hash
    }

    /// A scenarios pass's options that say which scenarios and how fast, not how it judges: the
    /// unseen domains' too (milestone 9, G5), so their pass's knobs are development's.
    public static let paceAndSet = ["scenarios", "parallel", "stratified", "suite", "unseen"]

    /// This configuration as a pass on `sets` runs it: with `build` under pre-registration v4 and
    /// later, whose configuration names its code; as it is under earlier ones, or with no
    /// pre-registration written.
    public func built(under folder: EvalFolder, _ sets: EvalSets, build: String?) -> Configuration {
        var configuration = self
        if ((try? Preregistration.load(folder, sets))?.version ?? 0) >= 4 { configuration.build = build }
        return configuration
    }

    /// The hash with the build left out: what the seal's "once" goes by, so a rebuild doesn't
    /// give a configuration a second look at the test.
    public var measuredHash: String {
        var measured = self
        measured.build = nil
        return measured.hash
    }
}

/// A pass's results, written as they come (RESEARCH-M5 section 7.1): `results.jsonl`, its
/// header on the first line and one line per item after it, each flushed before the next item
/// starts. A crash or a stopped Claude pass keeps what ran, and `--resume` carries on.
public final class ResultsLog<Line: Codable & Sendable> {
    public let url: URL
    public let header: ResultHeader
    public private(set) var lines: [Line]
    private let key: (Line) -> String
    private let handle: FileHandle

    public static func file(in folder: URL) -> URL { folder.appending(path: "results.jsonl") }

    /// Starts `folder`'s log, or with `resume`, opens it: its header must be `header`'s, apart
    /// from when it started, and the lines already there are kept. `key` names a line, so a
    /// resumed pass skips what's done.
    public init(folder: URL, header: ResultHeader, resume: Bool, key: @escaping (Line) -> String) throws {
        url = Self.file(in: folder)
        self.key = key
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let exists = FileManager.default.fileExists(atPath: url.path)
        if resume {
            guard exists else { throw ResultsError.nothingToResume(folder.path) }
            let (kept, lines) = try Self.read(folder)
            guard kept.sameAs(header) else { throw ResultsError.notTheSamePass }
            self.header = kept
            self.lines = lines
            // Drop a line a crash cut short, so the next one starts clean.
            try Self.rewrite(url, header: kept, lines: lines)
        } else {
            guard !exists else { throw ResultsError.alreadyThere(folder.path) }
            self.header = header
            lines = []
            try Self.rewrite(url, header: header, lines: [])
        }
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    deinit {
        try? handle.close()
    }

    /// The keys of the lines written.
    public var done: Set<String> { Set(lines.map(key)) }

    public func append(_ line: Line) throws {
        try handle.write(contentsOf: Self.encoded(line))
        try handle.synchronize()
        lines.append(line)
    }

    /// The header and every whole line of `folder`'s log. A last line with no newline is one a
    /// crash cut short, and is left out.
    public static func read(_ folder: URL) throws -> (ResultHeader, [Line]) {
        let data = try Data(contentsOf: file(in: folder))
        var rows = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map { Data($0) }
        if rows.last?.isEmpty == true { rows.removeLast() } else if !rows.isEmpty, data.last != UInt8(ascii: "\n") { rows.removeLast() }
        guard let first = rows.first else { throw ResultsError.noHeader }
        let decoder = EvalFolder.decoder
        let header = try decoder.decode(ResultHeader.self, from: first)
        return (header, try rows.dropFirst().map { try decoder.decode(Line.self, from: $0) })
    }

    static func rewrite(_ url: URL, header: ResultHeader, lines: [Line]) throws {
        var data = try encoded(header)
        for line in lines { data += try encoded(line) }
        try data.write(to: url, options: .atomic)
    }

    static func encoded(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value) + Data("\n".utf8)
    }
}

public enum ResultsError: Error, Equatable, CustomStringConvertible {
    case nothingToResume(String)
    case alreadyThere(String)
    case notTheSamePass
    case noHeader

    public var description: String {
        switch self {
        case .nothingToResume(let path): "--resume: there are no results in \(path)"
        case .alreadyThere(let path): "\(path) already holds results: resume them with --resume, or choose another --out"
        case .notTheSamePass: "--resume: those results are from another configuration, set, split or pre-registration"
        case .noHeader: "the results file has no header"
        }
    }
}

enum Digest {
    static func hex(_ digest: some Sequence<UInt8>) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(_ data: Data) -> String {
        hex(SHA256.hash(data: data))
    }
}
