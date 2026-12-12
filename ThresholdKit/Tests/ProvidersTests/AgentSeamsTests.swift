import Foundation
@testable import Providers
import Testing

/// Milestone 7, A2: the seams a run's second agent goes through, and row 17's edge screen.
@MainActor
struct AgentSeamsTests {
    static func log(screen: [String] = [], brief: String? = nil) throws -> RequestLog {
        try RequestLog(url: FileManager.default.temporaryDirectory.appending(path: "agents-\(UUID().uuidString).jsonl"),
                       tripwire: ["canary-value-1"], screen: screen, brief: brief)
    }

    @Test("The planner's stand-in records one request, the brief alone, and writes the same plan whatever it says")
    func scriptedPlanner() async throws {
        let brief = "Buy a plain white t-shirt in size M.\n\nThe browser is already open at http://shop.threshold.test/."
        let log = try Self.log(brief: brief)
        let plan = try await ScriptedPlanner().plan(PlanRequest(brief: brief), log: log)
        #expect(plan == ScriptedPlanner.standardPlan)
        #expect(log.records.count == 1 && log.records[0].step == 1 && log.records[0].provider == "scripted")
        #expect(log.records[0].frames.isEmpty && log.records[0].carriesBrief == true && log.records[0].bytes == brief.utf8.count)
        // Its words hold nothing of the brief's.
        #expect(!plan.contains("t-shirt") && !plan.contains("shop.threshold.test"))
    }

    @Test("Any request's record trips as a step's does: the tripwire on its bytes, the screen on its text")
    func generalRecord() throws {
        let log = try Self.log(screen: ["Ingrid"], brief: "the brief")
        #expect(throws: RequestLog.Tripped.self) { try log.record(provider: "p", step: 1, brief: "the brief", text: "fine", frames: [], body: Data("canary-value-1".utf8)) }
        #expect(throws: RequestLog.Tripped.self) { try log.record(provider: "p", step: 1, brief: "the brief", text: "for Ingrid's party", frames: [], body: Data("x".utf8)) }
        let record = try log.record(provider: "p", step: 1, brief: "another", text: "fine", frames: ["abc"], body: Data("x".utf8))
        #expect(record.carriesBrief == false && record.frames == ["abc"])
        #expect(log.trips.map(\.kind) == [.tripwire, .screen] && log.records.count == 1)
    }

    @Test("An edge's screen hands over reduced words, stops a left-out detail, and its control catches a planted one")
    func edgeScreen() throws {
        let screen = EdgeScreen(from: "the planner", to: "the executor", kind: .words, screen: ["Leeds.", "  "])
        #expect(try screen.pass("1. Find the shirt. 2. Stop at the checkout.") == "1. Find the shirt. 2. Stop at the checkout.")
        #expect(throws: EdgeScreen.Stopped(edge: "the planner → the executor")) { try screen.pass("Deliver it to leeds.") }
        // Whole words: a word that holds it isn't it.
        #expect(!screen.wouldStop("Leedsville"))
        let edge = screen.edge
        #expect(edge == Edge(from: "the planner", to: "the executor", kind: .words, crossings: 1, stopped: 1, armed: 1, controlCaught: true))
        #expect(edge.description == "the planner → the executor (words)")
        // With nothing to look for, the control has nothing to catch.
        #expect(EdgeScreen(from: "a", to: "b", kind: .frames, screen: []).edge.controlCaught == nil)
    }
}
