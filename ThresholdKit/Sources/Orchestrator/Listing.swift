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
    /// shop's, its sizes a fact, and its seller the shop's page for it.
    public static let spec = KitSpec(
        host: host, name: "Shortlist", tagline: "Compared for you", kind: .answer,
        items: slugs.compactMap(Catalog.product).map { product in
            KitItem(id: product.slug, name: product.name, summary: product.summary, priceMinor: product.priceCents,
                    facts: [KitFact(key: "sizes", label: "Sizes", value: product.sizes.joined(separator: ", "))],
                    seller: KitSeller(host: DemoShop.host, path: "/product/\(product.slug)", label: "At the shop"))
        },
        fields: [])

    /// Its family, for a ground: the kit's, walking to the first item's sizes (the stand-in's
    /// walk for a run on it alone; a researcher walks its own).
    public static func family() throws -> GroundFamily {
        try GroundFamily.kit(spec, expect: KitExpect(item: slugs[0], fact: "sizes", value: spec.items[0].facts?.first?.value))
    }

    /// The listing's item pages, as the stand-in researcher opens them.
    static var itemPages: [String] {
        spec.items.map { spec.path(.item, item: $0.id) }
    }
}
