import Facts
import Foundation
import Link
import MockKit

/// What the person's own picks on the phone put in the commitment (milestone 9, C3; the planner,
/// 2026-12-22), for the rule at the signal: a wish about what they picked themself goes on the
/// approval sheet instead of stopping the run. From the site's own records and template alone, by
/// type: no word of a page and no kind of site is named here. One reading for a run and for a
/// recorded signal read again.
public enum PickedFacts {
    /// The commitment's facts the picks put there, by index. `picks` are the person's alone, never
    /// one the local layer or the agent made, as the site's records name them; `rows` are the ids of
    /// the rows they tapped, an item's or a service's, which only a pick of a service's link needs.
    /// - A pick claims its facts only where all of them are held, a line's all in the one line that
    ///   holds the pick: another line's equal price is not the person's.
    /// - An item with exactly one service brings that service's facts. With several, the service is
    ///   whoever picked it's: a doctor's link to their times names the reason chosen before it, so
    ///   it brings the doctor for the doctor's row and the service for the service's.
    /// - A value of an item's option is claimed on a commitment of one line alone, as its record
    ///   doesn't say which line it was picked for.
    public static func places(_ picks: [KitOffered], rows: Set<ChoiceOption.ID>, in held: [Fact], site: KitSite) -> Set<Int> {
        let reading = Reading(site: site, held: held)
        return picks.reduce(into: []) { places, pick in
            switch pick {
            case .item(let item): places.formUnion(reading.places(ofItem: item))
            case .service(let item, let service):
                if rows.contains(item.id) { places.formUnion(reading.places(ofItem: item)) }
                if rows.contains(service.id) { places.formUnion(reading.places(ofService: service, of: item)) }
            case .option:
                if Set(held.compactMap(\.group)).count == 1 { places.formUnion(reading.places(of: reading.offered(pick))) }
            case .time, .answer, .reason: places.formUnion(reading.places(of: reading.offered(pick)))
            }
        }
    }

    /// Whether the commitment holds every one of `picks`, by code, whatever the rule found: every
    /// fact the site's own template takes from a pick alone, by label and value. A template that
    /// takes nothing from a pick can't show it, so it isn't held. This, not `places`, is what stops
    /// another item or time than the person's.
    public static func held(_ picks: [KitOffered], in held: [Fact], site: KitSite) -> Bool {
        picks.allSatisfy { pick in
            let own = site.spec.offered(pick, calendar: site.calendar)
            return !own.isEmpty && own.allSatisfy { fact in held.contains { $0.label == fact.label && same(fact.value, $0.value) } }
        }
    }

    /// Two values alike: a time picked, which stands as its start, by the start of the window held.
    private static func same(_ own: Fact.Value, _ held: Fact.Value) -> Bool {
        if case .window(let start, let end, _) = own, start == end, case .window(let from, _, _) = held { return from == start }
        return own == held
    }

    /// One commitment's facts, read by one site's records.
    private struct Reading {
        let site: KitSite
        let held: [Fact]

        func offered(_ pick: KitOffered) -> [Fact] { site.spec.offered(pick, calendar: site.calendar) }

        func places(ofItem item: KitItem) -> Set<Int> {
            let own = places(of: offered(.item(item)))
            guard !own.isEmpty, let service = item.services?.first, item.services?.count == 1 else { return own }
            return own.union(places(ofService: service, of: item))
        }

        /// The service's facts, where the item's are held beside them.
        func places(ofService service: KitService, of item: KitItem) -> Set<Int> {
            let items = offered(.item(item)), all = offered(.service(item, service))
            return places(of: all, claiming: all.filter { fact in !items.contains { $0.label == fact.label && $0.value == fact.value } })
        }

        /// Where `held` has every one of `own`, each group of the template's in exactly one of the
        /// commitment's: the places of `claiming` (all of `own` by default). None when any is missing.
        func places(of own: [Fact], claiming: [Fact]? = nil) -> Set<Int> {
            let lines = Set(held.compactMap(\.group))
            var places: Set<Int> = []
            for group in Set(own.map(\.group)) {
                func at(_ fact: Fact, _ line: Int?) -> [Int] {
                    held.indices.filter { held[$0].group == line && held[$0].label == fact.label && PickedFacts.same(fact.value, held[$0].value) }
                }
                let needed = own.filter { $0.group == group }
                let holding = (group == nil ? [nil] : lines.map { $0 }).filter { line in needed.allSatisfy { !at($0, line).isEmpty } }
                guard holding.count == 1 else { return [] }
                for fact in claiming ?? own where fact.group == group { places.formUnion(at(fact, holding[0])) }
            }
            return places
        }
    }
}

extension RunShowtimes {
    /// The commitment's facts the person's picks in this run put there, by index
    /// (`PickedFacts.places`): the local layer's never, and none for a pick no record names.
    func pickedFacts(in held: [Fact]) -> Set<Int> {
        PickedFacts.places(picked, rows: Set(otherPicks + [pick].compactMap(\.self)), in: held, site: site)
    }
}
