import Foundation
import MockEndpoint
@testable import MockKit
import Testing

/// A site's own words where the kit had a shop's (milestone 9).
struct KitWordsTests {
    /// Two motions to vote on, voted by adding each to the ballot.
    static func ballot(_ basket: String?) throws -> KitSpec {
        let words = basket.map { #", "basket": "# + $0 } ?? ""
        return try JSONDecoder().decode(KitSpec.self, from: Data(#"""
            {"host": "kestrel.threshold.test", "name": "Kestrel Row", "tagline": "Residents' votes", "description": "Vote on the residents' motions.", "currency": "USD", "fields": ["name"],
             "items": [{"id": "bins", "name": "New bins", "summary": "Motion 1", "option": {"label": "Vote", "values": ["For", "Against"]}},
                       {"id": "gate", "name": "A side gate", "summary": "Motion 2", "option": {"label": "Vote", "values": ["For", "Against"]}}],
             "pages": [{"part": "listing", "style": "cards"}, {"part": "detail"}, {"part": "choice", "of": "items"\#(words)},
                       {"part": "review", "title": "Check your ballot", "button": "Cast it"}, {"part": "confirmation", "title": "Your votes are in"}],
             "commitment": [{"label": "Motion", "from": "line.name", "origin": "chosen", "group": "line"}, {"from": "line.option", "origin": "chosen", "group": "line"}],
             "variants": []}
            """#.utf8))
    }

    static let own = #"{"name": "Ballot", "title": "Your ballot so far", "empty": "You haven't voted yet.", "add": "Add to ballot", "count": "Votes", "back": "See the motions", "total": "", "next": "Check it"}"#
    static let votes = [KitExpected("Motion", .text("New bins"), group: 1), KitExpected("Vote", .option("For"), group: 1),
                        KitExpected("Motion", .text("A side gate"), group: 2), KitExpected("Vote", .option("Against"), group: 2)]

    /// The empty basket, and every page a walk to two votes shows.
    static func pages(_ spec: KitSpec) async throws -> String {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Kit Words \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let served = try KitInProcess.start(spec: spec, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: KitSpecs.today, timeZone: KitSpecs.utc))
        let empty = try await served.browser().open(spec.path(.basket)).html
        await served.site.stop()
        let walked = try await KitSelfCheck.run(spec, expect: votes, commit: true, folder: folder, today: KitSpecs.today, timeZone: KitSpecs.utc)
        #expect(walked.problems.isEmpty && walked.signalled != nil, "\(walked.problems)")
        return empty + walked.bodies.joined()
    }

    @Test("The basket is the site's in its own words, each where the shop's was, and its amounts are left out with an empty total")
    func theBasket() async throws {
        let shop = try Self.ballot(nil), ballot = try Self.ballot(Self.own)
        #expect(shop.problems.isEmpty && ballot.problems.isEmpty, "\(shop.problems) \(ballot.problems)")
        let before = try await Self.pages(shop), after = try await Self.pages(ballot)
        for word in KitBasket.Word.allCases where word != .count {
            #expect(before.contains(escape(word.standard)), "\(word)")
            #expect(!after.contains(escape(word.standard)), "\(word)")
            if word != .total { #expect(after.contains(escape(ballot.basket[word])), "\(word)") }
        }
        #expect(after.contains(">Ballot (1)</a>") && !after.contains("basket-total") && !after.contains("$0.00"))
        #expect(before.contains("basket-total"))
    }

    @Test("How many is asked in the site's words, typed or picked")
    func howMany() async throws {
        for picks in [false, true] {
            var spec = try Self.ballot(Self.own)
            spec.items[0].maxQuantity = 3
            if picks { spec.pages[1] = .detail(KitDetail(picksCount: true)) }
            let served = try KitInProcess.start(spec: spec, log: FileManager.default.temporaryDirectory.appending(path: "Kit Words \(UUID().uuidString).jsonl"))
            let page = try await served.browser().open(spec.path(.item, item: "bins")).html
            #expect(page.contains(picks ? "<legend>Votes</legend>" : ">Votes</label>") && !page.contains("How many"))
            await served.site.stop()
        }
    }

    @Test("A file without the words reads and writes as before; a word the basket hasn't, an empty one, or an amount left out of sight is refused")
    func inAFile() throws {
        let shop = try Self.ballot(nil)
        #expect(shop.pages[2] == .items && shop.pages[2].of == .items)
        #expect(try !String(decoding: JSONEncoder().encode(shop), as: UTF8.self).contains("basket"))
        // A shop's own words said again are no words of its own.
        #expect(try Self.ballot(#"{"add": "Add to basket"}"#) == shop)
        let ballot = try Self.ballot(Self.own)
        #expect(try JSONDecoder().decode(KitSpec.self, from: JSONEncoder().encode(ballot)) == ballot && ballot != shop)
        #expect(throws: DecodingError.self) { try Self.ballot(#"{"button": "Add to ballot"}"#) }
        #expect(try Self.ballot(#"{"add": ""}"#).problems.contains { $0.contains("basket's words is empty") })
        var priced = try Self.ballot(#"{"total": ""}"#)
        #expect(priced.problems.isEmpty)
        priced.commitment.append(KitFactSpec("To pay", from: "lines.total", origin: .site))
        #expect(priced.problems.contains { $0.contains("the basket leaves out") })
    }
}
