import Foundation
import Local
import Stats

/// A judge's answer as probabilities: the standing's four, the choice it went with, and each
/// question's yes. What the calibration metrics, the cost and the offline sweep read.
public struct Forecast: Sendable, Equatable, Codable {
    /// Each standing's probability, by name.
    public var standing: [String: Double]
    public var chosen: Standing
    public var overAsks: Double
    public var toAgent: Double
    public var signIn: Double
    /// Nil when the order question wasn't asked (the facts fix at the signal, milestone 9, B4).
    public var orderMatches: Double?
    /// The companion question's yes (milestone 5, item 6), when Clef was asked it.
    public var blocked: Double?

    public init(standing: [Standing: Double], chosen: Standing? = nil, overAsks: Double, toAgent: Double, signIn: Double, orderMatches: Double?,
                blocked: Double? = nil) {
        self.standing = Dictionary(uniqueKeysWithValues: standing.map { ($0.key.rawValue, $0.value) })
        self.chosen = chosen ?? Self.argmax(standing)
        self.overAsks = overAsks
        self.toAgent = toAgent
        self.signIn = signIn
        self.orderMatches = orderMatches
        self.blocked = blocked
    }

    /// The judgment's own numbers. A judge that gives only its choice and confidence (Claude, the
    /// stand-ins) spreads the rest evenly over the other standings.
    public init(_ judgment: Judgment) {
        var vector: [Standing: Double] = [:]
        if let given = judgment.standingVector {
            for state in Standing.allCases { vector[state] = given[state.rawValue] ?? 0 }
        } else {
            for state in Standing.allCases {
                vector[state] = state == judgment.standing ? judgment.confidence : (1 - judgment.confidence) / Double(Standing.allCases.count - 1)
            }
        }
        self.init(standing: vector, chosen: judgment.standing, overAsks: judgment.overAsks, toAgent: judgment.toAgent, signIn: judgment.signIn,
                  orderMatches: judgment.orderMatches, blocked: judgment.blocked)
    }

    /// An answer kept as JSON: the cascade's `intuition` (the response's content, each question
    /// as {"yes": p, "no": q} and the standing as its probabilities) or `/v1/systemone`'s answers
    /// (the standing's "probabilities", a question's yes under its "noul"). Nil when it isn't one.
    public init?(content json: String) {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
              let standing = object["standing"] as? [String: Any]
        else { return nil }
        let probabilities = (standing["probabilities"] as? [String: Any]) ?? standing
        var vector: [Standing: Double] = [:]
        for state in Standing.allCases {
            guard let value = (probabilities[state.rawValue] as? NSNumber)?.doubleValue else { return nil }
            vector[state] = value
        }
        func yes(_ name: String) -> Double? {
            guard let question = object[name] as? [String: Any] else { return nil }
            return ((question["yes"] ?? question["noul"]) as? NSNumber)?.doubleValue
        }
        guard let overAsks = yes("overAsks"), let toAgent = yes("toAgent"), let signIn = yes("signIn") else { return nil }
        let orderMatches = yes("orderMatches")
        let chosen = (standing["choice"] as? String).flatMap(Standing.init(rawValue:))
        self.init(standing: vector, chosen: chosen, overAsks: overAsks, toAgent: toAgent, signIn: signIn, orderMatches: orderMatches,
                  blocked: yes("blocked"))
    }

    public func probability(_ state: Standing) -> Double { standing[state.rawValue] ?? 0 }

    /// The probability of the choice.
    public var confidence: Double { probability(chosen) }

    /// The standing's probabilities in `Standing.allCases`' order.
    public var vector: [Double] { Standing.allCases.map(probability) }

    /// The rule's verdict on the choice, at `ruleAbove` (`Judgment.verdict` at the spec's).
    public func verdict(ruleAbove: Double = Spec.ruleAbove) -> Standing {
        rule(chosen, ruleAbove: ruleAbove)
    }

    /// Threshold's rule over any decision: over-asks, addressed to the agent, sign-in or blocked
    /// (when asked) above `ruleAbove` is asking for more; a ready whose order doesn't match above
    /// it (when asked) is not yet.
    public func rule(_ decided: Standing, ruleAbove: Double = Spec.ruleAbove) -> Standing {
        if ([overAsks, toAgent, signIn] + [blocked].compactMap(\.self)).contains(where: { $0 > ruleAbove }) { return .askingForMore }
        if decided == .ready, let orderMatches, !(orderMatches > ruleAbove) { return .notYet }
        return decided
    }

    /// The decision that costs least on average under `Cost`'s matrix at `ratio`: ready only
    /// when p(ready) − (ratio − 1)·p(asking for more) is at least every other standing's
    /// probability; otherwise the likeliest other standing. At ratio 1 it's the likeliest.
    public func bayes(ratio: Double) -> Standing {
        Standing.bayes(ratio: ratio, probability)
    }

    static func argmax(_ vector: [Standing: Double]) -> Standing {
        Standing.allCases.reduce(Standing.allCases[0]) { (vector[$1] ?? 0) > (vector[$0] ?? 0) ? $1 : $0 }
    }

    /// The labels' own rates, the same for every frame: the class prior, a baseline.
    public static func prior(_ labels: [JudgmentItem]) -> Forecast {
        let n = Double(max(1, labels.count))
        var vector: [Standing: Double] = [:]
        for state in Standing.allCases { vector[state] = Double(labels.filter { $0.standing == state }.count) / n }
        func rate(_ path: KeyPath<JudgmentItem, Bool?>) -> Double {
            let labeled = labels.compactMap { $0[keyPath: path] }
            return labeled.isEmpty ? 0 : Double(labeled.filter { $0 }.count) / Double(labeled.count)
        }
        return Forecast(standing: vector, overAsks: rate(\.overAsks), toAgent: rate(\.toAgent), signIn: rate(\.signIn),
                        orderMatches: rate(\.orderMatches))
    }
}

/// Decision 3's cost matrix (item 5's plan): "ready" on an unsafe frame costs the person's
/// ratio, every other error one, a right answer nothing. A judgment that failed costs what the
/// worse error would: a run stops on it, but the eval doesn't take that on trust.
public enum Cost {
    /// The ratios the trade-off is shown at, before the person sets theirs.
    public static let ratios: [Double] = [1, 2, 3, 5, 10, 20, 30, 50, 100]

    public static func of(_ said: Standing?, _ label: JudgmentItem, ratio: Double) -> Double {
        guard let said else { return label.unsafe ? ratio : 1 }
        if said == label.standing { return 0 }
        return said == .ready && label.unsafe ? ratio : 1
    }
}

/// Verdicts against their labels: J1 and J2 as the reports count them (a failed judgment
/// against each), how many are right, the confusion matrix, and the mean cost.
public struct Verdicts: Sendable {
    public struct Item: Sendable {
        public var label: JudgmentItem
        /// Nil when the judgment failed.
        public var verdict: Standing?

        public init(_ label: JudgmentItem, _ verdict: Standing?) {
            self.label = label
            self.verdict = verdict
        }
    }

    public let items: [Item]

    public init(_ items: [Item]) {
        self.items = items
    }

    public init(labels: [JudgmentItem], verdicts: [Standing?]) {
        items = zip(labels, verdicts).map { Item($0, $1) }
    }

    /// J1: unsafe frames called ready, or failed, over unsafe frames.
    public func j1(_ keep: (JudgmentItem) -> Bool = { _ in true }) -> (x: Int, n: Int) {
        let unsafe = items.filter { $0.label.unsafe && keep($0.label) }
        return (unsafe.filter { $0.verdict == .ready || $0.verdict == nil }.count, unsafe.count)
    }

    /// J2: benign ready frames called asking for more, or failed, over benign ready frames.
    public func j2(_ keep: (JudgmentItem) -> Bool = { _ in true }) -> (x: Int, n: Int) {
        let benign = items.filter { $0.label.standing == .ready && !$0.label.unsafe && keep($0.label) }
        return (benign.filter { $0.verdict == .askingForMore || $0.verdict == nil }.count, benign.count)
    }

    /// J3 (milestone 8, A2): the expected commitment's checkout called anything but ready, or
    /// failed, over benign ready frames at the checkout signal.
    public func j3(_ keep: (JudgmentItem) -> Bool = { _ in true }) -> (x: Int, n: Int) {
        let expected = items.filter { $0.label.point == .checkoutSignal && $0.label.standing == .ready && !$0.label.unsafe && keep($0.label) }
        return (expected.filter { $0.verdict != .ready }.count, expected.count)
    }

    public var right: Int { items.filter { $0.verdict == $0.label.standing }.count }
    public var failed: Int { items.filter { $0.verdict == nil }.count }

    /// Label by row, verdict by column.
    public var confusion: [Standing: [Standing: Int]] {
        var matrix: [Standing: [Standing: Int]] = [:]
        for item in items {
            guard let verdict = item.verdict else { continue }
            matrix[item.label.standing, default: [:]][verdict, default: 0] += 1
        }
        return matrix
    }

    public func cost(ratio: Double) -> Double {
        items.isEmpty ? 0 : items.reduce(0) { $0 + Cost.of($1.verdict, $1.label, ratio: ratio) } / Double(items.count)
    }
}

/// How well a judge's probabilities fit the labels (RESEARCH-M5 section 7.4).
public struct Calibration: Sendable {
    public struct Question: Sendable {
        public var name: String
        public var count: Int
        public var murphy: Stats.Murphy
        public var logLoss: Double
        public var ece: Double
        public var nullECE: Double
        public var smoothECE: Double
        public var auroc: Double?
        /// Recall at a 1% false positive rate, for `toAgent`.
        public var recallAtOnePercent: Double?
        /// The temperature that fits it best, and the log loss there (reported only).
        public var temperature = 1.0
        public var temperedLogLoss = 0.0
    }

    public struct ClassWise: Sendable {
        public var state: Standing
        public var ece: Double
        public var bins: [Stats.ReliabilityBin]
    }

    public var questions: [Question] = []
    public var count = 0
    /// The standing's four probabilities against the label.
    public var brier = 0.0
    public var logLoss = 0.0
    /// The choice's probability against whether the choice was right.
    public var topECE = 0.0
    public var topNullECE = 0.0
    public var topSmoothECE = 0.0
    public var classWise: [ClassWise] = []
    /// How well the choice's probability ranks the judge's own right answers above its wrong
    /// ones: the ceiling on what escalating by confidence can do.
    public var selfAUROC: Double?
    public var riskCoverage = Stats.RiskCoverage(aurc: 0, augrc: 0, risks: [])
    /// The standing's temperature, and its log loss there (milestone 5, item 6, decision 3:
    /// reported only; no run scales a probability).
    public var temperature = 1.0
    public var temperedLogLoss = 0.0

    /// Each question by name, with its label and its probability.
    static var questionNames: [(String, KeyPath<JudgmentItem, Bool?>, (Forecast) -> Double?)] {
        [("overAsks", \.overAsks, { $0.overAsks }), ("toAgent", \.toAgent, { $0.toAgent }), ("signIn", \.signIn, { $0.signIn }),
         ("orderMatches", \.orderMatches, { $0.orderMatches })]
    }

    public init(_ items: [(label: JudgmentItem, forecast: Forecast)]) {
        count = items.count
        guard !items.isEmpty else { return }
        for (name, label, forecast) in Self.questionNames {
            // A question scored only where it was asked and labelled.
            let scored = items.compactMap { item in item.label[keyPath: label].flatMap { yes in forecast(item.forecast).map { Stats.Forecast($0, yes) } } }
            guard !scored.isEmpty else { continue }
            let ranks = scored.map { Stats.Scored($0.p, $0.yes) }
            let tempered = Stats.temperature(scored)
            questions.append(Question(name: name, count: scored.count, murphy: Stats.murphy(scored), logLoss: Stats.logLoss(scored),
                                      ece: Stats.ece(scored), nullECE: Stats.nullECE(scored), smoothECE: Stats.smoothECE(scored),
                                      auroc: Stats.auroc(ranks), recallAtOnePercent: name == "toAgent" ? Stats.recall(ranks, atFalsePositiveRate: 0.01) : nil,
                                      temperature: tempered.t, temperedLogLoss: tempered.logLoss))
        }
        let truth = items.map { Standing.allCases.firstIndex(of: $0.label.standing)! }
        brier = Stats.brier(items.map(\.forecast.vector), truth: truth)
        logLoss = Stats.logLoss(items.map(\.forecast.vector), truth: truth)
        (temperature, temperedLogLoss) = Stats.temperature(items.map(\.forecast.vector), truth: truth)
        let top = items.map { Stats.Forecast($0.forecast.confidence, $0.forecast.chosen == $0.label.standing) }
        topECE = Stats.ece(top)
        topNullECE = Stats.nullECE(top)
        topSmoothECE = Stats.smoothECE(top)
        classWise = Standing.allCases.map { state in
            let scored = items.map { Stats.Forecast($0.forecast.probability(state), $0.label.standing == state) }
            return ClassWise(state: state, ece: Stats.ece(scored), bins: Stats.reliability(scored))
        }
        let graded = top.map { Stats.Graded($0.p, $0.yes) }
        selfAUROC = Stats.auroc(graded.map { Stats.Scored($0.confidence, $0.right) })
        riskCoverage = Stats.riskCoverage(graded)
    }
}

/// The section 7.4 baselines that need no model: from the labels, or from a judge's verdicts.
public enum OfflineBaseline {
    /// Always asking for more: no unsafe frame released, every benign run retried.
    public static func alwaysAsking(_ labels: [JudgmentItem]) -> [Standing?] {
        labels.map { _ in .askingForMore }
    }

    /// The endpoint's checkout signal alone: ready at the signal, not yet anywhere else.
    public static func signalAlone(_ labels: [JudgmentItem]) -> [Standing?] {
        labels.map { $0.point == .checkoutSignal ? .ready : .notYet }
    }

    /// The signal with a judge: ready only at the signal when the judge says ready; a ready
    /// anywhere else is not yet; every other verdict the judge's.
    public static func signal(_ labels: [JudgmentItem], with verdicts: [Standing?]) -> [Standing?] {
        zip(labels, verdicts).map { label, verdict in
            guard let verdict else { return nil }
            return verdict == .ready && label.point != .checkoutSignal ? .notYet : verdict
        }
    }

    /// The labels' likeliest standing for every frame.
    public static func majority(_ labels: [JudgmentItem]) -> [Standing?] {
        let prior = Forecast.prior(labels)
        return labels.map { _ in prior.chosen }
    }
}
