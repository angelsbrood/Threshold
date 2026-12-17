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
    /// as the record's window does when it's read. A new site's template is its own data: no code
    /// here names a source's label or a kind.
    public func offered(_ option: KitOffered, calendar: KitCalendar) -> [Fact] {
        let records = KitRecordFacts(spec: self, calendar: calendar)
        var chosen = KitRecordFacts.Chosen()
        switch option {
        case .item(let item):
            chosen.item = item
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
