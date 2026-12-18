import Foundation
import Link
import Local
@testable import Orchestrator
import Providers
import Testing

/// Milestone 9, B4 (the planner, 2026-12-18): a fact the writer wrote that grounding drops stops the
/// rule at the signal in a run, not only in the rule's own check: the hand-off from the brief to the
/// run's rule, which the eval passes never reach. A scripted run with the stand-ins' facts layer. It
/// runs `Orchestrator.run`, whose scans plant their controls in Threshold's folder, so its name
/// starts with "orchestrator".
@Suite("A fact grounding dropped, in a run (milestone 9, B4)", .serialized)
@MainActor
struct DroppedFactRunTests {
    /// What the shop's page holds for the task, in the task's own words: they ground.
    static let written = [WrittenFact(label: "Item", relation: .equal, type: .text, value: "plain white t-shirt"),
                          WrittenFact(label: "Size", relation: .equal, type: .option, value: "M")]
    /// A limit the task doesn't say: grounding drops it.
    static let unsaid = WrittenFact(label: "Delivery time", relation: .atMost, type: .clock, value: "11:59")

    static func run(_ facts: [WrittenFact]) async throws -> (lines: [RunJudgment.Line], report: String, stop: Footprint.Stop?) {
        let (record, report, out) = try await AgentRunTests.run("L·–·S") { options in
            options.facts = .scripted(ScriptedDecidedWriter(fixtures: [AgentRunTests.task: DecidedTask(action: "buy", facts: facts)]))
        }
        defer { try? FileManager.default.removeItem(at: out) }
        return (try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")), report, record.footprint?.stop)
    }

    @Test("Orchestrator: the stop card names a decided fact only where its held value fails its relation; a needed fact paired with nothing, a dropped fact, or a rule that holds names none (the planner, 2026-12-18, from track C)")
    func orchestratorStopCardNamesOnlyAFailedRelation() async throws {
        #expect(try await Self.run(Self.written).stop == nil, "it holds: nothing stopped")
        // The item in other words: paired with the page's, and the stand-in's judgment says it differs.
        let other = try await Self.run([WrittenFact(label: "Item", relation: .equal, type: .text, value: "white t-shirt"), Self.written[1]])
        #expect(other.lines.compactMap(\.rule).last?.failure == .decided(index: 0, label: "Item", relation: .equal, paired: true))
        #expect(other.stop == Footprint.Stop(label: "Item", relation: .equal))
        // A needed fact the page has no place for: paired with nothing, it stops the run, and the card names nothing.
        let nowhere = try await Self.run(Self.written + [WrittenFact(label: "Colour", relation: .equal, type: .text, value: "white")])
        #expect(nowhere.lines.compactMap(\.rule).last?.failure == .decided(index: 2, label: "Colour", relation: .equal, paired: false))
        #expect(nowhere.stop == nil)
        let dropped = try await Self.run(Self.written + [Self.unsaid])
        #expect(dropped.lines.compactMap(\.rule).last?.failure == .dropped(label: "Delivery time", type: "clock time") && dropped.stop == nil)
    }

    @Test("Orchestrator: the writer's fact grounding drops reaches the rule at the signal, which can't hold, naming its label and type; without it the rule holds")
    func orchestratorStopsTheRuleOnADroppedFact() async throws {
        let plain = try await Self.run(Self.written)
        let held = try #require(plain.lines.compactMap(\.rule).last, "the rule acted at the signal")
        #expect(held.holds, "\(String(describing: held.failure))")
        let dropped = try await Self.run(Self.written + [Self.unsaid])
        let stopped = try #require(dropped.lines.compactMap(\.rule).last, "the rule acted at the signal")
        #expect(stopped.failure == .dropped(label: "Delivery time", type: "clock time"))
        #expect(stopped.pairs.map(\.held) == held.pairs.map(\.held), "the same facts paired the same: the drop alone stops it")
        #expect(dropped.report.contains("1 dropped by grounding (Delivery time (clock time); the rule can't hold)"))
        #expect(dropped.report.contains("grounding dropped a written fact, \"Delivery time\" (clock time)"))
        #expect(!dropped.report.contains("11:59"), "a label and a type, never the value")
    }
}
