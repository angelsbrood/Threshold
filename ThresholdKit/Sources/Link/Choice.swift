import Fields
import Foundation
import Grants

/// One option a researcher put forward (milestone 7, A5; decision 4): typed values read from the
/// endpoint's own records of the page it proposed, never a model's words or a page's text. The
/// person picks one on the phone, and the buyer's brief carries the pick alone.
///
/// Since dialect 5 (milestone 9, A1) an option is its id, its host, its facts (its name, price,
/// start, format… each under the endpoint's own label, with the site's origin) and the Health
/// grant's typed advisories, a grant's vocabulary rather than a domain's. JSON: `{"id", "host",
/// "facts", "advisories"?}`, any other key refused.
public struct ChoiceOption: Sendable, Codable, Equatable, Hashable, Identifiable {
    /// The endpoint's own id for it: a product's slug.
    public var id: String
    /// The site it's on: the endpoint's host.
    public var host: String
    /// What the endpoint's records say of it, in their order, its name first.
    public var facts: [Fact]
    /// The Health grant's typed advisories for it (milestone 8, C6), such as flashing lights.
    /// Empty for most.
    public var advisories: [ShowingAdvisory]

    /// Each text longer than `textLimit` bytes is cut to its beginning, so the largest choice
    /// fits a frame.
    public init(id: String, host: String, facts: [Fact], advisories: [ShowingAdvisory] = []) {
        self.id = Self.cut(id)
        self.host = Self.cut(host)
        self.facts = facts.map { $0.cut(to: Self.textLimit) }
        self.advisories = advisories
    }

    /// The labels Threshold gives a row's name and price, and the ones the transitional readers
    /// use; Format and Genre are also what a row must say to be judged (`judgedFacts`).
    public enum Label {
        public static let name = "Name"
        public static let price = "Price"
        public static let detail = "Detail"
        public static let site = "Cinema"
        public static let starts = "Starts"
        public static let format = "Format"
        public static let genre = "Genre"
    }

    /// Transitional (until A5): an option from the first kinds' fields, as facts of the site's.
    /// A price is in US dollars, and a showing's start in UTC, as they were.
    public init(id: String, name: String, priceCents: Int? = nil, host: String, detail: String? = nil, showing: ChoiceShowing? = nil) {
        var facts = [Fact(Label.name, .text(name), origin: .site)]
        if let priceCents { facts.append(Fact(Label.price, .money(Money(minorUnits: priceCents, currency: "USD")), origin: .site)) }
        if let detail { facts.append(Fact(Label.detail, .text(detail), origin: .site)) }
        if let showing {
            facts += [Fact(Label.site, .text(showing.site), origin: .site),
                      Fact(Label.starts, .time(showing.startsAt, zone: "UTC"), origin: .site),
                      Fact(Label.format, .text(showing.format), origin: .site),
                      Fact(Label.genre, .text(showing.genre), origin: .site)]
        }
        self.init(id: id, host: host, facts: facts, advisories: showing?.advisories ?? [])
    }

    /// The most UTF-8 bytes an id, a host, a fact's label or its words keep.
    public static let textLimit = 240

    static func cut(_ text: String, to limit: Int = textLimit) -> String {
        var cut = Substring(text)
        while cut.utf8.count > limit { cut = cut.dropLast() }
        return String(cut)
    }

    /// The option with its host and each fact's label and words cut to `limit` bytes; its id
    /// kept, so a pick still names it.
    func cut(to limit: Int) -> ChoiceOption {
        var cut = self
        cut.host = Self.cut(host, to: limit)
        cut.facts = facts.map { $0.cut(to: limit) }
        return cut
    }

    private func words(_ label: String) -> String? {
        facts.first { $0.label == label }?.value.words
    }

    /// The text fact under `label` set to `words`, added (a name first) or removed.
    private mutating func set(_ label: String, _ words: String?) {
        if let index = facts.firstIndex(where: { $0.label == label }) {
            if let words { facts[index].value = .text(words) } else { facts.remove(at: index) }
        } else if let words {
            facts.insert(Fact(label, .text(words), origin: .site), at: label == Label.name ? 0 : facts.endIndex)
        }
    }

    /// Transitional (until C2 and A5): its name, the "Name" fact's words.
    public var name: String {
        get { words(Label.name) ?? "" }
        set { set(Label.name, newValue) }
    }

    /// Transitional (until C2 and A5): its price in cents, the "Price" fact's minor units.
    public var priceCents: Int? {
        facts.lazy.compactMap { fact -> Int? in
            guard fact.label == Label.price, case .money(let money) = fact.value else { return nil }
            return money.minorUnits
        }.first
    }

    /// Transitional (until C2 and A5): its one detail, the "Detail" fact's words.
    public var detail: String? {
        get { words(Label.detail) }
        set { set(Label.detail, newValue) }
    }

    /// Transitional (until C2 and A5): a showing's facts, when it has a start.
    public var showing: ChoiceShowing? {
        let start = facts.lazy.compactMap { fact -> Date? in
            guard fact.label == Label.starts, case .time(let at, _) = fact.value else { return nil }
            return at
        }.first
        guard let start else { return nil }
        return ChoiceShowing(site: words(Label.site) ?? "", startsAt: start, format: words(Label.format) ?? "", genre: words(Label.genre) ?? "",
                             advisories: advisories)
    }

    /// Its price as the phone and the card show it, "$24.00"; nil for none.
    public var price: String? {
        facts.first { $0.value.type == .money }?.value.shown
    }

    /// The words a screen looks for, so another agent never carries it: its name, the first text
    /// the endpoint's records give.
    public var words: [String] {
        facts.first { $0.value.type == .text }?.value.words.map { [$0] } ?? []
    }

    // MARK: Coding

    private static let keys: Set<String> = ["id", "host", "facts", "advisories"]

    public init(from decoder: any Decoder) throws {
        let container = try Strict.container(decoder, known: Self.keys)
        let facts = try container.decode([Fact].self, forKey: AnyKey("facts"))
        if let index = facts.firstIndex(where: { $0.origin != .site }) {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath + [AnyKey("facts")],
                                                    debugDescription: "facts[\(index)] isn't the site's: an option holds only what the site's records say"))
        }
        self.init(id: try container.decode(String.self, forKey: AnyKey("id")), host: try container.decode(String.self, forKey: AnyKey("host")),
                  facts: facts, advisories: try container.decodeIfPresent([ShowingAdvisory].self, forKey: AnyKey("advisories")) ?? [])
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        try container.encode(id, forKey: AnyKey("id"))
        try container.encode(host, forKey: AnyKey("host"))
        try container.encode(facts, forKey: AnyKey("facts"))
        if !advisories.isEmpty { try container.encode(advisories, forKey: AnyKey("advisories")) }
    }
}

/// A showing as the cinema's own records give it (milestone 8, C6): which of its sites, when,
/// its format and genre, and its typed advisories. The phone groups the rows by site and checks
/// the advisories against the journal; nothing of the person's is in it.
public struct ChoiceShowing: Sendable, Codable, Equatable, Hashable {
    public var site: String
    public var startsAt: Date
    public var format: String
    public var genre: String
    public var advisories: [ShowingAdvisory]

    public init(site: String, startsAt: Date, format: String, genre: String, advisories: [ShowingAdvisory] = []) {
        self.site = site
        self.startsAt = startsAt
        self.format = format
        self.genre = genre
        self.advisories = advisories
    }

    func cut(to limit: Int) -> ChoiceShowing {
        var cut = self
        cut.site = ChoiceOption.cut(site, to: limit)
        cut.format = ChoiceOption.cut(format, to: limit)
        cut.genre = ChoiceOption.cut(genre, to: limit)
        return cut
    }
}
