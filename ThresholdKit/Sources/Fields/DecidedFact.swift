import Foundation

/// What the person decided (milestone 9, A1), typed: a label in the person's terms, a relation
/// and its values, and where it came from. "Bid up to $60 on the walnut writing desk" decides
/// two: Lot equal to "Walnut writing desk", and Maximum bid at most $60. The local layer writes
/// them from the ask and the drawn entries (B1); one rule pairs each with a fact the site holds
/// and checks the relation on the typed values (B3). These are the types and their JSON; the
/// relation's check is B3's.
///
/// JSON: `{"label", "relation", "values": [value, …], "source"}`, each value an object with
/// exactly one type's key, as a fact's; the source `"ask"` or `{"entry": id}`. Any other key is
/// refused, at every level, as a fact's are.
public struct DecidedFact: Sendable, Hashable, Codable, CustomStringConvertible {
    /// In the person's terms: "Maximum bid", "Time".
    public var label: String
    public var relation: Relation
    public var values: [Fact.Value]
    public var source: Source

    public init(_ label: String, _ relation: Relation, _ values: [Fact.Value], source: Source) {
        self.label = label
        self.relation = relation
        self.values = values
        self.source = source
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

        /// "=", "≤", "≥", "within", "one of".
        public var symbol: String {
            switch self {
            case .equal: "="
            case .atMost: "≤"
            case .atLeast: "≥"
            case .within: "within"
            case .oneOf: "one of"
            }
        }
    }

    /// Where the decided value came from: the ask's own words, or a vault entry the draw sent.
    public enum Source: Sendable, Hashable, Codable, CustomStringConvertible {
        case ask
        case entry(UUID)

        public init(from decoder: any Decoder) throws {
            if let word = try? decoder.singleValueContainer().decode(String.self) {
                guard word == "ask" else {
                    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a source is \"ask\" or {\"entry\": id}"))
                }
                self = .ask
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
            case .entry(let id):
                var container = encoder.container(keyedBy: AnyKey.self)
                try container.encode(id, forKey: AnyKey("entry"))
            }
        }

        public var description: String {
            switch self {
            case .ask: "the ask"
            case .entry(let id): "entry \(id.uuidString.prefix(8))"
            }
        }
    }

    /// Why it isn't well formed, or nil. = takes one value; ≤ and ≥ one of an ordered type;
    /// `within` one window, one date, or two values of one ordered type (a quantity's in one
    /// unit, money's in one currency); `oneOf` one or more of one type. Each value is well formed,
    /// and the label isn't blank.
    public var problem: String? {
        if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "a decided fact with no label" }
        if let problem = values.lazy.compactMap(\.problem).first { return problem }
        let types = Set(values.map(\.type))
        switch relation {
        case .equal:
            return values.count == 1 ? nil : "= takes one value"
        case .atMost, .atLeast:
            guard values.count == 1, let type = types.first else { return "\(relation.symbol) takes one value" }
            return type.isOrdered ? nil : "\(relation.symbol) takes a value with an order, not a \(type.key)"
        case .within:
            if values.count == 1, let type = types.first { return [.window, .date].contains(type) ? nil : "within takes a window, a date, or two values" }
            guard values.count == 2, types.count == 1, let type = types.first, type.isOrdered else {
                return "within takes a window, a date, or two values of one type with an order"
            }
            return Self.oneScale(values) ? nil : "within takes two values in one unit or currency"
        case .oneOf:
            guard !values.isEmpty else { return "one of takes one value or more" }
            return types.count == 1 ? nil : "one of takes values of one type"
        }
    }

    /// Whether two quantities share a unit and two amounts a currency.
    static func oneScale(_ values: [Fact.Value]) -> Bool {
        switch (values.first, values.last) {
        case (.quantity(_, let a)?, .quantity(_, let b)?): a == b
        case (.money(let a)?, .money(let b)?): a.currency == b.currency
        default: true
        }
    }

    /// "Maximum bid ≤ $60.00, from the ask".
    public var description: String {
        "\(label) \(relation.symbol) \(values.map(\.shown).joined(separator: relation == .within ? " to " : ", ")), from \(source)"
    }

    // MARK: Coding

    private enum CodingKeys: String, CodingKey, CaseIterable { case label, relation, values, source }

    public init(from decoder: any Decoder) throws {
        let container = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
        label = try container.decode(String.self, forKey: AnyKey("label"))
        relation = try container.decode(Relation.self, forKey: AnyKey("relation"))
        values = try container.decode([Fact.Value].self, forKey: AnyKey("values"))
        source = try container.decode(Source.self, forKey: AnyKey("source"))
        if let problem {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: problem))
        }
    }
}
