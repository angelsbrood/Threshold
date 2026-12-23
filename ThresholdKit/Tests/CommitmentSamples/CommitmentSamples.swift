import Fields
import Foundation

// Commitments of facts for the tests, as the made-up sites' records hold them. Only test targets
// depend on this: in a run a commitment is whatever facts its site's own data makes.

/// One line of a sample order: a group of facts.
public struct SampleLine: Sendable {
    public var name: String
    public var detail: String?
    /// The site's label for the detail, a choice it offered ("Size": an option); nil, "Detail", words.
    public var label: String?
    public var quantity: Int?
    /// The price of one, in cents.
    public var each: Int?

    public init(_ name: String, _ detail: String? = nil, label: String? = nil, quantity: Int? = 1, each: Int? = nil) {
        self.name = name
        self.detail = detail
        self.label = label
        self.quantity = quantity
        self.each = each
    }

    func facts(_ group: Int, named: String = "Item", currency: String) -> [Fact] {
        [Fact(named, .text(name), origin: .chosen, group: group),
         detail.map { Fact(label ?? "Detail", label == nil ? .text($0) : .option($0), origin: .chosen, group: group) },
         quantity.map { Fact("Quantity", .count($0), origin: .chosen, group: group) },
         each.map { Fact("Price each", .money(Money(minorUnits: $0, currency: currency)), origin: .site, group: group) }].compactMap(\.self)
    }
}

extension Commitment {
    /// A shop's cart: its lines, and the total in cents.
    public static func order(_ lines: [SampleLine], total: Int? = nil, currency: String = "USD") -> Commitment {
        Commitment(facts: lines.enumerated().flatMap { $1.facts($0 + 1, currency: currency) }
            + (total.map { [Fact("Total", .money(Money(minorUnits: $0, currency: currency)), origin: .site)] } ?? []))
    }

    /// A slot at a provider: the service, its length in words, the time, the place, the price in cents.
    public static func booking(_ service: String, _ detail: String? = nil, when: DateInterval? = nil, zone: String = "UTC", at place: String? = nil,
                               total: Int? = nil) -> Commitment {
        Commitment(facts: SampleLine(service, detail, quantity: nil).facts(1, named: "Service", currency: "USD") + [
            when.map { Fact("When", .window(from: $0.start, to: $0.end, zone: zone), origin: .chosen) },
            place.map { Fact("Where", .party($0), origin: .site) },
            total.map { Fact("Total", .money(Money(minorUnits: $0, currency: "USD")), origin: .site) },
        ].compactMap(\.self))
    }

    /// Words sent to someone the person chose.
    public static func message(to recipient: String, _ text: String) -> Commitment {
        Commitment(facts: [Fact("To", .party(recipient), origin: .chosen), Fact("Text", .text(text), origin: .entered)])
    }

    /// A clinic's slot, for which the phone makes a note and a summary.
    public static func visit(_ reason: String = "New concern or symptom", _ detail: String? = "30 minutes", with doctor: String = "Dr. Ada Quillfeather",
                             focus: String? = nil, when: DateInterval, at place: String = "Ferrowyn Clinic") -> Commitment {
        Commitment(facts: SampleLine(reason, detail, quantity: nil).facts(1, named: "Reason", currency: "USD") + [
            Fact("With", .text(doctor), origin: .site),
            focus.map { Fact("Focus", .text($0), origin: .site) },
            Fact("When", .window(from: when.start, to: when.end, zone: "UTC"), origin: .chosen),
            Fact("Where", .party(place), origin: .site),
        ].compactMap(\.self), made: [Made("Note", .note), Made("Summary", .summary)])
    }

    /// A sign-in's: the site it's for.
    public static func signIn(at site: String) -> Commitment {
        Commitment(facts: [Fact("Site", .party(site), origin: .site)])
    }

    /// The commitment with the value of its first fact labelled `label` changed.
    public func with(_ label: String, _ value: Fact.Value) -> Commitment {
        var changed = self
        if let index = facts.firstIndex(where: { $0.label == label }) { changed.facts[index].value = value }
        return changed
    }

    /// The commitment without its facts labelled `label`.
    public func without(_ label: String) -> Commitment {
        var changed = self
        changed.facts.removeAll { $0.label == label }
        return changed
    }
}

extension Answer {
    /// An answer whose facts are words.
    public init(host: String, subject: String, words: [(label: String, value: String)]) {
        self.init(host: host, subject: subject, facts: words.map { Fact($0.label, .text($0.value), origin: .site) })
    }
}
