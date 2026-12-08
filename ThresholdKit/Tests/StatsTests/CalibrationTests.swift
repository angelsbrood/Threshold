import Foundation
import Stats
import Testing

/// Calibration and ranking (milestone 5, item 5) against values worked out apart from this
/// code: a standard-library Python version written separately (`ref.py` in the item's
/// scratchpad, kept out of the repository), and cases small enough to work by hand.
@Suite("Calibration and ranking")
struct CalibrationTests {
    static let p = [0.05, 0.1, 0.1, 0.2, 0.25, 0.3, 0.35, 0.4, 0.45, 0.5, 0.5, 0.55, 0.6, 0.7, 0.75, 0.8, 0.85, 0.9, 0.9, 0.95]
    static let y = [false, false, true, false, false, true, false, false, true, true, false, true, true, false, true, true, true, true, false, true]
    static let items = zip(p, y).map { Stats.Forecast($0, $1) }

    func close(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9) -> Bool { abs(a - b) <= tolerance }

    @Test("Brier, Murphy's parts, log loss and ECE match the reference")
    func calibration() {
        #expect(close(Stats.brier(Self.items), 0.215))
        let m = Stats.murphy(Self.items)
        #expect(close(m.reliability, 0.0536875) && close(m.resolution, 0.080833333333) && close(m.uncertainty, 0.2475))
        #expect(close(m.remainder, -0.005354166667))
        #expect(close(m.reliability - m.resolution + m.uncertainty + m.remainder, m.brier))
        #expect(close(Stats.logLoss(Self.items), 0.637283340674))
        #expect(close(Stats.ece(Self.items), 0.315))
        #expect(close(Stats.ece(Self.items, bins: 5), 0.13))
    }

    @Test("Murphy's remainder is zero when each bin's forecasts are one value")
    func remainderZero() {
        let items = [Stats.Forecast(0.15, true), Stats.Forecast(0.15, false), Stats.Forecast(0.35, false), Stats.Forecast(0.85, true),
                     Stats.Forecast(0.85, true), Stats.Forecast(0.85, false)]
        let m = Stats.murphy(items)
        #expect(close(m.remainder, 0, 1e-12))
        // By hand: base 1/2, so uncertainty 1/4; bins (.15: 1/2), (.35: 0), (.85: 2/3).
        #expect(close(m.reliability, (2 * 0.35 * 0.35 + 0.35 * 0.35 + 3 * (0.85 - 2.0 / 3) * (0.85 - 2.0 / 3)) / 6))
    }

    @Test("SmoothECE matches the reference, reads a constant miss as the miss, and a calibrated set as zero")
    func smooth() {
        // The reference sums the kernel at each forecast exactly on a finer grid; here forecasts
        // are shared between grid points and the reach is cut at six bandwidths.
        #expect(close(Stats.smoothECE(Self.items), 0.091884673112, 2e-4))
        let miss = (0..<10).map { Stats.Forecast(0.3, $0 < 5) }
        #expect(close(Stats.smoothECE(miss), 0.2, 1e-3))
        var calibrated: [Stats.Forecast] = []
        for tenth in 1...9 { for index in 0..<10 { calibrated.append(Stats.Forecast(Double(tenth) / 10, index < tenth)) } }
        #expect(Stats.smoothECE(calibrated) < 1e-3)
        #expect(Stats.ece(calibrated, bins: 9) < 1e-12)
    }

    @Test("The null ECE is seeded, and smaller than a miscalibrated set's ECE")
    func nullECE() {
        let miss = (0..<60).map { Stats.Forecast(0.2, $0 % 2 == 0) }
        #expect(Stats.nullECE(miss) == Stats.nullECE(miss))
        #expect(Stats.nullECE(miss) < Stats.ece(miss))
        #expect(Stats.nullECE(miss, seed: 1) != Stats.nullECE(miss, seed: 2))
    }

    @Test("AUROC with ties, and recall at a false positive rate, match the reference and the hand")
    func ranking() {
        let scored = zip(Self.p, Self.y).map { Stats.Scored($0, $1) }
        #expect(close(Stats.auroc(scored)!, 0.742424242424))
        #expect(close(Stats.recall(scored, atFalsePositiveRate: 0.1)!, 1.0 / 11))
        #expect(close(Stats.recall(scored, atFalsePositiveRate: 0.25)!, 7.0 / 11))
        #expect(Stats.auroc([Stats.Scored(0.9, true), Stats.Scored(0.1, false)]) == 1)
        #expect(Stats.auroc([Stats.Scored(0.5, true), Stats.Scored(0.5, false)]) == 0.5)
        #expect(Stats.auroc([Stats.Scored(0.5, true), Stats.Scored(0.6, true)]) == nil)
        // A tie with the threshold's negative isn't above it.
        #expect(Stats.recall([Stats.Scored(0.7, true), Stats.Scored(0.9, true), Stats.Scored(0.7, false)], atFalsePositiveRate: 0) == 0.5)
    }

    @Test("Risk against coverage matches the reference, and spreads a tie's errors evenly")
    func riskCoverage() {
        let graded = zip(Self.p, Self.y).map { Stats.Graded(max($0, 1 - $0), ($0 >= 0.5) == $1) }
        let curve = Stats.riskCoverage(graded)
        #expect(close(curve.aurc, 0.234089264708) && close(curve.augrc, 0.1375))
        #expect(curve.risks.count == 20)
        let tie = Stats.riskCoverage([Stats.Graded(0.9, true), Stats.Graded(0.9, false)])
        #expect(close(tie.risks[0], 0.5) && close(tie.risks[1], 0.5))
        #expect(Stats.riskCoverage([Stats.Graded(0.9, true), Stats.Graded(0.8, true)]).aurc == 0)
    }

    @Test("Brier and log loss over classes match the reference")
    func classes() {
        let forecasts = [[0.7, 0.1, 0.1, 0.1], [0.2, 0.5, 0.2, 0.1], [0.25, 0.25, 0.25, 0.25]]
        #expect(close(Stats.brier(forecasts, truth: [0, 2, 3]), 0.603333333333))
        #expect(close(Stats.logLoss(forecasts, truth: [0, 2, 3]), 1.117469072498))
    }
}
