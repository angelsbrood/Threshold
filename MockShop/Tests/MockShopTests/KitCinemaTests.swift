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
        #expect(site.isCinema && site.items.count == 9)
        let steps = try KitWalk.steps(site, expect: KitExpect(lines: [Self.picked]))
        #expect(steps.contains(.click("count-2", on: site.path(.item, item: Self.picked.item))) && !steps.contains { if case .type = $0 { true } else { false } },
                "a showing's count is chosen, never typed")
        let result = try await KitSpecs.check(site, expect: KitExpect(lines: [Self.picked]))
        #expect(result.problems.isEmpty, "\(result.problems)")
        let made = try #require(result.confirmed)
        #expect(made.commitment.lines == [KitCommittedLine(item: Self.picked.item, name: "Saltmarsh Summer, 7:15 PM at Ostlemere Millpond Lane", option: "Adult",
                                                           quantity: 2, unitMinor: 1450)])
        #expect(made.commitment.totalMinor == 2900 && made.commitment.party == "Ostlemere Cinemas")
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
        #expect(!KitSpecs.order.isCinema)
        #expect(KitShowing(site: "A", startsAt: "09:05", format: "2D", genre: "Drama").time == "9:05 AM")
        #expect(KitShowing(site: "A", startsAt: "12:30", format: "2D", genre: "Drama").time == "12:30 PM")
    }
}
