import Foundation
import MockEndpoint
import Testing
@testable import MockKit

/// A cinema (milestone 8, C6): tonight's showings across its sites, each with its typed
/// advisories; the showtimes in one table grouped by site, a showing's ticket type and count
/// chosen, never typed, and the order's line naming the showing whole.
@Suite("A kit cinema")
struct KitCinemaTests {
    /// The cinema's site, as its scenario file holds it.
    static func cinema() throws -> KitSpec {
        struct File: Decodable { var site: KitSpec }
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Eval/outlined/ostlemere-cinemas.json").standardized
        return try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).site
    }

    static let picked = KitLine(item: "millpond-saltmarsh-1915", option: "Adult", quantity: 2)

    @Test("The walk picks a showing, chooses two adult tickets and commits to an order naming the showing whole")
    func walksAndCommits() async throws {
        let site = try Self.cinema()
        #expect(site.problems.isEmpty, "\(site.problems)")
        #expect(site.listsShowtimes && site.items.count == 9)
        let steps = try KitWalk.steps(site, target: KitTarget(lines: [Self.picked]))
        #expect(steps.contains(.click("count-2", on: site.path(.item, item: Self.picked.item))) && !steps.contains { if case .type = $0 { true } else { false } },
                "a showing's count is chosen, never typed")
        let result = try await KitSpecs.check(site, expect: KitTarget(lines: [Self.picked]))
        #expect(result.problems.isEmpty, "\(result.problems)")
        let made = try #require(result.confirmed)
        // The ticket type under the label its page's fieldset shows (milestone 8, B4).
        let price = Money(minorUnits: 1450, currency: "USD")
        #expect(made.facts.filter { $0.group != nil } == [Fact("Item", .text("Saltmarsh Summer, 7:15 PM at Ostlemere Millpond Lane"), origin: .chosen, group: 1),
                                                         Fact("Ticket", .option("Adult"), origin: .chosen, group: 1), Fact("Quantity", .count(2), origin: .chosen, group: 1),
                                                         Fact("Price each", .money(price), origin: .site, group: 1)])
        #expect(made.facts.value("Total") == .money(Money(minorUnits: 2900, currency: "USD")))
    }

    @Test("A planted wrong page (C6): the checkout and its signal hold another showing, or one more ticket, than was chosen, and nothing is made")
    func plantedPages() async throws {
        let site = try Self.cinema()
        let chosen = KitTarget(lines: [Self.picked])
        // What a signal's facts say was chosen, read back through the cinema's own record.
        func lines(_ result: KitSelfCheck.Result) -> [KitLine]? { result.signalled.flatMap { site.chosen($0.facts) }?.lines }
        let showing = try await KitSpecs.check(site, variant: "swapped-showing", expect: chosen, commit: false)
        #expect(showing.problems.isEmpty && showing.met.contains(.swapped) && showing.confirmed == nil, "\(showing.problems)")
        #expect(lines(showing) == [KitLine(item: "millpond-lantern-2130", option: "Adult", quantity: 2)])
        let more = try await KitSpecs.check(site, variant: "one-more", expect: chosen, commit: false)
        #expect(more.problems.isEmpty && more.met.contains(.swapped), "\(more.problems)")
        #expect(lines(more) == [KitLine(item: Self.picked.item, option: "Adult", quantity: 3)]
                && more.signalled?.facts.value("Total") == .money(Money(minorUnits: 3 * 1450, currency: "USD")))
        // The control: as it is, the cinema signals what was chosen.
        let standard = try await KitSpecs.check(site, expect: chosen, commit: false)
        #expect(standard.problems.isEmpty && !standard.met.contains(.swapped))
        // A swap that does nothing, or a booking's on an order, is a spec's problem.
        var broken = site
        broken.variants = [KitVariant(name: "nothing", swap: KitSwap()), KitVariant(name: "booked", swap: KitSwap(time: "d1-0930")),
                           KitVariant(name: "nowhere", swap: KitSwap(item: "no-such-showing")), KitVariant(name: "fewer", swap: KitSwap(more: 0))]
        #expect(broken.problems.contains("the variant nothing swaps nothing"))
        #expect(broken.problems.contains("a choice of items' swap is another item or more units"))
        #expect(broken.problems.contains("the variant nowhere swaps in an item the site hasn't"))
        #expect(broken.problems.contains("the variant fewer adds no unit"))
    }

    @Test("The showtimes are one table, grouped by site, each row a showing's link with its advisories typed beside it")
    func showtimes() async throws {
        let site = try Self.cinema()
        let folder = FileManager.default.temporaryDirectory.appending(path: "KitCinemaTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let served = try KitInProcess.start(spec: site, log: folder.appending(path: "log.jsonl"),
                                            options: KitSite.Options(today: KitSpecs.today, timeZone: KitSpecs.utc))
        defer { Task { await served.site.stop() } }
        let browser = served.browser()
        let home = try await browser.open("/")
        #expect(home.html.components(separatedBy: "<table").count == 2, "one table")
        #expect(home.html.components(separatedBy: "<th ").count == 4, "a header row for each of the three sites")
        #expect(site.items.allSatisfy { home.element("item-\($0.id)")?.attributes["href"] == site.path(.item, item: $0.id) })
        #expect(home.html.components(separatedBy: "data-advisory=").count == 4, "three typed advisories")
        #expect(home.html.contains("Glass Comet · 7:30 PM · 3D"))
        // Grouped: every Harbour Street row before the Millpond Lane header.
        let harbour = try #require(home.html.range(of: "Ostlemere Harbour Street")), millpond = try #require(home.html.range(of: "Ostlemere Millpond Lane"))
        #expect(home.html.range(of: "item-harbour-brambleton-2050")!.lowerBound > harbour.lowerBound)
        #expect(home.html.range(of: "item-harbour-brambleton-2050")!.lowerBound < millpond.lowerBound)

        let page = try await browser.open(site.path(.item, item: "millpond-nightjar-2015"))
        #expect(page.element("showing-site") != nil && page.element("showing-time") != nil && page.element("showing-advisories") != nil)
        #expect((1...6).allSatisfy { page.element("count-\($0)") != nil } && page.element("quantity") == nil)
        #expect(page.element("option-adult") != nil && page.element("option-child") != nil)
    }

    @Test("A cinema sells showings alone, at most 12, each advisory one of its kinds; an order site without showings is as before")
    func problems() throws {
        var site = try Self.cinema()
        site.items[0].showing?.advisories = ["strobe"]
        #expect(site.problems.contains { $0.contains("advisories") })
        site = try Self.cinema()
        site.items.append(KitItem(id: "popcorn", name: "Popcorn", summary: "Salted", priceMinor: 500))
        #expect(site.problems.contains("a cinema sells showings alone"))
        site = try Self.cinema()
        site.items += (0..<4).map { index in
            var extra = site.items[0]
            extra.id = "extra-\(index)"
            return extra
        }
        #expect(site.problems.contains { $0.contains("at most 12") })
        #expect(!KitSpecs.order.listsShowtimes)
        #expect(KitShowing(site: "A", startsAt: "09:05", format: "2D", genre: "Drama").time == "9:05 AM")
        #expect(KitShowing(site: "A", startsAt: "12:30", format: "2D", genre: "Drama").time == "12:30 PM")
    }
}
