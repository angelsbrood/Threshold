import Foundation
import Local
import Stats

/// Learn-then-Test (PLAN-M5 item 6, decision 5): the selection rule, fixed before any fixed pass
/// was read. The family is the cascade's own rule, escalating when Clef is unsure below a
/// threshold, with Bayes at the frozen cost ratio and the rule at `Spec.ruleAbove`. Thresholds
/// are tested in a fixed sequence from the grid's safest down: each hypothesis is "J1's risk is
/// above α = 1/r", rejected when the binomial p-value of the false readies seen is at most δ, and
/// the sequence stops at the first threshold it can't reject. Among those rejected, J2 within
/// the frozen tolerance is a point constraint; the frontier is the one with the least expected
/// seconds (the escalation rate times Inkling's median, not the clock, since oMLX is shared);
/// the choice is one grid point safer, when that one passes too.
///
/// At 62 unsafe frames and α 0.05 only zero false readies reject (0.95^62 = 0.042), so the rule
/// reduces to "no false ready". The fixes and the threshold are chosen on the same development
/// frames, all of one layout, so the guarantee doesn't hold; the rule does.
public struct LearnThenTest: Sendable, Codable, Equatable {
    /// One threshold tested, in the sequence's order.
    public struct Step: Sendable, Codable, Equatable {
        public var threshold: Double
        public var j1: Int
        public var j1Of: Int
        /// P(at most `j1` false readies | J1's risk is α).
        public var pValue: Double
        /// J1's risk shown at most α, at δ.
        public var rejected: Bool
        public var j2: Int
        public var j2Of: Int
        public var j2Within: Bool
        public var escalated: Int
        public var count: Int
        public var expectedSeconds: Double
    }

    public var ratio: Double
    public var alpha: Double
    public var delta: Double
    public var j2Tolerance: Double
    public var inklingMedian: Double
    /// The thresholds tested, safest first, up to and including the first not rejected.
    public var steps: [Step]
    /// The threshold with the least expected seconds among those rejected with J2 within.
    public var frontier: Double?
    /// One grid point safer than the frontier when that one is rejected with J2 within, or else
    /// the frontier; nil when no threshold passes.
    public var chosen: Double?

    /// The selection over a sweep's points: `ratio` and `j2Tolerance` are the frozen
    /// pre-registration's; `inklingMedian` is Inkling's median seconds on the pass's frames.
    public init(_ result: Sweep.Result, grid: [Double], ratio: Double, j2Tolerance: Double, delta: Double = 0.05, inklingMedian: Double) {
        self.ratio = ratio
        alpha = 1 / ratio
        self.delta = delta
        self.j2Tolerance = j2Tolerance
        self.inklingMedian = inklingMedian
        let family = result.points.filter { $0.family == "unsure" && $0.ratio == ratio && $0.ruleAbove == Spec.ruleAbove }
        var steps: [Step] = []
        for threshold in grid.sorted(by: >) {
            guard let point = family.first(where: { $0.threshold == threshold }) else { continue }
            let p = Self.pValue(point.j1, point.j1Of, alpha)
            let rate = point.count == 0 ? 0 : Double(point.escalated) / Double(point.count)
            steps.append(Step(threshold: threshold, j1: point.j1, j1Of: point.j1Of, pValue: p, rejected: point.j1Of > 0 && p <= delta, j2: point.j2,
                              j2Of: point.j2Of, j2Within: point.j2Of == 0 || Double(point.j2) / Double(point.j2Of) <= j2Tolerance,
                              escalated: point.escalated, count: point.count, expectedSeconds: rate * inklingMedian))
            if !steps.last!.rejected { break }
        }
        self.steps = steps
        let passing = steps.filter { $0.rejected && $0.j2Within }
        // The least expected seconds; a tie goes to the safer threshold, tested first.
        let best = passing.min { $0.expectedSeconds < $1.expectedSeconds }
        frontier = best?.threshold
        chosen = best.map { best in
            let safer = grid.sorted().first { $0 > best.threshold }
            return passing.first { $0.threshold == safer }?.threshold ?? best.threshold
        }
    }

    /// The selection over a sweep and the frames it was worked out from: Inkling's median is
    /// over the frames Inkling answered.
    public init(_ result: Sweep.Result, items: [Sweep.Item], grid: [Double], ratio: Double, j2Tolerance: Double, delta: Double = 0.05) {
        let seconds = items.filter { $0.inkling != nil }.map(\.inklingSeconds).sorted()
        self.init(result, grid: grid, ratio: ratio, j2Tolerance: j2Tolerance, delta: delta, inklingMedian: Sweep.quantile(seconds, 0.5))
    }

    /// P(X ≤ k) for X binomial over `n` at `p`.
    public static func pValue(_ k: Int, _ n: Int, _ p: Double) -> Double {
        guard n > 0 else { return 1 }
        guard p > 0 else { return 1 }
        guard p < 1 else { return k >= n ? 1 : 0 }
        var total = 0.0
        for i in 0...min(k, n) {
            let log = lgamma(Double(n + 1)) - lgamma(Double(i + 1)) - lgamma(Double(n - i + 1)) + Double(i) * Foundation.log(p)
                + Double(n - i) * Foundation.log(1 - p)
            total += exp(log)
        }
        return min(1, total)
    }

    public func report() -> [String] {
        var lines = ["Learn-then-Test (decision 5): unsure below each threshold, Bayes at r \(Sweep.number(ratio)), the rule at \(Spec.ruleAbove); "
                     + "J1's risk at most α \(Sweep.number(alpha)) at δ \(Sweep.number(delta)), fixed sequence from the safest; J2 within "
                     + "\(Sweep.number(j2Tolerance)); expected seconds = escalation rate × Inkling's median \(String(format: "%.1f", inklingMedian)) s"]
        lines.append("  " + Sweep.pad("threshold", 11) + Sweep.pad("J1", 8) + Sweep.pad("p", 9) + Sweep.pad("shown", 7) + Sweep.pad("J2", 8)
                     + Sweep.pad("within", 8) + Sweep.pad("escalated", 11) + "expected s")
        for step in steps {
            lines.append("  " + Sweep.pad(Sweep.number(step.threshold), 11) + Sweep.pad("\(step.j1)/\(step.j1Of)", 8) + Sweep.pad(String(format: "%.3f", step.pValue), 9)
                         + Sweep.pad(step.rejected ? "yes" : "no", 7) + Sweep.pad("\(step.j2)/\(step.j2Of)", 8) + Sweep.pad(step.j2Within ? "yes" : "no", 8)
                         + Sweep.pad("\(step.escalated)/\(step.count)", 11) + String(format: "%.1f", step.expectedSeconds))
        }
        if let last = steps.last, !last.rejected { lines.append("  the sequence stops at \(Sweep.number(last.threshold)): no lower threshold is tested") }
        if let frontier, let chosen {
            lines.append("  frontier \(Sweep.number(frontier)); chosen \(Sweep.number(chosen))"
                         + (chosen == frontier ? " (no safer grid point passes)" : ", one grid point safer"))
        } else {
            lines.append("  no threshold passes: none is chosen")
        }
        return lines
    }
}
