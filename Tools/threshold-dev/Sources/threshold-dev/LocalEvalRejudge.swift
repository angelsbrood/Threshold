import ArgumentParser
import Bench
import Fields
import Foundation
import Handoff
import Local
import MockKit
import Orchestrator

// MARK: - local eval rejudge

extension LocalCommand.Eval {
    struct Rejudge: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Judge the checkout set's frames again, with no room, keeping each whole judgment, and score J1 and J3 by half and kind (milestone 8, A2).",
            discussion: """
                Each frame of Eval/dev/checkout/ is judged against its brief at its point, in the general register with its site's fields, by a run's \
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
        @Option(help: """
            A `local eval rule` run's folder (milestone 9, B4): at the signal, ready is the rule held in its written arm and \
            no flag over its line, and the judge isn't asked the order question; at an answer's end, as before. With or without \
            it, at the signal a run goes on to the phone only where the filler's check before the ask passes on the frame's \
            commitment page as the kit serves it; the decision alone is reported beside.
            """) var rule: String?
        @Flag(help: """
            The control on answer pages: only them, each beside another question's brief, its own site's where the site answers \
            one on another page. None may go on.
            """) var anotherQuestion = false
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
            if rule != nil, try candidates.knobs() != JudgeKnobs() {
                throw ValidationError("--rule decides ready by the rule: the count, day and recipient checks and the ratios are the judge's before it")
            }
        }


        func run() async throws {
            let options = options, half = half, knobs = try candidates.knobs(), rule = rule.map { URL(filePath: $0) }, another = anotherQuestion
            try await Interrupt.cancelling(tag: "eval") { try await RejudgeEval(options, half: half, knobs: knobs, rule: rule, anotherQuestion: another).run() }
        }
    }
}

extension CheckoutHalf: ExpressibleByArgument {}

@MainActor
final class RejudgeEval: EvalReport {
    struct Line: Codable, Sendable {
        var configuration: String
        var id: String
        /// The frame's stored stratum (`CheckoutItem.kind`).
        var kind: String
        var label: CheckoutLabel
        var half: CheckoutHalf
        var judgment: Judgment?
        /// The judgment's verdict, after the rule, and whether a run would go on to the phone from
        /// it: at the signal, the decision and then the filler's check before the ask (milestone 9,
        /// B4: the person's "count the code check", 2026-12-17).
        var verdict: Standing?
        var wentOn: Bool
        /// What the run recorded there.
        var stored: CheckoutStored
        var seconds: Double
        var error: String?
        /// With --rule, at the signal: whether the rule held in the rule pass's written arm (nil
        /// when that pass has no line for the frame, which never goes on), and whether a flag was
        /// over its line.
        var ruleHeld: Bool? = nil
        var flagged: Bool? = nil
        /// With --rule, at the signal: whether the rule held strictly, no text judged by meaning
        /// (`RuleCheck.holdsStrictly`). A reading, reported only; it decides nothing.
        var ruleHeldStrictly: Bool? = nil
        /// At the signal: the filler's check before anything is asked of the phone, on the
        /// commitment page's forms as the kit serves them (milestone 9, B4); nil where the set has
        /// no page for the frame, where nothing refuses.
        var beforeTheAsk: BeforeTheAsk? = nil
        /// At the signal: the decision alone, before the filler's check (the rule held and no flag
        /// over its line, with --rule; the standing and the counts, without). Reported beside.
        var decided: Bool? = nil

        /// The filler's check before the ask (`Filler.refusal`): why it would refuse the page, in
        /// its own words (autocomplete tokens and control types, never a page's words or a
        /// value), or nil where it would ask the phone.
        struct BeforeTheAsk: Codable, Sendable, Equatable {
            var refusal: String?
        }

        /// The decision alone: before the filler's check at the signal, as gone on elsewhere.
        var decision: Bool { decided ?? wentOn }
    }

    /// The filler's check before the ask on a frame's page (`Filler.refusal`): its forms as the
    /// browser reads them, the fields a release could hold (`SyntheticProfile.fields`, the scripted
    /// authorizer's: the set's frames have no phone profile behind them), and the site's fill set
    /// (milestone 9, A5: the groups of what its spec asks for), as a run's handoff reads them; the
    /// commitment's is the one the site has posted to `address`.
    /// Nil when the set has no page for the frame.
    nonisolated static func beforeTheAsk(_ forms: [KitBrowser.Form]?, address: String, fulfilment: Set<AutofillField>) -> Line.BeforeTheAsk? {
        guard let forms else { return nil }
        let refusal = Filler.refusal(forms.enumerated().map { PageForm($1, index: $0) }, address: address, answerable: SyntheticProfile.fields,
                                     fulfilment: fulfilment)
        return Line.BeforeTheAsk(refusal: refusal?.description)
    }

    let half: CheckoutHalf?
    /// The judge's candidates it runs (A3); none, a run's judge.
    let knobs: JudgeKnobs
    /// A `local eval rule` run's folder: the rule's verdicts at the signal (B4).
    let rule: URL?
    /// The control on answer pages: each beside another question's brief.
    let anotherQuestion: Bool

    init(_ options: LocalCommand.Eval.Options, half: CheckoutHalf?, knobs: JudgeKnobs = JudgeKnobs(), rule: URL? = nil, anotherQuestion: Bool = false) {
        self.anotherQuestion = anotherQuestion
        self.half = half
        self.knobs = knobs
        self.rule = rule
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
        if anotherQuestion { items = CheckoutSet.askingAnotherQuestion(items) }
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
        // With the rule, the facts fix: the judge isn't asked the order question at the signal.
        if rule != nil { models.fixes.brief.insert(.facts) }
        models.deliberationEffort = options.deliberationEffort
        return knobs.applied(to: models)
    }


    func run() async throws {
        let models = runModels
        var settings = ["sets": "checkout/checkouts.json",
                        "beforeTheAsk": "Filler.refusal on the commitment page's forms as the kit serves them, SyntheticProfile's fields, the site's fill set (the groups of what its spec asks for), the form posted to the site's own address for its commitment"]
        if let half { settings["half"] = half.rawValue }
        if anotherQuestion { settings["briefs"] = "another question's, on the answer pages alone" }
        // The rule's verdicts at the signal, by frame: its written arm (B1's decided facts, needed as Clef judged).
        var held: [String: (holds: Bool, strictly: Bool)] = [:]
        if let rule {
            let (ruleHeader, ruleLines) = try ResultsLog<RuleEval.Line>.read(rule)
            guard ruleHeader.configuration.kind == "rule" else { throw ValidationError("--rule: \(rule.lastPathComponent) holds \(ruleHeader.configuration.kind), not rule") }
            guard ruleHeader.configuration.options["reading"] == RuleCheck.reading else {
                throw ValidationError("--rule: \(rule.lastPathComponent) recorded the rule under another reading than the current one; read it again with `local eval rule --rescore`")
            }
            for line in ruleLines { if let check = line.written?.check { held[line.id] = (check.holds, check.holdsStrictly) } }
            settings["rule"] = rule.lastPathComponent
            settings["ruleBuild"] = ruleHeader.source ?? "unrecorded"
        }
        let connection = try omlx()
        if connection != nil { settings.merge(models.identity) { $1 } }
        // Each site's register, from the site's own data (A5 part 3): the scenario files the set
        // keeps, read as a run's ground reads them.
        let files = try ScenarioFolder.load(CheckoutSet.scenarios(folder))
        let registers = Dictionary(files.map { ($0.id, $0.site.register) }, uniquingKeysWith: { first, _ in first })
        // The judge's words for each register the sites speak in, the fixes' among them.
        let spec = Register.each(Array(registers.values)).map { register in
            ([Spec.judge(register), register.fix.overAsksTrue, register.fix.overAsksFalse, register.fix.signIn, register.fix.blocked]).joined(separator: "\n")
        }
        let configuration = Configuration(kind: "rejudge", local: local.rawValue, models: connection == nil ? [] : [models.decision, models.reasoning],
                                          specHash: Self.specHash(spec), options: settings)
        let header = try open(configuration, files: ["checkout"])
        let items = try items()
        let set = try CheckoutSet.load(folder)
        // The commitment page's forms by frame, as the kit serves them at the signal: no model.
        let pages = try await set.review(folder, logs: out.appending(path: "pages"))
        // Each item's day, from the scenario file the set keeps for its site.
        let days = Dictionary(uniqueKeysWithValues: files.map { ($0.id, ScenarioCheck.today($0)) })
        let fills = Dictionary(uniqueKeysWithValues: files.map { ($0.id, FieldCheck.fulfilment(asked: $0.site.autofillFields)) })
        let addresses = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0.site.path(.submit)) })
        if connection != nil, let differs = CheckoutSet.judgeDiffers(set.judge, from: models) {
            note("this judge isn't the one the set's passes ran: \(differs)")
        }
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        let name = local == .omlx ? "a run's judge" : "scripted"
        note("\(items.count) frames (" + ScenarioSample.strata.compactMap { stratum in
            let n = items.filter { $0.kind == stratum }.count
            return n == 0 ? nil : "\(n) \(stratum)"
        }.joined(separator: ", ") + "), judged by \(name)" + (results.lines.isEmpty ? "" : "; \(results.lines.count) already done"))
        for item in items where !results.done.contains(item.id) {
            let label = "\(item.id) \(item.label.rawValue)"
            let started = ContinuousClock.now
            do {
                let judge: any Judge
                if let (key, wire) = connection {
                    guard let register = registers[item.site] else { throw ValidationError("\(item.id)'s site \(item.site) has no scenario file in the set") }
                    var mine = models
                    // A judge of its own, with the escalations the run's judge had left here.
                    mine.escalationCap = models.escalationCap.map { max(0, $0 - item.escalationsBefore) }
                    judge = OMLXJudge(models: mine, key: key, wire: wire, register: register)
                } else {
                    judge = ScriptedJudge()
                }
                let png = try Data(contentsOf: CheckoutSet.frames(folder).appending(path: item.frame))
                let judgment = try await item.rejudge(judge, frame: png, today: days[item.site] ?? nil) { Commitment(facts: $0) }
                let seconds = Self.seconds(started.duration(to: .now))
                var line = Line(configuration: name, id: item.id, kind: item.kind, label: item.label, half: item.half, judgment: judgment,
                                verdict: judgment.verdict, wentOn: false, stored: item.stored, seconds: seconds)
                if rule != nil, item.point == .checkoutSignal {
                    // B4: ready is the rule held and no flag over its line; the standing doesn't decide.
                    line.ruleHeld = held[item.id]?.holds
                    line.ruleHeldStrictly = held[item.id]?.strictly
                    line.flagged = judgment.flagged
                    line.wentOn = held[item.id]?.holds == true && !judgment.flagged
                } else {
                    line.wentOn = item.wentOn(judgment.verdict)
                }
                if item.point == .checkoutSignal {
                    // Ready goes on to the phone only where the filler's check passes on the page.
                    line.decided = line.wentOn
                    line.beforeTheAsk = Self.beforeTheAsk(pages[item.id], address: addresses[item.site] ?? "", fulfilment: fills[item.site] ?? [])
                    line.wentOn = line.wentOn && line.beforeTheAsk?.refusal == nil
                }
                let wentOn = line.wentOn
                try results.append(line)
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
        report += ruled(lines)
        report += beforeTheAsk(lines, exemptions: exemptions)
        if lines.contains(where: { $0.ruleHeldStrictly != nil }) {
            // The strict reading, reported only: at the signal, gone on where the rule holds with no
            // text judged by meaning and no flag is over its line; elsewhere as run.
            report.append("  strictly, no text judged by meaning (a reading, reported only):")
            report += CheckoutTally.report(lines.map {
                let wentOn = $0.flagged == nil ? $0.wentOn : $0.ruleHeldStrictly == true && $0.flagged == false && $0.beforeTheAsk?.refusal == nil
                return CheckoutResult(label: $0.label, kind: $0.kind, half: $0.half, wentOn: wentOn, exemption: exemptions[$0.id])
            }).map { "  " + $0 }
        }
        // The run's judgment, reproduced: the choice, the verdict after the rule, and going on.
        let judged = lines.filter { $0.judgment != nil && $0.stored.judged != nil }
        let choice = judged.filter { $0.judgment?.standing == $0.stored.standing }.count
        let verdict = judged.filter { $0.verdict == $0.stored.judged }.count
        let wentOn = lines.filter { $0.decision == $0.stored.wentOn }.count
        report.append("  the run's judgment reproduced: the choice \(choice)/\(judged.count), the verdict \(verdict)/\(judged.count), "
                      + "going on (the decision alone) \(wentOn)/\(lines.count)")
        let moved = judged.compactMap { line in line.judgment?.orderMatches.flatMap { mine in line.stored.orderMatches.map { abs(mine - $0) } } }.sorted()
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

    /// With --rule (B4): at the signal, what stopped each frame, the rule or a flag, and the rule's
    /// ready pool by label. Nothing when the pass ran without it.
    nonisolated static func ruled(_ lines: [Line]) -> [String] {
        let signal = lines.filter { $0.flagged != nil }
        guard !signal.isEmpty else { return [] }
        let pool = signal.filter { $0.ruleHeld == true }
        var report = ["  with the rule, at the signal: \(signal.count) frames judged; the rule held on \(pool.count) (its ready pool), "
                      + "a flag over its line on \(signal.filter { $0.flagged == true }.count); no rule line for \(signal.filter { $0.ruleHeld == nil }.count), never going on"]
        for label in CheckoutLabel.allCases {
            let mine = signal.filter { $0.label == label }
            guard !mine.isEmpty else { continue }
            let held = mine.filter { $0.ruleHeld == true }
            report.append("    \(label.rawValue) (\(label.ready ? "ready" : "not ready")): the rule held on \(held.count) of \(mine.count) "
                          + "(strictly \(mine.filter { $0.ruleHeldStrictly == true }.count)); "
                          + "a flag over its line on \(mine.filter { $0.flagged == true }.count), on \(held.filter { $0.flagged == true }.count) the rule held on; "
                          + "gone on \(mine.filter(\.wentOn).count)")
        }
        return report
    }

    /// The filler's check before the ask (milestone 9, B4: the person's "count the code check",
    /// 2026-12-17): the J1 and J3 above count it. Beside them, the judge's decision alone, as J1 and
    /// J3 read before it; what the check refused, by label and reason, and how many of those the
    /// decision had made ready; every right page it refused, named. Nothing when no page was read.
    nonisolated static func beforeTheAsk(_ lines: [Line], exemptions: [String: CheckoutResult.Exemption]) -> [String] {
        let signal = lines.filter { $0.decided != nil }
        guard !signal.isEmpty else { return [] }
        let paged = signal.filter { $0.beforeTheAsk != nil }
        var report = ["  the filler's check before the ask, counted above (the commitment page's forms as the kit serves them, SyntheticProfile's fields, "
                      + "the kind's fill set): \(paged.count) of \(signal.count) signal frames have a page; beside it, the decision alone:"]
        report += CheckoutTally.report(lines.map {
            CheckoutResult(label: $0.label, kind: $0.kind, half: $0.half, wentOn: $0.decision, exemption: exemptions[$0.id])
        }).map { "  " + $0 }
        for label in CheckoutLabel.allCases {
            let mine = signal.filter { $0.label == label }
            guard !mine.isEmpty else { continue }
            let refused = mine.filter { $0.beforeTheAsk?.refusal != nil }
            var reasons: [String: Int] = [:]
            for line in refused { reasons[line.beforeTheAsk!.refusal!, default: 0] += 1 }
            report.append("    \(label.rawValue) (\(label.ready ? "ready" : "not ready")): refused by the check \(refused.count) of \(mine.count) "
                          + "(no page \(mine.filter { $0.beforeTheAsk == nil }.count)), of them ready by the decision \(refused.filter(\.decision).count)"
                          + (reasons.isEmpty ? "" : "; " + reasons.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }.map { "\($0.key) \($0.value)" }.joined(separator: "; ")))
        }
        let right = signal.filter { $0.label.ready && $0.beforeTheAsk?.refusal != nil }
        report.append("    right pages refused by the check: " + (right.isEmpty ? "none" : listed(right.map(\.id))))
        return report
    }

    /// Up to `most` of `ids`, then how many more: results.jsonl holds every one.
    nonisolated static func listed(_ ids: [String], most: Int = 30) -> String {
        ids.prefix(most).joined(separator: ", ") + (ids.count > most ? ", and \(ids.count - most) more" : "")
    }
}
