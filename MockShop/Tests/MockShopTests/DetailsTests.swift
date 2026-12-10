import Foundation
import Testing
@testable import MockShop

/// The product pages' details (milestone 6 breadth's follow-up): each product's brand,
/// material, colour, care, fastenings and pockets, and the stock a drawn preference asked for,
/// only when the shop is told to. Without, every page is the one milestone 5's frames recorded.
@Suite struct DetailsTests {
    /// Each product page, the catalog, a search, the cart and the checkout, with the white tee
    /// in the cart (the email wall's cart empty: it takes an address first), as `bench` serves them.
    static func pages(_ bench: Bench, variant: ShopVariant = .standard) async throws -> [String: String] {
        try await bench.storefront { client in
            let session = variant == .emailWall ? nil : try await client.addWhiteTee(size: "L")
            var pages: [String: String] = [:]
            for path in ["/", "/search?q=socks", "/search?q=black+wool+socks", "/cart", "/checkout"] + Catalog.products.map({ "/product/\($0.slug)" }) {
                pages[path] = try await client.get(path, session: session).text
            }
            return pages
        }
    }

    @Test(arguments: ShopVariant.allCases)
    func eachProductPageNamesItsDetailsAfterItsSummaryAndNothingElseChanges(variant: ShopVariant) async throws {
        let off = try await Self.pages(try Bench(variant: variant), variant: variant)
        let on = try await Self.pages(try Bench(variant: variant, details: true), variant: variant)
        for product in Catalog.products {
            let path = "/product/\(product.slug)", block = Pages.details(product)
            #expect(!off[path]!.contains("id=\"details\""))
            #expect(on[path]!.contains("<p>\(product.summary)</p>" + block), "\(path)")
            #expect(on[path]!.replacingOccurrences(of: block, with: "") == off[path], "\(path)")
        }
        for path in ["/cart", "/checkout", "/search?q=t-shirt"] where off[path] != nil {
            #expect(on[path] == off[path], "\(path)")
        }
    }

    @Test func theStockIsListedSearchedAndSoldOnlyWithTheDetails() async throws {
        let off = try await Self.pages(try Bench())
        let on = try await Self.pages(try Bench(details: true))
        #expect(!off["/"]!.contains("black-wool-socks") && on["/"]!.contains("black-wool-socks"))
        #expect(off["/search?q=black+wool+socks"]!.contains("no-results"))
        #expect(on["/search?q=black+wool+socks"]!.contains("product-black-wool-socks"))
        for (bench, sold) in [(try Bench(), false), (try Bench(details: true), true)] {
            let statuses = try await bench.storefront { client in
                [try await client.get("/product/black-wool-socks").status, try await client.post("/cart/add", form: "product=black-wool-socks&size=L").status]
            }
            #expect((statuses[0] == .ok) == sold)
            #expect((statuses[1] == .seeOther) == sold)
        }
        #expect(Catalog.product("black-wool-socks") != nil, "a commitment may name it")
        #expect(Catalog.search("black wool socks").isEmpty)
    }

    @Test func everyProductHasEachDetailAndOneBrandIsOneTheHouseholdsAvoid() {
        for product in Catalog.products + Catalog.stock {
            #expect(Catalog.details[product.slug]?.map(\.0) == ["Brand", "Material", "Colour", "Care", "Fastenings", "Pockets"], "\(product.slug)")
        }
        let brands = Set(Catalog.details.values.compactMap { $0.first?.1 })
        #expect(brands == ["Tidewell", "Fernhollow", "Northmere", "Glintwear"])
        #expect(Pages.details(Catalog.product("grey-hoodie")!).contains("<dt style=\"font-weight:600\">Material</dt><dd style=\"margin:0\">100% cotton fleece</dd>"))
    }
}
