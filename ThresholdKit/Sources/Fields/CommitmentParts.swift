import Foundation

/// Transitional (milestone 9, A1 to A5): a kind path's parts as facts, and back. A commitment's
/// facts are its one stored truth from A1 on; the readers that still take parts (`lines`,
/// `when`, `to`, `total`, the descriptors, the phone's sheet until C2) get them from
/// the facts by this converter, and a part they set rewrites the facts. A5 deletes it with the
/// kinds.
///
/// The way there:
/// - A line is a group of facts, numbered from 1 in order: its name ("Item" for a counted line,
///   else its slot's noun, "Service"), its detail (an option under the site's label, or a text
///   "Detail" when the line names no label), its quantity ("Quantity"), and its unit price
///   ("Price each", in the total's currency, or a plain number of minor units with no total).
/// - Any other part is one fact: its own label when it has one (a form's question), else its
///   slot's label ("When", "To"), else its slot's noun ("Total", "Form"), else its role. A time
///   is a window in UTC, since a part's time has no zone.
/// - Origins by role: a total, a reference, a place, a subject and a focus are the site's; the
///   person's words (a message's text, a form's answers) are entered; the rest is chosen.
///
/// And back, by the kind's slots in order: a group is a line; any other fact fills the first
/// slot of its type, from the last one filled, whose label or role is the fact's label, or that
/// is labelled (a form's answers, under the fact's label); a fact no slot takes keeps its label
/// as its role, so a commitment the kind doesn't admit stays one it doesn't admit.
///
/// Parts set on a commitment rewrite only what changed: a part as it was read keeps the facts it
/// was read from, as the record held them (a line's group renumbered in order), so a type no part
/// holds (a choice's answer, a delivery's date) survives an edit of another part (milestone 9,
/// after B's P4).
enum CommitmentParts {
    static let detail = "Detail"
    static let quantity = "Quantity"
    static let priceEach = "Price each"
    /// A part's time has no zone (A1): a commitment made of parts holds its times in UTC.
    static let zone = "UTC"

    /// The zone `facts` hold their times in: their first time's, else UTC.
    static func zone(of facts: [Fact]) -> String {
        for fact in facts {
            switch fact.value {
            case .time(_, let zone), .window(_, _, let zone): return zone
            default: continue
            }
        }
        return Self.zone
    }

    // MARK: - Parts to facts

    /// `parts` as facts; each part `old`'s parts hold as it is keeps the facts it was read from.
    static func facts(_ parts: [Commitment.Part], kind: Commitment.Kind, zone: String = Self.zone, keeping old: [Fact] = []) -> [Fact] {
        let descriptor = kind.descriptor
        let currency = parts.lazy.compactMap { part -> String? in
            guard part.role == Commitment.Role.total, case .money(let total) = part.value else { return nil }
            return total.currency
        }.first
        var kept = sourced(old, kind: kind)
        var facts: [Fact] = []
        var group = 0
        for part in parts {
            if let found = kept.firstIndex(where: { $0.part == part }) {
                let source = old[kept.remove(at: found).from]
                if source.first?.group != nil {
                    group += 1
                    facts += source.map { Fact($0.label, $0.value, origin: $0.origin, group: group) }
                } else {
                    facts += source
                }
                continue
            }
            let slot = descriptor?.slot(part.role)
            let origin = origin(part.role)
            switch part.value {
            case .line(let line):
                group += 1
                facts.append(Fact(nameLabel(slot), .text(line.what), origin: origin, group: group))
                if let detail = line.detail {
                    facts.append(Fact(line.detailLabel ?? Self.detail, line.detailLabel == nil ? .text(detail) : .option(detail), origin: origin, group: group))
                }
                if let quantity = line.quantity {
                    facts.append(Fact(Self.quantity, .count(quantity), origin: origin, group: group))
                }
                if let unit = line.unitMinor {
                    let price: Fact.Value = currency.map { .money(Money(minorUnits: unit, currency: $0)) } ?? .number(Decimal(unit))
                    facts.append(Fact(priceEach, price, origin: .site, group: group))
                }
            case .text(let words):
                facts.append(Fact(label(part, slot), .text(words), origin: origin))
            case .party(let words):
                facts.append(Fact(label(part, slot), .party(words), origin: origin))
            case .reference(let words):
                facts.append(Fact(label(part, slot), .reference(words), origin: origin))
            case .count(let count):
                facts.append(Fact(label(part, slot), .count(count), origin: origin))
            case .money(let total):
                facts.append(Fact(label(part, slot), .money(Money(minorUnits: total.minorUnits, currency: total.currency)), origin: origin))
            case .time(let interval):
                facts.append(Fact(label(part, slot), .window(from: interval.start, to: interval.end, zone: zone), origin: origin))
            }
        }
        return facts
    }

    /// The label of a part's fact: its own, else its slot's.
    static func label(_ part: Commitment.Part, _ slot: CommitmentKind.Slot?) -> String {
        part.label ?? slot.map(label) ?? part.role
    }

    /// An unlabelled slot's fact's label: the sheet's row label, else its noun.
    static func label(_ slot: CommitmentKind.Slot) -> String {
        slot.shown.label ?? capitalized(slot.report.noun)
    }

    /// A line's name's label: "Item" for a counted line, else its slot's noun, "Service".
    static func nameLabel(_ slot: CommitmentKind.Slot?) -> String {
        guard let slot, slot.report.style != .counted else { return "Item" }
        return capitalized(slot.report.noun)
    }

    static func capitalized(_ words: String) -> String {
        words.prefix(1).uppercased() + words.dropFirst()
    }

    static func origin(_ role: String) -> Fact.Origin {
        switch role {
        case Commitment.Role.total, Commitment.Role.reference, Commitment.Role.at, Commitment.Role.subject, Commitment.Role.focus: .site
        case Commitment.Role.text, Commitment.Role.answer: .entered
        default: .chosen
        }
    }

    /// What a kind has the phone make (milestone 8, C5's `content`), each under its own name,
    /// since the kind knows no site's label: "Note", "Summary".
    static func made(_ kind: Commitment.Kind) -> [Commitment.Made] {
        (kind.descriptor?.content ?? []).map { Commitment.Made(capitalized($0.rawValue), $0) }
    }

    // MARK: - Facts to parts

    static func parts(_ facts: [Fact], kind: Commitment.Kind) -> [Commitment.Part] {
        sourced(facts, kind: kind).map(\.part)
    }

    /// Each of `facts`' parts with the facts it's read from: a line's group, or one fact.
    static func sourced(_ facts: [Fact], kind: Commitment.Kind) -> [(part: Commitment.Part, from: Range<Int>)] {
        let slots = kind.descriptor?.slots ?? []
        let lineRole = slots.first { $0.type == .line }?.role ?? Commitment.Role.line
        var parts: [(part: Commitment.Part, from: Range<Int>)] = []
        var position = 0
        var index = facts.startIndex
        while index < facts.endIndex {
            let fact = facts[index]
            if let group = fact.group {
                let end = facts[index...].firstIndex { $0.group != group } ?? facts.endIndex
                parts.append((Commitment.Part(lineRole, .line(line(facts[index..<end]))), index..<end))
                position = max(position, slots.firstIndex { $0.role == lineRole } ?? position)
                index = end
                continue
            }
            let from = index..<(index + 1)
            index += 1
            let named = { (slot: CommitmentKind.Slot) in label(slot) == fact.label || slot.role == fact.label }
            // A form's answer to a choice or a count is held as an option or a count (milestone 9,
            // after B's P4), and a span as a quantity in its unit (spans are quantities). As a part
            // it's still the answer's words in the labelled slot for words, where no slot of its
            // own type is named for it: reported by its length, as the person's words are, never
            // by its value.
            var typed = value(fact.value)
            switch fact.value {
            case .option(let words) where slots.contains { $0.type == .text && $0.labelled }:
                typed = .text(words)
            case .count where slots.contains { $0.type == .text && $0.labelled } && !slots.contains { $0.type == .count && named($0) }:
                typed = .text(fact.value.shown)
            case .quantity where slots.contains { $0.type == .text && $0.labelled }:
                typed = .text(fact.value.shown)
            default:
                break
            }
            guard let value = typed else {
                parts.append((Commitment.Part(fact.label, .text(fact.value.shown)), from))
                continue
            }
            // A slot of the fact's type: one the fact is named for (its label, or its role, as a
            // part made before its kind registered is labelled), or a labelled one; the first from
            // where the last fact went, then the first anywhere. A part in a slot it's named for
            // has no label of its own, so a labelled slot's part that had none still has none.
            let fits = { (slot: CommitmentKind.Slot) in slot.type == value.type && (slot.labelled || named(slot)) }
            guard let found = slots.indices.first(where: { $0 >= position && fits(slots[$0]) }) ?? slots.indices.first(where: { fits(slots[$0]) }) else {
                parts.append((Commitment.Part(fact.label, value), from))
                continue
            }
            position = found
            parts.append((Commitment.Part(slots[found].role, value, label: slots[found].labelled && !named(slots[found]) ? fact.label : nil), from))
        }
        return parts
    }

    /// A line from its group's facts.
    static func line(_ facts: ArraySlice<Fact>) -> Commitment.Line {
        var line = Commitment.Line(what: "")
        var named = false
        for fact in facts {
            switch fact.value {
            case .option(let words):
                line.detail = words
                line.detailLabel = fact.label
            case .date:
                // An option's held day (a delivery's, after B's P4) is the line's detail as words.
                line.detail = fact.value.shown
                line.detailLabel = fact.label
            case .text(let words) where fact.label == Self.detail:
                line.detail = words
            case .quantity:
                // A service's length (milestone 9: a quantity in minutes) is the line's detail as words.
                line.detail = fact.value.shown
            case .text(let words) where !named:
                line.what = words
                named = true
            case .count(let count) where fact.label == Self.quantity:
                line.quantity = count
            case .money(let money) where fact.label == Self.priceEach:
                line.unitMinor = money.minorUnits
            case .number(let number) where fact.label == Self.priceEach:
                line.unitMinor = NSDecimalNumber(decimal: number).intValue
            default:
                break
            }
        }
        return line
    }

    /// A fact's value as a part's, or nil for a type no part has.
    static func value(_ value: Fact.Value) -> Commitment.Value? {
        switch value {
        case .text(let words): .text(words)
        case .party(let words): .party(words)
        case .reference(let words): .reference(words)
        case .count(let count): .count(count)
        case .money(let money): .money(Commitment.Total(minorUnits: money.minorUnits, currency: money.currency))
        case .window(let from, let to, _): .time(DateInterval(start: from, end: to))
        // A moment (a claim's sailing) is a time of no length (milestone 9, the planner's 13:20).
        case .time(let at, _): .time(DateInterval(start: at, duration: 0))
        case .number, .quantity, .date, .duration, .yesNo, .option: nil
        }
    }
}
