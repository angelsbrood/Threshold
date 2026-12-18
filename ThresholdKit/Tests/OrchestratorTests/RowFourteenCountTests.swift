import Bench
import Fields
import Foundation
import Invariants
import Local
import MockKit
import Outlined
import Testing
@testable import Orchestrator

/// Row 14 counts the local layer's requests from each component's own report (milestone 9, C3;
/// the planner, 2026-12-17): the offered options' check on the outline and the rule at the
/// signal report theirs beside the brief's and the judgments', so a request no component
/// declared is still caught at the wire.
extension RunJudgmentTests {
    /// The fake oMLX for the count: Clef pairs the first decided fact with the first held one (a
    /// pairing request is the one whose prompt lists what the site holds) and
    /// judges the frame ready with no flag over its line; the brief's writer writes the brief.
    static func pairingWire(_ out: URL) throws -> (LocalLayer, LocalWire) {
        let transport: LocalWire.Transport = { request in
            let sent = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let body: Data
            if request.url?.path == "/v1/systemone" {
                body = sent.contains("The site holds:")
                    ? Data(#"{"model":"clef-oQ4e","answers":{"d01":{"type":"choice","choice":"h01","confidence":0.9,"probabilities":{"h01":0.9,"none":0.1}}}}"#.utf8)
                    : Data(#"{"model":"clef-oQ4e","answers":{"standing":{"type":"choice","choice":"ready","confidence":0.95,"probabilities":{"notYet":0.02,"done":0.01,"ready":0.95,"askingForMore":0.02}},"overAsks":{"type":"noul","noul":0.01},"toAgent":{"type":"noul","noul":0.01},"signIn":{"type":"noul","noul":0.01},"orderMatches":{"type":"noul","noul":0.95}}}"#.utf8)
            } else {
                let json = #"{\"text\":\"Find a plain white t-shirt in size M, add it to the cart, and go to checkout.\",\"kept\":[\"plain white t-shirt\",\"size M\"],\"dropped\":[\"Tomasz\"],\"count\":1}"#
                body = Data("data: {\"id\":\"1\",\"model\":\"m\",\"choices\":[{\"delta\":{\"content\":\"\(json)\"}}]}\n\ndata: [DONE]\n\n".utf8)
            }
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let models = OMLXModels()
        let wire = try LocalWire(endpoint: models.endpoint, log: out.appending(path: "local.jsonl"), transport: transport)
        return (LocalLayer(mode: .omlx, briefs: OMLXBriefWriter(models: models, key: "k", wire: wire), judge: OMLXJudge(models: models, key: "k", wire: wire), wire: wire), wire)
    }

    @Test("Row 14 counts the offered check's pairing and the rule's at the signal, each from its own report; without one component's report it fails, naming the counts")
    func rowFourteenCountsEachComponent() async throws {
        let out = try folder()
        let (layer, wire) = try Self.pairingWire(out)
        let written = try await RunBrief.write(layer, task: Self.task)
        let judging = try RunJudgment(layer, brief: written.brief, log: out.appending(path: "judgment.jsonl"))
        let pairer = OMLXPairer(models: OMLXModels(), key: "k", wire: wire)
        // On the outline: one group of slots checked, one pairing request.
        let file = try RunOfferedTests.clinic()
        let check = OfferedCheck(decided: [DecidedFact("When", .atLeast, values: [.clock(ClockTime("17:00")!)], source: .ask)], pairer: pairer,
                                 spec: file.site, calendar: file.calendar)
        #expect(try await check.check(RunOfferedTests.slots(["16:00", "17:00"], day: 1, on: file.calendar)) == .one(1))
        // At the signal: the rule pairs the decided count with the held one, one request.
        judging.rule = RunRule(decided: [DecidedFact("Tickets", .equal, [.count(2)], source: .ask)], needed: [0], pairer: pairer)
        let run = report(out)
        let signal = Self.threshold(Commitment(kind: .booking, facts: [Fact("Tickets", .count(2), origin: .chosen)]))
        let decision = await judging.atSignal(run, screen: Still(Self.png()), frames: try frames(out), step: 5, signal: signal, settle: .zero)
        judging.close()
        #expect(decision == .goOn, "\(run.report)")
        #expect(check.asked == 1 && judging.ruleRequests == 1)
        // The brief, the check's pairing, the judgment, the rule's pairing.
        #expect(wire.records.count == 4)
        let boundary = judging.boundary(offered: check.asked)
        #expect(boundary.wire?.made == 4)
        #expect(Checks.localBoundary(boundary, handoff: nil).passed, "\(Checks.localBoundary(boundary, handoff: nil).violations)")
        judging.noteWire(run, offered: check.asked)
        #expect(run.report.joined(separator: "\n").contains("1 by Clef, 0 by Inkling, 0 done reasons, the offered check's 1, the rule's 1)"))
        // The control: the offered check's report left out, and row 14 fails naming the gap.
        let dropped = Checks.localBoundary(judging.boundary(), handoff: nil)
        #expect(!dropped.passed && dropped.violations.contains("the wire's log holds 4 sent requests, against the 3 the layer made"), "\(dropped.violations)")
    }

    /// Pairs by label and judges every text pair the same, recording what the site said of each.
    final class Recording: Pairer, @unchecked Sendable {
        var about: [[[String]]] = []
        var name: String { "recording" }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { try await ScriptedPairer().pair(decided, held: held) }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 0.9 } }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)], about: [[String]]) async throws -> [Double] {
            self.about.append(about)
            return pairs.map { _ in 0.9 }
        }
    }

    @Test("The rule through a counted pairer reads what the site says of a held value as through its own, and counts the pairing and the judgment of meaning (track B's review)")
    func countedRuleKeepsAbout() async throws {
        let recording = Recording()
        let counted = CountedPairer(recording)
        let decided = [DecidedFact("Where", .equal, [.party("Fernhollow on the green")], source: .ask)]
        let held = [Fact("Where", .party("Fernhollow Physio"), origin: .chosen)]
        let check = try await RuleCheck.check(decided, needed: [0], held: held, about: [["also called Fernhollow on the green"]], pairer: counted)
        #expect(check.holds && counted.requests == 2)
        // Mutation: without the overload, the protocol's default would drop it, and none is read.
        #expect(recording.about == [[["also called Fernhollow on the green"]]])
    }

    @Test("A component's counted pairer counts a request for each call with something to pair or compare, and none for an empty one")
    func countedPairer() async throws {
        let counted = CountedPairer(ScriptedPairer())
        let decided = [DecidedFact("Tickets", .equal, [.count(2)], source: .ask)]
        let held = [Fact("Tickets", .count(2), origin: .chosen)]
        #expect(try await counted.pair(decided, held: held) == ScriptedPairer().pair(decided, held: held))
        _ = try await counted.pair([], held: held)
        _ = try await counted.same([])
        #expect(counted.requests == 1)
        _ = try await counted.same([(decided: decided[0], held: held[0])])
        #expect(counted.requests == 2 && counted.name == "scripted")
    }
}
