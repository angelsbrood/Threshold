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
    /// One pick of the person's: what the site's records call it, and the row they tapped for it, as
    /// the phone showed it.
    public struct Pick: Sendable {
        public var offered: KitOffered
        public var row: ChoiceOption

        public init(_ offered: KitOffered, row: ChoiceOption) {
            self.offered = offered
            self.row = row
        }

        /// A pick of an item by the row its site's records make for it: a recorded signal read again.
        public init(item: KitItem, site: KitSite) {
            self.init(.item(item), row: SiteRows.row(item, spec: site.spec, calendar: site.calendar))
        }

        /// A pick of a time by its row, the facts the time puts in the record.
        public init(time: KitCalendar.Time, site: KitSite) {
            self.init(.time(time), row: ChoiceOption(id: time.id, host: site.spec.host, facts: site.spec.offered(.time(time), calendar: site.calendar)))
        }

        /// Whether the row said `fact` of the pick: as its name, whatever the record's label (its
        /// first fact), as its price, or under the record's own label. Words by folding case,
        /// accents and spacing; a value the record types from the option's words, by those words.
        /// `byName`: as its name alone, the thing they tapped and nothing it brought along.
        func says(_ fact: Fact, byName: Bool = false) -> Bool {
            let raw: String? = switch offered {
            case .answer(_, let value), .option(_, let value): value
            default: nil
            }
            return row.facts.enumerated().contains { place, shown in
                guard place == 0 || (!byName && (shown.label == ChoiceOption.Label.price || shown.label == fact.label)) else { return false }
                guard let words = shown.value.words else { return shown.value == fact.value }
                return [fact.value.words, raw].compactMap(\.self).contains { Rule.folded($0) == Rule.folded(words) }
            }
        }
    }

    /// The commitment's facts the picks put there, by index. `picks` are the person's alone, never
    /// one the local layer or the agent made.
    /// - A pick claims a fact only where the row they tapped for it said it (`Pick.says`; the
    ///   planner, 2026-12-23). What the row didn't show isn't theirs, so a fact added to a site's
    ///   record later is never claimed unseen.
    /// - A pick claims its facts only where all of them are held, a line's all in the one line that
    ///   holds the pick: another line's equal price is not the person's.
    /// - An item with exactly one service brings that service's facts, which its row shows too. With
    ///   several, the service is whoever picked it's: a doctor's link to their times names the
    ///   reason chosen before it, so it brings the doctor for the doctor's row and the service only
    ///   for the service's.
    /// - A value of an item's option is claimed on a commitment of one line alone, as its record
    ///   doesn't say which line it was picked for.
    /// - A time stands as its start, which its row said; when it ends follows from the service.
    /// `byName`: of those, only the ones that are the pick itself, by the name its row stood under.
    public static func places(_ picks: [Pick], in held: [Fact], site: KitSite, byName: Bool = false) -> Set<Int> {
        picks.reduce(into: []) { places, pick in
            let reading = Reading(site: site, held: held, said: { pick.says($0, byName: byName) })
            switch pick.offered {
            case .item(let item): places.formUnion(reading.places(ofItem: item))
            case .service(let item, let service): places.formUnion(reading.places(ofItem: item).union(reading.places(ofService: service, of: item)))
            case .option:
                if Set(held.compactMap(\.group)).count == 1 { places.formUnion(reading.places(of: reading.offered(pick.offered))) }
            case .time, .answer, .reason: places.formUnion(reading.places(of: reading.offered(pick.offered)))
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
    static func same(_ own: Fact.Value, _ held: Fact.Value) -> Bool {
        if case .window(let start, let end, _) = own, start == end, case .window(let from, _, _) = held { return from == start }
        return own == held
    }

    /// One commitment's facts, read by one site's records.
    private struct Reading {
        let site: KitSite
        let held: [Fact]
        /// Whether the row the person tapped said a fact.
        let said: (Fact) -> Bool

        func offered(_ pick: KitOffered) -> [Fact] { site.spec.offered(pick, calendar: site.calendar) }

        /// The item's facts, and its one service's beside them: none where nothing of the item is
        /// both held and said.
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
        /// commitment's: the places of those of `claiming` (all of `own` by default) the tapped row
        /// said. None when any of `own` is missing.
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
                for fact in claiming ?? own where fact.group == group && said(fact) { places.formUnion(at(fact, holding[0])) }
            }
            return places
        }
    }
}

extension RunShowtimes {
    /// The commitment's facts the person's picks in this run put there, by index
    /// (`PickedFacts.places`): the local layer's never, and none for a pick no record names.
    func pickedFacts(in held: [Fact], byName: Bool = false) -> Set<Int> {
        PickedFacts.places(picks, in: held, site: site, byName: byName)
    }
}
