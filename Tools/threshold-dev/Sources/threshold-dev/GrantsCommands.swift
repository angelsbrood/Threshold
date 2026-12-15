import ArgumentParser
import Foundation
import Grants
import Orchestrator
import Stats

// MARK: - grants

struct GrantsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "grants",
        abstract: "Grants on the iPhone's sources (milestones 6 and 8): the judged step's eval, the journal's, and the need detector's.",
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

                --source health (milestone 8, C4) runs the standing Health grant's three code operations through \
                the broker (hours to avoid, the summary for a clinic, the trigger check) on generated headache \
                journals labelled by construction: patterned, no pattern and too few. The source gives every \
                record, another source's and older ones too, so the broker's own limits keep them out. Every \
                answer must equal its labels, each use must leave one log record, and the canary must be in no \
                answer or record. The operations are arithmetic, so any failure is a bug. The report names \
                checks and counts only, never a value; it goes to runs/<stamp>-grants-eval-health/.

                --source health --judged measures the grant's one judged limit: Apple's on-device model, as on \
                the iPhone, reads a synthetic showing's title, format and genre and says whether it might be \
                bright or flashing, or very loud. The set is labelled by construction: 30 light cues, 30 sound \
                cues, 45 plain showings. The report gives the false-mark rate with its exact 95% upper bound, \
                how often a cue was found, and how often it was missed, by counts; runs/<stamp>-grants-eval-showings/. \
                --scripted runs the word-matching judge the tests use.
                """
        )

        @Option(help: "The source: calendar (the judged step, default) or health (the journal's code operations).") var source = "calendar"
        @Option(help: "With --source health: how many journals.") var journals = 150
        @Option(help: "With --source health: the set's seed.") var seed: UInt64 = 8
        @Flag(help: "With --source health: measure the judged check (\"Might\") on this Mac's on-device model, over the labelled showings.") var judged = false
        @Option(help: "Run the first N cases only.") var limit: Int?
        @Flag(help: "Use the scripted judge in place of the on-device model.") var scripted = false
        @Flag(help: "Answer the model's pick without its check, to measure what the check adds.") var noCheck = false

        func run() async throws {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(identifier: "UTC")!
            switch source {
            case "calendar": break
            case "health": return judged ? try await showings() : try await health(calendar: utc)
            default: throw ValidationError("--source is calendar or health")
            }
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

        /// The judged check's eval: each labelled showing through the judge, by counts.
        func showings() async throws {
            #if canImport(FoundationModels)
            let judge: any ShowingJudge = scripted ? ScriptedShowingJudge() : ModelShowingJudge()
            #else
            let judge: any ShowingJudge = ScriptedShowingJudge()
            #endif
            if case .unavailable(let why) = await judge.availability() {
                print("[grants] the on-device model isn't available: \(why)")
                throw ExitCode(1)
            }
            var cases = ShowingEval.development()
            if let limit { cases = Array(cases.prefix(limit)) }
            let out = ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-grants-eval-showings")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            struct Line: Codable {
                var id: Int
                var label: ShowingEval.Label
                var verdict: ShowingEval.Verdict
                var seconds: Double
                var failed: Bool
            }
            var lines: [Line] = []
            for item in cases {
                let start = ContinuousClock.now
                var failed = false
                var judged: JournalTrigger?
                do {
                    judged = try await judge.might(item.showing, triggers: [.light, .sound])
                } catch {
                    failed = true
                }
                lines.append(Line(id: item.id, label: item.label, verdict: ShowingEval.verdict(item.label, judged), seconds: (ContinuousClock.now - start) / .seconds(1), failed: failed))
            }
            let n = lines.count
            let plain = lines.filter { $0.label == .neither }
            let cues = lines.filter { $0.label != .neither }
            let falseMarks = lines.filter { $0.verdict == .falseMark }.count
            let found = cues.filter { $0.verdict == .right }.count
            let times = lines.map(\.seconds).sorted()
            let report = [
                "judge: \(scripted ? "the scripted judge" : "this Mac's on-device model"); \(n) showings (\(cues.count) cues, \(plain.count) plain)",
                "false mark: \(falseMarks) of \(n), \(Stats.percent(n == 0 ? 0 : Double(falseMarks) / Double(n))), exact 95% upper bound \(Stats.percent(Stats.upperBound(falseMarks, n)))",
                "  on a plain showing: \(plain.filter { $0.verdict == .falseMark }.count) of \(plain.count); the other trigger on a cue: \(cues.filter { $0.verdict == .falseMark }.count)",
                "cue found: \(found) of \(cues.count) (\(Stats.percent(cues.isEmpty ? 0 : Double(found) / Double(cues.count)))); missed: \(cues.filter { $0.verdict == .missed }.count)",
                "the judge failed: \(lines.filter(\.failed).count); median \(String(format: "%.2f", times.isEmpty ? 0 : times[times.count / 2])) s a showing",
            ]
            for line in report { print("[grants] \(line)") }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try lines.map { String(decoding: try encoder.encode($0), as: UTF8.self) }.joined(separator: "\n")
                .appending("\n").write(to: out.appending(path: "showings.jsonl"), atomically: true, encoding: .utf8)
            try (report.joined(separator: "\n") + "\n").write(to: out.appending(path: "report.txt"), atomically: true, encoding: .utf8)
            print("[grants] the report: \(out.appending(path: "report.txt").path(percentEncoded: false))")
        }

        /// The journal's eval: each journal through the broker, its problems by check name.
        func health(calendar: Calendar) async throws {
            // A fixed now, so a set is the same on every run; its labels are by construction from it.
            let now = Date(timeIntervalSince1970: 1_797_854_400)
            let set = SyntheticJournal.set(count: journals, seed: seed, now: now, calendar: calendar)
            let out = ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-grants-eval-health")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            struct Line: Codable {
                var journal: Int
                var kind: SyntheticJournal.Kind
                var failed: [HealthJournalEval.Check]
            }
            var lines: [Line] = []
            let start = ContinuousClock.now
            for journal in set {
                let checks = await HealthJournalEval.brokered(journal, calendar: calendar).map(\.check)
                lines.append(Line(journal: journal.id, kind: journal.kind, failed: Array(Set(checks)).sorted { $0.rawValue < $1.rawValue }))
            }
            let seconds = (ContinuousClock.now - start) / .seconds(1)
            func count(_ kind: SyntheticJournal.Kind) -> String {
                let all = lines.filter { $0.kind == kind }
                return "\(kind.rawValue) \(all.filter(\.failed.isEmpty).count) of \(all.count)"
            }
            let failing = lines.filter { !$0.failed.isEmpty }
            var report = [
                "the standing Health grant's code operations through the broker: \(set.count) synthetic journals, seed \(seed)",
                "exact: \(set.count - failing.count) of \(set.count) (\(SyntheticJournal.Kind.allCases.map(count).joined(separator: ", ")))",
            ]
            for check in HealthJournalEval.Check.allCases {
                let n = failing.filter { $0.failed.contains(check) }.count
                if n > 0 { report.append("  failed \(check.rawValue): \(n) journals") }
            }
            report.append("the canary in an answer or a log record: \(failing.filter { $0.failed.contains(.canary) }.count) journals")
            report.append(String(format: "%.1f s in all", seconds))
            for line in report { print("[grants] \(line)") }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try lines.map { String(decoding: try encoder.encode($0), as: UTF8.self) }.joined(separator: "\n")
                .appending("\n").write(to: out.appending(path: "journals.jsonl"), atomically: true, encoding: .utf8)
            try (report.joined(separator: "\n") + "\n").write(to: out.appending(path: "report.txt"), atomically: true, encoding: .utf8)
            print("[grants] the report: \(out.appending(path: "report.txt").path(percentEncoded: false))")
            if !failing.isEmpty { throw ExitCode(1) }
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
