import Foundation

/// What a task commits the person to (milestone 6 breadth), as the endpoint's threshold signal
/// named it: an order placed, a slot booked, a message sent, a form submitted, a booking
/// changed. Every task that commits ends at one, a page where something binding happens. The
/// phone shows it on the release sheet before Face ID, and the release key signs it
/// (`ReleaseProof`), so the Mac takes a release only for the commitment the phone showed. None
/// of it is a value of the person's.
///
/// A commitment is the site's facts (`Fact`, milestone 9), each a label, a typed value and an
/// origin, with the site's name and its own words for the act. No kind says what it is: a new
/// domain is a site's data, and every reader here reads the facts by their types, groups and
/// origins, never by a label it knows.
public struct Commitment: Sendable, Equatable, Codable, CustomStringConvertible {
    /// The site's name, as its record holds it: "Quillmoor Auctions". Nil when it names none.
    public var site: String?
    /// The site's own words for the act that commits, as its button says: "Place bid". Nil when
    /// it names none.
    public var action: String?
    /// The site's facts, in the site's order: what the sheet shows and the release signs.
    public var facts: [Fact]
    /// What the phone makes from a grant and puts into the site's form (milestone 8, C5's note
    /// and journal summary), each under the site's label for it: signed as what it is, its words
    /// never in the commitment. Empty for most.
    public var made: [Made]

    /// One thing the phone makes for the site's form: the site's label for it, and which of the
    /// things the phone can make it is (`ReleaseContentKind`, a closed set as the value types are).
    public struct Made: Sendable, Hashable, Codable {
        public var label: String
        public var made: ReleaseContentKind

        public init(_ label: String, _ made: ReleaseContentKind) {
            self.label = label.settled()
            self.made = made
        }

        private enum CodingKeys: String, CodingKey, CaseIterable { case label, made }

        public init(from decoder: any Decoder) throws {
            let container = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
            self.init(try container.decode(String.self, forKey: AnyKey("label")), try container.decode(ReleaseContentKind.self, forKey: AnyKey("made")))
            if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a made thing with no label"))
            }
        }
    }

    /// A commitment as a site's record holds it, its name and its word for the act settled as its
    /// facts' words are (`String.settled`): one of nothing but such marks is none.
    public init(site: String? = nil, action: String? = nil, facts: [Fact], made: [Made] = []) {
        func named(_ words: String?) -> String? {
            words.map { $0.settled() }.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 }
        }
        self.site = named(site)
        self.action = named(action)
        self.facts = facts
        self.made = made
    }

    // MARK: - Coding

    private static let keys: Set<String> = ["site", "action", "facts", "made"]

    /// Reads a commitment as it's written, its facts: any other key is refused with its path, and
    /// so is a released value, which only a site's record holds after the release. A decoder that
    /// reads what an earlier version kept (`CodingUserInfoKey.keptCommitments`) also reads past the
    /// kind once written beside the facts, and reads the two forms from before them
    /// (`KeptCommitment`).
    public init(from decoder: Decoder) throws {
        let kept = decoder.userInfo[.keptCommitments] as? Bool == true
        if kept, try !decoder.container(keyedBy: AnyKey.self).contains(AnyKey("facts")) {
            self.init(facts: try KeptCommitment.facts(from: decoder))
            return
        }
        let container = try Strict.container(decoder, known: kept ? Self.keys.union(["kind"]) : Self.keys)
        let facts = try container.decode([Fact].self, forKey: AnyKey("facts"))
        if let index = facts.firstIndex(where: { $0.origin == .released }) {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath + [AnyKey("facts")],
                                                    debugDescription: "facts[\(index)] was released: a commitment holds no released value"))
        }
        self.init(site: try container.decodeIfPresent(String.self, forKey: AnyKey("site")),
                  action: try container.decodeIfPresent(String.self, forKey: AnyKey("action")), facts: facts,
                  made: try container.decodeIfPresent([Made].self, forKey: AnyKey("made")) ?? [])
    }

    /// The site and its action when they're named, the facts, and what's made when there is
    /// something.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        try container.encodeIfPresent(site, forKey: AnyKey("site"))
        try container.encodeIfPresent(action, forKey: AnyKey("action"))
        try container.encode(facts, forKey: AnyKey("facts"))
        if !made.isEmpty { try container.encode(made, forKey: AnyKey("made")) }
    }

    /// Whether the phone can show it whole, so the person sees everything the proof signs, read
    /// from its facts alone. It holds a fact, and each is well formed (`Fact.problem`) and renders
    /// by its type in words that aren't blank (`Fact.Value.shown`, which has a form for every one
    /// of the 13 types). A commitment with no facts isn't showable, nor one holding a fact the
    /// person couldn't see, since the release signs them all. The Mac asks the phone only with such
    /// a commitment (`PhoneAuthorizer`, `FieldCheck`, `RunHandoff`), and the phone reviews nothing
    /// else (`PhoneLink`).
    public var isShowable: Bool {
        !facts.isEmpty && facts.allSatisfy { fact in
            fact.problem == nil && !fact.value.shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Whether each of `places` can be marked on the phone's sheet as chosen with nothing deciding it
    /// (milestone 9, C3): a fact of its own that the person or the agent chose or entered, never
    /// one the site set, but for a party: who it's with can be the site's own name, and nobody's
    /// choice (B2). In order and each once. `noted`, what a note of the person's decided, the same,
    /// and none of it in `places`: a fact has one mark.
    public func canMark(_ places: [Int], noted: [Int] = []) -> Bool {
        (places + noted).allSatisfy { facts.indices.contains($0) && (facts[$0].origin != .site || facts[$0].value.type == .party) }
            && [places, noted].allSatisfy { zip($0, $0.dropFirst()).allSatisfy(<) } && Set(places).isDisjoint(with: noted)
    }

    /// The commitment with `lines` after its own facts: what the last page's form already has set
    /// (milestone 9, m9-already-set.md), so the places of its own stay as they were.
    public func adding(_ lines: [Fact]) -> Commitment {
        var whole = self
        whole.facts += lines
        return whole
    }

    // MARK: - Read from its facts

    /// How many it commits to, for the judgment's line at the signal: the counts its lines hold,
    /// added up (a line is a group of facts, and a cart's says how many of its item), else one act,
    /// when it holds anything the person chose or entered. Nil when there's nothing to count: no
    /// facts, or the site's alone, such as an empty cart's total.
    public var count: Int? {
        let counts = facts.compactMap { fact -> Int? in if fact.group != nil, case .count(let count) = fact.value { count } else { nil } }
        if !counts.isEmpty { return counts.reduce(0, +) }
        return facts.contains { $0.origin == .chosen || $0.origin == .entered } ? 1 : nil
    }

    /// Why `held`, the commitment as the endpoint holds or took it, isn't this one, or nil when it
    /// is: every fact, by its label, group and value, so a fact on one side only is a difference.
    /// The one rule for the handoff's stop and the report's check (2026-12-08). The person's own
    /// words are never quoted.
    public func mismatch(_ held: Commitment) -> String? {
        Self.mismatch(facts: facts, held: held.facts)
    }

    /// Why `held`'s facts aren't `facts` (milestone 9, A1), or nil when they are: the first fact
    /// either holds that the other doesn't, by its label, group and value (its origin is where it
    /// came from, not what it says), in the site's order; a text typed into the site by its
    /// length, never its words.
    static func mismatch(facts: [Fact], held: [Fact]) -> String? {
        struct Said: Equatable {
            var label: String
            var group: Int?
            var value: Fact.Value
        }
        let mine = facts.map { Said(label: $0.label, group: $0.group, value: $0.value) }
        let theirs = held.map { Said(label: $0.label, group: $0.group, value: $0.value) }
        guard mine != theirs else { return nil }
        if let index = theirs.firstIndex(where: { !mine.contains($0) }) {
            let fact = held[index]
            let value = fact.isQuotable ? fact.value.shown : "another, of \(fact.value.words?.count ?? 0) characters"
            return "the site's \(fact.label) was \(value)"
        }
        if let index = mine.firstIndex(where: { !theirs.contains($0) }) {
            return "the site's record has no \(facts[index].label)"
        }
        return "the site's facts were in another order"
    }

    /// The commitment in a report's words: each fact as "label: value", a typed text by its length,
    /// never the person's own words: "Lot: Walnut writing desk, Maximum bid: $60.00".
    public var description: String { facts.map(\.description).joined(separator: ", ") }
}

extension [Fact] {
    /// The time a site's record holds: its first fact of a time the person chose (a change's new
    /// time, not the time the booking was already for), else its first fact of a time; the start of
    /// a window, with its zone.
    public var heldTime: (at: Date, zone: TimeZone)? {
        let times = filter { $0.group == nil }
        for fact in times.filter({ $0.origin == .chosen }) + times.filter({ $0.origin != .chosen }) {
            switch fact.value {
            case .time(let at, let zone): return TimeZone(identifier: zone).map { (at, $0) }
            case .window(let from, _, let zone): return TimeZone(identifier: zone).map { (from, $0) }
            default: continue
            }
        }
        return nil
    }

    /// The first party the person chose, outside a line: who a message goes to.
    public var chosenParty: String? {
        for fact in self where fact.group == nil && fact.origin == .chosen {
            if case .party(let name) = fact.value { return name }
        }
        return nil
    }

    /// Who the words the person entered go to: the party they chose, on a commitment that sends
    /// such words. Nil for one that sends none, whatever party it names.
    public var recipient: String? {
        contains { !$0.isQuotable } ? chosenParty : nil
    }
}
