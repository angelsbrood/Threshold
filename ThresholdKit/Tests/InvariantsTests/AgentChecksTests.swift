import Foundation
@testable import Invariants
@testable import Providers
import Testing

/// Milestone 7, A2: rows 17 and 18, and invariant 2 for every agent.
struct AgentChecksTests {
    static func record(_ step: Int, at time: Date) -> RequestLog.Record {
        RequestLog.Record(provider: "p", step: step, time: time, bytes: 10, sha256: "x", frames: [], carriesBrief: true)
    }

    @Test("Row 17: every edge screened with the whole screen, its control caught, nothing stopped")
    func edgesOut() {
        let brief = Edge(from: "orchestration", to: "the executor", kind: .brief, crossings: 7, stopped: 0, armed: 3, controlCaught: true)
        let words = Edge(from: "the planner", to: "the executor", kind: .words, crossings: 1, stopped: 0, armed: 3, controlCaught: true)
        let clean = Checks.edgesOut([brief, words], armed: 3)
        #expect(clean.passed && clean.invariant == .edgesCarryReducedContent && clean.invariant.rawValue == 17)
        #expect(clean.checked == "every edge out of the trust domain (orchestration → the executor (brief) 7, the planner → the executor (words) 1) carried only reduced content: each screen, armed with 3 details and names, stopped nothing, and its control caught a planted one")
        // A stop counts against the row: unreduced content reached an edge.
        var stopped = words
        stopped.stopped = 1
        #expect(Checks.edgesOut([brief, stopped], armed: 3).violations == ["the screen on the planner → the executor (words) stopped 1 of 2"])
        // An edge armed with less than the whole screen, or whose control missed, fails it.
        var short = brief
        short.armed = 2
        #expect(Checks.edgesOut([short], armed: 3).violations == ["the screen on orchestration → the executor (brief) held 2 of the 3 details and names"])
        var blind = words
        blind.controlCaught = false
        #expect(Checks.edgesOut([blind], armed: 3).violations == ["the control failed on the planner → the executor (words): a planted detail wasn't caught"])
        // With nothing left out, there's nothing to plant.
        let empty = Edge(from: "orchestration", to: "the executor", kind: .brief, crossings: 2, stopped: 0, armed: 0, controlCaught: nil)
        #expect(Checks.edgesOut([empty], armed: 0).passed)
        #expect(Checks.edgesOut([], armed: 3).checked == "no edge left the trust domain")
    }

    @Test("Row 18: no request before the seal held a left-out detail; a planted search is caught")
    func pagesSawNothingLeftOut() {
        let pages = [(seq: 1, text: "/products/white-tshirt\n"), (seq: 2, text: "/cart\nproduct=white-tshirt&size=M")]
        let clean = Checks.pagesSawNothingLeftOut(pages, screen: ["Leeds.", "Ingrid"])
        #expect(clean.passed && clean.invariant.rawValue == 18)
        #expect(clean.checked == "none of the 2 requests the browser sent before the seal held any of the 2 details and names the brief left out")
        let planted = Checks.pagesSawNothingLeftOut(pages + [(seq: 3, text: "/search?q=ingrid's gift\n")], screen: ["Leeds.", "Ingrid"])
        #expect(planted.violations == ["request 3 held a detail the brief left out"], "the violation names the request, never the detail")
        // Whole words, ignoring case: a product that holds the letters isn't the detail.
        #expect(Checks.pagesSawNothingLeftOut([(seq: 4, text: "/search?q=leedsville")], screen: ["Leeds"]).passed)
    }

    @Test("Invariant 2 for every agent: one left open at the signal is caught, and one asked after its seal")
    func everyAgentSealed() {
        let seal = Date(timeIntervalSince1970: 1_000)
        let before = Self.record(1, at: seal.addingTimeInterval(-5))
        let executor = (name: "the executor (scripted)", requests: [before, Self.record(2, at: seal.addingTimeInterval(-1))], sealedAt: Optional(seal))
        let planner = (name: "the planner (scripted)", requests: [before], sealedAt: Optional(seal))
        let clean = Checks.everyAgentSealed([executor, planner], stoppedAt: nil, stop: "")
        #expect(clean.passed && clean.invariant == .nothingAfterTheHandoff)
        #expect(clean.checked == "every agent (the executor (scripted), the planner (scripted)) was sealed at the signal, and all 3 requests went before its seal")
        // The mutation: only the executor sealed.
        let open = (name: planner.name, requests: planner.requests, sealedAt: Date?.none)
        #expect(Checks.everyAgentSealed([executor, open], stoppedAt: nil, stop: "").violations == ["the planner (scripted): the provider was never sealed"])
        let late = (name: planner.name, requests: [Self.record(1, at: seal.addingTimeInterval(0.25))], sealedAt: Optional(seal))
        #expect(Checks.everyAgentSealed([executor, late], stoppedAt: nil, stop: "").violations == ["the planner (scripted): step 1's request went 250 ms after the seal"])
        // A run stopped short of the seal holds every agent to the stop.
        #expect(Checks.everyAgentSealed([(executor.name, executor.requests, nil), open], stoppedAt: seal, stop: "the loop reached its step limit").passed)
    }
}
