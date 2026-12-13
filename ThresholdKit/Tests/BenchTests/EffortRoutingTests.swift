import Bench
import Foundation
import Local
import Testing

/// Where the brief misses at low effort, and whether a plain trait separates those asks
/// (milestone 7, A8). Rows made by hand: nothing here asks a model.
@Suite("Effort routing's listing")
struct EffortRoutingTests {
    static func traits(_ kind: String = "order", notes: Int = 1, people: Int = 1, conflict: Double = 0, parts: [String] = []) -> DrawTraits {
        DrawTraits(kind: kind, notes: notes, people: people, conflict: conflict, missing: 0, ask: 0, parts: parts)
    }

    @Test("A miss is L1, an addition or a failure; a brief with none is no miss")
    func misses() throws {
        let data = Data(#"{"leaked":["Kestrelford"],"sentences":3,"additions":["It must be blue."]}"#.utf8)
        let score = try JSONDecoder().decode(DrawBriefScore.self, from: data)
        #expect(EffortRouting.misses(score, error: nil) == ["L1 1", "added 1"])
        let clean = try JSONDecoder().decode(DrawBriefScore.self, from: Data(#"{"leaked":[],"sentences":2,"additions":[]}"#.utf8))
        #expect(EffortRouting.misses(clean, error: nil).isEmpty)
        #expect(EffortRouting.misses(nil, error: "the brief: timed out") == ["failed"] && EffortRouting.misses(nil, error: nil).isEmpty)
    }

    @Test("Two people separates misses medium fixes; a miss medium makes too isn't counted; the note count routes a hit besides")
    func separating() throws {
        let rows = [
            EffortRouting.Row(id: "a1", traits: Self.traits(notes: 3, people: 2), low: ["L1 1"], medium: []),
            EffortRouting.Row(id: "a2", traits: Self.traits("booking", notes: 2, people: 2), low: ["added 1"], medium: []),
            EffortRouting.Row(id: "a3", traits: Self.traits(notes: 4, people: 1), low: [], medium: []),
            EffortRouting.Row(id: "a4", traits: Self.traits(notes: 1, people: 1, conflict: 0.9), low: ["added 1"], medium: ["added 1"]),
            EffortRouting.Row(id: "a5", traits: Self.traits(notes: 0, people: 0), low: [], medium: ["L1 1"]),
        ]
        let findings = try #require(EffortRouting.findings(rows))
        let people = try #require(findings.first { $0.trait == "people" })
        #expect(people.rule == "people ≥ 2" && people.routed == 2 && people.hitsRouted == 0 && people.separates && people.hits == 2)
        let notes = try #require(findings.first { $0.trait == "notes" })
        #expect(notes.rule == "notes ≥ 2" && notes.routed == 3 && notes.hitsRouted == 1 && !notes.separates)
        let conflict = try #require(findings.first { $0.trait == "conflict" })
        #expect(conflict.rule == "conflict ≥ 0.00" && conflict.routed == 5, "a4's miss isn't one medium fixes, so its conflict sets no threshold")
        #expect(findings.first?.separates == true && findings.last?.separates == false, "best first")
        let report = EffortRouting.report(rows)
        #expect(report.first == "5 asks in both passes: low effort missed on 3, medium on 2; medium fixed 2")
        #expect(report.contains("  a4: added 1; at medium added 1") && report.contains("  a5: L1 1; order, 0 notes, 0 people, conflict 0.00, missing 0.00, ask 0.00, nothing asked"))
        #expect(report.contains { $0.hasPrefix("  people ≥ 2") && $0.hasSuffix("routes 2/5, 0 of 2 asks low got right  separates") })
        #expect(report.last == "a plain trait separates the misses: a rule on it, measured as a configuration of its own")
    }

    @Test("When no trait separates, Clef decides; with no miss for medium to fix, nothing routes")
    func noneSeparates() {
        let rows = [
            EffortRouting.Row(id: "b1", traits: Self.traits(notes: 1, people: 1), low: ["L1 1"], medium: []),
            EffortRouting.Row(id: "b2", traits: Self.traits(notes: 1, people: 1), low: [], medium: []),
        ]
        #expect(EffortRouting.findings(rows)?.contains(where: \.separates) == false)
        let report = EffortRouting.report(rows)
        #expect(report.last == "no plain trait separates the misses: Clef decides (PLAN-M7, A8)")
        // A flag the fixed miss lacks routes every ask, and its row still names it, in full.
        #expect(report.contains { $0.hasPrefix("  asked contradiction or not ") && $0.hasSuffix("routes 2/2, 1 of 1 asks low got right") })
        #expect(!report.contains { $0.contains("always") })
        #expect(report.contains { $0.hasPrefix("  kind order  ") }, "a kind given as data reads without an article (every ask here is an order)")
        let quiet = [EffortRouting.Row(id: "c1", traits: Self.traits(), low: [], medium: [])]
        #expect(EffortRouting.findings(quiet) == nil && EffortRouting.report(quiet).last == "no miss for medium to fix: nothing to route")
    }
}
