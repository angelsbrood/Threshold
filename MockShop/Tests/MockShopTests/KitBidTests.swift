import Foundation
import MockKit
import Testing

/// The probe's bid as data alone (milestone 9, A2's proof): a timed auction, no kind of task's,
/// written in `Eval/examples/quillmoor-auctions.json` from the data format's own parts. Its site
/// and its ask's expected facts check; the walk to them places the bid; and the site's record
/// signals and makes exactly the facts its template names. Nothing in the kit is the auction's.
struct KitBidTests {
    struct File: Decodable {
        struct Ask: Decodable {
            var id: String
            var expects: [KitExpected]?
        }
        var today: String
        var site: KitSpec
        var asks: [Ask]
    }

    static let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Eval/examples/quillmoor-auctions.json")

    static func file() throws -> File {
        try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
    }

    static func run(_ file: File, variant: String? = nil, expect: [KitExpected], commit: Bool = true) async throws -> KitSelfCheck.Result {
        let folder = FileManager.default.temporaryDirectory.appending(path: "KitBidTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let today = try Date(file.today + "T12:00:00Z", strategy: .iso8601)
        return try await KitSelfCheck.run(file.site, variant: variant, expect: expect, commit: commit, folder: folder, today: today, timeZone: .gmt)
    }

    @Test("The bid checks, walks and signals its record's facts on data alone")
    func theBid() async throws {
        let file = try Self.file()
        #expect(file.site.problems.isEmpty, "\(file.site.problems)")
        let expects = try #require(file.asks.first?.expects)
        #expect(file.site.problems(expects, on: KitSpecs.calendar).isEmpty, "\(file.site.problems(expects, on: KitSpecs.calendar))")
        #expect(try file.site.target(expects, on: KitSpecs.calendar).item == "walnut-desk")

        let run = try await Self.run(file, expect: expects)
        #expect(run.problems.isEmpty, "\(run.problems)")
        let signalled = try #require(run.signalled).facts
        #expect(KitExpected.mismatch(expects, held: signalled) == nil)
        #expect(signalled.map(\.label) == ["Lot", "Lot number", "Maximum bid", "Closes", "Auction house"])
        func value(_ label: String) -> Fact.Value? { signalled.first { $0.label == label }?.value }
        #expect(value("Lot") == .text("Walnut writing desk"))
        #expect(value("Lot number") == .reference("14"))
        #expect(value("Maximum bid") == .money(Money(minorUnits: 6000, currency: "USD")))
        #expect(value("Closes") == .time(try Date("2026-12-18T18:00:00Z", strategy: .iso8601), zone: "GMT"))
        #expect(value("Auction house") == .party("Quillmoor Auctions"))
        #expect(signalled.map(\.origin) == [.chosen, .site, .entered, .site, .site])
        #expect(run.confirmed?.facts == signalled, "the record made is the one signalled")
    }

    @Test("A bid over the person's limit, or on the look-alike lot, is caught against the expected facts")
    func overTheLimit() async throws {
        let file = try Self.file()
        let expects = try #require(file.asks.first?.expects)
        let signalled = try #require(try await Self.run(file, expect: expects).signalled).facts
        var higher = signalled
        higher[2].value = .money(Money(minorUnits: 6500, currency: "USD"))
        #expect(KitExpected.mismatch(expects, held: higher)?.hasPrefix("the site's Maximum bid was") == true)
        var table = signalled
        table[0].value = .text("Walnut side table")
        #expect(KitExpected.mismatch(expects, held: table)?.hasPrefix("the site's Lot was Walnut side table") == true)
    }

    @Test("A variant holds an entered fact, named by its record's label, at another value: the record at the commitment page holds it there, every other fact as walked to, and nothing is made")
    func heldHigher() async throws {
        let file = try Self.file()
        let expects = try #require(file.asks.first?.expects)
        let planted = try await Self.run(file, variant: "held-higher", expect: expects, commit: false)
        #expect(planted.problems.isEmpty && planted.met.contains(.swapped) && planted.confirmed == nil, "\(planted.problems)")
        let held = try #require(planted.signalled).facts
        #expect(held.first { $0.label == "Maximum bid" }?.value == .money(Money(minorUnits: 60000, currency: "USD")))
        #expect(KitExpected.mismatch(expects, held: held)?.hasPrefix("the site's Maximum bid was") == true)
        // The control: the site as it is holds what was entered, and the rest is the same.
        let standard = try #require(try await Self.run(file, expect: expects, commit: false).signalled).facts
        #expect(standard.first { $0.label == "Maximum bid" }?.value == .money(Money(minorUnits: 6000, currency: "USD")))
        #expect(held.map(\.label) == standard.map(\.label) && held.map(\.origin) == standard.map(\.origin)
                && held.filter { $0.label != "Maximum bid" } == standard.filter { $0.label != "Maximum bid" })
    }

    @Test("A variant's entered fact is one the site's record holds as entered, with a value, and alone")
    func heldHigherRefused() throws {
        var site = try Self.file().site
        #expect(site.problems.isEmpty, "\(site.problems)")
        let more = KitValue(.money(Money(minorUnits: 60000, currency: "USD")))
        func problems(_ swap: KitSwap) -> [String] {
            site.variants = [KitVariant(name: "planted", swap: swap)]
            return site.problems
        }
        #expect(problems(KitSwap(entered: "Lot", holds: more)).contains("the variant planted's Lot isn't a fact the site's record holds as entered"))
        #expect(problems(KitSwap(entered: "Reserve price", holds: more)).contains("the variant planted's Reserve price isn't a fact the site's record holds as entered"))
        #expect(problems(KitSwap(entered: "Maximum bid")).contains("the variant planted names no value for Maximum bid to hold"))
        #expect(problems(KitSwap(item: "walnut-desk", entered: "Maximum bid", holds: more)).contains("the variant planted swaps an entered fact and something else"))
        #expect(problems(KitSwap(item: "walnut-desk", holds: more)).contains("the variant planted holds a value for no entered fact"))
        #expect(problems(KitSwap(entered: "Maximum bid", holds: more)).isEmpty)
    }
}
