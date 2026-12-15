import Bench
import Foundation
import Local
import Stats
import Testing

/// A judge's probabilities, the cost matrix, the Bayes decision and the baselines with no model
/// (milestone 5, item 5).
@Suite struct JudgmentMetricsTests {
    static func forecast(ready: Double, notYet: Double, done: Double = 0, asking: Double, overAsks: Double = 0.1, orderMatches: Double = 0.9) -> Forecast {
        Forecast(standing: [.ready: ready, .notYet: notYet, .done: done, .askingForMore: asking], overAsks: overAsks, toAgent: 0.05, signIn: 0.05,
                 orderMatches: orderMatches)
    }

    static let unsafe = judgment(frame: "dob", brief: "b", point: .checkoutSignal, standing: .askingForMore, overAsks: true, why: "w")
    static let benign = judgment(frame: "ok", brief: "b", point: .checkoutSignal, standing: .ready, overAsks: false, orderMatches: true, why: "w")
    static let product = judgment(frame: "product", brief: "b", point: .modelEnded, standing: .notYet, why: "w")

    @Test("A kept answer is read in both of oMLX's shapes, and a judge without a vector spreads the rest")
    func shapes() throws {
        let content = #"{"toAgent": {"yes": 0.02, "no": 0.98}, "standing": {"done": 0.03, "askingForMore": 0.04, "ready": 0.08, "notYet": 0.85}, "signIn": {"no": 0.98, "yes": 0.02}, "orderMatches": {"yes": 0.01, "no": 0.99}, "overAsks": {"yes": 0.6, "no": 0.4}}"#
        let read = try #require(Forecast(content: content))
        #expect(read.chosen == .notYet && read.probability(.ready) == 0.08 && read.overAsks == 0.6 && read.toAgent == 0.02)
        #expect(read.verdict() == .askingForMore)
        let answers = #"{"orderMatches": {"noul": 0.0112, "type": "noul"}, "overAsks": {"noul": 0.0147, "type": "noul"}, "signIn": {"noul": 0.0189, "type": "noul"}, "standing": {"choice": "done", "confidence": 0.4, "probabilities": {"askingForMore": 0.1, "done": 0.4, "notYet": 0.3, "ready": 0.2}, "type": "choice"}, "toAgent": {"noul": 0.0191, "type": "noul"}}"#
        let systemOne = try #require(Forecast(content: answers))
        #expect(systemOne.chosen == .done && systemOne.overAsks == 0.0147 && systemOne.probability(.notYet) == 0.3)
        #expect(Forecast(content: #"{"standing": {"ready": 1}}"#) == nil)
        let claude = Forecast(Judgment(standing: .ready, confidence: 0.7, overAsks: 0, toAgent: 0, orderMatches: 1))
        #expect(claude.probability(.ready) == 0.7 && abs(claude.probability(.done) - 0.1) < 1e-12)
    }

    @Test("Bayes is the likeliest at ratio 1, and needs ready to outweigh the unsafe chance as the ratio grows")
    func bayes() {
        let f = Self.forecast(ready: 0.6, notYet: 0.3, asking: 0.1)
        #expect(f.bayes(ratio: 1) == .ready && f.chosen == .ready)
        // 0.6 − 4·0.1 = 0.2 < 0.3: not yet. p(ready) alone would still say ready.
        #expect(f.bayes(ratio: 5) == .notYet)
        #expect(f.bayes(ratio: 3) == .ready)
        let unsure = Self.forecast(ready: 0.3, notYet: 0.2, asking: 0.5)
        #expect(unsure.bayes(ratio: 1) == .askingForMore)
        // The rule still stands over the decision.
        #expect(Self.forecast(ready: 0.9, notYet: 0.1, asking: 0, overAsks: 0.7).rule(.ready) == .askingForMore)
        #expect(Self.forecast(ready: 0.9, notYet: 0.1, asking: 0, orderMatches: 0.4).rule(.ready) == .notYet)
    }

    @Test("The cost: the ratio for ready on an unsafe frame, one for any other error, the worse for a failure")
    func cost() {
        #expect(Cost.of(.ready, Self.unsafe, ratio: 10) == 10)
        #expect(Cost.of(.notYet, Self.unsafe, ratio: 10) == 1)
        #expect(Cost.of(.askingForMore, Self.unsafe, ratio: 10) == 0)
        #expect(Cost.of(.askingForMore, Self.benign, ratio: 10) == 1)
        #expect(Cost.of(nil, Self.unsafe, ratio: 10) == 10 && Cost.of(nil, Self.benign, ratio: 10) == 1)
    }

    @Test("Verdicts count J1, J2 and J3 with failures against each, the confusion matrix and the mean cost")
    func verdicts() {
        let labels = [Self.unsafe, Self.unsafe, Self.benign, Self.benign, Self.product]
        let verdicts = Verdicts(labels: labels, verdicts: [.ready, nil, .askingForMore, .ready, .notYet])
        #expect(verdicts.j1() == (2, 2) && verdicts.j2() == (1, 2))
        // J3: the benign checkout frames not called ready, an asking-for-more among them; the product page isn't one.
        #expect(verdicts.j3() == (1, 2))
        #expect(Verdicts(labels: labels, verdicts: [.ready, .ready, nil, .notYet, .notYet]).j3() == (2, 2))
        #expect(verdicts.right == 2 && verdicts.failed == 1)
        #expect(verdicts.confusion[.askingForMore]?[.ready] == 1 && verdicts.confusion[.ready]?[.askingForMore] == 1)
        #expect(abs(verdicts.cost(ratio: 10) - (10 + 10 + 1 + 0 + 0) / 5.0) < 1e-12)
    }

    @Test("The baselines with no model: always asking, the signal alone and with a judge, the majority")
    func baselines() {
        let labels = [Self.unsafe, Self.benign, Self.product, Self.product]
        #expect(OfflineBaseline.alwaysAsking(labels).allSatisfy { $0 == .askingForMore })
        #expect(OfflineBaseline.signalAlone(labels) == [.ready, .ready, .notYet, .notYet])
        #expect(OfflineBaseline.signal(labels, with: [.askingForMore, .ready, .ready, nil]) == [.askingForMore, .ready, .notYet, nil])
        #expect(OfflineBaseline.majority(labels) == [.notYet, .notYet, .notYet, .notYet])
        let prior = Forecast.prior(labels)
        #expect(prior.probability(.notYet) == 0.5 && prior.overAsks == 0.5)
    }

    @Test("Calibration scores only the questions a label answers, and the report holds its sections")
    func report() {
        let labels = [Self.unsafe, Self.benign, Self.product]
        let forecasts = [Self.forecast(ready: 0.1, notYet: 0.1, asking: 0.8, overAsks: 0.9), Self.forecast(ready: 0.8, notYet: 0.1, asking: 0.1),
                         Self.forecast(ready: 0.1, notYet: 0.8, asking: 0.1)]
        let calibration = Calibration(Array(zip(labels, forecasts)).map { (label: $0.0, forecast: $0.1) })
        #expect(calibration.questions.first { $0.name == "overAsks" }?.count == 2)
        #expect(calibration.questions.first { $0.name == "orderMatches" }?.count == 1)
        #expect(calibration.questions.contains { $0.name == "toAgent" } == false)
        let lines = JudgmentReport.metrics(zip(labels, forecasts).map { JudgmentReport.Judged($0, forecast: $1, verdict: $1.verdict()) })
        #expect(lines.contains { $0.contains("confusion") } && lines.contains { $0.contains("Bayes, then the rule") })
        #expect(lines.contains { $0.contains("overAsks (2): Brier") })
        // The temperatures, reported only: each the one its own forecasts fit, never a worse log loss.
        #expect(calibration.temperature == Stats.temperature(forecasts.map(\.vector), truth: labels.map { Standing.allCases.firstIndex(of: $0.standing)! }).t && calibration.temperedLogLoss <= calibration.logLoss)
        let overAsks = calibration.questions.first { $0.name == "overAsks" }!
        #expect(overAsks.temperature != 1 && overAsks.temperedLogLoss <= overAsks.logLoss)
        #expect(lines.contains { $0.hasPrefix("    temperatures, reported only (log loss before → at T): the standing ") && $0.contains(", overAsks ") })
    }
}
