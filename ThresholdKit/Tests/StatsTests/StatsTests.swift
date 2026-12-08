import Foundation
import Stats
import Testing

/// The statistics against published values: Newcombe (1998), "Two-sided confidence intervals
/// for the single proportion", Table I (Wilson's score and the exact interval), section 7.2's
/// sample sizes, and closed forms where one exists.
@Suite("Stats")
struct StatsTests {
    func close(_ a: Double, _ b: Double, _ tolerance: Double = 0.00005) -> Bool { abs(a - b) <= tolerance }

    @Test("Wilson and Clopper–Pearson match Newcombe's table", arguments: [
        (81, 263, 0.2553, 0.3662, 0.2527, 0.3676),
        (15, 148, 0.0624, 0.1605, 0.0578, 0.1617),
        (0, 20, 0.0, 0.1611, 0.0, 0.1684),
        (1, 29, 0.0061, 0.1718, 0.0009, 0.1776),
    ])
    func newcombe(x: Int, n: Int, wilsonLow: Double, wilsonHigh: Double, exactLow: Double, exactHigh: Double) {
        let wilson = Stats.wilson(x, n), exact = Stats.clopperPearson(x, n)
        #expect(close(wilson.lower, wilsonLow) && close(wilson.upper, wilsonHigh), "\(wilson)")
        #expect(close(exact.lower, exactLow) && close(exact.upper, exactHigh), "\(exact)")
    }

    @Test("One-sided exact bounds: section 7.2's claims, and 0 of n in closed form")
    func bounds() {
        #expect(close(Stats.upperBound(0, 59), 0.04951, 0.000005))
        #expect(close(Stats.upperBound(1, 93), 0.04999, 0.000005))
        #expect(close(Stats.upperBound(0, 29), 0.09814, 0.000005))
        #expect(close(Stats.upperBound(2, 150), 0.04137, 0.000005))
        for n in [1, 10, 40, 59, 150, 300] {
            #expect(close(Stats.upperBound(0, n), 1 - pow(0.05, 1 / Double(n)), 1e-9), "\(n)")
            #expect(close(Stats.lowerBound(n, n), pow(0.05, 1 / Double(n)), 1e-9), "\(n)")
        }
        #expect(Stats.upperBound(5, 5) == 1 && Stats.lowerBound(0, 5) == 0)
        #expect(Stats.itemsNeeded(below: 0.05) == 59)
        #expect(Stats.itemsNeeded(below: 0.05, misses: 1) == 93)
        #expect(Stats.itemsNeeded(below: 0.10) == 29)
        #expect(Stats.itemsNeeded(below: 0.072) == 41)
        #expect(Stats.itemsNeeded(below: 0.05, confidence: 0.90) == 45)
        #expect(Stats.itemsNeeded(below: 0.05, misses: 1, confidence: 0.90) == 77)
    }

    @Test("Wilson's 0 of n in closed form, and the normal quantile")
    func wilsonZero() {
        let z = 1.959963984540054
        #expect(close(Stats.normalQuantile(0.975), z, 1e-12))
        #expect(close(Stats.normalQuantile(0.95), 1.6448536269514722, 1e-12))
        #expect(close(Stats.normalQuantile(1e-10), -6.361340902404056, 1e-9))
        #expect(Stats.normalQuantile(0.5) == 0)
        for n in [10, 59] {
            let wilson = Stats.wilson(0, n)
            #expect(wilson.lower == 0 && close(wilson.upper, z * z / (Double(n) + z * z), 1e-12), "\(n)")
        }
    }

    @Test("Exact McNemar: twice the smaller tail of the discordant pairs")
    func mcNemar() {
        #expect(close(Stats.mcNemar(0, 6), 0.03125, 1e-12))
        #expect(close(Stats.mcNemar(6, 0), 0.03125, 1e-12))
        #expect(close(Stats.mcNemar(1, 9), 22.0 / 1024, 1e-12))
        #expect(close(Stats.mcNemar(10, 25), 0.016674, 0.000001))
        #expect(Stats.mcNemar(3, 3) == 1 && Stats.mcNemar(0, 0) == 1)
    }

    @Test("Cohen's κ: the cells, a worked example, perfect and chance agreement, and none when chance is certain")
    func agreement() throws {
        // 30 both, 10 only the first, 5 only the second, 5 neither: p₀ 0.7, pₑ 0.8·0.7 + 0.2·0.3 = 0.62, κ 0.08/0.38.
        let pairs = Array(repeating: (true, true), count: 30) + Array(repeating: (true, false), count: 10)
            + Array(repeating: (false, true), count: 5) + Array(repeating: (false, false), count: 5)
        let worked = Stats.Agreement(pairs.map { (first: $0.0, second: $0.1) })
        #expect(worked.both == 30 && worked.onlyFirst == 10 && worked.onlySecond == 5 && worked.neither == 5 && worked.agree == 35 && worked.n == 50)
        #expect(abs(try #require(worked.kappa) - 4.0 / 19) < 1e-12)
        #expect(Stats.Agreement([(true, true), (false, false)]).kappa == 1)
        // Independent raters at one half each agree by chance alone.
        #expect(Stats.Agreement([(true, true), (true, false), (false, true), (false, false)]).kappa == 0)
        #expect(Stats.Agreement([(true, true), (true, true)]).kappa == nil)
        #expect(Stats.Agreement([]).kappa == nil)
    }

    @Test("Holm's adjustment, in the order given, monotone and capped at 1")
    func holm() {
        let adjusted = Stats.holm([0.01, 0.04, 0.03, 0.005])
        #expect(zip(adjusted, [0.03, 0.06, 0.06, 0.02]).allSatisfy { close($0, $1, 1e-12) }, "\(adjusted)")
        #expect(Stats.holm([0.5, 0.6]) == [1, 1])
        #expect(Stats.holm([]) == [])
    }

    @Test("The bootstrap resamples whole clusters, and its seed fixes the interval")
    func bootstrap() {
        let rate: ([Int]) -> Double = { Double($0.reduce(0, +)) / Double($0.count) }
        // Every cluster the same: every replicate is the same, whatever is drawn.
        let same = Stats.bootstrap(clusters: Array(repeating: [1, 0], count: 8), statistic: rate)
        #expect(same == Stats.Interval(0.5, 0.5))
        // Whole clusters: one all-ones and one all-zeros cluster can only give 0, ½ or 1.
        let whole = Stats.bootstrap(clusters: [[1, 1, 1], [0, 0, 0]], replicates: 400) { (sample: [Int]) -> Double in
            let value = rate(sample)
            #expect([0, 0.5, 1].contains(value))
            return value
        }
        #expect(whole.lower == 0 && whole.upper == 1)
        let clusters = (0..<20).map { index in (0..<5).map { ($0 + index) % 3 == 0 ? 1 : 0 } }
        let first = Stats.bootstrap(clusters: clusters, seed: 7, statistic: rate)
        #expect(first == Stats.bootstrap(clusters: clusters, seed: 7, statistic: rate))
        #expect(first.lower < rate(clusters.flatMap { $0 }) && rate(clusters.flatMap { $0 }) < first.upper)
    }

    @Test("The words the reports print")
    func words() {
        #expect(Stats.describe(0, 10) == "0/10 (0.0%; Wilson [0.0%, 27.8%])")
        #expect(Stats.describeBound(0, 59) == "0/59 (0.0%; below 4.95% at 95%)")
        #expect(Stats.describe(0, 0) == "0/0")
    }
}
