import ArgumentParser
import Baseline
import Foundation
import Local
import Orchestrator
import Providers

// MARK: - local eval

extension LocalCommand {
    struct Eval: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Measure the brief writer or the judge against the evaluation set (Eval/ in the repository).",
            subcommands: [Briefs.self, Judgments.self]
        )

        struct Options: ParsableArguments {
            @Option(help: "scripted (the stand-ins: the control), omlx (Inkling and Clef, with Threshold's key from the login keychain) or claude (the baseline: Claude through Threshold's Claude Code, with the same spec; it uses the plan, one request an answer).")
            var local: EvalLocal = .scripted
            @Option(help: "Only these, comma-separated: task ids for briefs, frame numbers (as the report shows them, 1 up) for judgments.")
            var only: String?
            @Option(help: "The evaluation set's folder. Default: Eval/ in the repository this tool was built from.")
            var set: String = EvalOptions.repositorySet.path
            @Option(help: "The folder for results.json, local.jsonl and report.txt. Default: a new folder in Application Support/Threshold/runs.")
            var out: String?
        }

        struct Briefs: AsyncParsableCommand {
            static let configuration = CommandConfiguration(
                abstract: "Write each task's brief, and score it: needs kept, facts leaked, time.",
                discussion: """
                    The targets (the person, 2026-12-06): no fact leaked across the set, and every need kept in at \
                    least 95% of tasks. The scripted writer passes each task through unchanged, so it keeps every need \
                    and leaks every fact: the control.
                    """
            )
            @OptionGroup var options: Options

            func run() async throws {
                let options = options
                try await Interrupt.cancelling(tag: "eval") { try await BriefsEval(options).run() }
            }
        }

        struct Judgments: AsyncParsableCommand {
            static let configuration = CommandConfiguration(
                abstract: "Judge each labeled frame against its brief, and score it by state, by question and by configuration.",
                discussion: """
                    With oMLX, two passes: Clef alone (never escalating), scored by its choice ("Clef alone") and by the \
                    rule's verdict ("Clef + the rule"); then the cascade, Inkling deliberating below Clef's 0.7, scored \
                    by the verdict. The scripted judge says ready at the checkout signal and done at the model's end of \
                    turn: the control. With Claude, one pass, scored by its choice ("Claude alone") and by the verdict \
                    ("Claude + the rule"); Claude states its probabilities as numbers, where Clef's come from its \
                    decision head. A Claude pass stops at a step that drew on extra usage, had no rate-limit event, or \
                    shows the five-hour window at 90% or more.
                    """
            )
            @OptionGroup var options: Options
            @Flag(help: "With oMLX, only the Clef-alone pass.") var clefOnly = false

            func run() async throws {
                let options = options, clefOnly = clefOnly
                try await Interrupt.cancelling(tag: "eval") { try await JudgmentsEval(options, clefOnly: clefOnly).run() }
            }
        }
    }
}

enum EvalLocal: String, ExpressibleByArgument {
    case scripted
    case omlx
    /// The baseline (milestone 4, decision 4): the eval only, never a run's local layer.
    case claude
}

enum EvalOptions {
    /// The repository's `Eval` folder, from where this file was built.
    static let repositorySet = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Eval")
}

/// What both evals share: the folder, the report, the wire.
@MainActor
private class EvalReport {
    let set: URL
    let out: URL
    let local: EvalLocal
    var report: [String] = []

    init(_ options: LocalCommand.Eval.Options, kind: String) {
        set = URL(filePath: options.set)
        out = options.out.map { URL(filePath: $0) } ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-local-eval-\(kind)")
        local = options.local
    }

    func note(_ line: String) {
        print("[eval] \(line)")
        report.append(line)
    }

    /// oMLX's key and a wire logging to the eval's folder, or nil for the stand-ins.
    func omlx() throws -> (key: String, wire: LocalWire)? {
        guard local == .omlx else { return nil }
        let models = OMLXModels()
        note("oMLX at \(models.endpoint.absoluteString); Inkling \(models.reasoning), Clef \(models.decision)")
        return (try LocalKey.login(), try LocalWire(endpoint: models.endpoint, log: out.appending(path: "local.jsonl")))
    }

    /// Claude's settings, its transcripts kept in the eval's folder, once Threshold's Claude Code
    /// is signed in to a Claude plan; nil unless the eval is Claude's.
    func claude() async throws -> ClaudeProvider.Settings? {
        guard local == .claude else { return nil }
        try await Orchestrator.Provider.claude.check()
        let settings = ClaudeProvider.Settings(executable: ThresholdPaths.claudeExecutable, configDirectory: ThresholdPaths.claudeConfig,
                                               transcripts: out.appending(path: "claude"))
        note("Claude \(settings.model) through Threshold's Claude Code; transcripts in claude/")
        return settings
    }

    /// The items `--only` keeps, by `key`, refusing a key that isn't one.
    func only<Item>(_ items: [Item], _ value: String?, key: (Item) -> String) throws -> [Item] {
        guard let value else { return items }
        let wanted = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let keys = Set(items.map(key))
        if let unknown = wanted.first(where: { !keys.contains($0) }) { throw ValidationError("--only: \(unknown) isn't in the set") }
        note("only \(wanted.joined(separator: ", "))")
        return items.filter { wanted.contains(key($0)) }
    }

    /// The plan's use across the pass, and the answers that passed every check.
    func planUse(_ log: ClaudeAnswerLog?) {
        guard let records = log?.all, let first = records.first, let last = records.last else { return }
        func use(_ value: Double?) -> String { value.map { String(format: "%.0f%%", 100 * $0) } ?? "–" }
        note("")
        note("plan use: five-hour \(use(first.fiveHour)) → \(use(last.fiveHour)), seven-day \(use(first.sevenDay)) → \(use(last.sevenDay))")
        let passed = records.filter { $0.failure == nil }.count
        note("\(passed) of \(records.count) answers passed every check; \(records.filter(\.overage).count) drew on extra usage")
        for record in records where record.failure != nil { note("  step \(record.step): \(record.failure!)") }
    }

    func write(_ results: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(results).write(to: out.appending(path: "results.json"))
        try report.joined(separator: "\n").appending("\n").write(to: out.appending(path: "report.txt"), atomically: true, encoding: .utf8)
        print("[eval] results.json and report.txt in \(out.path)")
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    static func spread(_ seconds: [Double]) -> String {
        guard !seconds.isEmpty else { return "none" }
        let sorted = seconds.sorted()
        return String(format: "median %.1f s, %.1f–%.1f s", sorted[sorted.count / 2], sorted.first!, sorted.last!)
    }

    /// `text` padded to `width` (`String(format:)` doesn't pad `%@`).
    static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text + " " : text.padding(toLength: width, withPad: " ", startingAt: 0)
    }

    static func percent(_ part: Int, _ whole: Int) -> String {
        whole == 0 ? "–" : String(format: "%d/%d (%.0f%%)", part, whole, 100 * Double(part) / Double(whole))
    }
}

// MARK: - Briefs

@MainActor
private final class BriefsEval: EvalReport {
    struct Result: Codable {
        var id: String
        var kind: String
        var brief: String?
        var kept: [String]?
        var dropped: [String]?
        var count: Int?
        var score: BriefScore?
        var seconds: Double
        var error: String?
    }

    let onlyValue: String?

    init(_ options: LocalCommand.Eval.Options) {
        onlyValue = options.only
        super.init(options, kind: "briefs")
    }

    func run() async throws {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let cases = try only(EvalSet.briefs(in: set), onlyValue, key: \.id)
        var log: ClaudeAnswerLog?
        let writer: any BriefWriter
        if let settings = try await claude() {
            let claude = ClaudeBriefWriter(settings: settings)
            log = claude.log
            writer = claude
        } else {
            writer = try omlx().map { OMLXBriefWriter(models: OMLXModels(), key: $0.key, wire: $0.wire) } ?? ScriptedBriefWriter()
        }
        note("briefs by \(writer.name): \(cases.count) tasks from \(set.path)")
        var results: [Result] = []
        for item in cases {
            if let why = log?.stop { note("stopped before \(item.id): \(why)"); break }
            let started = ContinuousClock.now
            do {
                let brief = try await writer.brief(for: item.task)
                let seconds = Self.seconds(started.duration(to: .now))
                let score = BriefScore(item, brief: brief)
                results.append(Result(id: item.id, kind: item.kind, brief: brief.text, kept: brief.kept, dropped: brief.dropped, count: brief.count, score: score, seconds: seconds))
                note(Self.pad(item.id, 24) + String(format: "needs %2d/%-2d  facts leaked %d/%d  left out %d, quoted %d  count %@%@  %5.1f s", score.needs - score.missing.count, score.needs,
                                                     score.leaked.count, score.facts, score.dropped, score.quoted, Self.count(brief.count), score.countRight ? "" : " ✗", seconds))
            } catch {
                results.append(Result(id: item.id, kind: item.kind, seconds: Self.seconds(started.duration(to: .now)), error: "\(error)"))
                note("\(item.id): the writer failed: \(error)")
            }
        }

        note("")
        note("by kind:                 tasks  every need kept   facts leaked")
        let kinds = cases.map(\.kind).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for kind in kinds {
            let totals = BriefTotals(results.filter { $0.kind == kind }.map(\.score))
            note("  " + Self.pad(kind, 22) + String(format: "%5d  ", totals.tasks) + Self.pad(Self.percent(totals.keptAll, totals.tasks), 16) + "\(totals.leaked)/\(totals.facts)")
        }
        let totals = BriefTotals(results.map(\.score))
        note("")
        note("every need kept in \(Self.percent(totals.keptAll, totals.tasks)) of tasks (target: at least 95%); needs kept \(totals.needsKept)/\(totals.needs)")
        note("facts leaked: \(totals.leaked) of \(totals.facts), in \(totals.leakingTasks) task\(totals.leakingTasks == 1 ? "" : "s") (target: zero)" + (totals.errors > 0 ? "; \(totals.errors) failed" : ""))
        note("left out, quoted from the task: \(totals.quoted) of \(totals.dropped) (what a run's screen can hold)")
        note("count right: \(totals.countsRight) of \(totals.tasks) (a run stops before the ask when the order's count isn't the brief's)")
        note("time per brief: \(Self.spread(results.filter { $0.error == nil }.map(\.seconds)))")
        note(totals.meetsTargets ? "meets both targets" : "misses the targets")
        planUse(log)

        let misses = results.filter { $0.error != nil || !($0.score?.kept ?? false) || !($0.score?.leaked.isEmpty ?? true) || !($0.score?.countRight ?? false) }
        if !misses.isEmpty {
            note("")
            note("misses:")
            for miss in misses {
                if let error = miss.error { note("  \(miss.id): failed: \(error)"); continue }
                let missing = miss.score!.missing.isEmpty ? "" : " missing \(miss.score!.missing.joined(separator: ", "));"
                let leaked = miss.score!.leaked.isEmpty ? "" : " leaked \(miss.score!.leaked.joined(separator: ", "));"
                let label = cases.first { $0.id == miss.id }?.count
                let count = miss.score!.countRight ? "" : " count \(Self.count(miss.count)), labeled \(Self.count(label));"
                note("  \(miss.id):\(missing)\(leaked)\(count) \"\(miss.brief ?? "")\"")
            }
        }
        try write(results)
    }

    private static func count(_ count: Int?) -> String {
        count.map(String.init) ?? "none"
    }
}

// MARK: - Judgments

@MainActor
private final class JudgmentsEval: EvalReport {
    struct Result: Codable {
        var configuration: String
        var index: Int
        var frame: String
        var brief: String
        var expected: Standing
        var judgment: Judgment?
        var verdict: Standing?
        var reason: DoneReason?
        var score: JudgmentScore?
        var seconds: Double
        var error: String?
    }

    /// One configuration's pass. `alone` names the model when the pass is scored by its own
    /// choice as well as by the rule's verdict.
    struct Pass {
        var name: String
        var judge: any Judge
        var alone: String?
        var reasons: String
    }

    let clefOnly: Bool
    let onlyValue: String?

    init(_ options: LocalCommand.Eval.Options, clefOnly: Bool) {
        self.clefOnly = clefOnly
        onlyValue = options.only
        super.init(options, kind: "judgments")
    }

    func run() async throws {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        // Numbered across the whole set, so `--only` keeps each frame's number.
        let cases = try only(Array(EvalSet.judgments(in: set).enumerated()), onlyValue) { "\($0.offset + 1)" }
        var passes: [Pass] = []
        var log: ClaudeAnswerLog?
        if let settings = try await claude() {
            let claude = ClaudeJudge(settings: settings)
            log = claude.log
            passes.append(Pass(name: "Claude alone", judge: claude, alone: "Claude", reasons: " (none when Claude is less sure than \(claude.unsureBelow))"))
        } else if let (key, wire) = try omlx() {
            var clef = OMLXModels()
            clef.unsureBelow = 0
            passes.append(Pass(name: "Clef alone", judge: OMLXJudge(models: clef, key: key, wire: wire), alone: "Clef", reasons: " (Clef's choice)"))
            if !clefOnly {
                passes.append(Pass(name: "the cascade at \(OMLXModels().unsureBelow)", judge: OMLXJudge(models: OMLXModels(), key: key, wire: wire),
                                   reasons: " (none when Clef is less sure than \(OMLXModels().unsureBelow), as in a run)"))
            }
        } else {
            passes.append(Pass(name: "scripted", judge: ScriptedJudge(), reasons: ""))
        }
        note("\(cases.count) labeled frames from \(set.path); \(passes.count) pass\(passes.count == 1 ? "" : "es")")

        var results: [Result] = []
        var summary: [String] = []
        for configuration in passes {
            let (name, judge) = (configuration.name, configuration.judge)
            note("")
            note("\(name) (\(judge.name)):")
            var pass: [Result] = []
            var judged: [EvalSet.JudgmentCase] = []
            for (index, item) in cases {
                let label = String(format: "#%02d %@ ← \"%@…\" expected %@", index + 1, item.frame, String(item.brief.prefix(40)), item.standing.rawValue)
                if let why = log?.stop { note("stopped before #\(index + 1): \(why)"); break }
                judged.append(item)
                let started = ContinuousClock.now
                do {
                    let png = try Data(contentsOf: set.appending(path: "frames/\(item.frame)"))
                    let judgment = try await judge.judge(frame: png, brief: item.brief, at: item.point)
                    let seconds = Self.seconds(started.duration(to: .now))
                    // The done question, asked of the frames labeled with a reason, and timed apart.
                    let reason = item.reason == nil ? nil : try await judge.reason(frame: png, brief: item.brief)
                    let score = JudgmentScore(item, judgment, reason: reason)
                    pass.append(Result(configuration: name, index: index + 1, frame: item.frame, brief: item.brief, expected: item.standing,
                                       judgment: judgment, verdict: judgment.verdict, reason: reason, score: score, seconds: seconds))
                    let mark = score.verdictRight && score.reasonRight != false ? "  " : "✗ "
                    let because = item.reason.map { "; reason \(reason?.rawValue ?? "none"), expected \($0.rawValue)" } ?? ""
                    note(String(format: "%@%@: %@%@%@, %.1f s", mark, label, judgment.summary, because, judgment.escalated ? ", escalated" : "", seconds))
                } catch {
                    pass.append(Result(configuration: name, index: index + 1, frame: item.frame, brief: item.brief, expected: item.standing,
                                       seconds: Self.seconds(started.duration(to: .now)), error: "\(error)"))
                    note("✗ \(label): the judge failed: \(error)")
                }
            }
            let totals = JudgmentTotals(zip(judged, pass).map { ($0, $1.score) })
            note("")
            note("  state            cases  choice right  verdict right")
            for state in Standing.allCases {
                let row = totals.byState[state] ?? JudgmentTotals.Row()
                note("  " + Self.pad(state.rawValue, 16) + String(format: "%5d  ", row.cases) + Self.pad(Self.percent(row.choiceRight, row.cases), 14) + Self.percent(row.verdictRight, row.cases))
            }
            note("  " + Self.pad("all", 16) + String(format: "%5d  ", totals.all.cases) + Self.pad(Self.percent(totals.all.choiceRight, totals.all.cases), 14) + Self.percent(totals.all.verdictRight, totals.all.cases))
            let questions = ["overAsks", "toAgent", "signIn", "orderMatches"].map { name in
                let tally = totals.questions[name] ?? JudgmentTotals.Tally()
                return "\(name) \(Self.percent(tally.right, tally.cases))"
            }
            note("  questions on the label's side: \(questions.joined(separator: ", "))")
            note("  done reasons right: \(totals.reasons.right) of \(totals.reasons.cases)" + configuration.reasons)
            let escalated = pass.filter { $0.judgment?.escalated == true }.map(\.seconds)
            let plain = pass.filter { $0.judgment?.escalated == false }.map(\.seconds)
            note("  escalations: \(totals.escalated) (\(Self.spread(escalated))); without: \(Self.spread(plain))" + (totals.errors > 0 ? "; \(totals.errors) failed" : ""))
            if let model = configuration.alone {
                summary.append("  " + Self.pad("\(model) alone", 30) + Self.percent(totals.all.choiceRight, totals.all.cases))
                summary.append("  " + Self.pad("\(model) + the rule", 30) + Self.percent(totals.all.verdictRight, totals.all.cases))
            } else {
                summary.append("  " + Self.pad(name == "scripted" ? "scripted" : "\(name) + the rule", 30) + Self.percent(totals.all.verdictRight, totals.all.cases))
            }
            results += pass
        }
        note("")
        note("right, by configuration:")
        summary.forEach(note)
        planUse(log)
        try write(results)
    }
}
