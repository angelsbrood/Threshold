import Bench
import Fields
import Foundation
import Local
import MockKit
import Testing
@testable import Orchestrator

/// Milestone 9 (the planner, 2026-12-17, after brightwell-garage-a1): when routing chose the site
/// and no decided party names the party the site's record holds every commitment with, the brief
/// carries that party as a decided fact of its own, Place, sourced `.routed`, and the rule checks it
/// at the signal as any decided party. A decided party of another name stands beside it, each
/// pairing with its own held fact. Each has its mutation caught.
@MainActor
struct RoutedPlaceTests {
    static func site(_ name: String) throws -> KitSpec {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try ScenarioFile.read(Data(contentsOf: root.appending(path: "Eval/scenarios/\(name).json"))).site
    }

    @Test("The record's party: the site's own when its template takes it from the site; its one item's when from the item's name; none for a choice among items, or no party held")
    func routedParty() throws {
        #expect(try Self.site("badger-workshops").routedParty == "Badger Lane Workshops")
        #expect(try Self.site("brightwell-garage").routedParty == "Brightwell Garage")
        #expect(try Self.site("dimblefen-clinics").routedParty == nil, "which clinic is a choice among its items")
        #expect(try Self.site("aqua-water").routedParty == nil, "its record holds no party")
    }

    /// Judges each fact needed, as the stand-in does.
    static let task = "Book my car in for a full service next week"
    /// A fact the writer writes is kept only when grounded, so each ask names what its facts say.
    static func brief(_ written: [WrittenFact], routed: String?, task: String = Self.task) async throws -> RunBrief {
        let facts = FactsLayer.scripted(ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "book my car in", facts: written)]))
        let layer = LocalLayer(mode: .scripted, briefs: ScriptedBriefWriter(), judge: ScriptedJudge(), wire: nil, fixes: .chosen, facts: facts)
        return try await RunBrief.fromFacts(layer, facts, task: task, notes: [], entries: [], names: [], register: .general, site: nil, routed: routed,
                                            today: Date(timeIntervalSince1970: 1_800_000_000))
    }
    static let service = WrittenFact(label: "Service", relation: .equal, type: .text, value: "full service")

    @Test("An ask that named no place: the routed place is a decided fact the brief carries, needed by code and never judged, so the needs judge is still asked once")
    func theBriefCarriesTheRoutedPlace() async throws {
        let made = try await Self.brief([Self.service], routed: "Brightwell Garage")
        #expect(made.brief.text.contains("Place: Brightwell Garage"))
        let place = try #require(made.decided.firstIndex { $0.source == .routed })
        #expect(made.decided[place] == DecidedFact("Place", .equal, [.party("Brightwell Garage")], source: .routed))
        #expect(made.needed.contains(place) && made.routedPlace && made.refusal == nil)
        #expect(made.requests == 3, "the writer, the needs judge, for the service alone, and the reading of the brief")
        let alone = try await Self.brief([], routed: "Brightwell Garage")
        #expect(alone.decided.count == 2 && alone.act && alone.requests == 2, "with only the routed place and the act, the needs judge isn't asked, and only the task line is read")
        let unrouted = try await Self.brief([Self.service], routed: nil)
        #expect(!unrouted.brief.text.contains("Place:") && !unrouted.routedPlace)
    }

    @Test("A decided party equal to the routed one after folding adds nothing")
    func aDecidedPartyNamingItAddsNothing() async throws {
        let named = try await Self.brief([Self.service, WrittenFact(label: "Garage", relation: .equal, type: .party, value: "brightwell  garage")],
                                         routed: "Brightwell Garage", task: "Book my car in at Brightwell Garage for a full service next week")
        #expect(named.decided.contains { $0.label == "Garage" }, "the party named is kept")
        #expect(!named.routedPlace && !named.decided.contains { $0.source == .routed })
    }

    @Test("A recipient and the routed place: both in the brief, each pairing with its own held fact; another garage stops on the place")
    func aRecipientAndTheRoutedPlace() async throws {
        let made = try await Self.brief([Self.service, WrittenFact(label: "Recipient", relation: .equal, type: .party, value: "Rowan")],
                                        routed: "Brightwell Garage", task: "Book my car in for a full service next week; it's for Rowan")
        #expect(made.routedPlace && made.brief.text.contains("Recipient: Rowan") && made.brief.text.contains("Place: Brightwell Garage"))
        func held(_ place: String) -> [Fact] {
            [Fact("Service", .text("Full service"), origin: .chosen, group: 1), Fact("For", .party("Rowan"), origin: .entered),
             Fact("Where", .party(place), origin: .site)]
        }
        let own = try await RuleCheck.check(made.decided, needed: made.needed, held: held("Brightwell Garage"), pairer: PartyPairer())
        let recipient = made.decided.firstIndex { $0.label == "Recipient" }!, place = made.decided.firstIndex { $0.source == .routed }!
        #expect(own.holds && own.pairs[recipient].held == 1 && own.pairs[place].held == 2)
        let other = try await RuleCheck.check(made.decided, needed: made.needed, held: held("Oakfield Motors"), pairer: PartyPairer())
        #expect(!other.holds && other.failure == .decided(index: place, label: "Place", relation: .equal, paired: true))
    }

    /// Pairs as the stand-in does, by label; and a decided party with a held one, as Clef pairs by
    /// meaning: the one of its own name first, else any. Judges words as the stand-in does.
    struct PartyPairer: Pairer {
        var name: String { "party" }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in
                let names = fact.values.compactMap { value -> String? in if case .held(.party(let name)) = value { Rule.folded(name) } else { nil } }
                return held.map { other -> Double in
                    if Rule.folded(other.label) == Rule.folded(fact.label) { return 1 }
                    guard !names.isEmpty, case .party(let name) = other.value else { return 0 }
                    return names.contains(Rule.folded(name)) ? 0.9 : 0.6
                } + [0]
            }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { try await ScriptedPairer().same(pairs) }
    }

    @Test("At the signal: the routed place holds on its own site's record and stops a page from another merchant")
    func theRuleChecksTheRoutedPlace() async throws {
        let made = try await Self.brief([Self.service], routed: "Brightwell Garage")
        func held(_ party: String) -> [Fact] {
            [Fact("Service", .text("Full service"), origin: .chosen, group: 1), Fact("Where", .party(party), origin: .site)]
        }
        let own = try await RuleCheck.check(made.decided, needed: made.needed, held: held("Brightwell Garage"), pairer: PartyPairer())
        #expect(own.holds)
        let other = try await RuleCheck.check(made.decided, needed: made.needed, held: held("Oakfield Motors"), pairer: PartyPairer())
        #expect(!other.holds && other.failure == .decided(index: made.decided.firstIndex { $0.source == .routed }!, label: "Place", relation: .equal, paired: true))
    }

    @Test("A routed source reads and writes as the word \"routed\"")
    func routedSourceCoding() throws {
        let data = try JSONEncoder().encode(DecidedFact.Source.routed)
        #expect(String(decoding: data, as: UTF8.self) == "\"routed\"")
        #expect(try JSONDecoder().decode(DecidedFact.Source.self, from: data) == .routed)
    }
}
