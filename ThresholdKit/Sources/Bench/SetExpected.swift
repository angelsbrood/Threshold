import Fields
import Foundation
import MockBooking
import MockKit
import MockMessages
import MockShop

/// What a milestone 4 to 6 set's task commits to, as the facts its endpoint's record must hold
/// (milestone 9, A4): labelled as the first three endpoints label their records (their kit
/// re-expressions are `Eval/originals`), so a run's check is `KitExpected.mismatch`, as a
/// scenario's is, and nothing reads a kind. The sets' first shape (an order's lines, a booking or
/// a message, by the endpoint's ids) is read from a sealed file in memory, never rewritten; the
/// development files hold the facts.
public enum SetExpected {
    /// The shop's labels: a line's item, its size and how many.
    public static let item = "Item", size = "Size", quantity = "Quantity"
    /// The booking site's: the service, the provider and the time.
    public static let service = "Service", place = "Where", time = "When"
    /// The messenger's: the recipient and the words.
    public static let recipient = "To", text = "Text"
    /// The shop's total, in its currency (its signal gives cents and names none).
    public static let total = "Total", currency = "USD"

    /// An order of the shop's products by slug, each line a group numbered from 1.
    public static func order(_ lines: [(product: String, size: String, quantity: Int)]) throws -> [KitExpected] {
        try lines.enumerated().flatMap { index, line -> [KitExpected] in
            guard let product = Catalog.product(line.product) else { throw SetExpectedError.unknown("the shop's product \(line.product)") }
            return [KitExpected(item, .text(product.name), group: index + 1), KitExpected(size, .option(line.size), group: index + 1),
                    KitExpected(quantity, .count(line.quantity), group: index + 1)]
        }
    }

    /// An order's total at most `minorUnits` of the shop's currency: a limit the task sets.
    public static func total(atMost minorUnits: Int) -> KitExpected {
        KitExpected(total, .atMost, [.held(.money(Money(minorUnits: minorUnits, currency: currency)))])
    }

    /// A booking of a provider's service by slug, its time of day from `after` to before `before`
    /// ("HH:mm", either end open): the last minute in is the decided end, as A2's converter reads
    /// a window.
    public static func booking(provider: String, service slug: String, after: String? = nil, before: String? = nil) throws -> [KitExpected] {
        guard let provider = BookingCatalog.provider(provider), let offered = provider.service(slug) else {
            throw SetExpectedError.unknown("the booking site's \(provider) \(slug)")
        }
        var facts = [KitExpected(service, .text(offered.name), group: 1), KitExpected(place, .party(provider.name))]
        if let after { facts.append(KitExpected(time, .atLeast, [.clock(try clock(minutes(after), after))])) }
        if let before { facts.append(KitExpected(time, .atMost, [.clock(try clock(minutes(before) - 1, before))])) }
        return facts
    }

    /// A message to a contact by handle, its words as the task gives them.
    public static func message(contact: String, text words: String) throws -> [KitExpected] {
        guard let contact = Messages.contact(contact) else { throw SetExpectedError.unknown("the messenger's contact \(contact)") }
        return [KitExpected(recipient, .party(contact.name)), KitExpected(text, .text(words))]
    }

    /// "HH:mm" in minutes from midnight, "24:00" the day's end; -1 for anything else.
    static func minutes(_ words: String) -> Int {
        let parts = words.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<60).contains(parts[1]), (0...24 * 60).contains(parts[0] * 60 + parts[1]) else { return -1 }
        return parts[0] * 60 + parts[1]
    }

    /// The time of day `minutes` from midnight, or a refusal naming `words`.
    static func clock(_ minutes: Int, _ words: String) throws -> ClockTime {
        guard minutes >= 0, let clock = ClockTime(hour: minutes / 60, minute: minutes % 60) else {
            throw SetExpectedError.unknown("a window's end at \(words)")
        }
        return clock
    }

    // MARK: - The first shape

    /// A set's expectation in its first shape: one of an order's lines, a booking, a message.
    struct First: Decodable {
        struct Line: Decodable { var product: String; var size: String; var quantity: Int }
        struct Booking: Decodable { var provider: String; var service: String; var after: String?; var before: String? }
        struct Message: Decodable { var contact: String; var text: String }
        var order: [Line]?
        var booking: Booking?
        var message: Message?

        var facts: [KitExpected] {
            get throws {
                if let order { return try SetExpected.order(order.map { ($0.product, $0.size, $0.quantity) }) }
                if let booking { return try SetExpected.booking(provider: booking.provider, service: booking.service, after: booking.after, before: booking.before) }
                if let message { return try SetExpected.message(contact: message.contact, text: message.text) }
                throw SetExpectedError.unknown("an expectation with no order, booking or message")
            }
        }
    }

    /// The expectation under `key`, in either shape: the facts, or the first shape's object.
    static func decode<Key: CodingKey>(_ container: KeyedDecodingContainer<Key>, _ key: Key) throws -> [KitExpected]? {
        guard container.contains(key), try !container.decodeNil(forKey: key) else { return nil }
        // A list is the facts, whose own errors are said; an object is the first shape.
        if (try? container.nestedUnkeyedContainer(forKey: key)) != nil { return try container.decode([KitExpected].self, forKey: key) }
        return try container.decode(First.self, forKey: key).facts
    }

    /// An order's lines in the first shape, `[{product, size, quantity}]`, under `key`, as facts.
    static func decodeOrder<Key: CodingKey>(_ container: KeyedDecodingContainer<Key>, _ key: Key) throws -> [KitExpected] {
        try SetExpected.order(try container.decode([First.Line].self, forKey: key).map { ($0.product, $0.size, $0.quantity) })
    }
}

public enum SetExpectedError: Error, Equatable, CustomStringConvertible {
    case unknown(String)

    public var description: String {
        switch self {
        case .unknown(let what): "\(what) isn't one the first endpoints hold"
        }
    }
}
