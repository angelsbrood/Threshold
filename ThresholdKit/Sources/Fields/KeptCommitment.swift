import Foundation

extension CodingUserInfoKey {
    /// Set to true on a decoder that reads commitments an earlier version kept (the phone's
    /// `cards.json`), so a card the person kept still shows what it released (milestone 9, A5).
    /// Never set on the link's: a frame's commitment is its facts.
    public static let keptCommitments = CodingUserInfoKey(rawValue: "threshold.keptCommitments")!
}

/// The two forms commitments were kept in before they were facts: a list of parts, each a role
/// and one typed value (dialects 3 and 4), and the first kinds' own fields (dialect 2). Each is
/// read into facts by its roles' names alone; the kind beside them is read past. The forms are
/// closed: nothing writes them any more, so nothing new is ever added here.
enum KeptCommitment {
    private struct Line: Decodable {
        var what: String
        var detail: String?
        var detailLabel: String?
        var quantity: Int?
        var unitMinor: Int?
    }

    private struct Part: Decodable {
        var role: String
        var label: String?
        var line: Line?
        var text: String?
        var party: String?
        var reference: String?
        var count: Int?
        var money: Money?
        var time: DateInterval?

        /// Its one value, a line's facts apart; nil when it holds none, or more than one.
        var value: Fact.Value? {
            var values: [Fact.Value] = []
            if let text { values.append(.text(text)) }
            if let party { values.append(.party(party)) }
            if let reference { values.append(.reference(reference)) }
            if let count { values.append(.count(count)) }
            if let money { values.append(.money(money)) }
            if let time { values.append(.window(from: time.start, to: time.end, zone: "UTC")) }
            return values.count == 1 ? values[0] : nil
        }
    }

    private struct Kept: Decodable {
        var parts: [Part]?
        var lines: [Line]?
        var when: DateInterval?
        var at: String?
        var to: String?
        var text: String?
        var total: Money?

        /// The first kinds' fields as parts, in the order those had.
        var all: [Part] {
            if let parts { return parts }
            var all = (lines ?? []).map { Part(role: "line", line: $0) }
            if let when { all.append(Part(role: "when", time: when)) }
            if let at { all.append(Part(role: "at", party: at)) }
            if let to { all.append(Part(role: "to", party: to)) }
            if let text { all.append(Part(role: "text", text: text)) }
            if let total { all.append(Part(role: "total", money: total)) }
            return all
        }
    }

    /// The facts of a commitment kept in either form.
    static func facts(from decoder: Decoder) throws -> [Fact] {
        let parts = try Kept(from: decoder).all
        let currency = parts.first { $0.role == "total" }?.money?.currency
        var facts: [Fact] = []
        var group = 0
        for part in parts {
            if let line = part.line, part.value == nil {
                group += 1
                facts.append(Fact("Item", .text(line.what), origin: .chosen, group: group))
                if let detail = line.detail {
                    facts.append(Fact(line.detailLabel ?? "Detail", line.detailLabel == nil ? .text(detail) : .option(detail), origin: .chosen, group: group))
                }
                if let quantity = line.quantity {
                    facts.append(Fact("Quantity", .count(quantity), origin: .chosen, group: group))
                }
                if let unit = line.unitMinor {
                    let price: Fact.Value = if let currency { .money(Money(minorUnits: unit, currency: currency)) } else { .number(Decimal(unit)) }
                    facts.append(Fact("Price each", price, origin: .site, group: group))
                }
            } else if let value = part.value, part.line == nil {
                facts.append(Fact(part.label ?? label(part.role), value, origin: origin(part.role)))
            } else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a kept part holds one typed value"))
            }
        }
        return facts
    }

    /// The words the sheet had beside a role: its own name, but for these.
    private static func label(_ role: String) -> String {
        ["at": "Where", "held": "Booked for", "subject": "About", "action": "Change"][role] ?? String(role.prefix(1).uppercased() + role.dropFirst())
    }

    private static func origin(_ role: String) -> Fact.Origin {
        switch role {
        case "total", "reference", "at", "subject", "focus": .site
        case "text", "answer": .entered
        default: .chosen
        }
    }
}
