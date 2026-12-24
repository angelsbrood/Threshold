import Facts
import Foundation

/// What the rule at the signal (`RuleCheck`) reads of a site beside the facts it holds: which of
/// them name the item chosen, the items' names, and what the site says of a value. Here, in the
/// kit, so that a run and the check of a scenario's file read the same (milestone 9).
extension KitSpec {
    /// What its record says of each of `held`, in order (milestone 9, B3; the planner, 2026-12-17,
    /// after P5's Where stops): for a fact its template takes from an item's name (`item.name`,
    /// `line.name`), that item's summary, address and the facts its page states in words; from the
    /// site's party (`site.party`), the site's name, tagline and description; nothing for any
    /// other. The judgment of meaning reads them beside the held value, so a place or a party named
    /// at the signal is read with what the site says of it. Of several items with that name, the one
    /// the page shows it's about (`item(namedAt:in:calendar:picked:)`), else nothing. A new site's
    /// template is its own data: no code names a label.
    public func about(_ held: [Fact], calendar: KitCalendar, picked: Set<String> = []) -> [[String]] {
        held.indices.map { place in
            let fact = held[place]
            guard let words = fact.value.words else { return [] }
            func from(_ sources: Set<String>) -> Bool { commitment.contains { $0.label == fact.label && sources.contains($0.from ?? "") } }
            if from(["site.party"]), let party, Rule.folded(party) == Rule.folded(words) {
                return [name == party ? nil : name, tagline, description].compactMap { $0?.isEmpty == false ? $0 : nil }
            }
            guard from(["item.name", "line.name"]), let item = item(namedAt: place, in: held, calendar: calendar, picked: picked) else { return [] }
            let stated = (item.facts ?? []).compactMap { stated -> String? in
                guard case .held(let value) = stated.value else { return nil }
                return stated.label + ": " + value.shown
            }
            return [item.summary, item.address.map { "Address: " + $0 }].compactMap { $0?.isEmpty == false ? $0 : nil } + stated
        }
    }

    /// The item the held fact at `place` names (the planner, 2026-12-23): the site's one item of that
    /// name. Where several share it (a sailing on Monday and on Friday), the one whose own facts the
    /// page holds, a basket's in that fact's line; where it holds those of several still, the one of
    /// them the run picked (`picked`, by id). Nil when neither says which: never the first.
    public func item(namedAt place: Int, in held: [Fact], calendar: KitCalendar, picked: Set<String> = []) -> KitItem? {
        guard let words = held[place].value.words else { return nil }
        let alike = items.filter { Rule.folded($0.name) == Rule.folded(words) }
        guard alike.count > 1 else { return alike.first }
        let beside = holdsLines ? held.filter { $0.group == held[place].group } : held
        let shown = alike.filter { holds($0, in: beside, calendar: calendar) }
        let left = shown.count > 1 ? shown.filter { picked.contains($0.id) } : shown
        return left.count == 1 ? left[0] : nil
    }

    /// Whether `held` has every fact the record takes from `item` alone (its name, its price, one its
    /// page states), by label and value, a basket's all in one line.
    public func holds(_ item: KitItem, in held: [Fact], calendar: KitCalendar) -> Bool {
        let own = offered(.item(item), calendar: calendar)
        let lines = holdsLines ? Set(held.map(\.group)).map { group in held.filter { $0.group == group } } : [held]
        return !own.isEmpty && lines.contains { line in own.allSatisfy { fact in line.contains { $0.label == fact.label && $0.value == fact.value } } }
    }

    /// Whether another of the site's items has `item`'s name, so the name alone doesn't say which.
    public func sharesName(_ item: KitItem) -> Bool { items.count { Rule.folded($0.name) == Rule.folded(item.name) } > 1 }

    /// The held facts naming the item chosen (milestone 9, B4; the planner, 2026-12-17, after
    /// ardvane-coast-rail-a1): on a site whose record offers more than one item, each held fact
    /// whose label its template takes from an item's name, apart from a line or a line's own (the
    /// planner, 2026-12-18, after the swapped control: a line pairing by its count and seat held
    /// another show), by index. The rule requires each to pair as it does a line (`RuleCheck`).
    /// The site's own template: no code names a label or reads a word.
    public func offerings(in held: [Fact]) -> Set<Int> {
        guard items.count > 1 else { return [] }
        let labels = Set(commitment.filter { $0.from == "item.name" || $0.from == "line.name" }.compactMap(\.label))
        return Set(held.indices.filter { labels.contains(held[$0].label) })
    }

    /// The held facts that are what the whole comes to, by index: each whose label the site's template
    /// takes from its lines' total. A limit one line's amount meets may be broken there (`RuleCheck`).
    public func totals(in held: [Fact]) -> Set<Int> {
        let labels = Set(commitment.filter { $0.from == "lines.total" }.compactMap(\.label))
        return Set(held.indices.filter { labels.contains(held[$0].label) })
    }

    /// The held fact the site's template takes from the action taken ("Change: Cancel it"), by index, and
    /// the record's words for each action the site offers. Nil where it holds none.
    public func actionHeld(in held: [Fact]) -> (held: Int, offers: [String])? {
        let labels = Set(commitment.filter { $0.from == "action" }.compactMap(\.label))
        guard !actions.isEmpty, let place = held.firstIndex(where: { labels.contains($0.label) }) else { return nil }
        return (place, actions.map(\.words))
    }

    /// The names of the site's items, which a decided fact paired with the item chosen is read
    /// against (`RuleCheck`): the site's own data.
    public var itemNames: [String] { items.map(\.name) }
}
