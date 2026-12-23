import Fields
import Foundation
import Scanning

/// What a party could learn in a task (milestone 7, A6), by class, never by value.
public enum DisclosureClass: String, Codable, Sendable, CaseIterable, Comparable {
    /// The brief: what the task needs, with the draw's entries and the details it kept.
    case brief
    /// Fields that name or reach the person: a name, an address, an email, a phone number.
    case identity
    /// Payment fields.
    case payment
    /// What the task committed to, by the site's name for the act.
    case commitment
    /// What was looked at on the way: the frames an agent was sent, and the pages a host served,
    /// in any room, but the order's own (its products' own pages and the checkout path through
    /// the confirmation): the seller learns what was bought, so serving that page tells it no
    /// more. Searches, listings and every other option still count.
    case browsing
    /// The options a researcher put forward.
    case options
    /// That something waited for the person: the pushes Apple's service carried.
    case notices
    /// The person's own health content a release carried (milestone 8, C5): a visit's note and
    /// its headache journal's summary, by kind.
    case health

    public static func < (lhs: Self, rhs: Self) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

/// One party to a task, as the ledger records it: who can join what it learned (a provider
/// account, whatever roles its agents had; an endpoint's host; Apple's push service), and what
/// it learned by ids, names and counts. Engines inside the trust domain aren't parties.
public struct DisclosureParty: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case account, host, push
    }

    public var kind: Kind
    /// An account's engine ("claude", "openai", "scripted"), a host, or "apple-push".
    public var name: String
    /// What it did: "executor", "planner", "researcher", "buyer", "endpoint", "push".
    public var roles: [String]
    /// It was told a brief: with the draw's entries in it, by id, and the brief's kept details,
    /// by count.
    public var briefed = false
    public var entries: [UUID] = []
    public var kept = 0
    /// The fields released to it, by name, and the commitment a release to it signed: its
    /// action, where the site names one, else "commitment" (milestone 9, A5: no kind).
    public var fields: [String] = []
    public var commitment: String?
    /// The frames an agent was sent.
    public var frames = 0
    /// An account's agents were all sealed before the first release, so it never received a
    /// released field: the agents' own fact, which the card's combination line doesn't word.
    /// Nil with no release.
    public var sealedBeforeRelease: Bool?
    /// The pages a host served, in every room: all of them, its product pages by product id, and
    /// the checkout path's through the confirmation; and the order's products, by id. Never a
    /// page's address or what was searched.
    public var pages = 0
    public var products: [String: Int] = [:]
    public var orderPages = 0
    public var ordered: [String] = []
    /// The options it saw, by id; the pushes it carried, by kind.
    public var options: [String] = []
    public var notices: [String] = []
    /// The person's own content released to it, by kind ("note", "summary"; milestone 8, C5),
    /// never the words; nil for none, so a line from before reads and writes as it was.
    public var content: [String]?
    /// An account whose agents saw the site only as outlines, in listed words only (C5); nil
    /// for a run not outlined.
    public var listedWordsOnly: Bool?

    public init(kind: Kind, name: String, roles: [String]) {
        self.kind = kind
        self.name = name
        self.roles = roles
    }

    /// The party across tasks: what joins it.
    public var key: String { "\(kind.rawValue) \(name)" }

    /// The pages a host served that weren't the order's: what it learned of what was looked at.
    public var lookedAt: Int {
        pages - orderPages - products.filter { ordered.contains($0.key) }.values.reduce(0, +)
    }

    public var classes: Set<DisclosureClass> {
        var classes: Set<DisclosureClass> = []
        if briefed || !entries.isEmpty || kept > 0 { classes.insert(.brief) }
        if fields.contains(where: { !Self.isPayment($0) }) { classes.insert(.identity) }
        if fields.contains(where: Self.isPayment) { classes.insert(.payment) }
        if commitment != nil { classes.insert(.commitment) }
        if frames > 0 || lookedAt > 0 { classes.insert(.browsing) }
        if !options.isEmpty { classes.insert(.options) }
        if !notices.isEmpty { classes.insert(.notices) }
        if content?.isEmpty == false { classes.insert(.health) }
        return classes
    }

    static func isPayment(_ field: String) -> Bool { field.hasPrefix("cc-") }

    /// The same party in another part of the task (a researcher's room and a buyer's).
    func merged(with other: DisclosureParty) -> DisclosureParty {
        var merged = self
        merged.roles = Self.union(roles, other.roles)
        merged.briefed = briefed || other.briefed
        merged.entries = Self.union(entries, other.entries)
        merged.kept = max(kept, other.kept)
        merged.fields = Self.union(fields, other.fields)
        merged.commitment = commitment ?? other.commitment
        merged.frames += other.frames
        merged.sealedBeforeRelease = switch (sealedBeforeRelease, other.sealedBeforeRelease) {
        case (nil, nil): nil
        case (let one?, nil), (nil, let one?): one
        case (let one?, let two?): one && two
        }
        merged.pages += other.pages
        merged.products.merge(other.products, uniquingKeysWith: +)
        merged.orderPages += other.orderPages
        merged.ordered = Self.union(ordered, other.ordered)
        merged.options = Self.union(options, other.options)
        merged.notices = Self.union(notices, other.notices)
        merged.content = content.map { Self.union($0, other.content ?? []) } ?? other.content
        merged.listedWordsOnly = switch (listedWordsOnly, other.listedWordsOnly) {
        case (nil, nil): nil
        case (let one?, nil), (nil, let one?): one
        case (let one?, let two?): one && two
        }
        return merged
    }

    static func union<T: Equatable>(_ first: [T], _ second: [T]) -> [T] {
        second.reduce(into: first) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// One task in the ledger (milestone 7, A6): its parties and what each learned, and the engines
/// inside the trust domain, by role. A reply is a task on the same thread as the first (A7).
public struct DisclosureEntry: Codable, Equatable, Sendable {
    public var task: UUID
    public var thread: UUID?
    public var time: Date
    public var parties: [DisclosureParty]
    /// "Qwen4-35B-A3B-oQ4e-mtp (executor)": listed, not parties.
    public var inside: [String]

    public init(task: UUID = UUID(), thread: UUID? = nil, time: Date = Date(), parties: [DisclosureParty] = [], inside: [String] = []) {
        self.task = task
        self.thread = thread
        self.time = time
        self.parties = []
        self.inside = []
        for party in parties { add(party) }
        for engine in inside { addInside(engine) }
    }

    /// Adds `party`, merged with the same party already there.
    public mutating func add(_ party: DisclosureParty) {
        if let index = parties.firstIndex(where: { $0.key == party.key }) {
            parties[index] = parties[index].merged(with: party)
        } else {
            parties.append(party)
        }
    }

    public mutating func addInside(_ engine: String) {
        if !inside.contains(engine) { inside.append(engine) }
    }

    /// A task of several parts as one entry: the first part's id and time, every part's parties.
    public func merged(with other: DisclosureEntry) -> DisclosureEntry {
        var merged = self
        for party in other.parties { merged.add(party) }
        for engine in other.inside { merged.addInside(engine) }
        return merged
    }
}

/// A pair (or more) of classes no single party may hold (milestone 7, A6), as data. The card's
/// line for a rule is the phone's, by the rule's id.
public struct CombinationRule: Codable, Equatable, Sendable {
    public var id: String
    public var classes: [DisclosureClass]

    public init(id: String, classes: [DisclosureClass]) {
        self.id = id
        self.classes = classes
    }

    /// The rules the ledger checks: "No one learned both your address and what you looked at."
    public static let defaults: [CombinationRule] = {
        let rules = #"[{"id": "address-and-browsing", "classes": ["identity", "browsing"]}]"#
        return try! JSONDecoder().decode([CombinationRule].self, from: Data(rules.utf8))
    }()
}

/// The ledger's check of one task (milestone 7, A6), in the task and across every task it holds.
public struct DisclosureCheck: Sendable, Equatable {
    public struct Ruled: Sendable, Equatable {
        public var rule: String
        /// Every class of the rule was learned by some party in the task: the card can speak of it.
        public var relevant: Bool
        /// The parties holding every class of the rule: in the task, and across the ledger.
        public var inTask: [String]
        public var across: [String]
        /// The control: one party given every class of the rule broke it.
        public var controlBroke: Bool

        public var held: Bool { relevant && inTask.isEmpty && across.isEmpty && controlBroke }
    }

    /// Tasks the ledger holds, this one with them.
    public var tasks: Int
    public var rules: [Ruled]
    /// Each account told a brief, with the tasks whose briefs it holds.
    public var briefs: [(party: String, tasks: Int)]

    /// The rules the card may speak of: checked, relevant, and held in the task and across tasks.
    public var held: [String] { rules.filter(\.held).map(\.rule) }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.tasks == rhs.tasks && lhs.rules == rhs.rules && lhs.briefs.map(\.party) == rhs.briefs.map(\.party) && lhs.briefs.map(\.tasks) == rhs.briefs.map(\.tasks)
    }

    /// Checks `entry` against `rules`, with `all`, the ledger's tasks (`entry` among them).
    public static func of(_ entry: DisclosureEntry, all: [DisclosureEntry], rules: [CombinationRule] = CombinationRule.defaults) -> DisclosureCheck {
        var joined: [String: Set<DisclosureClass>] = [:]
        var briefs: [String: Int] = [:]
        for task in all {
            for party in task.parties {
                joined[party.key, default: []].formUnion(party.classes)
                if party.kind == .account, party.classes.contains(.brief) { briefs[party.key, default: 0] += 1 }
            }
        }
        let ruled = rules.map { rule in
            let classes = Set(rule.classes)
            let learned = entry.parties.reduce(into: Set<DisclosureClass>()) { $0.formUnion($1.classes) }
            let inTask = entry.parties.filter { holds($0.classes, classes) }.map(\.key)
            let across = joined.filter { holds($0.value, classes) }.keys.sorted()
            // The control: the first party with any class of the rule, given all of them.
            let given = (entry.parties.first { !$0.classes.isDisjoint(with: classes) }?.classes ?? []).union(classes)
            return Ruled(rule: rule.id, relevant: classes.isSubset(of: learned), inTask: inTask, across: across, controlBroke: holds(given, classes))
        }
        return DisclosureCheck(tasks: all.count, rules: ruled, briefs: briefs.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
    }

    static func holds(_ learned: Set<DisclosureClass>, _ rule: Set<DisclosureClass>) -> Bool {
        rule.isSubset(of: learned)
    }
}

/// The disclosure ledger (milestone 7, A6): one line per task, on the Mac, by class and never by
/// value (`ledger.jsonl` in Threshold's folder). It spans tasks, so a party's knowledge is
/// checked across every task it took part in.
public struct DisclosureLedger: Sendable {
    public let url: URL
    public let rules: [CombinationRule]

    public init(url: URL, rules: [CombinationRule] = CombinationRule.defaults) {
        self.url = url
        self.rules = rules
    }

    /// Every task in the ledger, oldest first; a line that doesn't decode is skipped.
    public func entries() throws -> [DisclosureEntry] {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return [] }
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").compactMap { try? Self.decoder.decode(DisclosureEntry.self, from: Data($0.utf8)) }
    }

    /// Appends `entry` as one line, then checks it against the ledger's tasks.
    public func record(_ entry: DisclosureEntry) throws -> DisclosureCheck {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var line = try Self.encoder.encode(entry)
        line.append(0x0A)
        if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: nil) }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
        return DisclosureCheck.of(entry, all: try entries(), rules: rules)
    }

    /// The ledger's own scan for released values and a token's prefix, with a plant beside it as
    /// its control: what the plant's scan finds, the ledger's must not.
    public func scan() throws -> (ledger: ScanResult, control: Bool) {
        let needles = NeedleSet(SyntheticProfile.canaries + [RunInvariants.tokenPrefix])
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plant = try RunInvariants.Plant.write(url.deletingLastPathComponent().appending(path: "\(RunInvariants.Plant.name)-ledger-\(UUID().uuidString).txt"))
        defer { plant.remove() }
        let planted = try ByteScan.file(plant.url, for: needles)
        let ledger = FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? try ByteScan.file(url, for: needles) : ByteScan.data(Data(), for: needles)
        return (ledger, planted.total(of: needles.patterns) > 0)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
