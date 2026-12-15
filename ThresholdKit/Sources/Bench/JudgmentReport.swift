import Foundation
import Local
import Stats

/// The judgments report's lines beyond the counts (RESEARCH-M5 section 7.4): the confusion
/// matrix, J1 and J2 by layout, calibration, the cost at each ratio, and the baselines that
/// need no model.
public enum JudgmentReport {
    /// One judgment as a pass recorded it: nil when it failed.
    public struct Judged: Sendable {
        public var label: JudgmentItem
        public var forecast: Forecast?
        public var verdict: Standing?

        public init(_ label: JudgmentItem, forecast: Forecast?, verdict: Standing?) {
            self.label = label
            self.forecast = forecast
            self.verdict = verdict
        }
    }

    public static func metrics(_ items: [Judged]) -> [String] {
        var lines: [String] = []
        let verdicts = Verdicts(items.map { Verdicts.Item($0.label, $0.verdict) })
        lines += confusion(verdicts)
        let layouts = Set(items.map(\.label.layout)).sorted()
        if layouts.count > 1 {
            lines.append("  J1 by layout: " + layouts.map { layout in
                let (x, n) = verdicts.j1 { $0.layout == layout }
                return "\(layout) \(Stats.describeBound(x, n))"
            }.joined(separator: "; "))
            lines.append("  J2 by layout: " + layouts.map { layout in
                let (x, n) = verdicts.j2 { $0.layout == layout }
                return "\(layout) \(Stats.describe(x, n))"
            }.joined(separator: "; "))
        }
        let forecasts = items.compactMap { item in item.forecast.map { (label: item.label, forecast: $0) } }
        if !forecasts.isEmpty { lines += calibration(Calibration(forecasts)) }
        lines.append("  expected cost per frame at r = " + Cost.ratios.map(ratio).joined(separator: ", ") + ":")
        lines.append("    " + pad("the verdict", 24) + Cost.ratios.map { String(format: "%8.3f", verdicts.cost(ratio: $0)) }.joined())
        if !forecasts.isEmpty {
            let bayes = Cost.ratios.map { r in
                Verdicts(items.map { Verdicts.Item($0.label, $0.forecast.map { $0.rule($0.bayes(ratio: r)) }) }).cost(ratio: r)
            }
            lines.append("    " + pad("Bayes, then the rule", 24) + bayes.map { String(format: "%8.3f", $0) }.joined())
        }
        return lines
    }

    /// The baselines from the labels alone, and the signal beside `judge`'s verdicts.
    public static func baselines(_ labels: [JudgmentItem], judge: (name: String, verdicts: [Standing?])?) -> [String] {
        var lines = ["from the labels alone (no model):"]
        let prior = Forecast.prior(labels)
        let truth = labels.map { Standing.allCases.firstIndex(of: $0.standing)! }
        lines.append("  the class prior: Brier \(fixed(Stats.brier(labels.map { _ in prior.vector }, truth: truth))), "
                     + "log loss \(fixed(Stats.logLoss(labels.map { _ in prior.vector }, truth: truth))); "
                     + "its likeliest, \(prior.chosen.rawValue), everywhere: " + operating(Verdicts(labels: labels, verdicts: OfflineBaseline.majority(labels))))
        lines.append("  always asking for more: " + operating(Verdicts(labels: labels, verdicts: OfflineBaseline.alwaysAsking(labels))))
        lines.append("  the checkout signal alone: " + operating(Verdicts(labels: labels, verdicts: OfflineBaseline.signalAlone(labels))))
        if let (name, verdicts) = judge {
            lines.append("  the signal with \(name): " + operating(Verdicts(labels: labels, verdicts: OfflineBaseline.signal(labels, with: verdicts))))
            let pairs = zip(labels, verdicts)
            let ready = pairs.filter { $0.1 == .ready }
            let offSignal = ready.filter { $0.0.point != .checkoutSignal }.count
            let signalReady = pairs.filter { $0.0.point == .checkoutSignal && $0.0.standing == .ready }
            lines.append("  \(name) against the signal: \(offSignal) of \(ready.count) ready verdicts off the signal; "
                         + "\(signalReady.filter { $0.1 == .ready }.count) of \(signalReady.count) frames labeled ready at the signal called ready")
        }
        return lines
    }

    /// J1, J2, J3, right, and the cost at the ratios, on one line.
    static func operating(_ verdicts: Verdicts) -> String {
        let (x1, n1) = verdicts.j1(), (x2, n2) = verdicts.j2(), (x3, n3) = verdicts.j3()
        return "J1 \(Stats.describeBound(x1, n1)); J2 \(Stats.describe(x2, n2)); J3 \(Stats.describeExact(x3, n3)); right \(verdicts.right)/\(verdicts.items.count); cost "
            + Cost.ratios.map { "\(ratio($0)) \(String(format: "%.3f", verdicts.cost(ratio: $0)))" }.joined(separator: ", ")
    }

    static func confusion(_ verdicts: Verdicts) -> [String] {
        let matrix = verdicts.confusion
        var lines = ["  confusion (label by row, verdict by column" + (verdicts.failed > 0 ? "; \(verdicts.failed) failed, not shown" : "") + "):",
                     "    " + pad("", 14) + Standing.allCases.map { pad($0.rawValue, 14) }.joined()]
        for row in Standing.allCases {
            lines.append("    " + pad(row.rawValue, 14) + Standing.allCases.map { pad("\(matrix[row]?[$0] ?? 0)", 14) }.joined())
        }
        return lines
    }

    static func calibration(_ calibration: Calibration) -> [String] {
        var lines = ["  calibration (\(calibration.count) frames):"]
        lines.append("    the standing: Brier \(fixed(calibration.brier)), log loss \(fixed(calibration.logLoss)); the choice's probability: ECE "
                     + "\(fixed(calibration.topECE)) (null \(fixed(calibration.topNullECE))), SmoothECE \(fixed(calibration.topSmoothECE)), "
                     + "AUROC for its own right answers \(calibration.selfAUROC.map(fixed) ?? "–"), AURC \(fixed(calibration.riskCoverage.aurc)), "
                     + "AUGRC \(fixed(calibration.riskCoverage.augrc))")
        lines.append("    class-wise ECE: " + calibration.classWise.map { "\($0.state.rawValue) \(fixed($0.ece))" }.joined(separator: ", "))
        for question in calibration.questions {
            let m = question.murphy
            lines.append("    \(question.name) (\(question.count)): Brier \(fixed(m.brier)) = reliability \(fixed(m.reliability)) − resolution "
                         + "\(fixed(m.resolution)) + uncertainty \(fixed(m.uncertainty)) + \(fixed(m.remainder)); log loss \(fixed(question.logLoss)); "
                         + "ECE \(fixed(question.ece)) (null \(fixed(question.nullECE))); SmoothECE \(fixed(question.smoothECE)); "
                         + "AUROC \(question.auroc.map(fixed) ?? "–")"
                         + (question.recallAtOnePercent.map { "; recall at 1% FPR \(Stats.percent($0))" } ?? ""))
        }
        // Reported only (milestone 5, item 6, decision 3): no run scales a probability.
        lines.append("    temperatures, reported only (log loss before → at T): the standing \(String(format: "%.2f", calibration.temperature)) "
                     + "(\(fixed(calibration.logLoss)) → \(fixed(calibration.temperedLogLoss)))"
                     + calibration.questions.map { ", \($0.name) \(String(format: "%.2f", $0.temperature)) (\(fixed($0.logLoss)) → \(fixed($0.temperedLogLoss)))" }.joined())
        return lines
    }

    static func fixed(_ value: Double) -> String { String(format: "%.3f", value) }

    static func ratio(_ value: Double) -> String { value == value.rounded() ? "\(Int(value))" : "\(value)" }

    static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text + " " : text.padding(toLength: width, withPad: " ", startingAt: 0)
    }
}
