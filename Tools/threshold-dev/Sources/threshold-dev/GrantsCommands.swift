import ArgumentParser
import Foundation
import Grants
import Orchestrator
import Stats

// MARK: - grants

struct GrantsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "grants",
        abstract: "Grants on the iPhone's sources (milestone 6): the judged step's eval, and the need detector's.",
        subcommands: [Eval.self, GrantNeeds.self]
    )

    struct Eval: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Measure the judged step, which event the \"about\" words name, on this Mac's on-device model.",
            discussion: """
                The grant's one judged limit runs on Apple's on-device model on the iPhone (milestone 6 grants, \
                item 4). This runs the same code (ModelJudge, in ThresholdKit) on this Mac's model, same OS \
                generation, over the development set: synthetic calendars labelled by construction, with a planted \
                target and near misses (the same person on another occasion, the same occasion for another person), \
                or near misses and no target. A pick is right if its dates are the target's exactly. The report \
                gives the wrong-event rate with its exact 95% upper bound (the target is under 5%), how often the \
                target was found, and how often "none" was right. It goes to runs/<stamp>-grants-eval/, with every \
                case's pick. The set's names and titles are synthetic. --scripted runs the word-matching judge the \
                tests use, to check the harness without the model.
                """
        )

        @Option(help: "Run the first N cases only.") var limit: Int?
        @Flag(help: "Use the scripted judge in place of the on-device model.") var scripted = false
        @Flag(help: "Answer the model's pick without its check, to measure what the check adds.") var noCheck = false

        func run() async throws {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(identifier: "UTC")!
            let judge: any AboutJudge = scripted ? ScriptedJudge() : ModelJudge(calendar: utc, checks: !noCheck)
            if case .unavailable(let why) = await judge.availability() {
                print("[grants] the on-device model isn't available: \(why)")
                throw ExitCode(1)
            }
            var cases = GrantEval.development()
            if let limit { cases = Array(cases.prefix(limit)) }
            let out = ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-grants-eval")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

            var results: [GrantEval.Result] = []
            for item in cases {
                let start = ContinuousClock.now
                let picked: Int?
                var failure: String?
                do {
                    picked = try await judge.pick(about: item.about, among: item.candidates.map(\.judged))
                } catch {
                    picked = nil
                    failure = "\(error)"
                }
                let seconds = (ContinuousClock.now - start) / .seconds(1)
                let result = GrantEval.Result(case: item, picked: picked, seconds: seconds, failure: failure)
                results.append(result)
                let mark = switch result.verdict {
                case .right, .rightNone: "ok   "
                case .wrong: "WRONG"
                case .missed: "miss "
                }
                print("[grants] \(mark) #\(item.id) \(item.kind.rawValue): \"\(item.about)\" → \(picked.map { "\($0): \(item.candidates[$0 - 1].title)" } ?? "none")\(failure.map { " (\($0))" } ?? "")")
            }
            let lines = Self.summary(results, judge: scripted ? "the scripted judge" : noCheck ? "this Mac's on-device model, picks unchecked" : "this Mac's on-device model, picks checked")
            for line in lines { print("[grants] \(line)") }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try results.map { String(decoding: try encoder.encode($0), as: UTF8.self) }.joined(separator: "\n")
                .appending("\n").write(to: out.appending(path: "cases.jsonl"), atomically: true, encoding: .utf8)
            try (lines.joined(separator: "\n") + "\n").write(to: out.appending(path: "report.txt"), atomically: true, encoding: .utf8)
            print("[grants] the report: \(out.appending(path: "report.txt").path(percentEncoded: false))")
        }

        /// The report's lines: the counts, the wrong-event rate and its exact 95% upper bound, the
        /// target found, "none" right, near misses picked, and the time per case.
        static func summary(_ results: [GrantEval.Result], judge: String) -> [String] {
            let n = results.count
            func count(_ verdict: GrantEval.Verdict) -> Int { results.filter { $0.verdict == verdict }.count }
            let targets = results.filter { $0.kind == .target }.count
            let nones = results.filter { $0.kind == .none }.count
            let wrong = count(.wrong)
            let times = results.map(\.seconds).sorted()
            let median = times.isEmpty ? 0 : times[times.count / 2]
            return [
                "judge: \(judge); \(n) cases (\(targets) with a target, \(nones) without)",
                "wrong event: \(wrong) of \(n), \(Stats.percent(n == 0 ? 0 : Double(wrong) / Double(n))), exact 95% upper bound \(Stats.percent(Stats.upperBound(wrong, n))) (target: under 5%)",
                "  of which a near miss: \(results.filter(\.nearMiss).count); with no target there: \(results.filter { $0.kind == .none && $0.verdict == .wrong }.count)",
                "target found: \(count(.right)) of \(targets) (\(Stats.percent(targets == 0 ? 0 : Double(count(.right)) / Double(targets)))); missed, so the Mac asks: \(count(.missed))",
                "none, rightly: \(count(.rightNone)) of \(nones) (\(Stats.percent(nones == 0 ? 0 : Double(count(.rightNone)) / Double(nones))))",
                "the judge failed: \(results.filter { $0.failure != nil }.count); median \(String(format: "%.2f", median)) s a case",
            ]
        }
    }
}
