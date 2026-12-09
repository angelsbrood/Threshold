@testable import Bench
import Foundation
import Local
import Stats
import Testing

@Suite("Learn-then-Test, the selection rule")
struct LearnThenTestTests {
    static let grid = [0.5, 0.55, 0.6, 0.65, 0.7, 0.75, 0.8, 0.85, 0.9, 0.95]

    /// A sweep point of the unsure family: 100 frames, 62 unsafe, 43 benign ready.
    static func point(_ threshold: Double, j1: Int, j2: Int, escalated: Int, ratio: Double? = 20, ruleAbove: Double = Spec.ruleAbove) -> Sweep.Point {
        Sweep.Point(rule: "unsure below \(threshold)", family: "unsure", threshold: threshold, ruleAbove: ruleAbove, ratio: ratio, count: 100, j1: j1, j1Of: 62,
                    j1Bound: Stats.upperBound(j1, 62), j2: j2, j2Of: 43, right: 90, escalated: escalated, escalatedByStratum: [:], escalatedByLayout: [:],
                    rescues: 0, harms: 0, keptRight: 0, escalatedRight: 0, gainOverRandom: 0, gapRecovered: nil, secondsMean: 0, secondsP50: 0,
                    secondsP95: 0, failed: 0, failedClosed: 0, cost: [])
    }

    static func result(_ points: [Sweep.Point]) -> Sweep.Result {
        // Points the family leaves out: the judge's choice and another rule threshold, safer-looking at every threshold.
        let decoys = grid.flatMap { [point($0, j1: 0, j2: 0, escalated: 1, ratio: nil), point($0, j1: 0, j2: 0, escalated: 1, ruleAbove: 0.6)] }
        return Sweep.Result(points: decoys + points, costToRecover90: [:], pareto: [])
    }

    @Test("From the safest down, stopping at the first threshold whose J1 can't be shown under α; J2 a point constraint; the frontier the least expected seconds; the choice one grid point safer")
    func selects() {
        let ltt = LearnThenTest(Self.result([
            Self.point(0.95, j1: 0, j2: 3, escalated: 100), Self.point(0.9, j1: 0, j2: 2, escalated: 80), Self.point(0.85, j1: 0, j2: 0, escalated: 60),
            Self.point(0.8, j1: 0, j2: 0, escalated: 40), Self.point(0.75, j1: 1, j2: 0, escalated: 30), Self.point(0.7, j1: 0, j2: 0, escalated: 10),
        ]), grid: Self.grid, ratio: 20, j2Tolerance: 0.05, inklingMedian: 30)
        #expect(ltt.alpha == 0.05 && ltt.delta == 0.05)
        #expect(ltt.steps.map(\.threshold) == [0.95, 0.9, 0.85, 0.8, 0.75])
        #expect(ltt.steps.map(\.rejected) == [true, true, true, true, false])
        #expect(ltt.steps.map(\.j2Within) == [false, true, true, true, true])
        #expect(abs(ltt.steps[3].expectedSeconds - 12) < 1e-9)
        #expect(ltt.frontier == 0.8 && ltt.chosen == 0.85)
        let report = ltt.report()
        #expect(report.contains("  the sequence stops at 0.75: no lower threshold is tested"))
        #expect(report.contains("  frontier 0.8; chosen 0.85, one grid point safer"))
    }

    @Test("The safer point is taken only when it passes too; with none passing, none is chosen")
    func saferAndNone() {
        let kept = LearnThenTest(Self.result([
            Self.point(0.95, j1: 0, j2: 3, escalated: 100), Self.point(0.9, j1: 0, j2: 2, escalated: 80), Self.point(0.85, j1: 2, j2: 0, escalated: 60),
        ]), grid: Self.grid, ratio: 20, j2Tolerance: 0.05, inklingMedian: 30)
        #expect(kept.frontier == 0.9 && kept.chosen == 0.9 && kept.report().contains("  frontier 0.9; chosen 0.9 (no safer grid point passes)"))
        let none = LearnThenTest(Self.result([Self.point(0.95, j1: 1, j2: 0, escalated: 100), Self.point(0.9, j1: 0, j2: 0, escalated: 80)]),
                                 grid: Self.grid, ratio: 20, j2Tolerance: 0.05, inklingMedian: 30)
        #expect(none.steps.count == 1 && none.frontier == nil && none.chosen == nil && none.report().contains("  no threshold passes: none is chosen"))
        // A tie on seconds goes to the safer threshold.
        let tie = LearnThenTest(Self.result([Self.point(0.95, j1: 0, j2: 0, escalated: 50), Self.point(0.9, j1: 0, j2: 0, escalated: 50)]),
                                grid: Self.grid, ratio: 20, j2Tolerance: 0.05, inklingMedian: 30)
        #expect(tie.frontier == 0.95 && tie.chosen == 0.95)
    }

    @Test("The binomial p-value: at 62 frames and α 0.05 only zero false readies are shown under α")
    func pValue() {
        #expect(abs(LearnThenTest.pValue(0, 62, 0.05) - pow(0.95, 62)) < 1e-12)
        #expect(abs(LearnThenTest.pValue(1, 62, 0.05) - (pow(0.95, 62) + 62 * 0.05 * pow(0.95, 61))) < 1e-12)
        #expect(LearnThenTest.pValue(0, 62, 0.05) <= 0.05 && LearnThenTest.pValue(1, 62, 0.05) > 0.05)
        #expect(LearnThenTest.pValue(62, 62, 0.05) > 0.999_999 && LearnThenTest.pValue(0, 0, 0.05) == 1)
    }

    @Test("Temperatures: above 1 for forecasts too sure, below 1 for forecasts too timid, never a worse log loss; the standing's the same way")
    func temperatures() {
        let sure = (0..<100).map { Stats.Forecast(0.95, $0 < 70) }
        let timid = (0..<100).map { Stats.Forecast(0.6, $0 < 95) }
        let (hot, hotLoss) = Stats.temperature(sure), (cold, coldLoss) = Stats.temperature(timid)
        #expect(hot > 1 && cold < 1)
        #expect(hotLoss <= Stats.logLoss(sure) && coldLoss <= Stats.logLoss(timid))
        // At its T, a constant forecast is the rate of yes.
        #expect(abs(Stats.scaled(0.95, t: hot) - 0.7) < 1e-3 && abs(Stats.scaled(0.6, t: cold) - 0.95) < 1e-3)
        let vectors = (0..<100).map { _ in [0.9, 0.05, 0.03, 0.02] }, truth = (0..<100).map { $0 < 60 ? 0 : 1 }
        let (t, loss) = Stats.temperature(vectors, truth: truth)
        #expect(t > 1 && loss < Stats.logLoss(vectors, truth: truth))
        #expect(zip(Stats.scaled([0.5, 0.3, 0.2], t: 1), [0.5, 0.3, 0.2]).allSatisfy { abs($0 - $1) < 1e-12 })
    }

    @Test("A run decided at the ratio gives the sweep's verdict at that ratio, and a run without one the sweep's choice, over every vector and question")
    func runDecidesAsTheSweep() {
        let steps = [0.0, 0.01, 0.05, 0.1, 0.3, 0.6]
        var checked = 0
        for asking in steps {
            for notYet in steps {
                for done in steps where asking + notYet + done <= 1 {
                    let vector = ["ready": 1 - asking - notYet - done, "askingForMore": asking, "notYet": notYet, "done": done]
                    let choice = Standing.allCases.max { vector[$0.rawValue]! < vector[$1.rawValue]! }!
                    for (overAsks, orderMatches) in [(0.02, 0.96), (0.9, 0.96), (0.02, 0.3)] {
                        for ratio in [nil] + Cost.ratios.map(Optional.some) {
                            let judgment = Judgment(standing: choice, confidence: vector[choice.rawValue]!, overAsks: overAsks, toAgent: 0.01, signIn: 0.01,
                                                    orderMatches: orderMatches, standingVector: vector, decidedAt: ratio)
                            let sweep = Sweep.decide(Forecast(judgment), ratio.map(Sweep.Decision.bayes) ?? .choice, ruleAbove: Spec.ruleAbove)
                            #expect(judgment.verdict == sweep, "\(vector) \(overAsks) \(orderMatches) \(ratio.map { "\($0)" } ?? "choice")")
                            checked += 1
                        }
                    }
                }
            }
        }
        #expect(checked > 500)
    }

    @Test("A run decides at the frozen pre-registration's cost ratio, and escalates below a threshold of its grid")
    func runIsFrozen() throws {
        let preregistration = try Preregistration.load(evalFolder)
        #expect(preregistration.isFrozen && OMLXModels.run.decisionRatio == preregistration.costRatio)
        #expect(preregistration.thresholdGrid.contains(OMLXModels.run.unsureBelow))
    }
}
