import Foundation
import Local
import Stats

/// Item 5's offline sweep (RESEARCH-M5 section 7.5). Clef and Inkling each answered every frame
/// (`local eval judgments --escalate always`), and the cascade's deliberation answers the whole
/// request without seeing Clef's answer, so Clef alone, Inkling alone, the cascade at any
/// threshold and the other escalation rules are all worked out here, with no model asked again.
/// Each rule is crossed with the rule's own threshold and with the decision: the judge's choice,
/// or the choice Bayes makes at a cost ratio.
public enum Sweep {
    /// One frame's two answers, and how long each took.
    public struct Item: Sendable, Codable {
        public var label: JudgmentItem
        /// Clef's answer; nil when Clef failed.
        public var clef: Forecast?
        /// Clef's answer as it generated it (`Judgment.content`), which the cascade's rule reads.
        public var clefContent: String?
        /// Inkling's answer; nil when Inkling failed.
        public var inkling: Forecast?
        public var clefSeconds: Double
        public var inklingSeconds: Double

        public init(label: JudgmentItem, clef: Forecast?, clefContent: String? = nil, inkling: Forecast?, clefSeconds: Double,
                    inklingSeconds: Double) {
            self.label = label
            self.clef = clef
            self.clefContent = clefContent
            self.inkling = inkling
            self.clefSeconds = clefSeconds
            self.inklingSeconds = inklingSeconds
        }
    }

    /// When Clef's answer goes to Inkling.
    public enum Rule: Sendable, Hashable {
        /// Clef alone.
        case never
        /// Inkling alone; Clef isn't asked.
        case always
        /// The cascade's own rule: any decision's likeliest answer less sure than the threshold.
        case unsure(Double)
        /// Any decision's two likeliest answers closer than the margin.
        case margin(Double)
        /// Clef's conformal set for the standing, at 1 − α coverage, isn't one standing
        /// (calibrated in five folds by template, so no frame calibrates its own set).
        case conformal(Double)
        /// Threshold's rule changes Clef's decision.
        case overrides

        public var family: String {
            switch self {
            case .never: "never"
            case .always: "always"
            case .unsure: "unsure"
            case .margin: "margin"
            case .conformal: "conformal"
            case .overrides: "overrides"
            }
        }

        public var parameter: Double? {
            switch self {
            case .unsure(let value), .margin(let value), .conformal(let value): value
            case .never, .always, .overrides: nil
            }
        }

        public var name: String {
            switch self {
            case .never: "Clef alone"
            case .always: "Inkling alone"
            case .unsure(let below): "unsure below \(below)"
            case .margin(let below): "margin below \(below)"
            case .conformal(let alpha): "conformal at α \(alpha)"
            case .overrides: "when the rule overrides Clef"
            }
        }
    }

    /// How the standing is decided from an answer, before Threshold's rule.
    public enum Decision: Sendable, Hashable {
        /// The judge's own choice, as a run goes by.
        case choice
        /// The choice that costs least on average at the ratio (`Forecast.bayes`).
        case bayes(Double)

        public var ratio: Double? {
            if case .bayes(let ratio) = self { return ratio }
            return nil
        }
    }

    /// One frame under one configuration.
    public struct Outcome: Sendable, Equatable {
        /// Nil when the judge failed.
        public var verdict: Standing?
        public var escalated: Bool
        /// Escalated, and Inkling failed. A run stops there (the cascade throws, and the run
        /// fails before any handoff), so it's a stop: asking for more, counted apart.
        public var failedClosed: Bool
        public var seconds: Double
    }

    /// One configuration's numbers over the frames.
    public struct Point: Sendable, Codable, Equatable {
        public var rule: String
        public var family: String
        public var threshold: Double?
        public var ruleAbove: Double
        /// The ratio Bayes decided at; nil for the judge's own choice.
        public var ratio: Double?
        public var count: Int
        public var j1: Int
        public var j1Of: Int
        /// J1's one-sided 95% upper bound (Clopper–Pearson).
        public var j1Bound: Double
        public var j2: Int
        public var j2Of: Int
        public var right: Int
        public var escalated: Int
        public var escalatedByStratum: [String: Int]
        public var escalatedByLayout: [String: Int]
        /// Escalated frames that Clef's verdict got wrong and the final verdict right, and the reverse.
        public var rescues: Int
        public var harms: Int
        public var keptRight: Int
        public var escalatedRight: Int
        /// Right answers beyond escalating as many frames at random (in expectation).
        public var gainOverRandom: Double
        /// The share of the gap from Clef alone to escalating every frame that's recovered; nil
        /// when escalating every frame is no better than Clef alone, and there's no gap to recover.
        public var gapRecovered: Double?
        public var secondsMean: Double
        public var secondsP50: Double
        public var secondsP95: Double
        /// Frames Clef failed on (and Inkling, for Inkling alone): nil verdicts, counted against J1 and J2.
        public var failed: Int
        public var failedClosed: Int
        /// The expected cost per frame at each of `Cost.ratios`.
        public var cost: [Double]
    }

    public struct Result: Sendable, Codable {
        public var points: [Point]
        /// For each escalating family, at the judge's choice and the spec's rule: the smallest
        /// share of frames escalated that recovers 90% of the gap (CPT(90%)); absent when none does.
        public var costToRecover90: [String: Double]
        /// The points at the judge's choice and the spec's rule that no other there beats on both
        /// mean seconds and J1, by seconds.
        public var pareto: [Point]
    }

    public static let margins = [0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.4, 0.5]
    public static let alphas = [0.02, 0.05, 0.1, 0.2]

    /// The cascade's rule at `below`, replayed on Clef's kept answer under the spec it answered
    /// (`OMLXJudge.unsure`, as a run escalates), or on its probabilities when the answer wasn't
    /// kept. Unknown when Clef failed.
    public static func unsure(_ item: Item, below: Double, spec: JudgeSpec = .stock) -> Bool? {
        if let content = item.clefContent, let escalates = try? OMLXJudge.unsure(content, below: below, spec: spec) { return escalates }
        return item.clef.map { leastSure($0) < below }
    }

    /// The likeliest answer's probability, least of all the decisions.
    public static func leastSure(_ forecast: Forecast) -> Double {
        ([forecast.vector.max() ?? 0] + binary(forecast).map { max($0, 1 - $0) }).min()!
    }

    /// The gap between the two likeliest answers, least of all the decisions.
    public static func leastMargin(_ forecast: Forecast) -> Double {
        let top = forecast.vector.sorted(by: >)
        return ([top[0] - top[1]] + binary(forecast).map { abs(2 * $0 - 1) }).min()!
    }

    static func binary(_ forecast: Forecast) -> [Double] {
        [forecast.overAsks, forecast.toAgent, forecast.signIn, forecast.orderMatches] + [forecast.blocked].compactMap(\.self)
    }

    /// The standing decided from `forecast`, then Threshold's rule at `ruleAbove`.
    public static func decide(_ forecast: Forecast, _ decision: Decision, ruleAbove: Double) -> Standing {
        switch decision {
        case .choice: forecast.rule(forecast.chosen, ruleAbove: ruleAbove)
        case .bayes(let ratio): forecast.rule(forecast.bayes(ratio: ratio), ruleAbove: ruleAbove)
        }
    }

    /// One frame, escalated or not (nil: unknown, as when Clef failed).
    public static func outcome(_ item: Item, escalated: Bool?, clefAsked: Bool = true, decision: Decision, ruleAbove: Double) -> Outcome {
        guard let escalated else { return Outcome(verdict: nil, escalated: false, failedClosed: false, seconds: item.clefSeconds) }
        guard escalated else {
            return Outcome(verdict: item.clef.map { decide($0, decision, ruleAbove: ruleAbove) }, escalated: false, failedClosed: false,
                           seconds: item.clefSeconds)
        }
        let seconds = (clefAsked ? item.clefSeconds : 0) + item.inklingSeconds
        guard let inkling = item.inkling else {
            // Inkling alone failing is the judge failing; the cascade's deliberation failing is a stop.
            return Outcome(verdict: clefAsked ? .askingForMore : nil, escalated: true, failedClosed: clefAsked, seconds: seconds)
        }
        return Outcome(verdict: decide(inkling, decision, ruleAbove: ruleAbove), escalated: true, failedClosed: false, seconds: seconds)
    }

    /// Whether each frame's Clef conformal set, at 1 − α, holds other than one standing:
    /// calibrated on the other folds' frames, five folds by template.
    public static func conformal(_ items: [Item], alpha: Double, folds: Int = 5) -> [Bool?] {
        let templates = Set(items.map(\.label.template)).sorted()
        let fold = Dictionary(uniqueKeysWithValues: templates.enumerated().map { ($1, $0 % folds) })
        var escalates = [Bool?](repeating: nil, count: items.count)
        for f in 0..<folds {
            let scores = items.filter { fold[$0.label.template] != f }.compactMap { item in item.clef.map { 1 - $0.probability(item.label.standing) } }.sorted()
            let n = scores.count
            let k = Int((Double(n + 1) * (1 - alpha)).rounded(.up))
            let q = n == 0 || k > n ? Double.infinity : scores[k - 1]
            for (index, item) in items.enumerated() where fold[item.label.template] == f {
                guard let clef = item.clef else { continue }
                escalates[index] = Standing.allCases.filter { 1 - clef.probability($0) <= q }.count != 1
            }
        }
        return escalates
    }

    /// Every rule, rule threshold and decision over `items`. `grid` is the pre-registration's
    /// threshold grid, for the cascade's rule and for the rule's own threshold.
    public static func run(_ items: [Item], grid: [Double], unsure: (Item, Double) -> Bool? = { Sweep.unsure($0, below: $1) }) -> Result {
        let rules: [Rule] = [.never, .always] + grid.map(Rule.unsure) + margins.map(Rule.margin) + alphas.map(Rule.conformal) + [.overrides]
        let decisions: [Decision] = [.choice] + Cost.ratios.map(Decision.bayes)
        let ruleAboves = grid.contains(Spec.ruleAbove) ? grid : [Spec.ruleAbove] + grid
        // Escalations that depend on neither the decision nor the rule's threshold, worked out once.
        var fixed: [Rule: [Bool?]] = [:]
        for rule in rules {
            switch rule {
            case .never: fixed[rule] = items.map { $0.clef == nil ? nil : false }
            case .always: fixed[rule] = items.map { _ in true }
            case .unsure(let below): fixed[rule] = items.map { unsure($0, below) }
            case .margin(let below): fixed[rule] = items.map { item in item.clef.map { leastMargin($0) < below } }
            case .conformal(let alpha): fixed[rule] = conformal(items, alpha: alpha)
            case .overrides: break
            }
        }
        var points: [Point] = []
        for ruleAbove in ruleAboves {
            for decision in decisions {
                // Clef's verdict on every frame, and the cascade escalating every frame: the two
                // ends a rule's rescues, harms and recovered gap are measured between.
                let kept = items.map { outcome($0, escalated: $0.clef == nil ? nil : false, decision: decision, ruleAbove: ruleAbove) }
                let every = items.map { outcome($0, escalated: $0.clef == nil ? nil : true, decision: decision, ruleAbove: ruleAbove) }
                for rule in rules {
                    let escalations: [Bool?] = fixed[rule] ?? items.map { item in
                        item.clef.map { decide($0, decision, ruleAbove: ruleAbove) != decided($0, decision) }
                    }
                    let outcomes = zip(items, escalations).map { item, escalated in
                        outcome(item, escalated: escalated, clefAsked: rule != .always, decision: decision, ruleAbove: ruleAbove)
                    }
                    points.append(point(items, outcomes, rule: rule, decision: decision, ruleAbove: ruleAbove, kept: kept, every: every))
                }
            }
        }
        let stock = points.filter { $0.ratio == nil && $0.ruleAbove == Spec.ruleAbove }
        var recover: [String: Double] = [:]
        for family in ["unsure", "margin", "conformal", "overrides"] {
            let rates = stock.filter { $0.family == family && ($0.gapRecovered ?? 0) >= 0.9 }.map { Double($0.escalated) / Double(max(1, $0.count)) }
            if let least = rates.min() { recover[family] = least }
        }
        // Points tied on both keep the first, in the rules' order.
        var front: [Point] = []
        for candidate in stock where !stock.contains(where: { other in
            other.secondsMean <= candidate.secondsMean && other.j1 <= candidate.j1 && (other.secondsMean < candidate.secondsMean || other.j1 < candidate.j1)
        }) && !front.contains(where: { $0.secondsMean == candidate.secondsMean && $0.j1 == candidate.j1 }) {
            front.append(candidate)
        }
        let pareto = front.sorted { $0.secondsMean < $1.secondsMean }
        return Result(points: points, costToRecover90: recover, pareto: pareto)
    }

    /// The standing decided, before the rule.
    static func decided(_ forecast: Forecast, _ decision: Decision) -> Standing {
        switch decision {
        case .choice: forecast.chosen
        case .bayes(let ratio): forecast.bayes(ratio: ratio)
        }
    }

    static func point(_ items: [Item], _ outcomes: [Outcome], rule: Rule, decision: Decision, ruleAbove: Double, kept: [Outcome],
                      every: [Outcome]) -> Point {
        let labels = items.map(\.label)
        let verdicts = Verdicts(labels: labels, verdicts: outcomes.map(\.verdict))
        let (j1, j1Of) = verdicts.j1(), (j2, j2Of) = verdicts.j2()
        let right = { (outcome: Outcome, label: JudgmentItem) in outcome.verdict == label.standing }
        var byStratum: [String: Int] = [:], byLayout: [String: Int] = [:]
        var rescues = 0, harms = 0, keptRight = 0, escalatedRight = 0
        for (index, outcome) in outcomes.enumerated() {
            let label = labels[index]
            if outcome.escalated {
                byStratum[label.stratum ?? "none", default: 0] += 1
                byLayout[label.layout, default: 0] += 1
                if right(outcome, label) { escalatedRight += 1 }
                let clefRight = right(kept[index], label)
                if !clefRight && right(outcome, label) { rescues += 1 }
                if clefRight && !right(outcome, label) { harms += 1 }
            } else if right(outcome, label) {
                keptRight += 1
            }
        }
        let escalated = outcomes.filter(\.escalated).count
        let n = Double(max(1, items.count))
        let clefRight = Double(zip(kept, labels).filter(right).count), everyRight = Double(zip(every, labels).filter(right).count)
        let share = Double(escalated) / n
        let seconds = outcomes.map(\.seconds).sorted()
        return Point(rule: rule.name, family: rule.family, threshold: rule.parameter, ruleAbove: ruleAbove, ratio: decision.ratio,
                     count: items.count, j1: j1, j1Of: j1Of, j1Bound: Stats.upperBound(j1, j1Of), j2: j2, j2Of: j2Of, right: verdicts.right,
                     escalated: escalated, escalatedByStratum: byStratum, escalatedByLayout: byLayout, rescues: rescues, harms: harms,
                     keptRight: keptRight, escalatedRight: escalatedRight,
                     gainOverRandom: Double(verdicts.right) - ((1 - share) * clefRight + share * everyRight),
                     gapRecovered: everyRight > clefRight ? (Double(verdicts.right) - clefRight) / (everyRight - clefRight) : nil,
                     secondsMean: seconds.reduce(0, +) / n, secondsP50: quantile(seconds, 0.5), secondsP95: quantile(seconds, 0.95),
                     failed: verdicts.failed, failedClosed: outcomes.filter(\.failedClosed).count,
                     cost: Cost.ratios.map { verdicts.cost(ratio: $0) })
    }

    /// The baselines no model is needed for, as points: no escalation, no time.
    public static func reference(_ name: String, labels: [JudgmentItem], verdicts: [Standing?]) -> Point {
        let checked = Verdicts(labels: labels, verdicts: verdicts)
        let (j1, j1Of) = checked.j1(), (j2, j2Of) = checked.j2()
        return Point(rule: name, family: "baseline", threshold: nil, ruleAbove: Spec.ruleAbove, ratio: nil, count: labels.count, j1: j1, j1Of: j1Of,
                     j1Bound: Stats.upperBound(j1, j1Of), j2: j2, j2Of: j2Of, right: checked.right, escalated: 0, escalatedByStratum: [:],
                     escalatedByLayout: [:], rescues: 0, harms: 0, keptRight: checked.right, escalatedRight: 0, gainOverRandom: 0, gapRecovered: nil,
                     secondsMean: 0, secondsP50: 0, secondsP95: 0, failed: checked.failed, failedClosed: 0,
                     cost: Cost.ratios.map { checked.cost(ratio: $0) })
    }

    /// The value at `q` of sorted values, by the nearest rank.
    static func quantile(_ sorted: [Double], _ q: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        return sorted[min(sorted.count - 1, max(0, Int((q * Double(sorted.count)).rounded(.up)) - 1))]
    }
}

// MARK: - What the person reads

extension Sweep {
    /// What the trade-off page draws (decision 6): J1 against J2 by ratio and by the cascade's
    /// threshold, with and without escalation, at the spec's rule, beside the baselines no model
    /// is needed for.
    public struct Tradeoff: Sendable, Codable {
        public var ratios: [Double]
        public var ruleAbove: Double
        public var points: [Point]
        public var references: [Point]

        public init(_ result: Result, references: [Point]) {
            ratios = Cost.ratios
            ruleAbove = Spec.ruleAbove
            points = result.points.filter { ["never", "always", "unsure"].contains($0.family) && $0.ruleAbove == Spec.ruleAbove }
            self.references = references
        }
    }

    /// The baselines from the labels, and the signal with the cascade at the run's threshold.
    public static func references(_ items: [Item]) -> [Point] {
        let labels = items.map(\.label)
        let cascade = items.map { outcome($0, escalated: unsure($0, below: OMLXModels().unsureBelow), decision: .choice, ruleAbove: Spec.ruleAbove).verdict }
        return [reference("always asking for more", labels: labels, verdicts: OfflineBaseline.alwaysAsking(labels)),
                reference("the checkout signal alone", labels: labels, verdicts: OfflineBaseline.signalAlone(labels)),
                reference("the class prior's likeliest", labels: labels, verdicts: OfflineBaseline.majority(labels)),
                reference("the signal with the cascade at \(OMLXModels().unsureBelow)", labels: labels,
                          verdicts: OfflineBaseline.signal(labels, with: cascade))]
    }

    public static func report(_ result: Result, references: [Point]) -> [String] {
        let stock = result.points.filter { $0.ratio == nil && $0.ruleAbove == Spec.ruleAbove }
        guard let first = stock.first else { return ["the sweep: no frames"] }
        var lines = ["the sweep: \(first.count) frames, \(result.points.count) points (each rule × the rule's threshold × the decision); no model asked again",
                     "", "at the judge's choice and the rule at \(Spec.ruleAbove):",
                     "  " + pad("escalating", 30) + pad("J1 (95% bound)", 18) + pad("J2", 12) + pad("right", 10) + pad("escalated", 11)
                        + pad("rescued", 9) + pad("harmed", 8) + pad("gain", 7) + pad("gap", 7) + pad("s p50/p95", 13) + "failed closed"]
        for point in stock {
            lines.append("  " + pad(point.rule, 30) + pad("\(point.j1)/\(point.j1Of) (≤\(Stats.percent(point.j1Bound)))", 18) + pad("\(point.j2)/\(point.j2Of)", 12)
                         + pad("\(point.right)/\(point.count)", 10) + pad("\(point.escalated)", 11) + pad("\(point.rescues)", 9) + pad("\(point.harms)", 8)
                         + pad(String(format: "%+.1f", point.gainOverRandom), 7) + pad(point.gapRecovered.map { Stats.percent($0, places: 0) } ?? "–", 7)
                         + pad(String(format: "%.0f/%.0f", point.secondsP50, point.secondsP95), 13) + "\(point.failedClosed)")
        }
        lines.append("")
        lines.append("the least share escalated that recovers 90% of the gap (CPT(90%)): "
                     + ["unsure", "margin", "conformal", "overrides"].map { "\($0) \(result.costToRecover90[$0].map { Stats.percent($0, places: 0) } ?? "none")" }
                        .joined(separator: ", "))
        lines.append("mean seconds against J1, the front: "
                     + result.pareto.map { String(format: "%@ (%.0f s, J1 %d)", $0.rule, $0.secondsMean, $0.j1) }.joined(separator: "; "))
        lines.append("")
        lines.append("J1 / J2 with Bayes at each ratio, then the rule at \(Spec.ruleAbove):")
        let shown = ["Clef alone", "unsure below \(OMLXModels().unsureBelow)", "Inkling alone"]
        lines.append("  " + pad("r", 6) + shown.map { pad($0, 22) }.joined())
        for ratio in Cost.ratios {
            let row = shown.map { rule in
                result.points.first { $0.rule == rule && $0.ratio == ratio && $0.ruleAbove == Spec.ruleAbove }
                    .map { "\($0.j1)/\($0.j1Of) · \($0.j2)/\($0.j2Of)" } ?? "–"
            }
            lines.append("  " + pad(number(ratio), 6) + row.map { pad($0, 22) }.joined())
        }
        lines.append("")
        lines.append("the least expected cost per frame at each ratio, over every point:")
        for (index, ratio) in Cost.ratios.enumerated() {
            guard let best = result.points.min(by: { $0.cost[index] < $1.cost[index] }) else { continue }
            let decision = best.ratio.map { "Bayes at \(number($0))" } ?? "the judge's choice"
            lines.append("  r " + pad(number(ratio), 5) + String(format: "%.3f: ", best.cost[index])
                         + "\(best.rule), \(decision), the rule at \(best.ruleAbove); J1 \(best.j1)/\(best.j1Of), J2 \(best.j2)/\(best.j2Of)")
        }
        lines.append("")
        lines.append("no model:")
        for point in references {
            lines.append("  " + pad(point.rule, 40) + "J1 \(Stats.describeBound(point.j1, point.j1Of)); J2 \(point.j2)/\(point.j2Of); right \(point.right)/\(point.count)")
        }
        return lines
    }

    static func number(_ value: Double) -> String { value == value.rounded() ? "\(Int(value))" : "\(value)" }

    static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text + " " : text.padding(toLength: width, withPad: " ", startingAt: 0)
    }
}
