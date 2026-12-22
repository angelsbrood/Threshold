import Facts
import Foundation

/// One option a site's page offers, as its own records name it: an item, an item's service, a
/// time on its calendar, or one of a form question's choices (milestone 9, C3: Threshold checks
/// offered options against what the person decided, the planner 2026-12-17).
public enum KitOffered: Sendable {
    case item(KitItem)
    case service(KitItem, KitService)
    case time(KitCalendar.Time)
    case answer(KitQuestion, String)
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
        }
        let shared = Set(records.facts(KitRecordFacts.Chosen()).map { Pair($0) })
        return records.facts(chosen).filter { !shared.contains(Pair($0)) }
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
