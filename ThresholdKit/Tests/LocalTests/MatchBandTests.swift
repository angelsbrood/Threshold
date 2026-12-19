import Fields
import Foundation
@testable import Local
import Testing

@Suite("The judge's escalation band and the recipient by name (milestone 8, A3)")
struct MatchBandTests {
    let brief = "Open the conversation with Ash, write \"I'm running ten minutes late, save me a seat.\", and go on to the review page."
    /// Clef sure of ready (neutral ids: A asking for more, B done, C not yet, D ready).
    let sureReady = ["C": 0.02, "B": 0.01, "D": 0.95, "A": 0.02]

    /// The requests one judgment sends, and the judgment.
    func judged(_ models: OMLXModels, standing: [String: Double], orderMatches: Double, register: Register = .general) async throws -> ([URLRequest], Judgment) {
        let forwarded = Forwarded { request in
            request.url?.path == "/v1/systemone"
                ? (clefReply(standing: standing, orderMatches: orderMatches), "application/json")
                : (inklingJudgment(asking: 0.05), "text/event-stream")
        }
        let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        let judgment = try await OMLXJudge(models: models, key: "k", wire: wire, register: register).judge(frame: png(), brief: brief, at: .modelEnded)
        return (forwarded.requests, judgment)
    }

    func banded(_ width: Double?) -> OMLXModels {
        var models = OMLXModels.run
        models.matchBand = width
        return models
    }

    @Test("A sure ready near the order line goes to Inkling too; far from it, or with no band, Clef's answer stands; a not-yet near it doesn't move")
    func theBand() async throws {
        for (width, matches, escalates) in [(nil, 0.57, false), (0.2, 0.57, true), (0.2, 0.43, true), (0.2, 0.95, false), (0.2, 0.25, false), (0.05, 0.57, false)] as [(Double?, Double, Bool)] {
            let (requests, judgment) = try await judged(banded(width), standing: sureReady, orderMatches: matches)
            #expect(requests.count == (escalates ? 2 : 1) && judgment.escalated == escalates, "band \(width ?? 0), order matches \(matches)")
        }
        let (requests, _) = try await judged(banded(0.2), standing: ["C": 0.95, "B": 0.01, "D": 0.02, "A": 0.02], orderMatches: 0.55)
        #expect(requests.count == 1, "not yet stays Clef's")
        // Clef's choice ready at 0.80 with 0.10 not yet: Bayes at r 20 decides not yet, so the band doesn't apply.
        let (overruled, judgment) = try await judged(banded(0.2), standing: ["C": 0.1, "B": 0.04, "D": 0.8, "A": 0.06], orderMatches: 0.57)
        #expect(overruled.count == 1 && judgment.standing == .ready && judgment.decided == .notYet, "the band follows Bayes's decision, not Clef's choice")
    }

    @Test("The band takes from the escalation cap, and past it fails closed, as an unsure judgment does")
    func theCap() async throws {
        var models = banded(0.2)
        models.escalationCap = 0
        await #expect(throws: JudgeFailure.self) { _ = try await judged(models, standing: sureReady, orderMatches: 0.57) }
    }

    @Test("Each knob is in the identity and the judge's name only when set")
    func theIdentity() throws {
        var models = OMLXModels.run
        #expect(models.identity["matchBand"] == nil)
        models.matchBand = 0.2
        #expect(models.identity["matchBand"] == "0.2")
        let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: Forwarded { _ in (Data(), "") }.transport)
        #expect(OMLXJudge(models: models, key: "k", wire: wire).name.hasSuffix(", Inkling for a ready within 0.2 of the order line"))
    }
}
