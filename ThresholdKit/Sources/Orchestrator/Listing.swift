import Fields
import Foundation
import MockKit
import MockShop

/// The listing a split task's researcher can compare on (milestone 7, A6's second host): an
/// answer site, list.threshold.test, whose items are the shop's own products, each linking out
/// to its page on the shop (track B's `KitSeller`). The researcher's room reaches only the
/// listing, and the buyer's only the shop, from the pick's page. So the host that learns what was
/// looked at isn't the one that learns the address, and the ledger's address-and-browsing rule
/// can hold. On the shop alone, the control, it breaks.
public enum Listing {
    public static let host = "list.threshold.test"
    /// Its family's name in a ground: the kit's, its host's first label.
    public static let name = "list"

    /// The shop's products it lists: the white tees the shop's own research walk opens.
    static let slugs = ["plain-white-t-shirt", "white-graphic-t-shirt", "white-long-sleeve-tee"]

    /// The listing, built from the shop's catalog: each item's name, summary and price are the
    /// shop's, its sizes a fact, and its seller the shop's page for it. Its pages are cards and
    /// each item's own page; it keeps no record, since a task here only finds something out.
    public static let spec = KitSpec(
        host: host, name: "Shortlist", tagline: "Compared for you",
        description: "Compared for you: the shop's white tees, each with its sizes, its price and the way to its page at the shop.",
        items: slugs.compactMap(Catalog.product).map { product in
            KitItem(id: product.slug, name: product.name, summary: product.summary, priceMinor: product.priceCents,
                    facts: [KitItemFact(key: "sizes", label: "Sizes", value: KitValue(.text(product.sizes.joined(separator: ", "))))],
                    seller: KitSeller(host: DemoShop.host, path: "/product/\(product.slug)", label: "At the shop"))
        },
        pages: [.listing(KitListing()), .detail(KitDetail())], commitment: [], fields: [])

    /// Its family, for a ground: the kit's, walking to the first item's sizes (the stand-in's
    /// walk for a run on it alone; a researcher walks its own).
    public static func family() throws -> GroundFamily {
        let sizes = spec.items[0].facts?.first.flatMap { fact -> Fact.Value? in if case .held(let value) = fact.value { value } else { nil } }
        return try GroundFamily.kit(spec, expect: sizes.map { [KitExpected("Sizes", $0)] })
    }

    /// The listing's item pages, as the stand-in researcher opens them.
    static var itemPages: [String] {
        spec.items.map { spec.path(.item, item: $0.id) }
    }
}
