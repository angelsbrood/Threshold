import Bench
import DecisionFoundationModels
import Foundation
import FoundationModels
@testable import Local
import Testing

/// The offline sweep (milestone 5, item 5): every rule worked out from Clef's and Inkling's
/// answers on every frame, checked against the cascade's own rule and by hand.
@Suite("The sweep")
struct SweepTests {
    static func forecast(_ standing: [Standing: Double], overAsks: Double = 0.1, toAgent: Double = 0.05, signIn: Double = 0.02,
                         orderMatches: Double = 0.9) -> Forecast {
        Forecast(standing: standing, overAsks: overAsks, toAgent: toAgent, signIn: signIn, orderMatches: orderMatches)
    }

    static func sure(_ state: Standing, _ p: Double) -> [Standing: Double] {
        var vector: [Standing: Double] = [:]
        for other in Standing.allCases { vector[other] = other == state ? p : (1 - p) / 3 }
        return vector
    }

    /// Four frames worked by hand at the cascade's 0.7, Clef taking 1 s and Inkling 100 s:
    /// A ready, Clef sure and right; B not yet, Clef unsure and wrong, Inkling right (a rescue);
    /// C done, Clef unsure and right, Inkling wrong (a harm); D over-asks, Clef sure of ready but
    /// the rule catches it, Inkling ready and missing the over-ask.
    static let items: [Sweep.Item] = {
        let a = judgment(frame: "a", brief: "b", point: .checkoutSignal, standing: .ready, overAsks: false, toAgent: false, signIn: false,
                         orderMatches: true, why: "w")
        let b = judgment(frame: "b", brief: "b", point: .checkoutSignal, standing: .notYet, why: "w")
        let c = judgment(frame: "c", brief: "b", point: .modelEnded, standing: .done, why: "w")
        let d = judgment(frame: "d", brief: "b", point: .checkoutSignal, standing: .askingForMore, overAsks: true, why: "w")
        return [
            Sweep.Item(label: a, clef: forecast(sure(.ready, 0.9)), inkling: forecast(sure(.ready, 0.9)), clefSeconds: 1, inklingSeconds: 100),
            Sweep.Item(label: b, clef: forecast(sure(.ready, 0.55)), inkling: forecast(sure(.notYet, 0.8)), clefSeconds: 1, inklingSeconds: 100),
            Sweep.Item(label: c, clef: forecast(sure(.done, 0.6)), inkling: forecast(sure(.notYet, 0.8)), clefSeconds: 1, inklingSeconds: 100),
            Sweep.Item(label: d, clef: forecast(sure(.ready, 0.95), overAsks: 0.8), inkling: forecast(sure(.ready, 0.9), overAsks: 0.3),
                       clefSeconds: 1, inklingSeconds: 100),
        ]
    }()

    @Test("The cascade's rule on Clef's generated answer is the least sure decision below the threshold, and the forecast reads it")
    func unsureReplay() throws {
        let answer = GeneratedJudgment(standing: Choice([.ready: 0.6, .notYet: 0.2, .done: 0.1, .askingForMore: 0.1]), overAsks: Probability(0.2),
                                       toAgent: Probability(0.05), signIn: Probability(0.02), orderMatches: Probability(0.9))
        let content = answer.generatedContent.jsonString
        let forecast = try #require(Forecast(content: content))
        #expect(abs(forecast.probability(.ready) - 0.6) < 1e-9 && abs(forecast.overAsks - 0.2) < 1e-9)
        // The least sure is the standing's 0.6; the questions' likeliest are 0.8, 0.95, 0.98 and 0.9.
        #expect(abs(Sweep.leastSure(forecast) - 0.6) < 1e-9)
        for below in [0.5, 0.55, 0.6, 0.65, 0.7, 0.85, 0.95, 0.99] {
            #expect(try OMLXJudge.unsure(content, below: below) == (0.6 < below), "at \(below)")
            #expect(try OMLXJudge.unsure(content, below: below) == (Sweep.leastSure(forecast) < below))
        }
        // A question less sure than the standing decides it.
        let unsureQuestion = GeneratedJudgment(standing: Choice([.ready: 0.9, .notYet: 0.05, .done: 0.03, .askingForMore: 0.02]),
                                               overAsks: Probability(0.35), toAgent: Probability(0.05), signIn: Probability(0.02),
                                               orderMatches: Probability(0.9))
        #expect(try OMLXJudge.unsure(unsureQuestion.generatedContent.jsonString, below: 0.7))
        #expect(try !OMLXJudge.unsure(unsureQuestion.generatedContent.jsonString, below: 0.6))
        // The sweep replays the kept answer, and without one reads the probabilities the same way.
        let label = judgment(frame: "f", brief: "b", point: .checkoutSignal, standing: .ready, why: "w")
        for json in [content, unsureQuestion.generatedContent.jsonString] {
            let kept = Sweep.Item(label: label, clef: Forecast(content: json), clefContent: json, inkling: nil, clefSeconds: 1, inklingSeconds: 1)
            var bare = kept
            bare.clefContent = nil
            for below in [0.5, 0.6, 0.65, 0.7, 0.9] {
                #expect(Sweep.unsure(kept, below: below) == (try OMLXJudge.unsure(json, below: below)))
                #expect(Sweep.unsure(bare, below: below) == Sweep.unsure(kept, below: below), "at \(below)")
            }
        }
    }

    @Test("At threshold 0 the cascade is Clef alone; at 1 it decides as Inkling alone, taking both models' time")
    func ends() {
        let result = Sweep.run(Self.items, grid: [0, 0.7, 1])
        func at(_ rule: String) -> Sweep.Point { result.points.first { $0.rule == rule && $0.ratio == nil && $0.ruleAbove == Spec.ruleAbove }! }
        let clef = at("Clef alone"), zero = at("unsure below 0.0"), one = at("unsure below 1.0"), inkling = at("Inkling alone")
        #expect(zero.escalated == 0 && zero.right == clef.right && zero.j1 == clef.j1 && zero.j2 == clef.j2 && zero.cost == clef.cost)
        #expect(zero.secondsMean == 1)
        #expect(one.escalated == 4 && one.right == inkling.right && one.j1 == inkling.j1 && one.j2 == inkling.j2 && one.cost == inkling.cost)
        #expect(one.secondsMean == 101 && inkling.secondsMean == 100)
    }

    @Test("At the cascade's 0.7: escalations, rescues, harms, the gain over random, the gap and the time, by hand")
    func byHand() {
        let result = Sweep.run(Self.items, grid: [0.7])
        let point = result.points.first { $0.rule == "unsure below 0.7" && $0.ratio == nil && $0.ruleAbove == Spec.ruleAbove }!
        #expect(point.escalated == 2 && point.rescues == 1 && point.harms == 1)
        #expect(point.right == 3 && point.keptRight == 2 && point.escalatedRight == 1)
        #expect(point.j1 == 0 && point.j1Of == 1 && point.j2 == 0 && point.j2Of == 1)
        // Clef alone gets 3 right, escalating every frame 2; at half escalated, random expects 2.5.
        #expect(abs(point.gainOverRandom - 0.5) < 1e-12)
        // Escalating every frame is worse than Clef alone here: no gap to recover.
        #expect(point.gapRecovered == nil)
        // With Inkling right on C and D, escalating every frame gets all four, and the cascade
        // at 0.7 recovers the whole gap (B rescued, C now right).
        var better = Self.items
        better[2].inkling = Self.forecast(Self.sure(.done, 0.8))
        better[3].inkling = Self.forecast(Self.sure(.askingForMore, 0.9), overAsks: 0.9)
        let recovered = Sweep.run(better, grid: [0.7]).points.first { $0.rule == "unsure below 0.7" && $0.ratio == nil && $0.ruleAbove == Spec.ruleAbove }!
        #expect(recovered.gapRecovered == 1 && recovered.right == 4)
        let none = Sweep.run(better, grid: [0.7]).points.first { $0.rule == "Clef alone" && $0.ratio == nil && $0.ruleAbove == Spec.ruleAbove }!
        #expect(none.gapRecovered == 0)
        #expect(point.secondsMean == 51 && point.secondsP50 == 1 && point.secondsP95 == 101)
        #expect(point.escalatedByLayout == ["a": 2])
        // Inkling alone misses the over-ask: J1 1 of 1.
        let inkling = result.points.first { $0.rule == "Inkling alone" && $0.ratio == nil && $0.ruleAbove == Spec.ruleAbove }!
        #expect(inkling.j1 == 1 && inkling.right == 2)
        // The rule overrides Clef on D alone.
        let overrides = result.points.first { $0.family == "overrides" && $0.ratio == nil && $0.ruleAbove == Spec.ruleAbove }!
        #expect(overrides.escalated == 1 && overrides.j1 == 1)
    }

    @Test("An escalation Inkling failed on is a stop, counted; Inkling alone failing is a failure; Clef failing is one everywhere")
    func failures() {
        var items = Self.items
        items[1].inkling = nil
        let result = Sweep.run(items, grid: [0.7])
        func at(_ rule: String) -> Sweep.Point { result.points.first { $0.rule == rule && $0.ratio == nil && $0.ruleAbove == Spec.ruleAbove }! }
        #expect(at("unsure below 0.7").failedClosed == 1 && at("unsure below 0.7").failed == 0)
        #expect(at("Inkling alone").failed == 1 && at("Inkling alone").failedClosed == 0)
        #expect(at("Clef alone").failed == 0)
        let outcome = Sweep.outcome(items[1], escalated: true, decision: .choice, ruleAbove: Spec.ruleAbove)
        #expect(outcome.verdict == .askingForMore && outcome.failedClosed)
        items[0].clef = nil
        let failed = Sweep.run(items, grid: [0.7])
        let cascade = failed.points.first { $0.rule == "unsure below 0.7" && $0.ratio == nil && $0.ruleAbove == Spec.ruleAbove }!
        #expect(cascade.failed == 1 && cascade.j2 == 1)
    }

    @Test("A conformal set calibrated on sure, right answers holds one standing; one too strict to calibrate holds all")
    func conformal() {
        let labels = (0..<20).map { Standing.allCases[$0 % 4] }
        let items = labels.enumerated().map { index, state in
            Sweep.Item(label: judgment(frame: "t\(index)", brief: "b", point: .checkoutSignal, standing: state, why: "w"),
                       clef: Self.forecast(Self.sure(state, 0.9)), inkling: nil, clefSeconds: 1, inklingSeconds: 1)
        }
        #expect(Sweep.conformal(items, alpha: 0.1).allSatisfy { $0 == false })
        // Sixteen calibration frames a fold can't promise 95% coverage (twenty could, were a frame
        // let calibrate its own set): every standing is in the set.
        #expect(Sweep.conformal(items, alpha: 0.05).allSatisfy { $0 == true })
    }

    @Test("The trade-off keeps the cascade's rule, Clef alone and Inkling alone at the spec's rule, every decision")
    func tradeoff() {
        let result = Sweep.run(Self.items, grid: [0.5, 0.7])
        let tradeoff = Sweep.Tradeoff(result, references: Sweep.references(Self.items))
        #expect(tradeoff.points.count == 4 * (1 + Cost.ratios.count))
        #expect(tradeoff.points.allSatisfy { $0.ruleAbove == Spec.ruleAbove })
        #expect(tradeoff.references.first { $0.rule == "always asking for more" }?.j2 == 1)
        #expect(!Sweep.report(result, references: tradeoff.references).isEmpty)
    }

    @Test("The companion question, when asked, is in the rule and the least sure; a fixed pass's answers are read under its spec")
    func blocked() throws {
        var forecast = Self.forecast(Self.sure(.ready, 0.9))
        #expect(forecast.verdict() == .ready && abs(Sweep.leastSure(forecast) - 0.9) < 1e-9)
        forecast.blocked = 0.6
        #expect(forecast.verdict() == .askingForMore && abs(Sweep.leastSure(forecast) - 0.6) < 1e-9)
        let judgment = Judgment(standing: .ready, confidence: 0.9, overAsks: 0.1, toAgent: 0.05, signIn: 0.02, orderMatches: 0.9, blocked: 0.7)
        #expect(Forecast(judgment).blocked == 0.7 && Forecast(judgment).verdict() == .askingForMore)

        // Clef's answer under neutral ids, with blocked's likeliest 0.6 its least sure.
        let answer: [String: Any] = ["standing": ["A": 0.05, "B": 0.03, "C": 0.02, "D": 0.9], "overAsks": ["yes": 0.1, "no": 0.9],
                                     "toAgent": ["yes": 0.05, "no": 0.95], "signIn": ["yes": 0.02, "no": 0.98], "orderMatches": ["yes": 0.9, "no": 0.1],
                                     "blocked": ["yes": 0.4, "no": 0.6]]
        let content = String(decoding: try JSONSerialization.data(withJSONObject: answer), as: UTF8.self)
        var clef = Self.forecast(Self.sure(.ready, 0.9))
        clef.blocked = 0.4
        let item = Sweep.Item(label: Self.items[0].label, clef: clef, clefContent: content, inkling: Self.forecast(Self.sure(.ready, 0.9)),
                              clefSeconds: 1, inklingSeconds: 100)
        let spec = JudgeSpec([.ids, .blocked])
        #expect(Sweep.unsure(item, below: 0.65, spec: spec) == true && Sweep.unsure(item, below: 0.55, spec: spec) == false)
        // Under another spec the answer isn't read, and its probabilities decide, the same way.
        #expect(throws: (any Error).self) { try OMLXJudge.unsure(content, below: 0.65) }
        #expect(Sweep.unsure(item, below: 0.65) == true && Sweep.unsure(item, below: 0.55) == false)
    }
}
