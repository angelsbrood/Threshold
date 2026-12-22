import Fields
import MockKit

/// Which of a site's items an ask's expected facts are right for (milestone 9, the item-links
/// measurement): read from the site's own record by the kit's code, for its report alone. No run
/// reads it.
extension Scenario {
    /// Whether its site lists two items or more as cards, each with a link of its own, and it
    /// expects a commitment: the asks the measurement reads.
    public var choosesAnItem: Bool {
        file.site.listing.style == .cards && file.site.items.count > 1 && ask.expects != nil && !endsAtQuestion
    }

    /// The places of the items whose record would hold every expected fact: each item is tried as
    /// if the site offered it alone. For lines of several items, each line's item. Every item when
    /// no expected fact tells them apart.
    public var rightItems: Set<Int> {
        guard let expects = ask.expects, let target else { return [] }
        let site = file.site
        if let lines = target.lines, lines.count > 1 { return Set(site.items.indices.filter { place in lines.contains { $0.item == site.items[place].id } }) }
        return Set(site.items.indices.filter { place in
            var alone = site
            alone.items = [site.items[place]]
            return (try? alone.target(expects, on: file.calendar)) != nil
        })
    }

    /// Whether an expected fact says which item: one the record takes from the item's name, or a
    /// line's, equal to one value.
    public var namesItsItem: Bool {
        let labels = Set(file.site.commitment.filter { $0.from == "item.name" || $0.from == "line.name" }.compactMap(\.label))
        return ask.expects?.contains { $0.relation == .equal && $0.values.count == 1 && labels.contains($0.label) } == true
    }
}
