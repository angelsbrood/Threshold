import Facts
import Foundation

/// One option a site's page offers, as its own records name it: an item, an item's service, a
/// time on its calendar, a reason asked before an item, one of a form question's choices, or a
/// value of an item's own option (milestone 9, C3: Threshold checks offered options against what
/// the person decided, the planner 2026-12-17).
public enum KitOffered: Sendable {
    case item(KitItem)
    case service(KitItem, KitService)
    case time(KitCalendar.Time)
    case answer(KitQuestion, String)
    case option(KitItem, String)
    case reason(KitService)
}

extension KitSpec {
    /// What `option` alone would put in the commitment's record: the template's facts whose
    /// value comes from it, typed as the record types them, in the template's order. Facts that
    /// come from anything else (the site's own name, its party) are left out, as every option
    /// shares them. Empty when the template records nothing of it. A time stands as its start,
    /// as the record's window does when it's read. An item a basket's record holds as a line gives
    /// its line's name and price; how many and what they come to aren't the item's. A new site's template is its own data: no code
    /// here names a source's label or a kind.
    public func offered(_ option: KitOffered, calendar: KitCalendar) -> [Fact] {
        var spec = self
        spec.commitment.removeAll { $0.sources.contains { $0 == "line.count" || $0 == "lines.total" } }
        let records = KitRecordFacts(spec: spec, calendar: calendar)
        var chosen = KitRecordFacts.Chosen()
        switch option {
        case .item(let item):
            chosen.item = item
            chosen.lines = [(item, nil, 1)]
        case .service(let item, let service):
            chosen.item = item
            chosen.service = service
        case .time(let time):
            let start = calendar.start(time)
            chosen.time = (start, start)
        case .answer(let question, let value):
            chosen.answers = [(question, value)]
        case .option(let item, let value):
            chosen.lines = [(item, value, 1)]
        case .reason(let reason):
            chosen.service = reason
        }
        var without = KitRecordFacts.Chosen()
        // An item's option alone: its line's other facts are the item's.
        if case .option(let item, _) = option { without.lines = [(item, nil, 1)] }
        let shared = Set(records.facts(without).map { Pair($0) })
        let own = records.facts(chosen).filter { !shared.contains(Pair($0)) }
        guard case .reason(let reason) = option else { return own }
        // A reason is chosen before the item that sees it, whose own length or price stands.
        let seen = items.compactMap { item in item.service(reason.id).map { Set(offered(.service(item, $0), calendar: calendar).map { Pair($0) }) } }
        return own.filter { fact in seen.allSatisfy { $0.contains(Pair(fact)) } }
    }

    /// What the site's records call the address `target`: the item whose page, message or form it
    /// is, the item's service whose times it lists, one of those times, or a reason's items: every
    /// address they fill in. Nil for any other, which only moves between the site's pages.
    public func named(at target: String, calendar: KitCalendar) -> KitOffered? {
        for item in items {
            if [KitPath.item, .compose, .form].contains(where: { path($0, item: item.id) == target }) { return .item(item) }
            for service in item.services ?? [] {
                if path(.slots, item: item.id, service: service.id) == target { return .service(item, service) }
                let slot = path(.slot, item: item.id, service: service.id).components(separatedBy: "{time}")
                if slot.count == 2, target.count > slot[0].count + slot[1].count, target.hasPrefix(slot[0]), target.hasSuffix(slot[1]),
                   let time = calendar.time(id: String(target.dropFirst(slot[0].count).dropLast(slot[1].count))) { return .time(time) }
            }
        }
        return reasons?.reasons.first { path(.reason, service: $0.id) == target }.map { .reason($0) }
    }

    /// The same site with every line of its record held whatever its form is answered: one it holds after
    /// some answers alone is an item's own all the same.
    public var whateverIsAnswered: KitSpec {
        var spec = self
        for place in spec.commitment.indices { spec.commitment[place].when = nil }
        return spec
    }

    /// Everything its record may hold, whatever is chosen (milestone 9, C3; the planner, 2026-12-24):
    /// each of its items' own facts, then the rest of a record with the first item, service, time and
    /// answers in it, and an empty answer where the form asks for words. What a decided fact is read
    /// against to say whether the site records anything it could be about. A new site's record is its
    /// own data: no code here names a label.
    public func whole(_ calendar: KitCalendar) -> [Fact] {
        let spec = whateverIsAnswered
        let service = items.lazy.compactMap { $0.services?.first }.first
        var chosen = KitRecordFacts.Chosen(text: "", reference: "", action: "")
        chosen.item = items.first
        // A line of each item: what one comes in, a size or a colour, is its own.
        chosen.lines = items.map { ($0, $0.option?.values.first, 1) }
        chosen.service = service
        chosen.time = items.lazy.compactMap { item in item.hours.flatMap { hours in calendar.times(hours, minutes: item.services?.first?.minutes ?? 0).first } }.first
            .map { (calendar.start($0), calendar.start($0)) }
        chosen.answers = questions.map { question in
            (question, question.choices?.first ?? (question.style == .date ? "\(calendar.date(0))" : question.style == .text ? "" : question.style == .tick ? KitQuestion.ticked : "1"))
        }
        return items.flatMap { spec.offered(.item($0), calendar: calendar) } + KitRecordFacts(spec: spec, calendar: calendar).facts(chosen)
    }

    /// The service one of whose times the address `target` is: how long that time is (milestone 9).
    /// Nil for any other address.
    public func service(ofTime target: String, calendar: KitCalendar) -> KitService? {
        for item in items {
            for service in item.services ?? [] {
                let slot = path(.slot, item: item.id, service: service.id).components(separatedBy: "{time}")
                guard slot.count == 2, target.count > slot[0].count + slot[1].count, target.hasPrefix(slot[0]), target.hasSuffix(slot[1]) else { continue }
                if calendar.time(id: String(target.dropFirst(slot[0].count).dropLast(slot[1].count))) != nil { return service }
            }
        }
        return nil
    }

    /// Whether the site's record holds what's chosen as a basket's lines.
    public var holdsLines: Bool { commitment.contains { $0.group == .line } }

    /// What else a basket's record holds with `item` in it: its option, how many, what they come
    /// to and the site's own, so a decided fact about one of them is never read as about the item
    /// (a ceiling on the total against the item's price). None on a site with no basket.
    public func beside(_ item: KitItem, calendar: KitCalendar) -> [Fact] {
        guard holdsLines else { return [] }
        var chosen = KitRecordFacts.Chosen()
        chosen.lines = [(item, item.option?.values.first, 1)]
        let own = Set(offered(.item(item), calendar: calendar).map(\.label))
        return KitRecordFacts(spec: self, calendar: calendar).facts(chosen).filter { !own.contains($0.label) }
    }

    /// A fact's label and value, its group aside: what tells an option's fact from a shared one.
    private struct Pair: Hashable {
        let label: String
        let value: Fact.Value

        init(_ fact: Fact) {
            label = fact.label
            value = fact.value
        }
    }
}
