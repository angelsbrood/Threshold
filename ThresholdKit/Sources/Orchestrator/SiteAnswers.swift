import Facts
import Foundation
import MockKit

/// The answers a site's own record offers for what a page holds (milestone 9, C3): what the approval
/// sheet's mark (`Undecided`) and the rule's exact offer (`RuleCheck.offersExactly`) both read. The
/// site's data and the types alone: no word of a page and no kind of site is named here.
public struct SiteAnswers {
    let spec: KitSpec
    let calendar: KitCalendar

    public init(spec: KitSpec, calendar: KitCalendar) {
        self.spec = spec
        self.calendar = calendar
    }

    /// What the record offers in the place of each of `held`, in order, the held value among them
    /// (the planner, 2026-12-23): the values under the fact's own label of the services, option values,
    /// reasons and form choices the item on the page has. Empty where the held value is none of
    /// them. Read item by item, so another item's answer is never one the page could have held.
    /// Times are left out: they're compared by code.
    public func offers(in held: [Fact]) -> [[Fact.Value]] {
        held.indices.map { place in
            let beside = beside(place, in: held).map { held[$0] }, items = items(for: beside)
            return (items.isEmpty ? [[]] : items.map { [$0] }).flatMap { item in
                let values = choices(of: item, for: beside, timed: false).joined().joined().filter { $0.label == held[place].label }.map(\.value)
                return values.contains { Self.alike($0, held[place].value) } ? values : []
            }
        }
    }

    /// Each choice the site offers for the items `held` names (every item where it names none), as
    /// its answers' facts.
    func choices(for held: [Fact]) -> [[[Fact]]] { choices(of: items(for: held), for: held) }

    /// The places read with `place`: a basket's line is read alone; any other record is one choice's.
    func beside(_ place: Int, in held: [Fact]) -> [Int] {
        held.indices.filter { !spec.holdsLines || held[$0].group == held[place].group }
    }

    private func facts(_ offered: KitOffered) -> [Fact] { spec.offered(offered, calendar: calendar) }

    private func holds(_ offered: KitOffered, in held: [Fact]) -> Bool {
        let own = facts(offered)
        return !own.isEmpty && own.allSatisfy { fact in held.contains { $0.label == fact.label && Self.alike(fact.value, $0.value) } }
    }

    /// The items `held` names; every item where it names none.
    private func items(for held: [Fact]) -> [KitItem] {
        let named = spec.items.filter { holds(.item($0), in: held) }
        return named.isEmpty ? spec.items : named
    }

    private func choices(of items: [KitItem], for held: [Fact], timed: Bool = true) -> [[[Fact]]] {
        let services = items.flatMap { item in (item.services ?? []).map { (item: item, service: $0) } }
        let chosen = services.filter { holds(.service($0.item, $0.service), in: held) }
        let times = !timed ? [] : (chosen.isEmpty ? services : chosen).flatMap { item, service in
            (item.hours.map { hours in calendar.times(hours, minutes: service.minutes).filter { !calendar.takenAlready($0, item: item.id, service: service.id, hours: hours) } }) ?? []
        }
        let offered: [[KitOffered]] = [services.map { .service($0.item, $0.service) }, items.flatMap { item in (item.option?.values ?? []).map { .option(item, $0) } },
                                       times.map { .time($0) }, (spec.reasons?.reasons ?? []).map { .reason($0) }]
            + spec.questions.map { question in (question.choices ?? []).map { .answer(question, $0) } }
        return offered.map { $0.map(facts) }
    }

    /// Whether a source of the record's is the item, the site or the action.
    static func isGiven(_ source: String) -> Bool {
        source == "action" || source.hasPrefix("item.") || source.hasPrefix("site.") || ["line.name", "line.price", "lines.total"].contains(source)
    }

    /// Whether two values are one answer: a time stands as its start, as the record offers it.
    static func alike(_ a: Fact.Value, _ b: Fact.Value) -> Bool {
        if case .window(let from, _, _) = a, case .window(let other, _, _) = b { from == other } else { a == b }
    }
}
