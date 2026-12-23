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
    /// at the signal is read with what the site says of it. A new site's template is its own data:
    /// no code names a label.
    public func about(_ held: [Fact]) -> [[String]] {
        held.map { fact in
            guard let words = fact.value.words else { return [] }
            func from(_ sources: Set<String>) -> Bool { commitment.contains { $0.label == fact.label && sources.contains($0.from ?? "") } }
            if from(["site.party"]), let party, Rule.folded(party) == Rule.folded(words) {
                return [name == party ? nil : name, tagline, description].compactMap { $0?.isEmpty == false ? $0 : nil }
            }
            guard from(["item.name", "line.name"]), let item = items.first(where: { Rule.folded($0.name) == Rule.folded(words) }) else { return [] }
            let stated = (item.facts ?? []).compactMap { stated -> String? in
                guard case .held(let value) = stated.value else { return nil }
                return stated.label + ": " + value.shown
            }
            return [item.summary, item.address.map { "Address: " + $0 }].compactMap { $0?.isEmpty == false ? $0 : nil } + stated
        }
    }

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

    /// The names of the site's items, which a decided fact paired with the item chosen is read
    /// against (`RuleCheck`): the site's own data.
    public var itemNames: [String] { items.map(\.name) }
}
