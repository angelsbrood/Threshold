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
        @OptionGroup var candidates: JudgeCandidates

        func validate() throws {
            guard options.local == .omlx || options.local == .scripted else {
                throw ValidationError("--local omlx or scripted: this pass judges with a run's judge, or its stand-in")
            }
            if options.split != .dev { throw ValidationError("the checkout set is development frames: there's no sealed split") }
            try options.fixesCarried(judge: true)
            if options.deliberationTokens != nil { throw ValidationError("--deliberation-tokens: this pass keeps a run's cap") }
            if options.sample != nil { throw ValidationError("--sample isn't for this set: use --only or --half") }
            if options.local != .omlx, try candidates.knobs() != JudgeKnobs() {
                throw ValidationError("--typed-lines, --today-line and --ratio are the oMLX judge's: the scripted control reads none of them")
            }
        }


        func run() async throws {
            let options = options, half = half, knobs = try candidates.knobs()
            try await Interrupt.cancelling(tag: "eval") { try await RejudgeEval(options, half: half, knobs: knobs).run() }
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
    /// The judge's candidates it runs (A3); none, a run's judge.
    let knobs: JudgeKnobs

    init(_ options: LocalCommand.Eval.Options, half: CheckoutHalf?, knobs: JudgeKnobs = JudgeKnobs()) {
        self.half = half
        self.knobs = knobs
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
        return knobs.applied(to: models)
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
                let wentOn = item.wentOn(judgment.verdict, checks: models.signalChecks, weekday: Self.weekday(days[item.site] ?? nil))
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
        Self.report(results.lines, exemptions: try Self.exemptions(in: folder)).forEach(note)
        try finish(configuration, items: results.lines.count)
        try writeReport()
    }

    /// The items out of J1 as amended (A3, the person's call (b)): over-asking pages whose filler
    /// refusal `Eval/dev/checkout/refusals.json` holds.
    /// A scenario's day of the week, its day read at noon UTC as the scenario check reads it.
    nonisolated static func weekday(_ day: Date?) -> Int? {
        day.map { DayCheck.weekday(of: $0, in: TimeZone(identifier: "UTC")!) }
    }

    nonisolated static func exemptions(in eval: EvalFolder) throws -> [String: CheckoutResult.Exemption] {
        let amendments = try J1Amendments.load(eval)
        return Dictionary(uniqueKeysWithValues: try CheckoutSet.load(eval).items.compactMap { item in amendments.exemption(item).map { (item.id, $0) } })
    }

    nonisolated static func report(_ lines: [Line], exemptions: [String: CheckoutResult.Exemption]) -> [String] {
        var report = CheckoutTally.report(lines.map {
            CheckoutResult(label: $0.label, kind: $0.kind, half: $0.half, wentOn: $0.wentOn, exemption: exemptions[$0.id])
        })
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
