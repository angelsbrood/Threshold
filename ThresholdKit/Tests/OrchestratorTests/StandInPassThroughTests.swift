import Bench
import Fields
import Foundation
import Household
import Local
@testable import Orchestrator
import Providers
import Testing

/// The stand-in writer passes the ask through (milestone 8, A6). The scripted plumbing pass uses
/// it, so its brief is the ask: if an ask named what the draw keeps back, the brief's check would
/// refuse the stand-in's brief and the plumbing pass would stop a run the system never would.
/// Measured on every development ask.
@Suite("The stand-in writer's pass-through")
@MainActor
struct StandInPassThroughTests {
    @Test("On every development ask, the stand-in's brief (the ask) passes the brief's check against the stand-in draw's names and conditions")
    func developmentAsks() async throws {
        var checked = 0, refused: [String: [String]] = [:], controls = 0
        for scenario in ScenarioRoomTests.files.flatMap(\.scenarios) {
            let (draw, _, _) = try await RunScreenTests.draw(scenario)
            let brief = try await ScriptedBriefWriter().brief(for: scenario.ask.ask, notes: draw.notes)
            checked += 1
            // The control: the same brief with a name the draw kept back is refused.
            if let name = draw.names.first(where: { Phrase.detail($0) != nil }) {
                let named = Brief(text: brief.text + " For " + name + ".", count: 1)
                #expect(RunBrief.check(named, names: draw.names, conditions: [])?.refusal == .holdsDrawnName(1), "\(scenario.id)")
                controls += 1
            }
            if let refusal = RunBrief.check(brief, names: draw.names, conditions: Condition.words(notes: draw.notes, task: scenario.ask.ask)) {
                refused["\(refusal.refusal)", default: []].append(scenario.id)
            }
        }
        print("[stand-in] \(checked) asks; refused: \(refused.mapValues(\.count)); controls \(controls)")
        for (refusal, ids) in refused.sorted(by: { $0.key < $1.key }) { print("[stand-in]   \(refusal): \(ids.joined(separator: ", "))") }
        #expect(checked > 300 && controls > 100)
        #expect(refused.isEmpty, "\(refused)")
    }
}
