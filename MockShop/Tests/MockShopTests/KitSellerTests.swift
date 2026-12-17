import Foundation
import Testing
@testable import MockKit

/// A listing's items linked out to where they're had (milestone 7, for track A's A6): the
/// researcher compares on the listing and opens only the pick on the seller's site.
@Suite("A listing's items, linked out to their seller")
struct KitSellerTests {
    static let listing = KitSpec(
        host: "list.threshold.test", name: "Shortlist", tagline: "Compared for you", description: "Compared for you. Find something out: a price, a fabric.",
        currency: "USD",
        items: [KitItem(id: "white-tee", name: "Plain white t-shirt", summary: "Cotton, crew neck", priceMinor: 1800,
                        facts: [KitItemFact(key: "fabric", label: "Fabric", value: KitValue(.text("Cotton")))],
                        seller: KitSeller(host: "shop.threshold.test", path: "/product/white-tee", label: "At the shop")),
                KitItem(id: "grey-tee", name: "Grey t-shirt", summary: "Cotton blend", priceMinor: 1600,
                        seller: KitSeller(host: "shop.threshold.test", path: "/product/grey-tee", label: "At the shop"))],
        pages: [.listing(KitListing()), .detail(KitDetail())], commitment: [], fields: [])

    @Test("The item's page links to its page on the seller, in the listing's words; the home page lists the items as ever")
    func page() async throws {
        #expect(Self.listing.problems.isEmpty, "\(Self.listing.problems)")
        let folder = FileManager.default.temporaryDirectory.appending(path: "KitSellerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = try await KitSite.start(spec: Self.listing, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: KitSpecs.today, timeZone: KitSpecs.utc))
        func get(_ path: String) async throws -> String {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(site.port)\(path)")!)
            request.setValue("close", forHTTPHeaderField: "Connection")
            return String(decoding: try await URLSession(configuration: .ephemeral).data(for: request).0, as: UTF8.self)
        }
        let item = try await get("/item/white-tee"), home = try await get("/")
        await site.stop()
        #expect(item.contains("<a class=\"button\" id=\"seller\" href=\"http://shop.threshold.test/product/white-tee\">At the shop</a>"))
        #expect(item.contains("id=\"fact-fabric\""))
        #expect(home.contains("id=\"item-white-tee\"") && home.contains("id=\"item-grey-tee\"") && !home.contains("shop.threshold.test"))
    }

    @Test("The listing walks like any answer site: its fact found, nothing signalled")
    func walk() async throws {
        let result = try await KitSpecs.check(Self.listing, expect: KitTarget(item: "white-tee", fact: "fabric", value: "Cotton"))
        #expect(result.met == [.fact] && result.problems.isEmpty && result.signalled == nil, "\(result.problems)")
    }

    @Test("Refused: a seller on a site that commits, on the listing's own host, outside .threshold.test, or a malformed link")
    func refusals() {
        func with(_ seller: KitSeller, on spec: KitSpec = KitSellerTests.listing) -> [String] {
            var spec = spec
            spec.items[0].seller = seller
            return spec.problems
        }
        let good = KitSeller(host: "shop.threshold.test", path: "/product/white-tee", label: "At the shop")
        #expect(with(good).isEmpty)
        #expect(with(good, on: KitSpecs.order).contains { $0.contains("only a listing") })
        #expect(with(KitSeller(host: "list.threshold.test", path: "/item/grey-tee", label: "Here")).contains { $0.contains("isn't another site") })
        #expect(with(KitSeller(host: "shop.example.com", path: "/product/white-tee", label: "At the shop")).contains { $0.contains("isn't another site") })
        #expect(with(KitSeller(host: "shop.threshold.test", path: "product/white-tee", label: "At the shop")).contains { $0.contains("malformed") })
        #expect(with(KitSeller(host: "shop.threshold.test", path: "/product/white-tee", label: "")).contains { $0.contains("malformed") })
    }
}
