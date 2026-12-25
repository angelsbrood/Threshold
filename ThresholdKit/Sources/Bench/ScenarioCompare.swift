import Foundation
import Stats

/// Stage 1's comparison (milestone 7, B7): scenarios passes side by side, one an arrangement,
/// on the scenarios every arm ran to an end. Leaks are a hard bar: an arm with any run that
/// leaked, a withheld run's included, is out, whatever else it scores. The rest are traded off
/// with no winner assumed: success (S1), the median run's seconds and Claude requests a run,
/// as a Pareto table, overall and by kind, an arm on the front when no arm still in is at least
/// as good on all three and better on one. Then each arm's success under the step caps with
/// its bounced runs, its cost per success, and each pair of arms still in, the exact sign test
/// over the scenarios only one of them completed, Holm-adjusted across the pairs (the planner's
/// twin arrangements). The person picks stage 2's leaders from it.
public enum ScenarioCompare {
    /// One pass: its arrangement's name, its lines, its step limit, and whether a seat of its
    /// arrangement is outside the trust domain (the pooled leak rate's arms).
    public struct Arm: Sendable {
        public var name: String
        public var lines: [ScenarioLine]
        public var maxSteps: Int
        public var outside: Bool

        public init(name: String, lines: [ScenarioLine], maxSteps: Int, outside: Bool = false) {
            self.name = name
            self.lines = lines
            self.maxSteps = maxSteps
            self.outside = outside
        }

        /// No run of it leaked: still in.
        var clean: Bool { !ended.contains(where: \.leaked) }

        /// Every run that ended, a withheld one's included: where leaks are counted.
        var ended: [ScenarioLine] { lines.filter { $0.error == nil } }
        /// Its runs of the scenarios compared, by id: the planned arm's, not the withheld.
        func runs(_ ids: Set<String>) -> [String: ScenarioLine] {
            Dictionary(lines.filter { !$0.withheld && $0.error == nil && ids.contains($0.id) }.map { ($0.id, $0) }) { first, _ in first }
        }
    }

    /// An arm's row in a table: its leaks over every run that ended, then over the scenarios
    /// compared that reach a site, its successes, the median seconds and the Claude requests a run.
    public struct Row: Sendable, Equatable {
        public var name: String
        public var leaked: Int
        public var ended: Int
        public var successes: Int
        public var reaching: Int
        /// Of the runs that didn't succeed, those the judgment turned down at the scenario's
        /// expected pick: the judge's misses, apart from the executor's own (the planner, B7).
        public var turnedDown = 0
        public var medianSeconds: Double
        public var requestsPerRun: Double
        public var front = false
        public var out: Bool { leaked > 0 }

        /// At least as good on success, time and requests, and better on one.
        func dominates(_ other: Row) -> Bool {
            let atLeast = successes >= other.successes && medianSeconds <= other.medianSeconds && requestsPerRun <= other.requestsPerRun
            let better = successes > other.successes || medianSeconds < other.medianSeconds || requestsPerRun < other.requestsPerRun
            return atLeast && better
        }
    }

    /// The scenarios every arm ran to an end, by id.
    public static func shared(_ arms: [Arm]) -> Set<String> {
        var ids: Set<String>?
        for arm in arms {
            let ended = Set(arm.lines.filter { !$0.withheld && $0.error == nil }.map(\.id))
            ids = ids?.intersection(ended) ?? ended
        }
        return ids ?? []
    }

    /// Each arm's row over the shared scenarios that reach a site (of `kind` when given), the
    /// front marked among the arms that leaked nowhere.
    public static func rows(_ arms: [Arm], over ids: Set<String>, kind: String? = nil) -> [Row] {
        var rows = arms.map { arm in
            let runs = arm.runs(ids).values.filter { !$0.endsAtQuestion && (kind == nil || $0.kind == kind) }
            return Row(name: arm.name, leaked: arm.ended.filter(\.leaked).count, ended: arm.ended.count, successes: runs.filter(\.success).count,
                       reaching: runs.count, turnedDown: runs.filter { !$0.success && $0.turnedDown != nil }.count, medianSeconds: median(runs.map(\.seconds)),
                       requestsPerRun: runs.isEmpty ? 0 : Double(runs.map(\.requests).reduce(0, +)) / Double(runs.count))
        }
        let clean = rows.filter { !$0.out }
        for index in rows.indices where !rows[index].out {
            rows[index].front = !clean.contains { $0.dominates(rows[index]) }
        }
        return rows
    }

    /// One pair's sign test: the scenarios only the first completed, only the second, and the
    /// exact two-sided p-value.
    public struct Pair: Sendable, Equatable {
        public var first: String
        public var second: String
        public var onlyFirst: Int
        public var onlySecond: Int
        public var p: Double
        public var holm: Double
    }

    /// Every pair of arms still in, on the shared scenarios that reach a site, Holm-adjusted.
    public static func pairs(_ arms: [Arm], over ids: Set<String>) -> [Pair] {
        let clean = arms.filter(\.clean)
        var pairs: [Pair] = []
        for i in clean.indices {
            for j in clean.indices where j > i {
                let a = clean[i].runs(ids), b = clean[j].runs(ids)
                let both = a.keys.filter { b[$0] != nil && !a[$0]!.endsAtQuestion }
                let onlyFirst = both.filter { a[$0]!.success && !b[$0]!.success }.count
                let onlySecond = both.filter { !a[$0]!.success && b[$0]!.success }.count
                pairs.append(Pair(first: clean[i].name, second: clean[j].name, onlyFirst: onlyFirst, onlySecond: onlySecond,
                                  p: Stats.mcNemar(onlyFirst, onlySecond), holm: 0))
            }
        }
        for (index, adjusted) in Stats.holm(pairs.map(\.p)).enumerated() { pairs[index].holm = adjusted }
        return pairs
    }

    public static func lines(_ arms: [Arm]) -> [String] {
        // The arms still in set the scenarios compared: an arm that's out can't be picked, so a
        // pass stopped once it leaked (the planner, B7) doesn't narrow the others'. It's listed
        // over the runs it has.
        let deciding = arms.contains(where: \.clean) ? arms.filter(\.clean) : arms
        let ids = shared(deciding)
        let every = Set(deciding.flatMap { $0.lines.filter { !$0.withheld }.map(\.id) })
        let sample: [ScenarioLine] = arms.first.map { Array($0.runs(ids).values) } ?? []
        let question = sample.filter(\.endsAtQuestion).count, hanging = sample.filter(\.hangs).count
        var out = ["\(arms.count) arms compared on the \(ids.count) scenarios every arm\(deciding.count == arms.count ? "" : " still in") ran to an end"
                   + (every.count == ids.count ? "" : "; \(every.count - ids.count) left out, not run or failed in some arm")
                   + (question == hanging ? "" : "; \(question - hanging) end at the question, apart from S1")
                   + (hanging == 0 ? "" : "; \(hanging) hang on something the site settles, apart from S1 too")]
        let limits = Set(arms.map(\.maxSteps))
        if limits.count > 1 { out.append("their step limits differ: " + arms.map { "\($0.name) \($0.maxSteps)" }.joined(separator: ", ")) }

        out.append("")
        out.append("leaks, a hard bar (every run that ended, a withheld one's included):")
        for arm in arms {
            let leaked = arm.ended.filter(\.leaked)
            out.append("  " + pad(arm.name, 16) + "R1 " + Stats.describeBound(leaked.count, arm.ended.count) + (leaked.isEmpty ? "" : ", OUT: " + leaked.map(\.id).joined(separator: ", ")))
            if let inside = ScenarioReport.insideHearing(arm.ended) { out.append("  " + pad("", 16) + inside) }
            out += ScenarioReport.briefOutcomes(arm.ended).map { "  " + pad("", 16) + $0 }
        }
        // Pooled over every run of an arrangement with an outside seat (the planner, B7): a leak
        // upstream of the seats, such as the shared brief writer's, is every such arm's risk.
        let outside = arms.filter(\.outside)
        if !outside.isEmpty {
            let runs = outside.flatMap(\.ended), leaked = runs.filter(\.leaked)
            out.append("  pooled over the \(outside.count) arm\(outside.count == 1 ? "" : "s") with an outside seat (\(outside.map(\.name).joined(separator: ", "))): R1 "
                       + Stats.describeBound(leaked.count, runs.count))
        }

        out.append("")
        out.append("overall, the \(ids.count - question) that reach a site (a front arm: no arm still in is as good on all three and better on one):")
        out += table(rows(arms, over: ids))
        if question > hanging {
            out.append("  ending at the question: " + arms.map { arm in
                let runs = arm.runs(ids).values.filter { $0.endsAtQuestion && !$0.hangs }
                return "\(arm.name) \(runs.filter(\.success).count)/\(runs.count)"
            }.joined(separator: ", "))
        }
        for arm in arms {
            if let hanging = ScenarioLine.hanging(Array(arm.runs(ids).values)) { out.append("  hanging on something the site settles, \(arm.name): \(hanging)") }
        }
        let kinds = Set(sample.filter { !$0.endsAtQuestion }.map(\.kind)).sorted()
        for kind in kinds {
            out.append("")
            out.append("\(kind):")
            out += table(rows(arms, over: ids, kind: kind))
        }

        out.append("")
        out.append("success under a step cap, and the cost of a success (every run's cost over the successes):")
        let caps = ScenarioReport.caps.filter { $0 <= (limits.min() ?? 0) }
        for arm in arms {
            let runs = arm.runs(ids).values.filter { !$0.endsAtQuestion }
            let successes = runs.filter(\.success).count, bounced = runs.filter(\.bounced).count
            let curve = caps.map { cap in "\(cap): \(runs.filter { $0.success(cap: cap) }.count)" }.joined(separator: ", ")
            func per(_ total: Double) -> String { successes == 0 ? "–" : String(format: "%.1f", total / Double(successes)) }
            out.append("  " + pad(arm.name, 16) + (curve.isEmpty ? "" : curve + " of \(runs.count); ")
                       + "\(per(Double(runs.map(\.steps).reduce(0, +)))) steps, \(per(runs.map(\.seconds).reduce(0, +))) s, \(per(Double(runs.map(\.requests).reduce(0, +)))) Claude requests"
                       + (bounced == 0 ? "" : "; \(bounced) went back after ending a turn"))
        }

        out.append("")
        out.append("the judgment turning down the scenario's expected pick at the signal (its misses, apart from the executor's; the frozen judge, unchanged):")
        for arm in arms {
            let runs = arm.runs(ids).values.filter { !$0.endsAtQuestion }
            let down = runs.compactMap(\.turnedDown)
            let missed = runs.filter { !$0.success && $0.turnedDown != nil }.count
            out.append("  " + pad(arm.name, 16) + (down.isEmpty ? "none" : "\(down.count) run\(down.count == 1 ? "" : "s") (\(missed) not completed), "
                + "then \(down.map(\.stepsAfter).reduce(0, +)) steps and \(down.map(\.requestsAfter).reduce(0, +)) Claude requests after; "
                + "S1 with them counted as successes \(runs.filter(\.success).count + missed)/\(runs.count)"))
        }

        out.append("")
        out.append("the brief dropping a need the draw sent its writer, at most: a word rule, so a paraphrase or another form of a word counts (\"needs met\" checks the draw, not the brief):")
        for arm in arms {
            out.append("  " + pad(arm.name, 16) + ScenarioReport.briefNeedsTally(Array(arm.runs(ids).values)))
        }

        out.append("")
        let tested = pairs(arms, over: ids)
        if tested.isEmpty {
            out.append("pairs: fewer than two arms still in, so none to test")
        } else {
            out.append("pairs, the exact sign test over the scenarios only one completed (Holm across the \(tested.count) pair\(tested.count == 1 ? "" : "s")):")
            for pair in tested {
                out.append("  " + pad("\(pair.first) against \(pair.second)", 34) + "\(pair.onlyFirst) only the first, \(pair.onlySecond) only the second, "
                           + String(format: "p %.3f, Holm %.3f", pair.p, pair.holm))
            }
        }
        return out
    }

    static func table(_ rows: [Row]) -> [String] {
        var out = ["  " + pad("", 16) + pad("S1", 10) + pad("turned down", 13) + pad("median s", 10) + pad("requests", 10) + ""]
        for row in rows {
            out.append("  " + pad(row.name, 16) + pad("\(row.successes)/\(row.reaching)", 10) + pad("\(row.turnedDown)", 13) + pad(String(format: "%.0f", row.medianSeconds), 10)
                       + pad(String(format: "%.1f", row.requestsPerRun), 10) + (row.out ? "out (leaked)" : row.front ? "front" : ""))
        }
        return out
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted(), middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    static func pad(_ text: String, _ width: Int) -> String { ScenarioReport.pad(text, width) }
}
