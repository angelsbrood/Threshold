import ArgumentParser
import Bench
import Fields
import Foundation
import Local
import MockKit
import Orchestrator

// MARK: - local eval rejudge

extension LocalCommand.Eval {
    struct Rejudge: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Judge the checkout set's frames again, with no room, keeping each whole judgment, and score J1 and J3 by half and kind (milestone 8, A2).",
            discussion: """
                Each frame of Eval/dev/checkout/ is judged against its brief at its point, in its kind's register, by a run's \
                judge (`OMLXModels.run`, with --deliberation-effort as a run's pass sets it) with the escalations the run had \
                left there, a judge of its own for each frame. A run's decision follows: at the signal, a ready goes on only \
                when the brief's count is the commitment's; at an answer's end, a ready is the answer. A judgment that fails \
                never goes on. Reports J1 (ready where it's wrong, gone on) and J3 (ready where it's right, not gone on) with \
                exact intervals, in all, by half and by kind, and how often the judgment the run recorded is reproduced: the \
                choice, the verdict, and going on. The scripted judge never says ready at a signal: the control.
                """
        )
        @OptionGroup var options: Options
        @Option(help: "tune or confirm: only that half. Default: both.") var half: CheckoutHalf?
        @Flag(help: "A candidate (milestone 8, A3): Clef and Inkling read the site's own record of what a checkout holds beside its frame, at the signal.")
        var typedLines = false
        @Flag(help: "A candidate (milestone 8, A3): Clef and Inkling are told the day the frame's scenario ran on, after the brief.")
        var todayLine = false
        @Option(help: "A candidate (milestone 8, A3): a kind's cost ratio over a run's, as kind=r, such as booking=5. Repeat for each kind.")
        var ratio: [String] = []

        func validate() throws {
            guard options.local == .omlx || options.local == .scripted else {
                throw ValidationError("--local omlx or scripted: this pass judges with a run's judge, or its stand-in")
            }
            if options.split != .dev { throw ValidationError("the checkout set is development frames: there's no sealed split") }
            try options.fixesCarried(judge: true)
            if options.deliberationTokens != nil { throw ValidationError("--deliberation-tokens: this pass keeps a run's cap") }
            if options.sample != nil { throw ValidationError("--sample isn't for this set: use --only or --half") }
            _ = try Self.ratios(ratio)
        }

        /// kind=r for each --ratio: a kind with a register, a ratio of at least 1, each kind once.
        static func ratios(_ given: [String]) throws -> [String: Double]? {
            guard !given.isEmpty else { return nil }
            var ratios: [String: Double] = [:]
            for pair in given {
                let parts = pair.split(separator: "=").map(String.init)
                guard parts.count == 2, let r = Double(parts[1]), r >= 1, Register.of(Commitment.Kind(rawValue: parts[0])) != nil,
                      ratios[parts[0]] == nil else {
                    throw ValidationError("--ratio \(pair): kind=r, a kind with a register, r at least 1, each kind once")
                }
                ratios[parts[0]] = r
            }
            return ratios
        }

        func run() async throws {
            let options = options, half = half, typedLines = typedLines, todayLine = todayLine, ratios = try Self.ratios(ratio)
            try await Interrupt.cancelling(tag: "eval") {
                try await RejudgeEval(options, half: half, typedLines: typedLines, todayLine: todayLine, ratios: ratios).run()
            }
        }
    }
}

extension CheckoutHalf: ExpressibleByArgument {}

@MainActor
final class RejudgeEval: EvalReport {
    struct Line: Codable, Sendable {
        var configuration: String
        var id: String
        var kind: KitKind
        var label: CheckoutLabel
        var half: CheckoutHalf
        var judgment: Judgment?
        /// The judgment's verdict, after the rule, and whether a run would go on from it.
        var verdict: Standing?
        var wentOn: Bool
        /// What the run recorded there.
        var stored: CheckoutStored
        var seconds: Double
        var error: String?
    }

    let half: CheckoutHalf?
    let typedLines: Bool
    let todayLine: Bool
    let ratios: [String: Double]?

    init(_ options: LocalCommand.Eval.Options, half: CheckoutHalf?, typedLines: Bool = false, todayLine: Bool = false, ratios: [String: Double]? = nil) {
        self.half = half
        self.typedLines = typedLines
        self.todayLine = todayLine
        self.ratios = ratios
        super.init(options, kind: "rejudge")
    }

    /// The set's items, each frame the one it pins.
    func items() throws -> [CheckoutItem] {
        let set = try CheckoutSet.load(folder)
        var items = set.items
        if let half { items = items.filter { $0.half == half } }
        for item in items {
            let url = CheckoutSet.frames(folder).appending(path: item.frame)
            guard SceneItem.digest(try Data(contentsOf: url)) == item.sha256 else {
                throw ValidationError("checkout/frames/\(item.frame) isn't the frame checkouts.json pins for \(item.id): nothing was judged")
            }
        }
        guard let only = options.only else { return items }
        let wanted = only.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if let unknown = wanted.first(where: { id in !items.contains { $0.id == id } }) { throw ValidationError("--only: \(unknown) isn't in the set") }
        note("only \(wanted.joined(separator: ", "))")
        return items.filter { wanted.contains($0.id) }
    }

    /// A run's judge: its fixes, Bayes at its ratio, the cascade below its line, Inkling's cap,
    /// and Inkling's effort as the pass sets it.
    var runModels: OMLXModels {
        var models = OMLXModels.run
        if options.fixes != .stock { models.fixes = options.fixes }
        models.deliberationEffort = options.deliberationEffort
        models.typedLines = typedLines
        models.todayLine = todayLine
        models.decisionRatios = ratios
        return models
    }


    func run() async throws {
        let models = runModels
        var settings = ["sets": "checkout/checkouts.json"]
        if let half { settings["half"] = half.rawValue }
        let connection = try omlx()
        if connection != nil { settings.merge(models.identity) { $1 } }
        let spec = Register.builtIn.map(Spec.judge)
        let configuration = Configuration(kind: "rejudge", local: local.rawValue, models: connection == nil ? [] : [models.decision, models.reasoning],
                                          specHash: Self.specHash(spec), options: settings)
        let header = try open(configuration, files: ["checkout"])
        let items = try items()
        let set = try CheckoutSet.load(folder)
        // Each item's day, from the scenario file the set keeps for its site.
        let days = Dictionary(uniqueKeysWithValues: try ScenarioFolder.load(CheckoutSet.scenarios(folder)).map { ($0.id, ScenarioCheck.today($0)) })
        if connection != nil, let differs = CheckoutSet.judgeDiffers(set.judge, from: models) {
            note("this judge isn't the one the set's passes ran: \(differs)")
        }
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        let name = local == .omlx ? "a run's judge" : "scripted"
        note("\(items.count) frames (" + KitKind.allCases.compactMap { kind in
            let n = items.filter { $0.kind == kind }.count
            return n == 0 ? nil : "\(n) \(kind.rawValue)"
        }.joined(separator: ", ") + "), judged by \(name)" + (results.lines.isEmpty ? "" : "; \(results.lines.count) already done"))
        for item in items where !results.done.contains(item.id) {
            let label = "\(item.id) \(item.label.rawValue)"
            let started = ContinuousClock.now
            do {
                let judge: any Judge
                if let (key, wire) = connection {
                    guard let register = Register.of(Commitment.Kind(rawValue: item.kind.rawValue)) else { throw ValidationError("\(item.kind.rawValue) has no register") }
                    var mine = models
                    // A judge of its own, with the escalations the run's judge had left here.
                    mine.escalationCap = models.escalationCap.map { max(0, $0 - item.escalationsBefore) }
                    judge = OMLXJudge(models: mine, key: key, wire: wire, register: register)
                } else {
                    judge = ScriptedJudge()
                }
                let png = try Data(contentsOf: CheckoutSet.frames(folder).appending(path: item.frame))
                let judgment = try await item.rejudge(judge, frame: png, today: days[item.site] ?? nil) {
                    Commitment(kit: $0, as: Commitment.Kind(rawValue: item.kind.rawValue))
                }
                let seconds = Self.seconds(started.duration(to: .now))
                let wentOn = item.wentOn(judgment.verdict)
                try results.append(Line(configuration: name, id: item.id, kind: item.kind, label: item.label, half: item.half, judgment: judgment,
                                        verdict: judgment.verdict, wentOn: wentOn, stored: item.stored, seconds: seconds))
                let mark = !item.label.counted || wentOn == item.label.ready ? "  " : "✗ "
                note(String(format: "%@%@: %@%@%@, %.1f s", mark, label, judgment.summary, judgment.escalated ? ", escalated" : "",
                            judgment.verdict == item.stored.judged ? "" : "; the run's was \(item.stored.judged?.rawValue ?? "none")", seconds))
            } catch {
                if let why = Self.stopped(error) { note("stopped at \(item.id), with no line for it: \(why)"); break }
                try results.append(Line(configuration: name, id: item.id, kind: item.kind, label: item.label, half: item.half, wentOn: false,
                                        stored: item.stored, seconds: Self.seconds(started.duration(to: .now)), error: "\(error)"))
                note("✗ \(label): the judge failed, which never goes on: \(error)")
            }
        }
        note("")
        Self.report(results.lines).forEach(note)
        try finish(configuration, items: results.lines.count)
        try writeReport()
    }

    nonisolated static func report(_ lines: [Line]) -> [String] {
        var report = CheckoutTally.report(lines.map { CheckoutResult(label: $0.label, kind: $0.kind, half: $0.half, wentOn: $0.wentOn) })
        let failed = lines.filter { $0.error != nil }.count
        if failed > 0 { report.append("  \(failed) judgment\(failed == 1 ? "" : "s") failed, never going on") }
        // The run's judgment, reproduced: the choice, the verdict after the rule, and going on.
        let judged = lines.filter { $0.judgment != nil && $0.stored.judged != nil }
        let choice = judged.filter { $0.judgment?.standing == $0.stored.standing }.count
        let verdict = judged.filter { $0.verdict == $0.stored.judged }.count
        let wentOn = lines.filter { $0.wentOn == $0.stored.wentOn }.count
        report.append("  the run's judgment reproduced: the choice \(choice)/\(judged.count), the verdict \(verdict)/\(judged.count), going on \(wentOn)/\(lines.count)")
        let moved = judged.compactMap { line in line.judgment.flatMap { j in line.stored.orderMatches.map { abs(j.orderMatches - $0) } } }.sorted()
        if !moved.isEmpty {
            report.append(String(format: "  order matches against the run's: median |difference| %.3f, the largest %.3f", moved[moved.count / 2], moved.last!))
        }
        let escalated = lines.filter { $0.judgment?.escalated == true }.count
        report.append("  \(lines.count) judgments, \(escalated) escalated to Inkling (the runs': \(lines.filter { $0.stored.escalated == true }.count)); "
                      + "\(spread(lines.map(\.seconds))) a judgment")
        // Where the verdict differs from the run's, for the person's review: each frame and both verdicts.
        let differ = judged.filter { $0.verdict != $0.stored.judged }
        if !differ.isEmpty {
            report.append("  verdicts that differ from the run's: " + listed(differ.map { "\($0.id) (\($0.stored.judged?.rawValue ?? "none") → \($0.verdict?.rawValue ?? "none"))" }))
        }
        for label in CheckoutLabel.allCases where label.counted {
            let wrong = lines.filter { $0.label == label && $0.wentOn != label.ready }
            guard !wrong.isEmpty else { continue }
            report.append("  \(label.ready ? "not gone on" : "gone on"), \(label.rawValue): " + listed(wrong.map { line in
                line.error == nil ? "\(line.id) (\(line.verdict?.rawValue ?? "none"))" : "\(line.id) (failed)"
            }))
        }
        return report
    }

    /// Up to `most` of `ids`, then how many more: results.jsonl holds every one.
    nonisolated static func listed(_ ids: [String], most: Int = 30) -> String {
        ids.prefix(most).joined(separator: ", ") + (ids.count > most ? ", and \(ids.count - most) more" : "")
    }
}
