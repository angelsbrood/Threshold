import Foundation
import Local

/// Which side of the seal an item is on (RESEARCH-M5 section 7.1): development, which anything
/// may be tuned against, or the sealed test, which each candidate sees once.
public enum Split: String, Sendable, Codable, CaseIterable {
    case dev
    case test
}

/// What every item of a set carries, whatever it measures.
public protocol SetItem: Codable, Sendable {
    /// Stable across versions of the set: results and the person's review key on it.
    var id: String { get }
    var split: Split { get }
    /// The template or scene it came from: the clustered bootstrap's cluster, and the unit no
    /// split shares with the other.
    var template: String { get }
    /// Where it came from: generated, m4 (milestone 4's hand-written set), probe1, or person.
    var source: String { get }
}

/// A set's file: the version, its split, the canary when it's sealed, and the items.
public struct SetFile<Item: SetItem>: Codable, Sendable {
    public var version: Int
    public var split: Split
    public var canary: String?
    public var items: [Item]

    public init(split: Split, items: [Item]) {
        version = 2
        self.split = split
        canary = split == .test ? EvalSet.canary : nil
        self.items = items
    }
}

/// How a set may be opened. The test split opens only for a sealed pass, or for the shape
/// tests and the review page's counts (`inspection`), which send nothing to a model.
public enum SetAccess: Sendable {
    case development
    case sealed(SealedPass)
    case inspection
}

public enum SetError: Error, Equatable, CustomStringConvertible {
    case sealedNeedsSeal(String)
    case canaryInDevelopment(String)
    case sealedWithoutCanary(String)
    case wrongSplit(String, Split)
    case wrongVersion(String, Int)
    case missing(String)
    case notInSuccessSet(String)
    case notInBriefsSet(String)

    public var description: String {
        switch self {
        case .sealedNeedsSeal(let name): "\(name) is in the sealed test split, which opens only for a sealed pass (--split test --sealed)"
        case .canaryInDevelopment(let name): "\(name) holds the sealed sets' canary, so it isn't development data: nothing was read"
        case .sealedWithoutCanary(let name): "\(name) is in the sealed split but lacks its canary: nothing was read"
        case .wrongSplit(let name, let split): "\(name) holds an item or a header that isn't \(split.rawValue)"
        case .wrongVersion(let name, let version): "\(name) is version \(version); this tool reads version 2"
        case .missing(let name): "\(name) isn't there"
        case .notInSuccessSet(let id): "\(id) isn't one of the success set's tasks (Eval/success.json)"
        case .notInBriefsSet(let id): "\(id) isn't in the development briefs (Eval/dev/briefs.json)"
        }
    }
}

/// The evaluation's folder (`Eval/` in the repository): `dev/` committed, `sealed/` kept on
/// this Mac and out of git (the person, 2026-12-07), and the pre-registration and the pin at
/// its top.
/// Whose sets: milestone 5's (`asks.json`, pre-registration v1) or milestone 6's
/// (`asks-m6.json`, pre-registration v2), side by side in each split, each pinned on its own;
/// milestone 7's and 8's households (`spec/households-m7.json`), which make no asks; and
/// milestone 9's (pre-registration v5), which carries milestone 8's sealed families by hash and
/// pins the unseen domains, written by path, once after its freeze.
public enum EvalSets: String, Sendable, Codable, CaseIterable {
    case m5, m6, m7, m8, m9

    /// The milestone whose pre-registration a pass that names no sets is under (milestone 8, A6;
    /// milestone 9, G1): the scenarios, decided, rule and needs passes, and a draft's commands.
    /// Earlier sets are named.
    public static let current: EvalSets = .m9

    /// Whether the sets are households alone, with no asks or briefs file: milestone 7's, 8's
    /// and 9's, whose sealed families are scenarios.
    public var householdsOnly: Bool { self == .m7 || self == .m8 || self == .m9 }

    /// `name` as these sets call it: "asks.json" is milestone 6's "asks-m6.json", and
    /// milestone 7's "asks-m7.json".
    public func file(_ name: String) -> String {
        guard self != .m5, let dot = name.lastIndex(of: ".") else { return name }
        return "\(name[..<dot])-\(rawValue)\(name[dot...])"
    }
}

public struct EvalFolder: Sendable {
    public let root: URL

    public init(_ root: URL) {
        self.root = root
    }

    public func folder(_ split: Split) -> URL {
        root.appending(path: split == .dev ? "dev" : "sealed")
    }

    public var sealedPresent: Bool {
        FileManager.default.fileExists(atPath: folder(.test).path)
    }

    /// The items of `name` in `split`, read only as `access` allows. A development file must
    /// not hold the canary and a sealed one must, and every item must be on the file's side.
    public func load<Item: SetItem>(_ type: Item.Type, _ name: String, split: Split, access: SetAccess) throws -> [Item] {
        let label = "\(split == .dev ? "dev" : "sealed")/\(name)"
        if split == .test, case .development = access { throw SetError.sealedNeedsSeal(label) }
        let url = folder(split).appending(path: name)
        guard let data = try? Data(contentsOf: url) else { throw SetError.missing(label) }
        try Self.checkCanary(data, split: split, label: label)
        let file = try Self.decoder.decode(SetFile<Item>.self, from: data)
        guard file.version == 2 else { throw SetError.wrongVersion(label, file.version) }
        guard file.split == split, file.items.allSatisfy({ $0.split == split }) else { throw SetError.wrongSplit(label, split) }
        return file.items
    }

    /// Writes `items` as `name` in `split`, with the canary when sealed.
    public func write<Item: SetItem>(_ items: [Item], _ name: String, split: Split) throws {
        let url = folder(split).appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try Self.encoder.encode(SetFile(split: split, items: items)) + Data("\n".utf8)
        try data.write(to: url, options: .atomic)
    }

    /// The canary's rule for any file of a split, a set or not (a household, a frame manifest).
    public static func checkCanary(_ data: Data, split: Split, label: String) throws {
        let holds = data.range(of: Data(EvalSet.canaryMark.utf8)) != nil
        if split == .dev, holds { throw SetError.canaryInDevelopment(label) }
        if split == .test, !holds { throw SetError.sealedWithoutCanary(label) }
    }

    public static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
