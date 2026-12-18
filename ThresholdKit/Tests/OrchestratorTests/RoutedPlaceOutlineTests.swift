import Bench
import Fields
import Foundation
import Local
import MockKit
import Outline
import Outlined
import Testing
@testable import Orchestrator

/// Milestone 9, C3: an ask that names no place gets the routed site's party as a decided fact,
/// "Place", sourced "routed" (track B, c010262), and the brief's words are the run's list (the
/// person's decision 9, option (a)). A one-garage site's home page then reads as it stands, its
/// link included, and the offered options' check proves that link by code as a group of one (the
/// planner's (i), 2026-12-17): no handler, no label, nothing past list A and the brief.
struct RoutedPlaceOutlineTests {
    static func brightwell() throws -> ScenarioFile {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try ScenarioFile.read(Data(contentsOf: root.appending(path: "Eval/scenarios/brightwell-garage.json")))
    }

    /// The local layer's pairing as a stand-in: a decided fact pairs with a held party; nothing
    /// reads the same by meaning.
    struct PartyPairer: Pairer {
        var name: String { "parties" }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { _ in held.map { if case .party = $0.value { 0.9 } else { 0.0 } } + [0.1] }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] {
            pairs.map { _ in 0.1 }
        }
    }

    @Test("Brightwell's home page as the kit serves it: with the routed place in the brief, every link's words are on the run's list; without it, the garage's own link can't be read")
    func routedPlaceReads() async throws {
        let file = try Self.brightwell()
        try #require(file.site.items.count == 1)
        let folder = FileManager.default.temporaryDirectory.appending(path: "RoutedPlace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = try await KitSite.start(spec: file.site, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: try #require(ScenarioCheck.today(file))))
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(site.port)/")!)
        request.setValue("close", forHTTPHeaderField: "Connection")
        let html = String(decoding: try await URLSession(configuration: .ephemeral).data(for: request).0, as: UTF8.self)
        await site.stop()
        let links = html.matches(of: #/<a [^>]*>([^<]+)</a>/#).map { String($0.1) }
        let garage = file.site.items[file.site.items.startIndex].name
        try #require(links.contains(garage))
        func readable(_ list: WordList, _ text: String) -> Bool {
            let tokens = list.tokens(text)
            return !tokens.isEmpty && !tokens.contains(.unlisted)
        }
        // The brief's line for the routed place, as the brief writes a decided party.
        let place = try #require(file.site.routedParty)
        let routed = WordList.run(brief: "Place: \(place)")
        #expect(links.allSatisfy { readable(routed, $0) })
        // Mutation: no routed place, list A alone: the garage's link can't be read.
        #expect(!readable(WordList.run(brief: ""), garage))
    }

    @Test("The routed place proves brightwell's one link by code, a group of one, by the site's own records; a place of another name is the judgment of meaning's, so code doesn't prove it")
    @MainActor
    func routedPlaceProvesTheLink() async throws {
        let file = try Self.brightwell()
        let item = file.site.items[file.site.items.startIndex]
        let place = try #require(file.site.routedParty)
        let link = OutlineHandlers.Choice(kind: .choice, options: [item.name], whens: [nil], heading: "", targets: [file.site.path(.item, item: item.id)])
        let check = OfferedCheck(decided: [DecidedFact("Place", .equal, [.party(place)], source: .routed)], pairer: PartyPairer(), spec: file.site, calendar: file.calendar)
        #expect(try await check.check(link) == .one(0))
        // Mutation: another place's name differs in words, which only the judgment of meaning
        // reads: narrowed, never proven, so the lone link is left as it was.
        let elsewhere = OfferedCheck(decided: [DecidedFact("Place", .equal, [.party("Ashcombe Motors")], source: .routed)], pairer: PartyPairer(),
                                     spec: file.site, calendar: file.calendar)
        #expect(try await elsewhere.check(link) == .narrowed([0]))
    }
}
