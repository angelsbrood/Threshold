import Providers
import Testing

// Milestone 7, A1: seats, engines, arrangements and the boundary check. Each rule's case is one
// that no other rule refuses, so taking the rule out fails its test.
@Suite("Seats and the boundary check")
struct SeatsTests {
    let layer = Engine.local("clef-oQ4e+Inkling-2-Mini-oQ4e-mtp")

    func arrangement(_ text: String) throws -> Arrangement {
        try Arrangement.parse(text, layer: layer)
    }

    func rules(_ text: String) throws -> [Boundary.Rule] {
        Boundary.refusals(try arrangement(text)).map(\.rule)
    }

    @Test("Inside or outside comes from the engine: local models and PCC inside; Claude, OpenAI and the stand-in outside")
    func sides() {
        #expect(Engine.local(Engine.inkling).isInside && Engine.local(Engine.qwen4).isInside && Engine.localStandIns.isInside && Engine.pcc.isInside)
        #expect(!Engine.claude.isInside && !Engine.openai.isInside && !Engine.scripted.isInside)
    }

    @Test("Claude in orchestration is refused by its own rule, beside the outside-reads-context rule")
    func claudeOrchestrates() throws {
        let found = try rules("C·–·S")
        #expect(found.contains(.claudeOrchestrates))
        #expect(found.contains(.outsideReadsContext))
        #expect(!found.contains(.outsideSeesDrawReader))
        #expect(throws: Boundary.Refused.self) { try Boundary.check(try arrangement("C·–·C")) }
    }

    @Test("An outside engine in a seat that reads context is refused, and only by that rule", arguments: ["O·–·C", "S·–·I", "L·S+draw·Q", "L·C+draw·I"])
    func outsideReadsContext(_ text: String) throws {
        let found = try rules(text)
        #expect(found == [.outsideReadsContext], "\(text): \(found)")
    }

    @Test("An outside seat that sees an inside draw-reading seat's words is refused, and only by that rule", arguments: ["L·I+draw·C", "L·Q+draw·S", "L·K+draw·O"])
    func outsideSeesDrawReader(_ text: String) throws {
        let refusals = Boundary.refusals(try arrangement(text))
        #expect(refusals.map(\.rule) == [.outsideSeesDrawReader], "\(text): \(refusals)")
        #expect(refusals.first?.seat == .execution)
    }

    @Test("The arrangements the plan names keep the boundary: today's, the ten without PCC, PCC's, and an inside planner reading the draw for an inside executor", arguments: [
        "L·–·C", "L·–·S", "–·–·C", "–·–·S",
        "L·K·C", "L·I·C", "L·C·I", "L·C·Q", "L·–·I", "L·–·Q", "L·K·I", "L·K·Q", "L·I·Q",
        "P·–·C", "L·P·C", "L·–·P", "L·I+draw·Q", "L·K+draw·I",
    ])
    func kept(_ text: String) throws {
        #expect(throws: Never.self) { try Boundary.check(try arrangement(text)) }
    }

    @Test("Arrangements read as written and print as read; the seats' letters and none")
    func parsing() throws {
        let today = try arrangement("L·–·C")
        #expect(today == Arrangement(orchestration: layer, execution: .claude))
        #expect(today.description == "L·–·C")
        #expect(try arrangement("L.K.I") == Arrangement(orchestration: layer, planning: .local(Engine.clef), execution: .local(Engine.inkling)))
        #expect(try arrangement("L/-/Q").description == "L·–·Q")
        let drawn = try arrangement("L·I+draw·Q")
        #expect(drawn.plannerReadsDraw && drawn.readsContext(.planning) && !drawn.readsContext(.execution) && drawn.description == "L·I+draw·Q")
        #expect(try arrangement("–·–·S").orchestration == nil)
        #expect(throws: ArrangementError.self) { try arrangement("L·C") }
        #expect(throws: ArrangementError.self) { try arrangement("L·X·C") }
        #expect(throws: ArrangementError.self) { try arrangement("L·–·–") }
        #expect(throws: ArrangementError.self) { try arrangement("L·–+draw·C") }
        // L is the local layer in orchestration only.
        #expect(throws: ArrangementError.self) { try arrangement("L·L·C") }
    }

    @Test("Who sees whose words: the executor sees the planner's, the planner the executor's frames, and nobody counts the brief")
    func sight() throws {
        let planned = try arrangement("L·K·C")
        #expect(planned.sees(.execution) == [.planning] && planned.sees(.planning) == [.execution] && planned.sees(.orchestration).isEmpty)
        #expect(try arrangement("L·–·C").sees(.execution).isEmpty)
    }
}
