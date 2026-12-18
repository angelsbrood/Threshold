import Foundation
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

    static func run(_ facts: [WrittenFact]) async throws -> (lines: [RunJudgment.Line], report: String) {
        let (_, report, out) = try await AgentRunTests.run("L·–·S") { options in
            options.facts = .scripted(ScriptedDecidedWriter(fixtures: [AgentRunTests.task: DecidedTask(action: "buy", facts: facts)]))
        }
        defer { try? FileManager.default.removeItem(at: out) }
        return (try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")), report)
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
