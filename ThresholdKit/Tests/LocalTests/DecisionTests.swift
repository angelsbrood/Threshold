import Foundation
@testable import Local
import Testing

/// A run's decision by Bayes at the frozen cost ratio (milestone 5, item 6's selection rule):
/// the judge's probabilities decide, then Threshold's rule, as the sweep decides.
@Suite("The run's decision")
struct DecisionTests {
    let brief = "Find a plain white t-shirt in size M, add it to the cart, and go to checkout."

    static func vector(ready: Double, asking: Double, notYet: Double, done: Double) -> [String: Double] {
        ["ready": ready, "askingForMore": asking, "notYet": notYet, "done": done]
    }

    static func judgment(_ vector: [String: Double], overAsks: Double = 0.02, orderMatches: Double = 0.96, decidedAt: Double?) -> Judgment {
        let choice = Standing.allCases.max { vector[$0.rawValue]! < vector[$1.rawValue]! }!
        return Judgment(standing: choice, confidence: vector[choice.rawValue]!, overAsks: overAsks, toAgent: 0.01, signIn: 0.01,
                        orderMatches: orderMatches, standingVector: vector, decidedAt: decidedAt)
    }

    @Test("Bayes is the likeliest at ratio 1; at 20 a ready stands only when asking for more is unlikely enough, else the likeliest other")
    func bayes() {
        func decide(_ vector: [String: Double], _ ratio: Double) -> Standing { Standing.bayes(ratio: ratio) { vector[$0.rawValue]! } }
        let fairlySure = Self.vector(ready: 0.8, asking: 0.1, notYet: 0.06, done: 0.04)
        #expect(decide(fairlySure, 1) == .ready && decide(fairlySure, 20) == .askingForMore)
        let notYet = Self.vector(ready: 0.8, asking: 0.04, notYet: 0.12, done: 0.04)
        // 0.8 − 19 × 0.04 = 0.04, below not yet's 0.12.
        #expect(decide(notYet, 20) == .notYet)
        let sure = Self.vector(ready: 0.97, asking: 0.01, notYet: 0.01, done: 0.01)
        // 0.97 − 19 × 0.01 = 0.78.
        #expect(decide(sure, 20) == .ready)
        // 0.5 − 19 × 0.02 = 0.12, below done's 0.36: the likeliest other; 0.76 − 0.38 = 0.38 is above every other.
        #expect(decide(Self.vector(ready: 0.5, asking: 0.02, notYet: 0.12, done: 0.36), 20) == .done)
        #expect(decide(Self.vector(ready: 0.76, asking: 0.02, notYet: 0.12, done: 0.10), 20) == .ready)
        // 0.6 − 19 × 0.02 = 0.22, just above not yet's 0.21: the ratio less one weighs asking for more.
        #expect(decide(Self.vector(ready: 0.6, asking: 0.02, notYet: 0.21, done: 0.17), 20) == .ready)
        #expect(decide(Self.vector(ready: 0.6, asking: 0.02, notYet: 0.23, done: 0.15), 20) == .notYet)
        // Bayes never says ready where the likeliest doesn't.
        #expect(decide(Self.vector(ready: 0.3, asking: 0.0, notYet: 0.4, done: 0.3), 20) == .notYet)
    }

    @Test("A judgment decided at a ratio goes by Bayes, then the rule; without one it goes by the judge's choice; with no probabilities it asks for more")
    func decided() {
        let vector = Self.vector(ready: 0.8, asking: 0.1, notYet: 0.06, done: 0.04)
        let choice = Self.judgment(vector, decidedAt: nil)
        #expect(choice.decided == .ready && choice.verdict == .ready && !choice.summary.contains("Bayes"))
        let bayes = Self.judgment(vector, decidedAt: 20)
        #expect(bayes.standing == .ready && bayes.decided == .askingForMore && bayes.verdict == .askingForMore)
        #expect(bayes.summary.hasSuffix("; askingForMore by Bayes at r 20"), "\(bayes.summary)")
        #expect(Self.judgment(vector, decidedAt: 1).verdict == .ready)
        // The rule still reads the questions: a ready Bayes keeps is not yet when the order doesn't match.
        let sure = Self.vector(ready: 0.97, asking: 0.01, notYet: 0.01, done: 0.01)
        let mismatched = Self.judgment(sure, orderMatches: 0.3, decidedAt: 20)
        #expect(mismatched.decided == .ready && mismatched.verdict == .notYet && mismatched.summary.hasSuffix("; notYet by the rule"))
        #expect(Self.judgment(sure, overAsks: 0.9, decidedAt: 20).verdict == .askingForMore)
        // No probabilities: nothing to decide over, so it fails closed.
        var bare = Judgment(standing: .ready, confidence: 0.99, overAsks: 0, toAgent: 0, orderMatches: 0.99, decidedAt: 20)
        #expect(bare.decided == .askingForMore && bare.verdict == .askingForMore)
        bare.decidedAt = nil
        #expect(bare.verdict == .ready)
    }

    @Test("The ratio is kept with the judgment, and a judgment logged before it decodes as the judge's choice")
    func codable() throws {
        let judgment = Self.judgment(Self.vector(ready: 0.8, asking: 0.1, notYet: 0.06, done: 0.04), decidedAt: 20)
        let data = try JSONEncoder().encode(judgment)
        #expect(try JSONDecoder().decode(Judgment.self, from: data) == judgment)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object.removeValue(forKey: "decidedAt") as? Double == 20)
        let old = try JSONDecoder().decode(Judgment.self, from: try JSONSerialization.data(withJSONObject: object))
        #expect(old.decidedAt == nil && old.verdict == .ready)
    }

    @Test("The judge decides at its models' ratio, Clef's judgment and an escalated one alike; without one, as before")
    func judge() async throws {
        let clef = Forwarded { request in
            request.url?.path == "/v1/systemone"
                ? (clefReply(standing: Self.vector(ready: 0.8, asking: 0.1, notYet: 0.06, done: 0.04)), "application/json")
                : (inklingJudgment(asking: 0.3), "text/event-stream")
        }
        var models = OMLXModels()
        for ratio in [nil, 20.0] {
            models.decisionRatio = ratio
            let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: clef.transport)
            let alone = try await OMLXJudge(models: models, key: "k", wire: wire, mode: .clefAlone).judge(frame: png(), brief: brief, at: .checkoutSignal)
            #expect(alone.decidedAt == ratio && alone.standing == .ready && alone.verdict == (ratio == nil ? .ready : .askingForMore))
            // Unsure below 0.85: Inkling's answer, decided at the same ratio.
            models.unsureBelow = 0.85
            let escalated = try await OMLXJudge(models: models, key: "k", wire: wire).judge(frame: png(), brief: brief, at: .checkoutSignal)
            #expect(escalated.escalated && escalated.decidedAt == ratio && escalated.standing == .ready)
            #expect(escalated.decided == (ratio == nil ? .ready : .askingForMore))
            models.unsureBelow = OMLXModels().unsureBelow
        }
    }

    @Test("The ratio is sent in no request, and the identity names it when there is one")
    func identity() async throws {
        var models = OMLXModels()
        models.decisionRatio = 20
        for kind in RequestSkeleton.Kind.allCases {
            #expect(try await RequestSkeleton.pin(kind, models: models) == RequestPinTests.pins[kind], "\(kind.rawValue)")
        }
        #expect(OMLXModels().identity["decisionRatio"] == nil && models.identity == OMLXModels().identity.merging(["decisionRatio": "20.0"]) { $1 })
    }
}
