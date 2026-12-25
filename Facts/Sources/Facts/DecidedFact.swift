import Foundation

/// What the person decided (milestone 9, A1), typed: a label in the person's terms, a relation
/// and its values, and where it came from. "Bid up to $60 on the walnut writing desk" decides
/// two: Lot equal to "Walnut writing desk", and Maximum bid at most $60. The local layer writes
/// them from the ask and the drawn entries (B1); one rule pairs each with a fact the site holds
/// and checks the relation on the typed values (B3). These are the types and their JSON; the
/// relation's check is B3's.
///
/// JSON: `{"label", "relation", "values": [value, …], "source"}`, each value an object with
/// exactly one type's key, as a fact's, or `{"clock": "16:00"}`; the source `"ask"` or
/// `{"entry": id}`, among others; and `"end": true` on a period's end alone. Any other key is refused, at every level, as a fact's are.
public struct DecidedFact: Sendable, Hashable, Codable, CustomStringConvertible {
    /// In the person's terms: "Maximum bid", "Time".
    public var label: String
    public var relation: Relation
    public var values: [Value]
    public var source: Source
    /// Whether it's when a period ends whose two ends the person set, "from 5 to 9 January", its
    /// start being a fact of its own (milestone 9): a booked window is held to it by its end.
    public var isEnd = false

    public init(_ label: String, _ relation: Relation, values: [Value], source: Source, isEnd: Bool = false) {
        // Settled as a fact's words are: the sheet draws what was decided too, and the release signs
        // it. A text the person's ask says keeps its line breaks.
        self.label = label.settled()
        self.relation = relation
        self.values = values.map { if case .held(let value) = $0 { .held(value.settled(breaks: source == .ask)) } else { $0 } }
        self.source = source
        self.isEnd = isEnd
    }

    /// Decided values of a held fact's types.
    public init(_ label: String, _ relation: Relation, _ values: [Fact.Value], source: Source) {
        self.init(label, relation, values: values.map(Value.held), source: source)
    }

    /// A decided value: any of a held fact's types, or a time of day with no day, which only a
    /// person decides ("after 4 on any day next week"; milestone 9, for track B). A site never
    /// holds a bare time of day, so it isn't one of a fact's types and the release never signs
    /// one. JSON: a held value's object, or `{"clock": "16:00"}`.
    public enum Value: Sendable, Hashable, Codable, CustomStringConvertible {
        case held(Fact.Value)
        /// A time of day, read in the held fact's zone.
        case clock(ClockTime)

        /// Its type's JSON key: a held type's, or "clock".
        public var key: String {
            switch self {
            case .held(let value): value.type.key
            case .clock: "clock"
            }
        }

        /// Whether its type has an order: a time of day has one.
        public var isOrdered: Bool {
            switch self {
            case .held(let value): value.type.isOrdered
            case .clock: true
            }
        }

        /// Whether it's a day or a time, whose limit is said as one: "by" it or "from" it, never
        /// "at most" or "at least" it.
        public var isWhen: Bool {
            switch self {
            case .held(.time), .held(.date), .clock: true
            case .held: false
            }
        }

        /// Why it isn't well formed, or nil.
        public var problem: String? {
            switch self {
            case .held(let value): value.problem
            case .clock: nil
            }
        }

        /// As a report shows it: "$60.00", "16:00".
        public var shown: String {
            switch self {
            case .held(let value): value.shown
            case .clock(let clock): clock.description
            }
        }

        public var description: String { shown }

        public init(from decoder: any Decoder) throws {
            let container = try Strict.container(decoder, known: Set(Fact.ValueType.allCases.map(\.key) + ["clock"]))
            guard container.contains(AnyKey("clock")) else {
                self = .held(try Fact.Value.decode(from: container, path: decoder.codingPath))
                return
            }
            guard container.allKeys.count == 1 else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a value holds exactly one type's key"))
            }
            self = .clock(try container.decode(ClockTime.self, forKey: AnyKey("clock")))
        }

        public func encode(to encoder: any Encoder) throws {
            switch self {
            case .held(let value):
                try value.encode(to: encoder)
            case .clock(let clock):
                var container = encoder.container(keyedBy: AnyKey.self)
                try container.encode(clock, forKey: AnyKey("clock"))
            }
        }
    }

    public enum Relation: String, Sendable, Hashable, Codable, CaseIterable {
        /// =: the held value is this one.
        case equal
        /// ≤: the held value is this one or less.
        case atMost
        /// ≥: the held value is this one or more.
        case atLeast
        /// Within a window, on a day, or between two values of one ordered type.
        case within
        /// One of these values.
        case oneOf
        /// None of these values: what the person rules out, the mirror of `oneOf` (milestone 9;
        /// the planner, 2026-12-17), so an exclusion has a form of its own and never sits in a label.
        case noneOf

        /// "=", "≤", "≥", "within", "one of", "none of".
        public var symbol: String {
            switch self {
            case .equal: "="
            case .atMost: "≤"
            case .atLeast: "≥"
            case .within: "within"
            case .oneOf: "one of"
            case .noneOf: "none of"
            }
        }
    }

    /// Where the decided value came from: the ask's own words, a vault entry the draw sent, or the
    /// site routing chose, for the place an ask that named none goes to (milestone 9; the planner,
    /// 2026-12-17).
    public enum Source: Sendable, Hashable, Codable, CustomStringConvertible {
        case ask
        case entry(UUID)
        case routed
        /// The act the person asked for (milestone 9, B4), made by code from the ask's own words:
        /// marked by a source of its own, so what mustn't read it drops it by type, not by place.
        case act
        /// The person's own answer, tapped on the phone before the run, to a question the site's record
        /// asks and nothing they said or noted decides (milestone 9, B2; the planner, 2026-12-22). The
        /// ask never says it, so it has a source of its own.
        case person
        /// What a grant gave this run, such as a day from the person's calendar (milestone 9; review 1,
        /// 2026-12-23): no entry of the vault is behind it, and it's held to as any other.
        case granted

        public init(from decoder: any Decoder) throws {
            if let word = try? decoder.singleValueContainer().decode(String.self) {
                switch word {
                case "ask": self = .ask
                case "routed": self = .routed
                case "act": self = .act
                case "person": self = .person
                case "granted": self = .granted
                default:
                    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a source is \"ask\", \"routed\", \"act\", \"person\", \"granted\" or {\"entry\": id}"))
                }
                return
            }
            let container = try Strict.container(decoder, known: ["entry"])
            self = .entry(try container.decode(UUID.self, forKey: AnyKey("entry")))
        }

        public func encode(to encoder: any Encoder) throws {
            switch self {
            case .ask:
                var container = encoder.singleValueContainer()
                try container.encode("ask")
            case .routed:
                var container = encoder.singleValueContainer()
                try container.encode("routed")
            case .act:
                var container = encoder.singleValueContainer()
                try container.encode("act")
            case .person:
                var container = encoder.singleValueContainer()
                try container.encode("person")
            case .granted:
                var container = encoder.singleValueContainer()
                try container.encode("granted")
            case .entry(let id):
                var container = encoder.container(keyedBy: AnyKey.self)
                try container.encode(id, forKey: AnyKey("entry"))
            }
        }

        public var description: String {
            switch self {
            case .ask: "the ask"
            case .routed: "the routed site"
            case .act: "the act asked for"
            case .person: "the person's answer"
            case .granted: "what a grant gave"
            case .entry(let id): "entry \(id.uuidString.prefix(8))"
            }
        }
    }

    /// Why it isn't well formed, or nil. = takes one value; ≤ and ≥ one of an ordered type;
    /// `within` one window, one date, or two values of one ordered type (a quantity's in one
    /// unit, money's in one currency); `oneOf` and `noneOf` one or more of one type. Each value is well formed,
    /// and the label isn't blank.
    public var problem: String? {
        if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "a decided fact with no label" }
        if let problem = values.lazy.compactMap(\.problem).first { return problem }
        let keys = Set(values.map(\.key))
        if isEnd, relation != .equal || !keys.isSubset(of: ["date", "time", "clock"]) { return "a period ends on a day or at a time" }
        switch relation {
        case .equal:
            return values.count == 1 ? nil : "= takes one value"
        case .atMost, .atLeast:
            guard values.count == 1, let value = values.first else { return "\(relation.symbol) takes one value" }
            return value.isOrdered ? nil : "\(relation.symbol) takes a value with an order, not a \(value.key)"
        case .within:
            if values.count == 1, let value = values.first { return ["window", "date"].contains(value.key) ? nil : "within takes a window, a date, or two values" }
            guard values.count == 2, keys.count == 1, values[0].isOrdered else {
                return "within takes a window, a date, or two values of one type with an order"
            }
            return Self.oneScale(values) ? nil : "within takes two values in one unit or currency"
        case .oneOf, .noneOf:
            guard !values.isEmpty else { return "\(relation.symbol) takes one value or more" }
            return keys.count == 1 ? nil : "\(relation.symbol) takes values of one type"
        }
    }

    /// Whether two quantities share a unit and two amounts a currency.
    static func oneScale(_ values: [Value]) -> Bool {
        switch (values.first, values.last) {
        case (.held(.quantity(_, let a))?, .held(.quantity(_, let b))?): a == b
        case (.held(.money(let a))?, .held(.money(let b))?): a.currency == b.currency
        default: true
        }
    }

    /// "Maximum bid ≤ $60.00, from the ask".
    public var description: String {
        "\(label) \(relation.symbol) \(values.map(\.shown).joined(separator: relation == .within ? " to " : ", ")), from \(source)"
    }

    // MARK: Coding

    private enum CodingKeys: String, CodingKey, CaseIterable { case label, relation, values, source, end }

    public init(from decoder: any Decoder) throws {
        let container = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
        self.init(try container.decode(String.self, forKey: AnyKey("label")), try container.decode(Relation.self, forKey: AnyKey("relation")),
                  values: try container.decode([Value].self, forKey: AnyKey("values")), source: try container.decode(Source.self, forKey: AnyKey("source")),
                  isEnd: try container.decodeIfPresent(Bool.self, forKey: AnyKey("end")) ?? false)
        if let problem {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: problem))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(label, forKey: .label)
        try container.encode(relation, forKey: .relation)
        try container.encode(values, forKey: .values)
        try container.encode(source, forKey: .source)
        if isEnd { try container.encode(true, forKey: .end) }
    }
}

/// A time of day, in hours and minutes, with no day and no zone of its own (milestone 9, for
/// track B): a decided fact's "after 16:00", read in the held fact's zone. JSON: "16:00".
public struct ClockTime: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    /// Minutes after midnight, 0 to 1439.
    public let minutes: Int

    public init?(hour: Int, minute: Int) {
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        minutes = hour * 60 + minute
    }

    /// From "HH:mm", two digits each.
    public init?(_ text: String) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        self.init(hour: hour, minute: minute)
    }

    public var hour: Int { minutes / 60 }
    public var minute: Int { minutes % 60 }

    /// "16:00".
    public var description: String { String(format: "%02d:%02d", hour, minute) }

    public static func < (a: ClockTime, b: ClockTime) -> Bool { a.minutes < b.minutes }

    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let clock = ClockTime(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a time of day is \"HH:mm\", from 00:00 to 23:59"))
        }
        self = clock
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
