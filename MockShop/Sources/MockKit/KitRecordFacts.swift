import Facts
import Foundation

/// The facts a session's commitment holds (milestone 9, A2): the spec's `commitment`, each fact's
/// value taken from what the session chose and wrote on the way, in the spec's order. A fact
/// whose source the session has no value for is left out (a cancellation has no new time, a
/// line no option). A run of facts in a `line` group repeats for each line, numbered from 1; a
/// run in the `service` group is one group.
struct KitRecordFacts {
    /// What the session committed to, as the template reads it.
    struct Chosen {
        /// The item the commitment is with or about: the recipient, the form, the provider, the
        /// thing held.
        var item: KitItem?
        var lines: [(item: KitItem, option: String?, quantity: Int)] = []
        var service: KitService?
        var time: (start: Date, end: Date)?
        var text: String?
        var answers: [(question: KitQuestion, value: String)] = []
        var reference: String?
        var action: String?
        /// What's set on the commitment's own page adds, in minor units.
        var added = 0
    }

    let spec: KitSpec
    let calendar: KitCalendar
    var zone: String { calendar.timeZone.identifier }

    func facts(_ chosen: Chosen) -> [Fact] {
        var facts: [Fact] = []
        var group = 0
        var index = spec.commitment.startIndex
        while index < spec.commitment.endIndex {
            let entry = spec.commitment[index]
            guard let kind = entry.group else {
                facts += values(entry, chosen, line: nil).map { Fact($0.label, $0.value, origin: entry.origin) }
                index += 1
                continue
            }
            let end = spec.commitment[index...].firstIndex { $0.group != kind } ?? spec.commitment.endIndex
            let run = spec.commitment[index..<end]
            let lines: [Int?] = kind == .line ? Array(chosen.lines.indices).map { $0 } : [nil]
            for line in lines {
                let made = run.flatMap { entry in values(entry, chosen, line: line).map { Fact($0.label, $0.value, origin: entry.origin) } }
                guard !made.isEmpty else { continue }
                group += 1
                facts += made.map { fact in
                    var fact = fact
                    fact.group = group
                    return fact
                }
            }
            index = end
        }
        return facts
    }

    /// An entry's facts: none when its source has no value; one for most; one for each answer.
    func values(_ entry: KitFactSpec, _ chosen: Chosen, line: Int?) -> [(label: String, value: Fact.Value)] {
        if let when = entry.when, !when.holds(Dictionary(chosen.answers.map { ($0.question.id, $0.value) }) { first, _ in first }) { return [] }
        if let text = entry.text {
            guard let label = entry.label, let words = fill(text, chosen, line: line) else { return [] }
            return [(label, held(words, entry.held))]
        }
        guard let source = entry.from else { return [] }
        if source == "answers" {
            return chosen.answers.map { ($0.question.label, answer($0.question, $0.value)) }
        }
        if source == "line.option" {
            guard let line, let option = chosen.lines[line].option, let label = entry.label ?? chosen.lines[line].item.option?.label else { return [] }
            return [(label, chosen.lines[line].item.option?.recorded(option, on: calendar) ?? .option(option))]
        }
        guard let label = entry.label, let value = value(source, chosen, line: line, held: entry.held) else { return [] }
        if let to = entry.to {
            guard case .date(let first) = value, case .date(let last)? = self.value(to, chosen, line: line, held: nil), let times = entry.times, times.count == 2 else { return [] }
            return [(label, .window(from: calendar.at(times[0], on: first), to: calendar.at(times[1], on: last), zone: zone))]
        }
        return [(label, value)]
    }

    /// A source's value, typed.
    func value(_ source: String, _ chosen: Chosen, line: Int?, held type: KitFactSpec.Held?) -> Fact.Value? {
        let item = line.map { chosen.lines[$0].item } ?? chosen.item
        // What an option with a price adds counts in the one fact that says what the whole comes to.
        let adds = line == nil && spec.whole?.from == source ? chosen.added + chosen.answers.reduce(0) { $0 + $1.question.added($1.value) } : 0
        func money(_ minor: Int?) -> Fact.Value? { minor.map { .money(Money(minorUnits: $0 + adds, currency: spec.currency)) } }
        switch source {
        case "line.count": return line.map { .count(chosen.lines[$0].quantity) }
        case "line.price": return line.flatMap { money(chosen.lines[$0].item.priceMinor) }
        case "lines.total":
            guard !chosen.lines.isEmpty else { return nil }
            return money(chosen.lines.reduce(0) { $0 + ($1.item.priceMinor ?? 0) * $1.quantity })
        case "service.price": return money(chosen.service?.priceMinor)
        // A service's length is a quantity in the minutes the site gives it (milestone 9, after
        // C2): "Length: 45 minutes" is checked by code against a decided length, never read as words.
        case "service.minutes": return chosen.service.map { .quantity(Decimal($0.minutes), unit: "minutes") }
        case "item.price": return money(item?.priceMinor)
        case "time":
            return chosen.time.map { .window(from: $0.start, to: $0.end, zone: zone) }
        default:
            if source.hasPrefix("item.fact:"), let fact = item?.fact(String(source.dropFirst("item.fact:".count))) {
                return resolved(fact.value)
            }
            if source.hasPrefix("answer:"), let given = chosen.answers.first(where: { $0.question.id == source.dropFirst("answer:".count) }) {
                return answer(given.question, given.value)
            }
            return words(source, chosen, line: line).map { held($0, type) }
        }
    }

    /// A source's words, for a template or a fact of text.
    func words(_ source: String, _ chosen: Chosen, line: Int?) -> String? {
        let item = line.map { chosen.lines[$0].item } ?? chosen.item
        switch source {
        case "item.name", "line.name": return item?.name
        case "item.summary": return item?.summary
        case "item.address": return item?.address
        case "site.party": return spec.party
        case "site.name": return spec.name
        case "service.name": return chosen.service?.name
        case "service.minutes": return chosen.service.map { "\($0.minutes)" }
        case "text": return chosen.text
        case "reference": return chosen.reference
        case "action": return chosen.action
        default:
            if source.hasPrefix("item.fact:"), let fact = item?.fact(String(source.dropFirst("item.fact:".count))) { return resolved(fact.value).shown }
            return nil
        }
    }

    /// A template's words, each `{source}` filled in; nil when one has no value.
    func fill(_ template: String, _ chosen: Chosen, line: Int?) -> String? {
        var out = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{") {
            out += rest[..<open]
            guard let close = rest[open...].firstIndex(of: "}"), let words = words(String(rest[rest.index(after: open)..<close]), chosen, line: line) else { return nil }
            out += words
            rest = rest[rest.index(after: close)...]
        }
        return out + rest
    }

    func held(_ words: String, _ type: KitFactSpec.Held?) -> Fact.Value {
        switch type ?? .text {
        case .text: .text(words)
        case .party: .party(words)
        case .reference: .reference(words)
        case .option: .option(words)
        }
    }

    /// An answer's value, typed as its question asks (milestone 9, after B's P4): an amount for
    /// a money question, a count for a count, a quantity in its unit for a quantity, one of a
    /// choice's values as an option, a day for a date, else words.
    func answer(_ question: KitQuestion, _ value: String) -> Fact.Value {
        switch question.style {
        case .money:
            if let minor = KitQuestion.minorUnits(value) { return .money(Money(minorUnits: minor, currency: spec.currency)) }
        case .count:
            if let count = Int(value.trimmingCharacters(in: .whitespaces)), count >= 0 { return .count(count) }
        case .quantity:
            if let count = Int(value.trimmingCharacters(in: .whitespaces)), count >= 0, let unit = question.unit { return .quantity(Decimal(count), unit: unit) }
        case .choice:
            return .option(value)
        case .date:
            if let day = CalendarDay(value) { return .date(day) }
        case .tick:
            return .yesNo(value == KitQuestion.ticked)
        case .text:
            break
        }
        return .text(value)
    }

    /// An item fact's value, a time on the site's calendar made a time.
    func resolved(_ value: KitValue) -> Fact.Value {
        switch value {
        case .held(let held): held
        case .calendar: value.on(calendar)
        }
    }
}
