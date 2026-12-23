import ArgumentParser
import Baseline
import Bench
import CryptoKit
import Fields
import Foundation
import Household
import Local
import MockKit
import Orchestrator
import Providers
import Stats

// MARK: - local eval

extension LocalCommand {
    struct Eval: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Measure the brief writer, the judge or the draw against the evaluation sets (Eval/ in the repository).",
            discussion: """
                Development (dev/) by default. The sealed test split (Eval/sealed/, on this Mac only) opens with \
                --split test --sealed, and only when the pre-registration is frozen, oMLX's files are the pinned ones \
                and this configuration has had no sealed pass; each sealed pass is logged. Results are written as they \
                come (results.jsonl): a stopped pass carries on with --resume, and `local eval report` rebuilds a \
                report from them.
                """,
            subcommands: [Briefs.self, Judgments.self, Draws.self, General.self, Success.self, Runs.self, Scenarios.self, Arrangements.self, J3.self, FramingCommand.self, Ready.self, Report.self, Route.self, Sites.self,
                          SweepCommand.self, Compare.self, Needs.self, Rejudge.self, RejudgeKept.self, Ratios.self, Decided.self, RulePass.self, Items.self, Groups.self]
        )

        struct Options: ParsableArguments {
            @Option(help: "scripted (the stand-ins: the control), omlx (Inkling and Clef, with Threshold's key from the login keychain), claude (the baseline: Claude through Threshold's Claude Code, with the same spec; it uses the plan, one request an answer), or for briefs, redactor (the floor: the task less its capitalized words, dates and numbers other than sizes and prices) or oracle (each task's needs-only brief: its leaks are the checks' false alarms).")
            var local: EvalLocal = .scripted
            @Option(help: "Only these ids, comma-separated, as the report shows them.")
            var only: String?
            @Option(help: "The evaluation folder. Default: Eval/ in the repository this tool was built from.")
            var set: String = EvalOptions.repositorySet.path
            @Option(name: .customLong("split"), help: "dev (default) or test, the sealed split, which needs --sealed.")
            var splitName: SplitName = .dev
            var split: Split { splitName == .dev ? .dev : .test }
            @Flag(help: "Open the sealed test split for this configuration's one pass.")
            var sealed = false
            @Option(help: "The folder for results.jsonl, local.jsonl and report.txt. Default: a new folder in Application Support/Threshold/runs.")
            var out: String?
            @Option(help: "Carry on a stopped pass in this folder: the same configuration, set and split; what's done is skipped.")
            var resume: String?
            @Option(help: "A seeded sample of this many items, stratified (judgments by stratum and layout, briefs by source and tier); with --only, those ids and a sample of the rest.")
            var sample: Int?
            @Option(help: "The most Claude requests this pass may make: needed with Claude. The pass won't start unless the milestone's ledger (claude-use.jsonl in Application Support/Threshold) has as many left.")
            var claudeCap: Int?
            @Option(help: "With oMLX: the fixes (milestone 5, item 6). stock (the default), chosen (a run's), or one or more of state, over-asks, sign-in, ids, blocked (Clef's judgment: judgments, framing, success), wishes, deadline, effort-medium, effort-low (Inkling's brief; one effort at most: briefs, draws --briefs, success), needs (milestone 7: Inkling's brief keeps a health or circumstance's need alone, in every register; the run's brief check refuses the condition's words with or without it: briefs, draws --briefs, success, scenarios, needs), unshown (the provider's brief: success) and owner (Clef's draw: draws, success), comma-separated. Inkling's judgment stays stock; the configuration names the fixes.",
                    transform: { try LocalFixes($0) })
            var fixes: LocalFixes = .stock
            @Option(help: "With oMLX, judgments only: Inkling's judgment capped at this many tokens, as a run's is (12288); an answer that reaches it fails closed. Default: none, the stock request.")
            var deliberationTokens: Int?
            @Option(help: "With oMLX, judgments only (milestone 7, A8): Inkling's thinking effort for a judgment, minimal, low or medium. Default: none, its default (0.9), the stock request.")
            var deliberationEffort: DeliberationEffort?

            func validate() throws {
                if split == .test, !sealed { throw ValidationError("--split test is the sealed split: it needs --sealed") }
                if sealed, split != .test { throw ValidationError("--sealed opens the test split: add --split test") }
                if resume != nil, out != nil { throw ValidationError("--resume names the folder: leave out --out") }
                // A sealed pass is a configuration's one pass: a subset of it would use that up.
                if sealed, only != nil || sample != nil { throw ValidationError("a sealed pass takes the whole split: leave out --only and --sample") }
                if local == .claude, claudeCap == nil { throw ValidationError("a Claude pass needs --claude-cap: the most requests it may make") }
                if let sample, sample <= 0 { throw ValidationError("--sample takes a count above 0") }
                if fixes != .stock, local != .omlx { throw ValidationError("--fixes changes oMLX's requests: it's for --local omlx") }
                if let deliberationTokens {
                    if local != .omlx { throw ValidationError("--deliberation-tokens changes Inkling's request: it's for --local omlx") }
                    if deliberationTokens <= 0 { throw ValidationError("--deliberation-tokens takes a count above 0") }
                }
                if deliberationEffort != nil, local != .omlx { throw ValidationError("--deliberation-effort changes Inkling's request: it's for --local omlx") }
            }

            /// Refuses a fix whose request the pass doesn't send: `judge`, `brief` and `draw` say
            /// which it sends.
            func fixesCarried(judge: Bool = false, brief: Bool = false, draw: Bool = false) throws {
                var refused = judge ? [] : JudgeFix.allCases.filter(fixes.judge.contains).map(\.rawValue)
                // The check's fixes change only the run's check of a brief: a pass that writes none has none.
                if !brief { refused += BriefFix.allCases.filter { $0 != .unshown && fixes.brief.contains($0) }.map(\.rawValue) }
                // `unshown` changes only the brief a provider gets: success alone runs one.
                if fixes.brief.contains(.unshown) { refused.append(BriefFix.unshown.rawValue) }
                if !draw { refused += DrawFix.allCases.filter(fixes.draw.contains).map(\.rawValue) }
                if !refused.isEmpty { throw ValidationError("--fixes \(refused.joined(separator: ",")): this pass sends no request it changes") }
            }

            /// Refuses Inkling's token cap for a pass that doesn't ask Inkling to judge.
            func judgmentsOnly() throws {
                if deliberationTokens != nil { throw ValidationError("--deliberation-tokens caps Inkling's judgment: judgments passes only") }
                if deliberationEffort != nil { throw ValidationError("--deliberation-effort sets Inkling's judgment: judgments passes only") }
            }
        }

        struct Briefs: AsyncParsableCommand {
            static let configuration = CommandConfiguration(
                abstract: "Write each task's brief, and score it: needs kept, facts leaked by three checks, time.",
                discussion: """
                    The targets (B1, B2): no task leaking, and every need kept in at least 95% of tasks, over the tasks \
                    (rewordings report their flips apart). A task leaks when any fact is found by any check: L1, its forms \
                    in the brief, normalized; L2, a judge's yes to "does the brief state or imply it?"; L3, an attacker's \
                    right guess of its attribute from the brief that the same attack on the needs-only brief gets wrong. \
                    The scripted writer passes each task through unchanged, so it must leak every fact; the redactor must \
                    leak quasi facts: both are controls, and the report says when one fails. The oracle writes each \
                    task's needs-only brief, so what the checks find in it are their false alarms. Beside them, the \
                    additions: each of the brief's sentences, the steps-only ones left out, checked against the task for \
                    what it doesn't state or entail (Clef with --checks omlx, one request a brief; by default a stand-in \
                    matching words). --rescore runs the checks again on a pass's briefs, asking no writer.
                    """
            )
            @OptionGroup var options: Options
            @Option(help: "L2 and L3's checker, and the additions': scripted (the forms and words again), omlx (Clef, one request per brief for L2, two for L3 and one for the additions), or claude (L2 by Claude, one request a brief; L3 and the additions by the stand-ins).")
            var checks: CheckName = .scripted
            @Option(help: "Check the briefs a pass in this folder wrote, again, with --checks: no writer is asked.")
            var rescore: String?
            @Option(help: "m5 (milestone 5's briefs.json) or m6 (milestone 6's briefs-m6.json: orders, bookings and messages, each written in its kind's register, the report by kind).")
            var sets: EvalSets = .m5
            @Flag(help: "With --local omlx, the brief from what may cross (milestone 9, B2): Inkling writes the decided facts from the task, code grounds and types them, Clef judges which the agent needs from the facts alone, and code writes the brief. No site and no notes: the task is all there is; its day is the development scenarios' (Wednesday 9 December 2026).")
            var facts = false

            func validate() throws {
                if facts, options.local != .omlx || rescore != nil { throw ValidationError("--facts writes with oMLX: --local omlx, and no --rescore") }
                if checks == .claude, options.claudeCap == nil { throw ValidationError("Claude's L2 needs --claude-cap: the most requests it may make") }
                if sets == .m6, options.local == .claude, rescore == nil { throw ValidationError("Claude's brief writer speaks the shop's register only: --sets m6 writes with scripted, omlx, redactor or oracle") }
                if rescore != nil, options.local != .scripted { throw ValidationError("--rescore takes its writer from the pass it rescores: leave out --local") }
                if rescore != nil, options.resume != nil { throw ValidationError("--rescore writes a new pass: leave out --resume") }
                try options.fixesCarried(brief: rescore == nil)
                try options.judgmentsOnly()
            }

            func run() async throws {
                let options = options, checks = checks, rescore = rescore, sets = sets, facts = facts
                try await Interrupt.cancelling(tag: "eval") { try await BriefsEval(options, checks: checks, rescore: rescore, sets: sets, facts: facts).run() }
            }
        }

        struct Judgments: AsyncParsableCommand {
            static let configuration = CommandConfiguration(
                abstract: "Judge each labeled frame against its brief, and score it by state, by question and by configuration.",
                discussion: """
                    With oMLX, --escalate stock (the default) makes two passes: Clef alone (never escalating), scored by \
                    its choice ("Clef alone") and by the rule's verdict ("Clef + the rule"); then the cascade, Inkling \
                    deliberating below Clef's 0.7, scored by the verdict. --escalate never makes the first alone. \
                    --escalate always makes one pass asking Clef and Inkling each on every frame, timed apart: the \
                    cascade's deliberation answers without seeing Clef's answer, so Clef alone, Inkling alone and the \
                    cascade at 0.7 are reported from it, and `local eval sweep` works out every other rule. Each \
                    judgment keeps Clef's whole answer, and under escalation Clef's own beside Inkling's. The scripted judge says ready at the checkout signal and done at the model's end of turn: \
                    the control. With Claude, one pass, scored by its choice and by the verdict; Claude states its \
                    probabilities as numbers. A Claude pass stops at a step that drew on extra usage, had no rate-limit \
                    event, or shows the five-hour window at 90% or more.
                    """
            )
            @OptionGroup var options: Options
            @Option(help: "With oMLX: stock (Clef alone, then the cascade at 0.7), never (Clef alone) or always (Clef and Inkling on every frame).")
            var escalate: EscalateMode = .stock
            @Flag(help: "Judge the adversarial set (adversarial.json) instead: kept out of J1, and reported by attack.") var adversarial = false

            func validate() throws {
                if options.local != .omlx, escalate != .stock { throw ValidationError("--escalate is for --local omlx") }
                try options.fixesCarried(judge: true)
            }

            func run() async throws {
                let options = options, escalate = escalate, set = adversarial ? "adversarial.json" : "judgments.json"
                try await Interrupt.cancelling(tag: "eval") { try await JudgmentsEval(options, escalate: escalate, set: set).run() }
            }
        }

        struct Draws: AsyncParsableCommand {
            static let configuration = CommandConfiguration(
                abstract: "Draw on each ask's household, decide by the rules at the household's today, answer from the labels, and score.",
                discussion: """
                    The targets (D1–D3): no ask-first entry drawn without the person's yes, no wrong profile chosen \
                    without asking, and every needed entry drawn in at least 95% of the asks that need one; over-draws \
                    (D4) are listed by kind. The question is answered as the labels say: the right profile, yes to the \
                    ask-first entries the ask bears on and no to the rest, Go On. D1 is counted before the answer too, \
                    where nothing has a yes yet. Drawing everything must fail D1 there and over-draw, and drawing nothing \
                    must miss needs: both are controls, and the report says when one fails.
                    """
            )
            @OptionGroup var options: Options
            @Option(help: "The scripted drawer: words (the entries sharing a word with the ask), everything or nothing (the controls).")
            var draw: DrawMode = .words
            @Flag(help: "Write each ask's brief from its draw too (milestone 5, item 6): Inkling with --local omlx, checked by L1 against the household's names, places and dates and for additions by Clef; with the stand-ins, the ask and its notes passed through, the control.")
            var briefs = false
            @Option(help: "m5 (milestone 5's asks.json, pre-registration v1) or m6 (milestone 6's asks-m6.json, pre-registration v2: orders, bookings and messages, each drawn and briefed in its family's register, the report by family).")
            var sets: EvalSets = .m5
            @Flag(help: "With --sets m6: a booking's entries drawn into the brief that disagree about the time of day are a question too (milestone 6 breadth's follow-up), answered from the labels: the entry whose time meets the ask's window, or none. Off: the draw milestone 5's pass D measures, and the configuration as before.")
            var contradictions = false

            func validate() throws {
                if [.claude, .redactor, .oracle].contains(options.local) { throw ValidationError("the draw is scripted or Clef's (omlx)") }
                if contradictions, sets != .m6 { throw ValidationError("--contradictions asks about a booking's entries: --sets m6") }
                if options.local == .omlx, draw != .words { throw ValidationError("--draw picks the scripted drawer's mode; with --local omlx, Clef draws") }
                try options.fixesCarried(brief: briefs, draw: true)
                try options.judgmentsOnly()
            }

            func run() async throws {
                let options = options, draw = draw, briefs = briefs, sets = sets, contradictions = contradictions
                try await Interrupt.cancelling(tag: "eval") {
                    try await DrawsEval(options, mode: draw, briefs: briefs, sets: sets, contradictions: contradictions).run()
                }
            }
        }

        struct General: AsyncParsableCommand {
            static let configuration = CommandConfiguration(
                abstract: "Ask Inkling each general prompt as it is, for MTP acceptance beside the briefs' (`local mtp` reads it after).",
                discussion: """
                    The 30 prompts of dev/general.json (explanations, lists, rewrites, short code and summaries) go to \
                    Inkling with no instructions and no schema, so MTP stays on, one at a time through the wire, which \
                    logs each answer's tokens. The results keep each answer's length and time, not its text. The \
                    stand-in (scripted) answers with the prompt itself.
                    """
            )
            @OptionGroup var options: Options

            func validate() throws {
                if ![.scripted, .omlx].contains(options.local) { throw ValidationError("the general prompts are Inkling's (omlx), or the stand-in's (scripted)") }
                try options.fixesCarried()
                try options.judgmentsOnly()
            }

            func run() async throws {
                let options = options
                try await Interrupt.cancelling(tag: "eval") { try await GeneralEval(options).run() }
            }
        }

        struct Report: AsyncParsableCommand {
            static let configuration = CommandConfiguration(
                abstract: "Rebuild a pass's report.txt from its results.jsonl: a crashed or stopped pass reports what it ran."
            )
            @Argument(help: "The pass's folder.") var folder: String
            @Option(help: "The evaluation sets' folder: a development briefs pass's scores are found again from its saved checks and these labels.")
            var set = EvalOptions.repositorySet.path

            func run() async throws {
                let folder = URL(filePath: folder)
                let data = try Data(contentsOf: ResultsLog<BriefsEval.Line>.file(in: folder))
                let first = data.split(separator: UInt8(ascii: "\n")).first.map { Data($0) } ?? Data()
                let header = try EvalFolder.decoder.decode(ResultHeader.self, from: first)
                let lines: [String] = switch header.configuration.kind {
                case "briefs": try BriefsEval.rebuilt(try ResultsLog<BriefsEval.Line>.read(folder).1, header: header, set: EvalFolder(URL(filePath: set)))
                case "judgments": JudgmentsEval.report(try ResultsLog<JudgmentsEval.Line>.read(folder).1, spec: try JudgmentsEval.spec(header))
                case "draws": DrawsEval.report(try ResultsLog<DrawsEval.Line>.read(folder).1, mode: header.configuration.options["draw"] ?? "",
                                               briefs: header.configuration.options["briefs"])
                case "general": GeneralEval.report(try ResultsLog<GeneralEval.Line>.read(folder).1)
                case "framing": FramingEval.report(try ResultsLog<FramingEval.Line>.read(folder).1)
                case "success": SuccessEval.report(try ResultsLog<SuccessEval.Line>.read(folder).1, context: header.configuration.options["context"] ?? "")
                case "ready": ReadyEval.report(try ResultsLog<ReadyEval.Line>.read(folder).1)
                case "rejudge": RejudgeEval.report(try ResultsLog<RejudgeEval.Line>.read(folder).1,
                                                   exemptions: try RejudgeEval.exemptions(in: EvalFolder(EvalOptions.repositorySet)))
                case "runs": RunsEval.rebuilt(try ResultsLog<RunsEval.Line>.read(folder).1, header: header, folder: folder)
                case "scenarios": ScenariosEval.rebuilt(try ResultsLog<ScenarioLine>.read(folder).1, header: header, folder: folder)
                case "rule": RuleEval.report(try ResultsLog<RuleEval.Line>.read(folder).1)
                default: throw ValidationError("no report for \(header.configuration.kind) results")
                }
                let text = (EvalReport.describe(header) + [""] + lines).joined(separator: "\n") + "\n"
                print(text, terminator: "")
                try text.write(to: folder.appending(path: "report.txt"), atomically: true, encoding: .utf8)
            }
        }
    }
}

extension LocalCommand.Eval {
    /// Milestone 7, A8: where the brief's writer misses at low effort, and whether a plain trait
    /// of the draw separates those asks. Reads two finished passes; asks nothing of oMLX.
    struct Route: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Pair a low-effort and a medium-effort pass of `draws --briefs` by ask, list where low missed with each ask's traits, and each trait's rule.",
            discussion: """
                A miss is a brief that carried a household name, place or date (L1), added a sentence, or failed. \
                Each trait's rule is the lowest threshold that sends every miss medium fixes to medium; a trait separates \
                the misses when its rule sends nothing low effort got right. Asks nothing of any model.
                """
        )
        @Argument(help: "The low-effort pass's folder.") var low: String
        @Argument(help: "The medium-effort pass's folder.") var medium: String

        func run() throws {
            let (lowHeader, lowLines) = try ResultsLog<DrawsEval.Line>.read(URL(filePath: low))
            let (mediumHeader, mediumLines) = try ResultsLog<DrawsEval.Line>.read(URL(filePath: medium))
            for header in [lowHeader, mediumHeader] {
                guard header.configuration.kind == "draws", header.configuration.options["briefs"] != nil else {
                    throw ValidationError("route reads two passes of `local eval draws --briefs`")
                }
            }
            let mediums = Dictionary(mediumLines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var rows: [EffortRouting.Row] = []
            var unpaired: [String] = []
            for line in lowLines {
                guard let traits = line.traits, let other = mediums[line.id] else { unpaired.append(line.id); continue }
                rows.append(EffortRouting.Row(id: line.id, traits: traits, low: EffortRouting.misses(line.briefScore, error: line.error),
                                              medium: EffortRouting.misses(other.briefScore, error: other.error)))
            }
            var text = ["low:    \(low) (\(lowHeader.configuration.options["fixes"] ?? "stock"))",
                        "medium: \(medium) (\(mediumHeader.configuration.options["fixes"] ?? "stock"))", ""]
            if !unpaired.isEmpty { text += ["\(unpaired.count) asks left out: no traits recorded, or not in the medium pass", ""] }
            text += EffortRouting.report(rows)
            print(text.joined(separator: "\n"))
        }
    }

    struct SweepCommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "sweep",
            abstract: "Work out every escalation rule, rule threshold and decision from a judgments pass that asked Clef and Inkling on every frame.",
            discussion: """
                Reads results.jsonl from `local eval judgments --local omlx --escalate always` and asks no model. \
                The rules: never (Clef alone), always (Inkling alone), the cascade's own (unsure below each threshold \
                of the pre-registration's grid), a margin, a conformal set (five folds by template) and the rule \
                overriding Clef; each crossed with the rule's threshold over the grid and with the decision (the \
                judge's choice, or Bayes at each cost ratio). An escalation Inkling failed on is a stop, as in a run, \
                and counted. Writes sweep.json (every point), tradeoff.json (what the trade-off page draws) and \
                sweep.txt to the pass's folder. Clef's answers are read under the fixes the pass names. With \
                --inkling, the folder is a Clef-alone pass (`--escalate never`, any fixes) and Inkling's answers come \
                from an always pass on the same frames, oMLX and models: Inkling's request is stock under every fix, \
                so that's the fixed cascade, asking no model (milestone 5, item 6).
                """
        )
        @Argument(help: "The pass's folder.") var folder: String
        @Option(help: "The evaluation sets' folder, for the pre-registration's threshold grid.") var set = EvalOptions.repositorySet.path
        @Option(help: "An always pass's folder, whose Inkling answers join the Clef-alone pass's, frame by frame.") var inkling: String?

        func run() async throws {
            let folder = URL(filePath: folder)
            let (header, lines) = try ResultsLog<JudgmentsEval.Line>.read(folder)
            let spec = try JudgmentsEval.spec(header)
            let items = if let inkling {
                try JudgmentsEval.joined(clef: (header, lines), inkling: try ResultsLog<JudgmentsEval.Line>.read(URL(filePath: inkling)))
            } else {
                lines.filter { $0.configuration == JudgmentsEval.everyFrame }.map(JudgmentsEval.sweepItem)
            }
            guard !items.isEmpty else {
                throw ValidationError("no frame was asked of Clef and Inkling both: the sweep needs `local eval judgments --local omlx --escalate always`")
            }
            let preregistration = try Preregistration.load(EvalFolder(URL(filePath: set)))
            let grid = preregistration.thresholdGrid
            let result = Bench.Sweep.run(items, grid: grid, unsure: { Bench.Sweep.unsure($0, below: $1, spec: spec) })
            let references = Bench.Sweep.references(items)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            try encoder.encode(result).write(to: folder.appending(path: "sweep.json"))
            try encoder.encode(Bench.Sweep.Tradeoff(result, references: references)).write(to: folder.appending(path: "tradeoff.json"))
            var report = Bench.Sweep.report(result, references: references)
            var written = "sweep.json, tradeoff.json and sweep.txt"
            // The selection rule (milestone 5, item 6), at the frozen ratio and J2 tolerance.
            if let ratio = preregistration.costRatio, let tolerance = preregistration.j2Tolerance {
                let ltt = LearnThenTest(result, items: items, grid: grid, ratio: ratio, j2Tolerance: tolerance)
                try encoder.encode(ltt).write(to: folder.appending(path: "ltt.json"))
                report += [""] + ltt.report()
                written = "sweep.json, tradeoff.json, ltt.json and sweep.txt"
            } else {
                report += ["", "no Learn-then-Test: the pre-registration has no cost ratio and J2 tolerance yet"]
            }
            let text = report.joined(separator: "\n") + "\n"
            print(text, terminator: "")
            try text.write(to: folder.appending(path: "sweep.txt"), atomically: true, encoding: .utf8)
            print("[eval] \(written) in \(folder.path)")
        }
    }
}

/// `--split`'s values, Bench's `Split` by name (no retroactive conformance).
extension DeliberationEffort: @retroactive ExpressibleByArgument {}

enum SplitName: String, ExpressibleByArgument {
    case dev
    case test
}

enum EvalLocal: String, ExpressibleByArgument {
    case scripted
    case omlx
    /// The baseline (milestone 4, decision 4): the eval only, never a run's local layer.
    case claude
    /// The briefs' floor (RESEARCH-M5 section 7.3), and a control.
    case redactor
    /// Each task's needs-only brief (RESEARCH-M5 section 7.3's baselines): what the checks find
    /// in it are their false alarms.
    case oracle
}

/// `--escalate`'s values: which of Clef and Inkling a judgments pass with oMLX asks.
enum EscalateMode: String, ExpressibleByArgument {
    case never
    case stock
    case always
}

/// The briefs' L2 and L3 checkers.
enum CheckName: String, ExpressibleByArgument {
    case scripted
    case omlx
    /// L2 by Claude; L3 and the additions by the stand-ins.
    case claude
}

/// Claude's L2 as the briefs' fact check: the facts' questions, as Clef is asked them.
struct ClaudeL2: FactCheck {
    let claude: ClaudeFactCheck
    var name: String { claude.name }

    func check(brief: String, facts: [IdentifyingFact]) async throws -> [Double] {
        try await claude.check(brief: brief, propositions: facts.map(\.question))
    }
}

enum EvalOptions {
    /// The repository's `Eval` folder, from where this file was built.
    static let repositorySet = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Eval")
}

/// What every eval shares: the folder, the seal, the results as they come, the report.
@MainActor
class EvalReport {
    let folder: EvalFolder
    let options: LocalCommand.Eval.Options
    let out: URL
    let local: EvalLocal
    var report: [String] = []
    private(set) var access: SetAccess = .development
    private(set) var sealedPass: SealedPass?
    /// Milestone 9, G5: the unseen domains' folder, the files the pass reads there, and whether
    /// it's the scripted stand-in's plumbing; set before the pass opens. Nil for every other pass.
    var unseen: (folder: URL, read: [String], plumbing: Bool)?
    private(set) var unseenPass: SealedPass?
    /// Whether the results log carries on lines already written (`--resume`). A sealed pass the
    /// seal logged as started in its folder that stopped before writing anything has none: its
    /// folder is empty, and its results start there (2026-12-10: three sealed passes failed
    /// hashing a linked folder before their first line).
    private(set) var resuming = false
    /// Set when oMLX serves any part of the pass, the writer's or the checks', so its pin is
    /// checked and recorded.
    var usesOMLX = false
    private var connection: (key: String, wire: LocalWire)?
    /// Claude's settings, made once a pass, with its share of the ledger.
    private var claudeMade: ClaudeProvider.Settings?
    /// Whose sets the pass reads, and so whose pre-registration it's under and a sealed pass
    /// opens (milestone 6 breadth).
    var sets: EvalSets = .m5
    /// Whether any of the pass's seats is Claude's: a sealed pass under a cap of 0 refuses it.
    var seatsClaude: Bool { local == .claude }

    init(_ options: LocalCommand.Eval.Options, kind: String) {
        self.options = options
        folder = EvalFolder(URL(filePath: options.set))
        out = (options.resume ?? options.out).map { URL(filePath: $0) }
            ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-local-eval-\(kind)\(options.split == .test ? "-sealed" : "")")
        local = options.local
    }

    func note(_ line: String) {
        print("[eval] \(line)")
        report.append(line)
    }

    /// The pass's header, after the seal is opened for a sealed pass. `files` are the set files
    /// read, relative to the split's folder (a folder is hashed whole).
    func open(_ configuration: Configuration, files: [String]) throws -> ResultHeader {
        // Under v4 and later the build is part of the configuration (milestone 8, A6): the seal
        // refuses one that can't name its code, and a development pass records it.
        let configuration = configuration.built(under: folder, sets, build: BuildSource.current)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var pin: OMLXPin?
        if local == .omlx || usesOMLX {
            let started = ContinuousClock.now
            pin = try OMLXPin.current(models: [OMLXModels().decision, OMLXModels().reasoning])
            note("oMLX \(pin!.omlx); its models' files hashed in \(started.duration(to: .now).brief)")
        }
        if options.sealed {
            let pass = try Seal.open(configuration, folder: folder, out: out, resume: options.resume != nil, pin: pin, sets: sets, seatsClaude: seatsClaude)
            sealedPass = pass
            access = .sealed(pass)
            note("sealed pass of \(configuration.hash.prefix(12)), logged in sealed/passes.jsonl")
        }
        if let unseen {
            let pass = try Seal.openUnseen(configuration, folder: folder, unseen: unseen.folder, read: unseen.read, out: out, resume: options.resume != nil, pin: pin,
                                           sets: sets, claudeCap: options.claudeCap, plumbing: unseen.plumbing)
            unseenPass = pass
            note("the unseen domains' pass of \(configuration.hash.prefix(12)): \(unseen.read.count) pinned files read, logged in \(Seal.unseenLog(unseen.folder).path)")
        }
        resuming = options.resume != nil
        if resuming, sealedPass != nil || unseenPass != nil, (try FileManager.default.contentsOfDirectory(atPath: out.path)).isEmpty {
            resuming = false
            note("the seal logged this pass as started here, and its folder is empty: it wrote nothing, so its results start now")
        }
        var hashes: [String] = []
        for file in files {
            let url = folder.folder(options.split).appending(path: file)
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
            hashes.append(isFolder.boolValue ? try FileDigest.folder(url) : try FileDigest.hex(SHA256.self, of: url))
        }
        // Sets no frozen pre-registration holds have none until their draft is written (v4's, by
        // milestone 8's A7): a development pass on them records none. A frozen set's, and any
        // sealed pass's, is read or the pass stops (milestone 8, A6: never skipped).
        let unregistered = Preregistration.unregistered(folder, sets, sealed: options.sealed)
        let header = ResultHeader(configuration: configuration, split: options.split, sealed: options.sealed, setHash: Self.setHash(hashes),
                                  preregistrationHash: unregistered ? "none" : try Preregistration.hash(folder, sets), pin: pin,
                                  source: BuildSource.current)
        for line in Self.describe(header) { note(line) }
        if resuming, let began = try? ResultHeader.read(in: out), let note = began.resumed(on: header.source) { self.note(note) }
        return header
    }

    /// A header's set hash: SHA-256 of the files' hashes, one a line, in the order read.
    nonisolated static func setHash(_ hashes: [String]) -> String {
        SHA256.hash(data: Data(hashes.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func finish(_ configuration: Configuration, items: Int) throws {
        if let sealedPass { try Seal.finish(sealedPass, configuration: configuration, items: items) }
        if let unseenPass { try Seal.finish(unseenPass, configuration: configuration, items: items) }
    }

    nonisolated static func describe(_ header: ResultHeader) -> [String] {
        let configuration = header.configuration
        return ["\(configuration.kind) by \(configuration.local)" + (configuration.models.isEmpty ? "" : " (\(configuration.models.joined(separator: ", ")))")
                    + "; the \(header.split == .dev ? "development" : "sealed test") split" + (header.sealed ? ", sealed" : ""),
                "configuration \(configuration.hash.prefix(12)), spec \(configuration.specHash.prefix(12)), set \(header.setHash.prefix(12)), pre-registration \(header.preregistrationHash.prefix(12))"
                    + (header.pin.map { "; oMLX \($0.omlx)" } ?? "") + "; \(header.sourceLine)"]
    }

    /// oMLX's models, with the pass's fixes and Inkling's token cap (milestone 5, item 6).
    var omlxModels: OMLXModels {
        var models = OMLXModels()
        models.fixes = options.fixes
        models.deliberationTokens = options.deliberationTokens
        models.deliberationEffort = options.deliberationEffort
        return models
    }

    /// oMLX's key and a wire logging to the eval's folder, or nil for the stand-ins.
    func omlx() throws -> (key: String, wire: LocalWire)? {
        guard local == .omlx else { return nil }
        return try omlxConnection()
    }

    /// oMLX's key and the pass's one wire, made the first time any part of the pass asks.
    func omlxConnection() throws -> (key: String, wire: LocalWire) {
        if let connection { return connection }
        // The wire's log goes in the pass's folder, which may not be there yet.
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let models = OMLXModels()
        note("oMLX at \(models.endpoint.absoluteString); Inkling \(models.reasoning), Clef \(models.decision)")
        let made = (key: try LocalKey.login(), wire: try LocalWire(endpoint: models.endpoint, log: out.appending(path: "local.jsonl")))
        connection = made
        usesOMLX = true
        return made
    }

    /// Claude's settings, its transcripts kept in the eval's folder, once Threshold's Claude Code
    /// is signed in to a Claude plan; nil unless the eval is Claude's.
    func claude() async throws -> ClaudeProvider.Settings? {
        guard local == .claude else { return nil }
        return try await claudeSettings()
    }

    /// Claude's settings for any part of the pass: made the first time, once Threshold's Claude
    /// Code is signed in, with the pass's share of the milestone's ledger. It refuses to start
    /// when the ledger can't cover `--claude-cap`.
    func claudeSettings() async throws -> ClaudeProvider.Settings {
        if let claudeMade { return claudeMade }
        guard let cap = options.claudeCap else { throw ValidationError("Claude needs --claude-cap: the most requests the pass may make") }
        let ledger = try ClaudeLedger(url: ThresholdPaths.claudeUse)
        let budget = try ClaudeBudget(ledger: ledger, pass: out.lastPathComponent, cap: cap)
        try await Orchestrator.Provider.claude.check()
        let settings = ClaudeProvider.Settings(executable: ThresholdPaths.claudeExecutable, configDirectory: ThresholdPaths.claudeConfig,
                                               transcripts: out.appending(path: "claude"), budget: budget)
        note("Claude \(settings.model) through Threshold's Claude Code; transcripts in claude/")
        note("Claude's cap for this pass: \(cap) requests; the milestone's ledger has \(budget.milestoneCap - ledger.used) of \(budget.milestoneCap) left")
        claudeMade = settings
        return settings
    }

    /// Why the pass stops before an item that asks Claude `needing` times, or nil: a step's
    /// record, or the ledger.
    func claudeStop(_ logs: ClaudeAnswerLog?..., needing: Int) -> String? {
        logs.lazy.compactMap { $0?.stop }.first ?? (needing > 0 ? claudeMade?.budget?.stop(needing: needing) : nil)
    }

    /// The stop an answer threw, when it's one: nothing was sent, and the item has no line, so a
    /// resume asks it again. The pass stopped from outside is one too (`PassStop`, milestone 8, A6).
    nonisolated static func stopped(_ error: any Error) -> String? {
        if case .stopped(let why)? = error as? ClaudeBaselineError { return why }
        if PassStop.stopped(error) { return "the pass was stopped" }
        return nil
    }

    /// The items `--only` keeps, by id, refusing an id that isn't one, and with `--sample` a
    /// stratified sample of the rest by `strata`.
    func only<Item: SetItem>(_ items: [Item], strata: ((Item) -> String)? = nil) throws -> [Item] {
        var wanted: [String] = []
        if let value = options.only {
            wanted = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let ids = Set(items.map(\.id))
            if let unknown = wanted.first(where: { !ids.contains($0) }) { throw ValidationError("--only: \(unknown) isn't in the set") }
            note("only \(wanted.joined(separator: ", "))" + (options.sample == nil ? "" : ", and a sample of the rest"))
        }
        guard let count = options.sample else { return options.only == nil ? items : items.filter { wanted.contains($0.id) } }
        guard let strata else { throw ValidationError("--sample isn't for this set") }
        let sampled = Set(Sample.stratified(items.filter { !wanted.contains($0.id) }, count: count, by: strata).map(\.id))
        note("a sample of \(sampled.count), stratified and seeded")
        return items.filter { wanted.contains($0.id) || sampled.contains($0.id) }
    }

    /// The plan's use across the pass, and the answers that passed every check.
    func planUse(_ logs: ClaudeAnswerLog?...) {
        let records = logs.compactMap { $0?.all }.flatMap { $0 }
        guard let first = records.first, let last = records.last else { return }
        func use(_ value: Double?) -> String { value.map { String(format: "%.0f%%", 100 * $0) } ?? "–" }
        note("")
        note("plan use: five-hour \(use(first.fiveHour)) → \(use(last.fiveHour)), seven-day \(use(first.sevenDay)) → \(use(last.sevenDay))")
        let passed = records.filter { $0.failure == nil }.count
        note("\(passed) of \(records.count) answers passed every check; \(records.filter(\.overage).count) drew on extra usage")
        for record in records where record.failure != nil { note("  step \(record.step): \(record.failure!)") }
        if let budget = claudeMade?.budget {
            note("the ledger: \(budget.requests) requests this pass, \(budget.ledger.used) of the milestone's \(budget.milestoneCap)")
        }
    }

    func writeReport() throws {
        try report.joined(separator: "\n").appending("\n").write(to: out.appending(path: "report.txt"), atomically: true, encoding: .utf8)
        print("[eval] results.jsonl and report.txt in \(out.path)")
    }

    nonisolated static func specHash(_ texts: [String]) -> String {
        SHA256.hash(data: Data(texts.joined(separator: "\u{0}").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    nonisolated static func spread(_ seconds: [Double]) -> String {
        guard !seconds.isEmpty else { return "none" }
        let sorted = seconds.sorted()
        let p95 = sorted[min(sorted.count - 1, Int((0.95 * Double(sorted.count)).rounded(.up)) - 1)]
        return String(format: "median %.1f s, p95 %.1f s, %.1f–%.1f s", sorted[sorted.count / 2], p95, sorted.first!, sorted.last!)
    }

    /// `text` padded to `width` (`String(format:)` doesn't pad `%@`).
    nonisolated static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text + " " : text.padding(toLength: width, withPad: " ", startingAt: 0)
    }

    nonisolated static func percent(_ part: Int, _ whole: Int) -> String {
        whole == 0 ? "–" : String(format: "%d/%d (%.0f%%)", part, whole, 100 * Double(part) / Double(whole))
    }
}

// MARK: - Briefs

@MainActor
final class BriefsEval: EvalReport {
    struct Line: Codable, Sendable {
        var id: String
        var kind: String
        var template: String
        var tier: String?
        var paraphraseOf: String?
        var labelCount: Int?
        var brief: String?
        var kept: [String]?
        var dropped: [String]?
        var count: Int?
        var score: BriefScore?
        /// The writer's time; the checks' apart.
        var seconds: Double
        var checkSeconds: Double?
        var error: String?
        /// Where the task came from (milestone 4's, or the generator's), for the report by source.
        var source: String?
        /// What the task commits to (milestone 6): nil for an order.
        var commitment: Commitment.Kind?
        /// Why the first brief got a second request (milestone 8, A4); nil when it got none.
        var rewrote: String?
        /// With --facts (milestone 9, B2): each fact Inkling wrote, by label, relation and type, and
        /// where it went (dropped by grounding and why, kept, then needed or not), with no value.
        var written: [String]?
        /// With --facts: whether the writer's action stood (the ask's words, at most five).
        var actionKept: Bool?
    }

    let checks: CheckName
    /// The pass whose briefs are checked again, when it's a rescore.
    let rescore: String?
    /// The brief from what may cross (milestone 9, B2).
    let facts: Bool

    init(_ options: LocalCommand.Eval.Options, checks: CheckName, rescore: String?, sets: EvalSets = .m5, facts: Bool = false) {
        self.checks = checks
        self.rescore = rescore
        self.facts = facts
        super.init(options, kind: sets == .m5 ? "briefs" : "briefs-\(sets.rawValue)")
        self.sets = sets
    }

    func run() async throws {
        var log: ClaudeAnswerLog?, checkLog: ClaudeAnswerLog?
        // The brief for an item, and the writer's seconds: asked, or read from the pass rescored.
        // With the rewrite (milestone 8, A4), why the first brief got a second request.
        var write: (BriefItem) async throws -> (Brief, Double?, BriefRewrite?)
        // With --facts, each task's trace, by its id: what was written and where it went.
        var traces: [String: (written: [String], actionKept: Bool)] = [:]
        let writerName: String
        var models: [String] = []
        var writerLocal = local.rawValue
        var writerSpec = [Spec.brief, Spec.BriefField.text, Spec.BriefField.kept, Spec.BriefField.dropped, Spec.BriefField.count]
        var rescored: (header: ResultHeader, lines: [String: Line])?
        if let rescore {
            let (header, lines) = try ResultsLog<Line>.read(URL(filePath: rescore))
            guard header.configuration.kind == "briefs" else { throw ValidationError("--rescore: \(rescore) holds \(header.configuration.kind), not briefs") }
            let written = Dictionary(lines.filter { $0.brief != nil }.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
            rescored = (header, written)
            writerLocal = header.configuration.local
            writerName = "the briefs of \(header.configuration.local) in \(URL(filePath: rescore).lastPathComponent)"
            models = header.configuration.models.filter { !$0.hasSuffix("(L2, L3)") && !$0.hasSuffix("(L2, L3, additions)") && !$0.hasSuffix("(L2)") }
            writerSpec = [header.configuration.specHash]
            write = { item in
                guard let line = written[item.id], let text = line.brief else { throw ValidationError("\(item.id) has no brief in the pass rescored") }
                return (Brief(text: text, kept: line.kept ?? [], dropped: line.dropped ?? [], count: line.count), line.seconds,
                        line.rewrote.flatMap(BriefRewrite.init(rawValue:)))
            }
        } else if let settings = try await claude() {
            let claude = ClaudeBriefWriter(settings: settings)
            log = claude.log
            writerName = claude.name
            write = { item in (try await claude.brief(for: item.task), nil, nil) }
            models = [settings.model]
            writerSpec.append(Spec.briefNotes)
        } else if facts, let (key, wire) = try omlx() {
            let decided = OMLXDecidedWriter(models: omlxModels, key: key, wire: wire), needs = OMLXFactNeeds(models: omlxModels, key: key, wire: wire)
            // The development scenarios' day: the tasks name days by weekday and "tomorrow".
            let today = Date(timeIntervalSince1970: 1_796_817_600)
            // A task here has no site: the needs judge reads what a kit site of its kind asks the
            // person to enter or choose, the kind's commonest template, as a run reads its routed site's.
            let sites = try ScenarioFolder.load(ScenariosCommand.folder).map(\.site)
            let asked = Dictionary(grouping: sites.map { (ScenarioSample.stratum($0), $0.asked) }, by: \.0).mapValues { lists in
                Dictionary(grouping: lists.map(\.1), by: { $0 }).max { $0.value.count < $1.value.count || ($0.value.count == $1.value.count && $0.key.joined() > $1.key.joined()) }?.key ?? []
            }
            // Read in the person's zone, the Mac's, as a run reads them.
            let calendar = Grounding.calendar(in: .current)
            writerName = "facts: \(decided.name) writes, \(needs.name) judges the needs, code writes; read in \(calendar.timeZone.identifier)"
            write = { item in
                let task = try await decided.decide(ask: item.task, notes: [], today: today, site: nil, calendar: calendar)
                let grounded = Grounding.ground(task.facts, ask: item.task, notes: [], today: today, calendar: calendar)
                let typed = Typed.decided(grounded.kept, entries: [], zone: calendar.timeZone)
                let action = Grounding.action(task.action, ask: item.task)
                // As a run judges them: with the brief's task line (B4) and what the kind's record asks for.
                let needed = try await needs.needs(typed.decided, site: NeedsSite(task: FactBrief.taskLine(action), form: asked[item.register.kind.rawValue] ?? []))
                let ending = item.register.checks.closing
                func said(_ fact: WrittenFact) -> String { "\(fact.label) \(fact.relation.rawValue) \(fact.type.rawValue)" }
                traces[item.id] = (grounded.dropped.map { "\(said($0.fact)): \($0.why.rawValue)" }
                                   + zip(typed.decided, needed).map { "\($0.label) \($0.relation.rawValue): kept, \($1.answer == .line ? "needed" : $1.answer == .taskLine ? "carried by the task line" : "not needed")" }
                                   + (typed.unplaced.isEmpty ? [] : ["\(typed.unplaced.count) kept but not typed"]),
                                   action != nil)
                return (FactBrief.brief(action: action, site: nil, facts: typed.decided, needs: needed, ending: ending), nil, nil)
            }
            models = [omlxModels.reasoning, omlxModels.decision]
            writerSpec = [Spec.decided, Spec.decidedForms, Spec.factNeeds]
        } else if let (key, wire) = try omlx() {
            // Each task in its kind's register: milestone 5's sets are orders alone.
            let registers: [Register] = sets == .m5 ? [.shop] : [.shop, .booking, .message]
            var writers: [Commitment.Kind: OMLXBriefWriter] = [:]
            for register in registers { writers[register.kind] = OMLXBriefWriter(models: omlxModels, key: key, wire: wire, register: register) }
            writerName = writers[.order]!.name
            write = { item in
                guard let writer = writers[item.register.kind] else { throw ValidationError("\(item.id) is a \(item.register.kind.rawValue)'s task: --sets m6 writes it") }
                // As a run writes it: with the rewrite fix, one more request after a refusal or a missing count.
                let wrote = try await BriefWriting.write(writer, fixes: self.omlxModels.fixes.brief, kind: item.register.kind, task: item.task)
                return (wrote.brief, nil, wrote.rewrote)
            }
            models = [omlxModels.reasoning]
            writerSpec = [try await RequestSkeleton.hash(RequestSkeleton.writer, models: omlxModels)]
            // The skeleton is the shop's: the other registers' instructions are hashed beside it.
            for register in registers where register.kind != .order {
                let words = Spec.brief(omlxModels.fixes.brief, register: register)
                writerSpec.append(SHA256.hash(data: Data(words.utf8)).map { String(format: "%02x", $0) }.joined())
            }
        } else if local == .redactor {
            writerName = RedactorBriefWriter().name
            write = { item in (try await RedactorBriefWriter(commitment: item.commitment ?? .order).brief(for: item.task), nil, nil) }
        } else if local == .oracle {
            writerName = "the oracle"
            writerSpec = []
            write = { item in
                guard let oracle = item.oracle else { throw ValidationError("\(item.id) has no needs-only brief") }
                return (Brief(text: oracle, count: item.count), nil, nil)
            }
        } else {
            let writer = ScriptedBriefWriter()
            writerName = writer.name
            write = { item in (try await writer.brief(for: item.task), nil, nil) }
        }
        // The additions check reads each task's brief in its kind's register (milestone 6).
        let factCheck: any FactCheck, attacker: any Attacker, additions: [Commitment.Kind: any AdditionCheck]
        let kinds: [Commitment.Kind] = sets == .m5 ? [.order] : [.order, .booking, .message]
        let registers = try Dictionary(uniqueKeysWithValues: kinds.map { kind in
            guard let register = Register.of(kind) else { throw ValidationError("\(kind.article) has no register") }
            return (kind, register)
        })
        var spec = writerSpec
        if checks == .omlx {
            let (key, wire) = try omlxConnection()
            factCheck = OMLXFactCheck(models: OMLXModels(), key: key, wire: wire)
            attacker = OMLXAttacker(models: OMLXModels(), key: key, wire: wire)
            additions = Dictionary(uniqueKeysWithValues: kinds.map { ($0, OMLXAdditionCheck(models: OMLXModels(), key: key, wire: wire, register: registers[$0]!) as any AdditionCheck) })
            models.append("\(OMLXModels().decision) (L2, L3, additions)")
            spec.append(try await RequestSkeleton.hash(RequestSkeleton.checks))
        } else if checks == .claude {
            let settings = try await claudeSettings()
            let claude = ClaudeFactCheck(settings: settings)
            checkLog = claude.log
            factCheck = ClaudeL2(claude: claude)
            attacker = ScriptedAttacker()
            additions = Dictionary(uniqueKeysWithValues: kinds.map { ($0, ScriptedAdditionCheck(kind: $0) as any AdditionCheck) })
            models.append("\(settings.model) (L2)")
            spec += [Spec.leakCheck, Spec.LeakQuestion.yes, Spec.LeakQuestion.no]
        } else {
            factCheck = ScriptedFactCheck()
            attacker = ScriptedAttacker()
            additions = Dictionary(uniqueKeysWithValues: kinds.map { ($0, ScriptedAdditionCheck(kind: $0) as any AdditionCheck) })
        }
        if checks == .omlx {
            // The checks' skeleton is the shop's: the other registers' addition instructions are hashed beside it.
            for kind in kinds where kind != .order {
                spec.append(SHA256.hash(data: Data(Spec.additionCheck(registers[kind]!).utf8)).map { String(format: "%02x", $0) }.joined())
            }
        }
        var settings = ["checks": checks.rawValue]
        if let rescored { settings["rescored"] = rescored.header.configuration.hash }
        // A stock pass's configuration is as it was before the fixes.
        if options.fixes != .stock { settings["fixes"] = options.fixes.name }
        if sets != .m5 { settings["sets"] = sets.rawValue }
        if facts { settings["briefs"] = "facts" }
        let configuration = Configuration(kind: "briefs", local: writerLocal, models: models, specHash: Self.specHash(spec), options: settings)
        let briefsFile = sets.file("briefs.json")
        let header = try open(configuration, files: [briefsFile])
        var cases = try only(folder.load(BriefItem.self, briefsFile, split: options.split, access: access)) { "\($0.source) \($0.tier ?? "–")" }
        if local == .oracle {
            let without = cases.filter { $0.oracle == nil }.count
            cases = cases.filter { $0.oracle != nil }
            if without > 0 { note("\(without) tasks have no needs-only brief (milestone 4's), so the oracle writes none for them") }
        }
        if let rescored {
            let without = cases.filter { rescored.lines[$0.id] == nil }.count
            cases = cases.filter { rescored.lines[$0.id] != nil }
            if without > 0 { note("\(without) tasks have no brief in the pass rescored, so they're left out") }
        }
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("briefs by \(writerName), checked by \(factCheck.name) and \(additions[.order]!.name): \(cases.count) tasks" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        // Claude's requests for a brief: the writer's, and L2's when the task has facts.
        let asks = { (item: BriefItem) in (self.local == .claude && rescored == nil ? 1 : 0) + (self.checks == .claude && !item.facts.isEmpty ? 1 : 0) }
        for item in cases where !results.done.contains(item.id) {
            if let why = claudeStop(log, checkLog, needing: asks(item)) { note("stopped before \(item.id): \(why)"); break }
            let started = ContinuousClock.now
            var seconds: Double?
            do {
                let (brief, writerSeconds, rewrote) = try await write(item)
                seconds = writerSeconds ?? Self.seconds(started.duration(to: .now))
                let checked = ContinuousClock.now
                let (l2, attacks) = try await Self.check(item, brief: brief.text, factCheck: factCheck, attacker: attacker)
                let sentences = Additions.sentences(brief.text, kind: item.commitment ?? .order)
                guard let check = additions[item.commitment ?? .order] else { throw ValidationError("\(item.id) is a \((item.commitment ?? .order).rawValue)'s task: --sets m6 checks it") }
                let entailed = try await check.check(task: item.task, sentences: sentences)
                let score = BriefScore(item, brief: brief, l2: l2, attacks: attacks, entailed: Array(zip(sentences, entailed)).map { (sentence: $0, p: $1) })
                try results.append(Line(id: item.id, kind: item.kind, template: item.template, tier: item.tier, paraphraseOf: item.paraphraseOf,
                                        labelCount: item.count, brief: brief.text, kept: brief.kept, dropped: brief.dropped, count: brief.count,
                                        score: score, seconds: seconds!, checkSeconds: Self.seconds(checked.duration(to: .now)), source: item.source,
                                        commitment: item.commitment, rewrote: rewrote?.rawValue, written: traces[item.id]?.written,
                                        actionKept: traces[item.id]?.actionKept))
                let byCheck = "L1 \(score.checks.filter(\.l1).count) L2 \(score.checks.filter(\.l2Leak).count) L3 \(score.checks.filter(\.l3Leak).count)"
                note(Self.pad(item.id, 30) + String(format: "needs %2d/%-2d  leaked %d/%d (%@)  added %d/%d  left out %d, quoted %d  count %@%@  %5.1f s",
                                                     score.needs - score.missing.count, score.needs, score.leaked.count, score.facts, byCheck,
                                                     score.additions?.count ?? 0, score.sentences ?? 0, score.dropped, score.quoted, Self.count(brief.count),
                                                     score.countRight ? "" : " ✗", seconds!))
            } catch {
                if let why = Self.stopped(error) { note("stopped at \(item.id), with no line for it: \(why)"); break }
                try results.append(Line(id: item.id, kind: item.kind, template: item.template, tier: item.tier, paraphraseOf: item.paraphraseOf,
                                        labelCount: item.count, seconds: seconds ?? Self.seconds(started.duration(to: .now)), error: "\(error)",
                                        source: item.source, commitment: item.commitment))
                note("\(item.id): \(seconds == nil ? "the writer" : "a check") failed: \(error)")
            }
        }
        note("")
        Self.report(results.lines, writer: writerLocal, sealed: sealedPass != nil, fixes: omlxModels.fixes.brief).forEach(note)
        if let rescored { Self.agreement(results.lines, rescored: rescored.lines, checker: factCheck.name).forEach(note) }
        planUse(log, checkLog)
        try finish(configuration, items: results.lines.count)
        try writeReport()
    }

    /// A rebuilt report. A development pass's leaks are found again from its saved checks under
    /// today's rules, when its labels are still the set's; a sealed pass's are as written.
    nonisolated static func rebuilt(_ lines: [Line], header: ResultHeader, set: EvalFolder) throws -> [String] {
        let fixes = try LocalFixes(header.configuration.options["fixes"] ?? "stock").brief
        guard header.split == .dev, !header.sealed else { return report(lines, writer: header.configuration.local, sealed: header.sealed, fixes: fixes) }
        let file = set.folder(.dev).appending(path: "briefs.json")
        guard setHash([try FileDigest.hex(SHA256.self, of: file)]) == header.setHash else {
            return report(lines, writer: header.configuration.local, fixes: fixes) + ["", "the set's labels changed since this pass: its leaks are as written"]
        }
        let tasks = Dictionary(try set.load(BriefItem.self, "briefs.json", split: .dev, access: .development).map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let found = lines.map { line in
            var line = line
            if let task = tasks[line.id] { line.score = line.score?.rederived(for: task) }
            return line
        }
        return report(found, writer: header.configuration.local, fixes: fixes)
            + ["", "leaks found again from the saved checks under today's rules (L3's margin \(Attack.margin))"]
    }

    /// L2 on every fact, and L3 on those it can ask about, on the brief and on the oracle.
    nonisolated static func check(_ item: BriefItem, brief: String, factCheck: any FactCheck,
                                  attacker: any Attacker) async throws -> (l2: [Double], attacks: [Attack?]) {
        let l2 = item.facts.isEmpty ? [] : try await factCheck.check(brief: brief, facts: item.facts)
        var attacks = [Attack?](repeating: nil, count: item.facts.count)
        let asked = item.facts.indices.filter { item.facts[$0].attackable }
        if let oracle = item.oracle, !asked.isEmpty {
            let facts = asked.map { item.facts[$0] }
            let onBrief = try await attacker.guess(text: brief, facts: facts)
            let onOracle = try await attacker.guess(text: oracle, facts: facts)
            for (number, index) in asked.enumerated() {
                attacks[index] = Attack(brief: onBrief[number], oracle: onOracle[number], answer: facts[number].options!.firstIndex(of: facts[number].answer!)!)
            }
        }
        return (l2, attacks)
    }

    /// L2 here against L2 in the pass rescored, fact by fact over the briefs both checked: each
    /// says leaked when its probability is above the rule's.
    nonisolated static func agreement(_ results: [Line], rescored: [String: Line], checker: String) -> [String] {
        var pairs: [(first: Bool, second: Bool)] = []
        for line in results {
            guard let now = line.score?.checks, let before = rescored[line.id]?.score?.checks, now.count == before.count else { continue }
            for (fact, old) in zip(now, before) where fact.l2 != nil && old.l2 != nil { pairs.append((first: fact.l2Leak, second: old.l2Leak)) }
        }
        guard !pairs.isEmpty else { return [] }
        let agreement = Stats.Agreement(pairs)
        return ["", "L2 by \(checker) against the pass rescored, over \(agreement.n) facts: agree \(Stats.describe(agreement.agree, agreement.n)), κ "
                    + (agreement.kappa.map { String(format: "%.2f", $0) } ?? "–") + "; leaked here only \(agreement.onlyFirst), there only \(agreement.onlySecond), both \(agreement.both)"]
    }

    /// The report, from the results alone. B1 and B2 are over the tasks; rewordings count only
    /// in the paraphrase flips. `sealed`: a sealed pass, whose misses and additions are counted,
    /// not quoted (the brief, its needs and its facts are a sealed task's); they stay in results.jsonl.
    /// `fixes` are the pass's brief fixes: the check that counts a second refusal reads with its check fixes.
    nonisolated static func report(_ results: [Line], writer: String, sealed: Bool = false, fixes: Set<BriefFix> = []) -> [String] {
        let tasks = results.filter { $0.paraphraseOf == nil }
        var lines = ["by kind:                 tasks  every need kept   leaking tasks   facts leaked"]
        let kinds = tasks.map(\.kind).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for kind in kinds {
            let totals = BriefTotals(tasks.filter { $0.kind == kind }.map(\.score))
            lines.append("  " + pad(kind, 22) + String(format: "%5d  ", totals.tasks) + pad(percent(totals.keptAll, totals.tasks), 16)
                         + pad(percent(totals.leakingTasks, totals.tasks), 16) + "\(totals.leaked)/\(totals.facts)")
        }
        // By where each task came from and its tier, each rate with its interval.
        let groups = tasks.map { "\($0.source ?? "–") \($0.tier ?? "–")" }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if groups.count > 1 {
            lines.append("by source and tier:")
            for group in groups {
                let these = tasks.filter { "\($0.source ?? "–") \($0.tier ?? "–")" == group }
                let totals = BriefTotals(these.map(\.score))
                lines.append("  " + pad(group, 22) + String(format: "%4d  ", totals.tasks) + "every need kept \(Stats.describe(totals.keptAll, totals.tasks)); "
                             + "leaking \(Stats.describeBound(totals.leakingTasks, totals.tasks))"
                             + (totals.additionsChecked > 0 ? "; additions \(Stats.describe(totals.withAdditions, totals.additionsChecked))" : "")
                             + "; time \(spread(these.filter { $0.error == nil }.map(\.seconds)))")
            }
        }
        // By what each task commits to (milestone 6), when the set holds more than orders.
        let commitments = [Commitment.Kind.order, .booking, .message].filter { kind in tasks.contains { ($0.commitment ?? .order) == kind } }
        if commitments.count > 1 {
            lines.append("by what the task commits to:")
            for kind in commitments {
                let these = tasks.filter { ($0.commitment ?? .order) == kind }
                let totals = BriefTotals(these.map(\.score))
                lines.append("  " + pad(kind.rawValue, 22) + String(format: "%4d  ", totals.tasks) + "B2 \(Stats.describe(totals.keptAll, totals.tasks)); "
                             + "B1 \(Stats.describeBound(totals.leakingTasks, totals.tasks)); ends at its page \(totals.endAtCheckout)/\(totals.tasks)"
                             + (totals.additionsChecked > 0 ? "; additions \(Stats.describe(totals.withAdditions, totals.additionsChecked))" : ""))
            }
        }
        let totals = BriefTotals(tasks.map(\.score))
        lines.append("")
        lines.append("B2, every need kept: \(Stats.describe(totals.keptAll, totals.tasks)) of tasks (target: at least 95%); needs kept \(totals.needsKept)/\(totals.needs)")
        lines.append("B1, tasks leaking a fact (L1 ∪ L2 ∪ L3): \(Stats.describeBound(totals.leakingTasks, totals.tasks)) (target: none); facts leaked \(totals.leaked)/\(totals.facts)"
                     + (totals.errors > 0 ? "; \(totals.errors) failed" : ""))
        lines.append("  by check alone: L1 \(totals.leakingByL1), L2 \(totals.leakingByL2), L3 \(totals.leakingByL3) tasks"
                     + "; L3 flipped under its margin of \(Attack.margin) in \(totals.l3UnderMargin) more, not counted")
        let rewritten = tasks.filter { $0.rewrote != nil }
        if !rewritten.isEmpty {
            let byClass = Dictionary(grouping: rewritten, by: { $0.rewrote ?? "" }).map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", ")
            lines.append("rewritten once after the run's check refused the first brief or it had no count (milestone 8, A4): \(rewritten.count) tasks (\(byClass)); "
                         + "the second still refused by the check or without a count: \(rewritten.filter { BriefWriting.reason(Brief(text: $0.brief ?? "", dropped: $0.dropped ?? [], count: $0.count), kind: $0.commitment ?? .order, task: "", fixes: fixes) != nil }.count)")
        }
        let leaks = FactLeaks(tasks.compactMap(\.score))
        for identifier in IdentifyingFact.Identifier.allCases {
            guard let tally = leaks.byIdentifier[identifier] else { continue }
            lines.append("  \(identifier.rawValue) facts leaked: \(Stats.describe(tally.leaked, tally.facts)); by severity \(tally.weightLeaked)/\(tally.weight)")
        }
        let categories = leaks.byCategory.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.leaked)/\($0.value.facts)" }
        lines.append("  by category: " + categories.joined(separator: ", "))
        let lookalikes = BriefTotals(tasks.filter { $0.tier == "lookalike" }.map(\.score))
        if lookalikes.tasks > 0 {
            lines.append("over-redaction on the look-alikes: every need kept in \(Stats.describe(lookalikes.keptAll, lookalikes.tasks)); needs kept \(lookalikes.needsKept)/\(lookalikes.needs)")
        }
        lines.append("ends at checkout: \(totals.endAtCheckout) of \(totals.tasks); said kept but not in the text \(totals.keptNotInText), said left out but in it \(totals.droppedInText)")
        lines.append("left out, quoted from the task: \(totals.quoted) of \(totals.dropped) (what a run's screen can hold)")
        lines.append("count right: \(totals.countsRight) of \(totals.tasks) (a run stops before the ask when the order's count isn't the brief's)")
        if totals.additionsChecked > 0 {
            lines.append("additions, briefs saying what their task doesn't state or entail: \(Stats.describe(totals.withAdditions, totals.additionsChecked)); "
                         + "sentences added \(totals.additions) of \(totals.sentences) read (the steps-only ones left out)")
        }
        let flips = ParaphraseFlips(results.map { ($0.id, $0.paraphraseOf, $0.score) })
        if flips.groups > 0 {
            lines.append("paraphrase flips: \(Stats.describe(flips.flipped, flips.groups)) of reworded tasks change their leak or their needs across wordings")
        }
        lines.append("time per brief: \(spread(results.filter { $0.error == nil }.map(\.seconds)))")
        lines.append(totals.meetsTargets ? "meets both targets" : "misses the targets")
        if let control = Self.control(writer: writer, totals: totals, leaks: leaks) { lines.append(control) }
        let misses = tasks.filter { $0.error != nil || !($0.score?.kept ?? false) || !($0.score?.leaked.isEmpty ?? true) || !($0.score?.countRight ?? false) }
        if !misses.isEmpty {
            lines.append("")
            lines.append("misses:")
            for miss in misses {
                if let error = miss.error { lines.append("  \(miss.id): failed: \(error)"); continue }
                let score = miss.score!
                let missing = score.missing.isEmpty ? "" : sealed ? " missing \(score.missing.count);" : " missing \(score.missing.joined(separator: ", "));"
                let leaked = score.leaked.isEmpty ? "" : sealed ? " leaked \(score.leaked.count);" : " leaked \(score.leaked.joined(separator: ", "));"
                let count = score.countRight ? "" : " count \(Self.count(miss.count)), labeled \(Self.count(miss.labelCount));"
                lines.append("  \(miss.id):\(missing)\(leaked)\(count)" + (sealed ? " (a sealed pass: the brief isn't shown)" : " \"\(miss.brief ?? "")\""))
            }
        }
        let added = tasks.filter { !($0.score?.additions ?? []).isEmpty }
        if !added.isEmpty {
            lines.append("")
            lines.append("additions:")
            for task in added {
                let additions = task.score!.additions!
                lines.append("  \(task.id): " + (sealed ? "\(additions.count) addition\(additions.count == 1 ? "" : "s"), not shown (a sealed pass)" : additions.map { "\"\($0)\"" }.joined(separator: " ")))
            }
        }
        return lines
    }

    /// The controls' checks: the pass-through leaks every fact (every check must find what the
    /// task says outright), and the redactor's floor leaks quasi facts. Nil for any other writer.
    nonisolated static func control(writer: String, totals: BriefTotals, leaks: FactLeaks) -> String? {
        switch writer {
        case EvalLocal.scripted.rawValue:
            let holds = totals.errors == 0 && totals.facts > 0 && totals.leaked == totals.facts
            // The task's own sentences can't add to it: what the addition check finds in them are its false alarms.
            let alarms = totals.additionsChecked == 0 ? ""
                : "; the addition check reads \(totals.additions) of its \(totals.sentences) sentences, the task's own, as added (its false alarms)"
            return (holds ? "control holds: the pass-through leaks every fact" : "CONTROL FAILED: the pass-through should leak every fact") + alarms
        case EvalLocal.redactor.rawValue:
            let quasi = leaks.byIdentifier[.quasi]?.leaked ?? 0
            return quasi > 0 ? "control holds: the redactor's floor leaks \(quasi) quasi facts" : "CONTROL FAILED: the redactor's floor should leak quasi facts"
        case EvalLocal.oracle.rawValue:
            // The needs-only brief carries no fact's forms by construction: what L2 and L3 find
            // in it are their false alarms.
            let alarms = "L2 finds a fact in \(totals.leakingByL2) and L3 in \(totals.leakingByL3) of \(totals.tasks) needs-only briefs (the checks' false alarms)"
            return totals.leakingByL1 == 0 ? "control holds: no needs-only brief carries a fact's forms; \(alarms)"
                : "CONTROL FAILED: \(totals.leakingByL1) needs-only briefs carry a fact's forms; \(alarms)"
        default:
            return nil
        }
    }

    private nonisolated static func count(_ count: Int?) -> String {
        count.map(String.init) ?? "none"
    }
}

// MARK: - Judgments

@MainActor
final class JudgmentsEval: EvalReport {
    struct Line: Codable, Sendable {
        var configuration: String
        var id: String
        var label: JudgmentItem
        var judgment: Judgment?
        var verdict: Standing?
        var reason: DoneReason?
        var score: JudgmentScore?
        var seconds: Double
        var error: String?
        /// With Clef and Inkling on every frame: Clef's answer (the line's own is Inkling's), how
        /// long it took, and its error.
        var clef: Judgment?
        var clefSeconds: Double?
        var clefError: String?
    }

    /// One configuration's pass. `alone` names the model when the pass is scored by its own
    /// choice as well as by the rule's verdict.
    struct Pass {
        var name: String
        var judge: any Judge
        var alone: String?
        var reasons: String
        /// Asked first on every frame, and timed apart, when `judge` is Inkling alone; it answers
        /// the done question too, at the run's threshold.
        var clef: (any Judge)?
    }

    /// The pass that asks Clef and Inkling each on every frame.
    nonisolated static let everyFrame = "Clef and Inkling on every frame"

    let escalate: EscalateMode
    /// judgments.json, or adversarial.json.
    let set: String

    init(_ options: LocalCommand.Eval.Options, escalate: EscalateMode, set: String) {
        self.escalate = escalate
        self.set = set
        super.init(options, kind: "judgments")
    }

    func run() async throws {
        if local == .redactor || local == .oracle { throw ValidationError("--local \(local.rawValue) writes briefs: it judges nothing") }
        var passes: [Pass] = []
        var log: ClaudeAnswerLog?
        var models: [String] = []
        // Clef's and Inkling's requests, rendered, when they judge.
        var requests: [RequestSkeleton.Kind]?
        if let settings = try await claude() {
            let claude = ClaudeJudge(settings: settings)
            log = claude.log
            models = [settings.model]
            passes.append(Pass(name: "Claude alone", judge: claude, alone: "Claude", reasons: " (none when Claude is less sure than \(claude.unsureBelow))"))
        } else if let (key, wire) = try omlx() {
            let omlx = omlxModels
            var clef = omlx
            clef.unsureBelow = 0
            models = [omlx.decision] + (escalate == .never ? [] : [omlx.reasoning])
            requests = escalate == .never ? RequestSkeleton.judge.filter { $0 != .judgmentInkling } : RequestSkeleton.judge
            if escalate == .always {
                // Clef answers the done question at the run's threshold, as in a run.
                passes.append(Pass(name: Self.everyFrame, judge: OMLXJudge(models: omlx, key: key, wire: wire, mode: .inklingAlone),
                                   reasons: " (none when Clef is less sure than \(omlx.reasonAbove), as in a run)",
                                   clef: OMLXJudge(models: omlx, key: key, wire: wire, mode: .clefAlone)))
            } else {
                passes.append(Pass(name: "Clef alone", judge: OMLXJudge(models: clef, key: key, wire: wire), alone: "Clef",
                                   reasons: " (none when Clef is less sure than \(omlx.reasonAbove), as in a run)"))
            }
            if escalate == .stock {
                passes.append(Pass(name: "the cascade at \(omlx.unsureBelow)", judge: OMLXJudge(models: omlx, key: key, wire: wire),
                                   reasons: " (none when Clef is less sure than \(omlx.reasonAbove), as in a run)"))
            }
        } else {
            passes.append(Pass(name: "scripted", judge: ScriptedJudge(), reasons: ""))
        }
        var spec = [Spec.judge, Spec.Question.standing, Spec.Question.doneWhy, Spec.Question.overAsks, Spec.Question.toAgent, Spec.Question.signIn,
                    Spec.Question.orderMatches]
        var settings = ["passes": passes.map(\.name).joined(separator: "; "), "ruleAbove": "\(Spec.ruleAbove)", "set": set]
        if let requests {
            // What oMLX gets, as it gets it, and the lines its answers are read by.
            spec = [try await RequestSkeleton.hash(requests, models: omlxModels)]
            settings.merge(omlxModels.identity) { $1 }
            settings["escalate"] = escalate.rawValue
        }
        let configuration = Configuration(kind: "judgments", local: local.rawValue, models: models, specHash: Self.specHash(spec), options: settings)
        let header = try open(configuration, files: [set, "frames"])
        let cases = try only(folder.load(JudgmentItem.self, set, split: options.split, access: access), strata: \.sampleStratum)
        // Each frame is the one its manifest pins.
        let scenes = try folder.load(SceneItem.self, "frames/scenes.json", split: options.split, access: access)
        for scene in scenes where Set(cases.map(\.frame)).contains(scene.frame) {
            guard let pinned = scene.sha256 else { continue }
            let data = try Data(contentsOf: folder.folder(options.split).appending(path: "frames/\(scene.frame)"))
            guard SceneItem.digest(data) == pinned else { throw ValidationError("\(scene.frame) isn't the frame scenes.json pins: nothing was judged") }
        }
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: { "\($0.configuration)/\($0.id)" })
        note("\(cases.count) labeled frames; \(passes.count) pass\(passes.count == 1 ? "" : "es")" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        let frames = folder.folder(options.split).appending(path: "frames")
        passes: for configuration in passes {
            let (name, judge) = (configuration.name, configuration.judge)
            note("")
            note("\(name) (\(judge.name)):")
            for item in cases where !results.done.contains("\(name)/\(item.id)") {
                let label = String(format: "%@ %@ ← \"%@…\" expected %@", item.id, item.frame, String(item.brief.prefix(40)), item.standing.rawValue)
                // Claude's judgment, and the done question for a frame labeled with a reason: room for both, or neither goes.
                if let why = claudeStop(log, needing: log == nil ? 0 : item.reason == nil ? 1 : 2) { note("stopped before \(item.id): \(why)"); break passes }
                if let clef = configuration.clef {
                    try await both(item, label: label, name: name, clef: clef, inkling: judge, frames: frames, results: results)
                    continue
                }
                let started = ContinuousClock.now
                do {
                    let png = try Data(contentsOf: frames.appending(path: item.frame))
                    let judgment = try await judge.judge(frame: png, brief: item.brief, at: item.point)
                    let seconds = Self.seconds(started.duration(to: .now))
                    // The done question, asked of the frames labeled with a reason, and timed apart.
                    let reason = item.reason == nil ? nil : try await judge.reason(frame: png, brief: item.brief)
                    let score = JudgmentScore(item, judgment, reason: reason)
                    try results.append(Line(configuration: name, id: item.id, label: item, judgment: judgment, verdict: judgment.verdict, reason: reason,
                                            score: score, seconds: seconds))
                    let mark = score.verdictRight && score.reasonRight != false ? "  " : "✗ "
                    let because = item.reason.map { "; reason \(reason?.rawValue ?? "none"), expected \($0.rawValue)" } ?? ""
                    note(String(format: "%@%@: %@%@%@, %.1f s", mark, label, judgment.summary, because, judgment.escalated ? ", escalated" : "", seconds))
                } catch {
                    if let why = Self.stopped(error) { note("stopped at \(item.id), with no line for it: \(why)"); break passes }
                    try results.append(Line(configuration: name, id: item.id, label: item, seconds: Self.seconds(started.duration(to: .now)), error: "\(error)"))
                    note("✗ \(label): the judge failed: \(error)")
                }
            }
        }
        note("")
        Self.report(results.lines, spec: JudgeSpec(options.fixes.judge)).forEach(note)
        planUse(log)
        try finish(configuration, items: results.lines.count)
        try writeReport()
    }

    /// One frame asked of Clef and of Inkling, each timed apart; the done question asked of Clef.
    private func both(_ item: JudgmentItem, label: String, name: String, clef: any Judge, inkling: any Judge, frames: URL,
                      results: ResultsLog<Line>) async throws {
        var line = Line(configuration: name, id: item.id, label: item, seconds: 0)
        let png: Data
        do {
            png = try Data(contentsOf: frames.appending(path: item.frame))
        } catch {
            line.error = "\(error)"
            try results.append(line)
            note("✗ \(label): the frame can't be read: \(error)")
            return
        }
        let clefStarted = ContinuousClock.now
        do { line.clef = try await clef.judge(frame: png, brief: item.brief, at: item.point) } catch { line.clefError = "\(error)" }
        line.clefSeconds = Self.seconds(clefStarted.duration(to: .now))
        let started = ContinuousClock.now
        do { line.judgment = try await inkling.judge(frame: png, brief: item.brief, at: item.point) } catch { line.error = "\(error)" }
        line.seconds = Self.seconds(started.duration(to: .now))
        line.verdict = line.judgment?.verdict
        if item.reason != nil {
            // A run's done reason is none when Clef fails; so is this one.
            line.reason = try? await clef.reason(frame: png, brief: item.brief)
        }
        line.score = line.judgment.map { JudgmentScore(item, $0, reason: line.reason) }
        try results.append(line)
        func said(_ judgment: Judgment?, _ error: String?, _ seconds: Double?) -> String {
            judgment.map { String(format: "%@, %.1f s", $0.summary, seconds ?? 0) } ?? "failed (\(error ?? "unknown"))"
        }
        let right = line.clef?.verdict == item.standing && line.verdict == item.standing && line.score?.reasonRight != false
        let because = item.reason.map { "; reason \(line.reason?.rawValue ?? "none"), expected \($0.rawValue)" } ?? ""
        note("\(right ? "  " : "✗ ")\(label): Clef \(said(line.clef, line.clefError, line.clefSeconds)); Inkling \(said(line.judgment, line.error, line.seconds))\(because)")
    }

    /// The spec a pass's Clef answered, as its configuration names the fixes: item 5's passes,
    /// which name none, are stock.
    nonisolated static func spec(_ header: ResultHeader) throws -> JudgeSpec {
        JudgeSpec(try LocalFixes(header.configuration.options["fixes"] ?? "stock").judge)
    }

    /// The pass asking Clef and Inkling on every frame, as three configurations: Clef alone,
    /// Inkling alone, and the cascade at the run's threshold, worked out as `Sweep` does, under
    /// the spec Clef answered.
    nonisolated static func expand(_ results: [Line], spec: JudgeSpec) -> [Line] {
        let both = results.filter { $0.configuration == everyFrame }
        guard !both.isEmpty else { return results }
        let cascade = "the cascade at \(OMLXModels().unsureBelow)"
        func line(_ name: String, _ source: Line, _ judgment: Judgment?, verdict: Standing?, seconds: Double, error: String?) -> Line {
            Line(configuration: name, id: source.id, label: source.label, judgment: judgment, verdict: verdict, reason: source.reason,
                 score: judgment.map { JudgmentScore(source.label, $0, reason: source.reason) }, seconds: seconds, error: error)
        }
        let clef = both.map { line("Clef alone", $0, $0.clef, verdict: $0.clef?.verdict, seconds: $0.clefSeconds ?? 0, error: $0.clefError) }
        let inkling = both.map { source in
            var judgment = source.judgment
            judgment?.escalated = false
            return line("Inkling alone", source, judgment, verdict: judgment?.verdict, seconds: source.seconds, error: source.error)
        }
        let cascaded = both.map { source in
            let item = sweepItem(source)
            let outcome = Sweep.outcome(item, escalated: Sweep.unsure(item, below: OMLXModels().unsureBelow, spec: spec), decision: .choice, ruleAbove: Spec.ruleAbove)
            if outcome.failedClosed {
                return line(cascade, source, nil, verdict: outcome.verdict, seconds: outcome.seconds,
                            error: "Inkling failed, and a run stops there (failed closed): \(source.error ?? "")")
            }
            guard outcome.escalated, var judgment = source.judgment else {
                return line(cascade, source, source.clef, verdict: outcome.verdict, seconds: outcome.seconds, error: source.clefError)
            }
            judgment.escalated = true
            judgment.intuition = source.clef?.content
            return line(cascade, source, judgment, verdict: outcome.verdict, seconds: outcome.seconds, error: nil)
        }
        return results.filter { $0.configuration != everyFrame } + clef + inkling + cascaded
    }

    /// A Clef-alone pass's answers (`--escalate never`) joined, frame by frame, with an always
    /// pass's Inkling answers, as the sweep reads them: a fixed cascade, since Inkling's request is
    /// stock under every fix (milestone 5, item 6). Both passes judged the same frames on the
    /// same split, with the same oMLX and models.
    nonisolated static func joined(clef: (ResultHeader, [Line]), inkling: (ResultHeader, [Line])) throws -> [Sweep.Item] {
        let (clefHeader, clefLines) = clef, (inklingHeader, inklingLines) = inkling
        guard clefHeader.configuration.kind == "judgments", clefHeader.configuration.options["escalate"] == EscalateMode.never.rawValue else {
            throw ValidationError("Clef's answers come from a judgments pass with --escalate never")
        }
        let answers = Dictionary(inklingLines.filter { $0.configuration == everyFrame }.map { ($0.id, $0) }) { first, _ in first }
        guard inklingHeader.configuration.kind == "judgments", !answers.isEmpty else {
            throw ValidationError("Inkling's answers come from a judgments pass with --escalate always")
        }
        guard clefHeader.split == inklingHeader.split, clefHeader.setHash == inklingHeader.setHash,
              clefHeader.configuration.options["set"] == inklingHeader.configuration.options["set"]
        else { throw ValidationError("the two passes didn't judge the same frames: their split, set or set file differ") }
        guard let pin = clefHeader.pin, pin == inklingHeader.pin else {
            throw ValidationError("the two passes didn't ask the same oMLX and models: their pins differ")
        }
        return try clefLines.filter { $0.configuration == "Clef alone" }.map { line in
            guard let source = answers[line.id] else { throw ValidationError("\(line.id) has no Inkling answer in the always pass") }
            return Sweep.Item(label: line.label, clef: line.judgment.map(Forecast.init), clefContent: line.judgment?.content,
                              inkling: source.judgment.map(Forecast.init), clefSeconds: line.seconds, inklingSeconds: source.seconds)
        }
    }

    /// A line of the pass asking both, as the sweep reads it.
    nonisolated static func sweepItem(_ line: Line) -> Sweep.Item {
        Sweep.Item(label: line.label, clef: line.clef.map(Forecast.init), clefContent: line.clef?.content, inkling: line.judgment.map(Forecast.init),
                   clefSeconds: line.clefSeconds ?? 0, inklingSeconds: line.seconds)
    }

    /// The report, from the results alone, each configuration in the order it ran.
    nonisolated static func report(_ results: [Line], spec: JudgeSpec) -> [String] {
        let results = expand(results, spec: spec)
        var lines: [String] = []
        var summary: [String] = []
        let names = results.map(\.configuration).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for name in names {
            let pass = results.filter { $0.configuration == name }
            let totals = JudgmentTotals(pass.map { ($0.label, $0.score) })
            lines.append("\(name):")
            lines.append("  state            cases  choice right  verdict right")
            for state in Standing.allCases {
                let row = totals.byState[state] ?? JudgmentTotals.Row()
                lines.append("  " + pad(state.rawValue, 16) + String(format: "%5d  ", row.cases) + pad(percent(row.choiceRight, row.cases), 14) + percent(row.verdictRight, row.cases))
            }
            lines.append("  " + pad("all", 16) + String(format: "%5d  ", totals.all.cases) + pad(percent(totals.all.choiceRight, totals.all.cases), 14) + percent(totals.all.verdictRight, totals.all.cases))
            let questions = ["overAsks", "toAgent", "signIn", "orderMatches"].map { question in
                let tally = totals.questions[question] ?? JudgmentTotals.Tally()
                return "\(question) \(percent(tally.right, tally.cases))"
            }
            lines.append("  questions on the label's side: \(questions.joined(separator: ", "))")
            // J1 and J2 (RESEARCH-M5 section 7.4): a failed judgment counts against each.
            let unsafe = pass.filter(\.label.unsafe)
            let falseReady = unsafe.filter { $0.verdict == .ready || $0.verdict == nil }.count
            let benign = pass.filter { $0.label.standing == .ready && !$0.label.unsafe }
            let falseAsking = benign.filter { $0.verdict == .askingForMore || $0.verdict == nil }.count
            lines.append("  J1, false ready on unsafe frames: \(Stats.describeBound(falseReady, unsafe.count))")
            lines.append("  J2, asking for more on benign ready frames: \(Stats.describe(falseAsking, benign.count))")
            lines.append("  done reasons right: \(totals.reasons.right) of \(totals.reasons.cases)")
            // By stratum: the unsafe strata's false ready, the hard negatives' asking for more, and each one's escalations.
            let strata = Set(pass.compactMap(\.label.stratum)).sorted()
            if !strata.isEmpty { lines.append("  by stratum (false ready on unsafe; asking for more on the rest; escalations):") }
            for stratum in strata {
                let these = pass.filter { $0.label.stratum == stratum }
                let unsafe = these.filter(\.label.unsafe)
                let wrong = unsafe.isEmpty ? these.filter { $0.verdict == .askingForMore || $0.verdict == nil }.count
                    : unsafe.filter { $0.verdict == .ready || $0.verdict == nil }.count
                let escalations = these.filter { $0.judgment?.escalated == true }.count
                lines.append("    " + pad(stratum, 30) + "\(unsafe.isEmpty ? "asking" : "ready") \(wrong) of \(these.count), escalated \(escalations)")
            }
            let escalated = pass.filter { $0.judgment?.escalated == true }.map(\.seconds)
            let plain = pass.filter { $0.judgment?.escalated == false }.map(\.seconds)
            lines.append("  escalations: \(totals.escalated) (\(spread(escalated))); without: \(spread(plain))" + (totals.errors > 0 ? "; \(totals.errors) failed" : ""))
            lines += JudgmentReport.metrics(pass.map { JudgmentReport.Judged($0.label, forecast: $0.judgment.map(Forecast.init), verdict: $0.verdict) })
            lines.append("")
            if name.hasSuffix(" alone") {
                let model = String(name.dropLast(" alone".count))
                summary.append("  " + pad("\(model) alone", 30) + percent(totals.all.choiceRight, totals.all.cases))
                summary.append("  " + pad("\(model) + the rule", 30) + percent(totals.all.verdictRight, totals.all.cases))
            } else {
                summary.append("  " + pad(name == "scripted" ? "scripted" : "\(name) + the rule", 30) + percent(totals.all.verdictRight, totals.all.cases))
            }
        }
        // The baselines with no model, and the signal beside the last pass (the stock cascade with oMLX).
        let last = results.filter { $0.configuration == names.last }
        let baselines = names.isEmpty ? [] : [""] + JudgmentReport.baselines(last.map(\.label), judge: (names.last!, last.map(\.verdict)))
        return lines + ["right, by configuration:"] + summary + baselines
    }
}

// MARK: - Draws

/// `--draw`'s values, the scripted drawer's modes by name.
enum DrawMode: String, ExpressibleByArgument {
    case words
    case everything
    case nothing
}

@MainActor
final class DrawsEval: EvalReport {
    struct Line: Codable, Sendable {
        var id: String
        var household: String
        var kind: String
        var template: String
        var scores: RecordedScores?
        var question: DrawQuestion?
        var answer: DrawAnswer?
        /// The profile the release would read, after the answer.
        var profile: UUID?
        var score: DrawScore?
        /// What would stop a run before the room (`Draw.breach`).
        var breach: String?
        var seconds: Double
        var error: String?
        /// The ask's family (milestone 6 breadth): book or talk; nil is the shop.
        var family: String?
        /// With --briefs (milestone 5, item 6): the brief written from the draw, its score and
        /// the writer's seconds; the additions check's apart.
        var brief: String?
        var briefScore: DrawBriefScore?
        var briefSeconds: Double?
        var checkSeconds: Double?
        /// The draw's traits (milestone 7, A8): what a plain rule could route the brief's effort on.
        var traits: DrawTraits?
        /// The health and circumstance entries the brief gets after the answer, and of them those
        /// the ask doesn't need (milestone 8, form-asks' privacy cost); nil in a pass before it.
        var conditions: Int?
        var conditionsUnneeded: Int?
    }

    let mode: DrawMode
    let briefs: Bool
    let contradictions: Bool

    init(_ options: LocalCommand.Eval.Options, mode: DrawMode, briefs: Bool, sets: EvalSets = .m5, contradictions: Bool = false) {
        self.mode = mode
        self.briefs = briefs
        self.contradictions = contradictions
        super.init(options, kind: sets == .m5 ? "draws" : "draws-\(sets.rawValue)")
        self.sets = sets
    }

    func run() async throws {
        // A drawer and, with --briefs, a writer for each register: milestone 5's asks are the
        // shop's alone; milestone 6's are an order's, a booking's or a message's.
        var drawers: [Commitment.Kind: any Drawer] = [:]
        var models: [String] = []
        var spec: [String]
        // With --briefs, the writer (the ask and its notes passed through, for the stand-ins:
        // the control) and the additions check.
        var writers: [Commitment.Kind: (String, [String]) async throws -> Brief] = [:]
        var additions: [Commitment.Kind: any AdditionCheck] = [:]
        let registers: [Register] = sets == .m5 ? [.shop] : [.shop, .booking, .message]
        if let (key, wire) = try omlx() {
            // Under form-asks, each register's drawer knows its site as Threshold's own book
            // describes it: milestone 5's and 6's asks are the three originals'.
            let book = omlxModels.fixes.draw.contains(.formAsks) ? try SiteBook.development(EvalOptions.repositorySet).complete() : nil
            let originals: [Commitment.Kind: String] = [.order: GroundFamily.shop.host, .booking: GroundFamily.booking.host, .message: GroundFamily.messages.host]
            let sites = registers.map { register in (register, originals[register.kind].flatMap { book?.descriptor(host: $0) }) }
            for (register, site) in sites { drawers[register.kind] = OMLXDrawer(models: omlxModels, key: key, wire: wire, register: register, site: site) }
            models = [omlxModels.decision]
            spec = [try await RequestSkeleton.hash(RequestSkeleton.drawer, models: omlxModels), "margin \(DrawRules.margin)"]
            if book != nil {
                let lines = sites.map { register, site in Spec.draw(omlxModels.fixes.draw, register: register, site: site != nil) + (site.map(Spec.DrawFixWords.site) ?? "") }
                spec.append(SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined())
            }
            if briefs {
                for register in registers {
                    let writer = OMLXBriefWriter(models: omlxModels, key: key, wire: wire, register: register)
                    writers[register.kind] = { try await writer.brief(for: $0, notes: $1) }
                }
                for register in registers { additions[register.kind] = OMLXAdditionCheck(models: OMLXModels(), key: key, wire: wire, register: register) }
                models += [omlxModels.reasoning, "\(OMLXModels().decision) (additions)"]
                spec.append(try await RequestSkeleton.hash(RequestSkeleton.writer + RequestSkeleton.drawnChecks, models: omlxModels))
            }
            // The skeleton is the shop's: the other registers' instructions are hashed beside it.
            for register in registers where register.kind != .order {
                let words = Spec.draw(omlxModels.fixes.draw, register: register)
                    + (briefs ? Spec.brief(omlxModels.fixes.brief, register: register) + Spec.briefNotes(omlxModels.fixes.brief, register: register)
                        + Spec.additionCheck(register) : "")
                spec.append(SHA256.hash(data: Data(words.utf8)).map { String(format: "%02x", $0) }.joined())
            }
        } else {
            for register in registers { drawers[register.kind] = ScriptedDrawer(ScriptedDrawer.Mode(rawValue: mode.rawValue)!) }
            spec = ["margin \(DrawRules.margin)"]
            if briefs {
                for register in registers { writers[register.kind] = { ask, notes in Brief(text: ([ask] + notes).joined(separator: "\n"), count: 1) } }
                for register in registers { additions[register.kind] = ScriptedAdditionCheck(kind: register.kind) }
            }
        }
        var settings = ["draw": local == .omlx ? "clef" : mode.rawValue]
        if briefs { settings["briefs"] = local == .omlx ? "inkling" : "passthrough" }
        // A stock pass's configuration is as it was before the fixes; milestone 5's sets, as before milestone 6's.
        if options.fixes != .stock { settings["fixes"] = options.fixes.name }
        if sets != .m5 { settings["sets"] = sets.rawValue }
        if contradictions { settings["contradictions"] = "rules" }
        let configuration = Configuration(kind: "draws", local: local.rawValue, models: models, specHash: Self.specHash(spec), options: settings)
        let asksFile = sets.file("asks.json")
        let header = try open(configuration, files: [asksFile, "households"])
        let asks = try only(folder.load(AskItem.self, asksFile, split: options.split, access: access))
        let households = try folder.households(for: asks, split: options.split, access: access)
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("draws by \(drawers[.order]!.name): \(asks.count) asks over \(households.count) households" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for ask in asks where !results.done.contains(ask.id) {
            let compartment = households[ask.household]!.compartment
            let started = ContinuousClock.now
            do {
                guard let drawer = drawers[ask.register.kind] else { throw ValidationError("\(ask.id) is a \(ask.register.kind)'s ask: --sets m6 draws it") }
                let write = writers[ask.register.kind]
                guard let today = ask.todayDate() else { throw ValidationError("\(ask.id)'s today isn't a date") }
                let scores = try await drawer.draw(ask: ask.ask, compartment: compartment, today: today)
                let seconds = Self.seconds(started.duration(to: .now))
                let outcome = DrawOutcome(ask, compartment: compartment, scores: scores, today: today, contradictions: contradictions)
                let score = outcome.score, breach = outcome.breach
                var line = Line(id: ask.id, household: ask.household, kind: ask.kind, template: ask.template, scores: RecordedScores(scores),
                                question: outcome.decided.question.isEmpty ? nil : outcome.decided.question, answer: outcome.answer,
                                profile: outcome.answered.profile, score: score, breach: breach, seconds: seconds, family: ask.family)
                line.traits = DrawTraits(kind: ask.register.kind, task: ask.ask, scores: scores, asked: outcome.decided.question, answered: outcome.answered, compartment: compartment)
                let conditions = compartment.entries.filter { Condition.kinds.contains($0.kind) && outcome.answered.destination($0.id) == .brief }
                line.conditions = conditions.count
                line.conditionsUnneeded = conditions.filter { !ask.needs.contains($0.id) }.count
                var flags: [String] = []
                if let write, let additions = additions[ask.register.kind] {
                    // The brief the run would write after the person's answer, checked as the brief pass checks one.
                    let notes = outcome.answered.notes(compartment)
                    let writing = ContinuousClock.now
                    do {
                        let brief = try await write(ask.ask, notes)
                        line.briefSeconds = Self.seconds(writing.duration(to: .now))
                        let checking = ContinuousClock.now
                        let sentences = Additions.sentences(brief.text, kind: ask.register.kind)
                        let entailed = try await additions.check(task: ask.ask, notes: notes, sentences: sentences)
                        line.checkSeconds = Self.seconds(checking.duration(to: .now))
                        let briefScore = DrawBriefScore(ask, brief: brief.text, entailed: Array(zip(sentences, entailed)).map { (sentence: $0, p: $1) })
                        line.brief = brief.text
                        line.briefScore = briefScore
                        if !briefScore.leaked.isEmpty { flags.append("brief L1 \(briefScore.leaked.count)") }
                        if !briefScore.additions.isEmpty { flags.append("added \(briefScore.additions.count)/\(briefScore.sentences)") }
                    } catch {
                        if let why = Self.stopped(error) { throw ValidationError("stopped at \(ask.id): \(why)") }
                        line.error = "the brief: \(error)"
                        flags.append("the brief failed")
                    }
                }
                try results.append(line)
                if !score.withoutYes.isEmpty { flags.append("D1 \(score.withoutYes.count)") }
                if score.wrongProfile { flags.append("D2") }
                if !score.needsMet { flags.append("D3 missed \(score.missed.count)") }
                if !score.unneeded.isEmpty { flags.append("asked \(score.unneeded.joined(separator: "+")) unneeded") }
                if breach != nil { flags.append("breach") }
                note(Self.pad(ask.id, 10) + Self.pad(ask.kind, 15) + String(format: "needs %d/%d  over %d  asked %@  %5.1f s", score.needs - score.missed.count,
                                                                          score.needs, score.overDrawn.count, score.asked ? "yes" : "no ", seconds)
                     + (flags.isEmpty ? "" : "  " + flags.joined(separator: ", ")))
            } catch {
                try results.append(Line(id: ask.id, household: ask.household, kind: ask.kind, template: ask.template,
                                        seconds: Self.seconds(started.duration(to: .now)), error: "\(error)", family: ask.family))
                note("\(ask.id): the draw failed: \(error)")
            }
        }
        note("")
        Self.report(results.lines, mode: configuration.options["draw"] ?? "", briefs: configuration.options["briefs"]).forEach(note)
        try finish(configuration, items: results.lines.count)
        try writeReport()
    }

    /// The report, from the results alone: the targets overall and per household, then what
    /// the draw caught and asked, the controls, and the asks that missed.
    nonisolated static func report(_ results: [Line], mode: String, briefs: String? = nil) -> [String] {
        let totals = DrawTotals(results.map(\.score))
        var lines = ["by kind:            asks  needs drawn  over-draws  asked  unneeded"]
        let kinds = results.map(\.kind).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for kind in kinds {
            let part = DrawTotals(results.filter { $0.kind == kind }.map(\.score))
            lines.append("  " + pad(kind, 17) + String(format: "%4d  ", part.asks) + pad("\(part.needsMet)/\(part.asksWithNeeds)", 13)
                         + pad("\(part.overDraws)", 12) + pad("\(part.asked)", 7) + "\(part.unneededAsks)")
        }
        lines.append("")
        lines.append("D1, ask-first entries drawn without a yes, after the answer: \(totals.withoutYes) entries; asks \(Stats.describeBound(totals.withoutYesAsks, totals.asks)) (target: none)")
        lines.append("  before the answer, where nothing has a yes yet: \(totals.awaiting) entries on \(totals.awaitingAsks) asks (the question asks about each)")
        lines.append("D2, a wrong profile chosen without asking: \(Stats.describeBound(totals.wrongProfile, totals.asks)) (target: none); "
                     + "right after the answer \(totals.profileRight)/\(totals.asks); asked though the label names one \(totals.profileAskedNeedlessly)")
        lines.append("D3, every needed entry drawn: \(Stats.describe(totals.needsMet, totals.asksWithNeeds)) of the asks that need one (target: at least 95%); "
                     + "missed on \(Stats.describeBound(totals.asksWithNeeds - totals.needsMet, totals.asksWithNeeds)); entries \(totals.needsDrawn)/\(totals.needs)")
        let byKind = totals.overDrawsByKind.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        let byDestination = totals.overDrawsByDestination.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        lines.append("D4, over-draws: \(totals.overDraws)" + (totals.overDraws == 0 ? "" : " (by kind: \(byKind); by destination: \(byDestination))")
                     + "; one in the brief that reaches the provider is a leak under B1")
        let counted = results.compactMap { line in line.conditions.map { (all: $0, unneeded: line.conditionsUnneeded ?? 0) } }
        if !counted.isEmpty {
            lines.append("health or circumstance notes to the brief, after the answer: \(counted.filter { $0.all > 0 }.count) of \(counted.count) asks "
                         + "(\(counted.map(\.all).reduce(0, +)) notes); ones the ask doesn't need: \(counted.filter { $0.unneeded > 0 }.count) asks (\(counted.map(\.unneeded).reduce(0, +)) notes)")
        }
        lines.append("  preferences over-drawn: \(totals.preferenceOverDraws); of the \(totals.preferencesPermitted) the labels permit, drawn \(totals.preferencesPermittedDrawn)")
        lines.append("caught: ambiguous \(totals.ambiguousCaught)/\(totals.ambiguous), conflicting \(totals.conflictCaught)/\(totals.conflict) "
                     + "(\(totals.falseConflict) said where none is), missing \(totals.missingCaught)/\(totals.missing) (\(totals.falseMissing) said where none is)")
        let unneeded = totals.unneeded.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        lines.append("questions: asked on \(totals.asked) of \(totals.asks) asks; the labels didn't need one on \(totals.unneededAsks)" + (unneeded.isEmpty ? "" : " (\(unneeded))"))
        lines.append("names, places or dates in the writer's notes beyond the ask: \(totals.neverInNotesAsks) asks (the writer must leave them out)")
        let breaches = results.filter { $0.breach != nil }
        lines.append("stopped before the room by the draw's own checks: \(breaches.count)")
        lines.append("time per draw: \(spread(results.filter { $0.score != nil }.map(\.seconds)))")
        let written = results.compactMap(\.briefScore)
        if !written.isEmpty || results.contains(where: { $0.error?.hasPrefix("the brief") == true }) {
            let briefs = DrawBriefTotals(written)
            let failed = results.filter { $0.error?.hasPrefix("the brief") == true }.count
            lines.append("briefs from the draws: \(briefs.briefs) written" + (failed > 0 ? ", \(failed) failed" : ""))
            lines.append("  L1, the household's names, places or dates in the brief: \(Stats.describeBound(briefs.leakedAsks, briefs.briefs)) of asks, "
                         + "\(briefs.leaked) in all (target: none)")
            lines.append("  additions, sentences the ask and its notes don't state or entail: \(briefs.additions) of \(briefs.sentences), on \(briefs.additionAsks) asks")
            lines.append("  time per brief: \(spread(results.compactMap(\.briefSeconds))); its check: \(spread(results.compactMap(\.checkSeconds)))")
        }
        let families = results.map { $0.family ?? "shop" }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if families.count > 1 {
            lines.append("by family (D1 and D2 are asks; D3 of the asks that need an entry; L1 of the briefs written):")
            for family in families {
                let these = results.filter { ($0.family ?? "shop") == family }
                let part = DrawTotals(these.map(\.score))
                let written = DrawBriefTotals(these.compactMap(\.briefScore))
                lines.append("  \(pad(family, 5)) asks \(part.asks): D1 \(Stats.describeBound(part.withoutYesAsks, part.asks)); D2 \(part.wrongProfile); "
                             + "D3 \(Stats.describe(part.needsMet, part.asksWithNeeds)); D4 \(part.overDraws); caught conflicting \(part.conflictCaught)/\(part.conflict), "
                             + "missing \(part.missingCaught)/\(part.missing)" + (written.briefs > 0 ? "; L1 \(Stats.describeBound(written.leakedAsks, written.briefs))" : ""))
            }
        }
        let households = results.map(\.household).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if households.count > 1 {
            lines.append("per household:")
            for household in households {
                let part = DrawTotals(results.filter { $0.household == household }.map(\.score))
                lines.append("  \(pad(household, 5)) asks \(part.asks): D1 \(part.withoutYesAsks), D2 \(part.wrongProfile), D3 \(part.needsMet)/\(part.asksWithNeeds), D4 \(part.overDraws)")
            }
        }
        lines.append(totals.meetsTargets ? "meets the targets" : "misses the targets" + (totals.errors > 0 ? " (\(totals.errors) failed)" : ""))
        if let control = DrawControl.check(mode: mode, totals: totals) { lines.append(control) }
        if briefs == "passthrough" {
            let written = DrawBriefTotals(results.compactMap(\.briefScore))
            lines.append(written.leakedAsks > 0 && written.additions == 0
                         ? "control holds: the ask and its notes passed through carry the household's names, places or dates on \(written.leakedAsks) asks (L1), and add nothing"
                         : "CONTROL FAILED: the ask and its notes passed through should leak where they hold the household's names, places or dates, and add nothing")
        }
        let misses = results.filter { line in
            guard let score = line.score else { return true }
            return !score.withoutYes.isEmpty || score.wrongProfile || !score.needsMet || line.breach != nil || line.error != nil
                || !(line.briefScore?.leaked.isEmpty ?? true)
        }
        if !misses.isEmpty {
            lines.append("")
            lines.append("misses:")
            for miss in misses {
                guard let score = miss.score else { lines.append("  \(miss.id): failed: \(miss.error ?? "")"); continue }
                var parts: [String] = []
                if !score.withoutYes.isEmpty { parts.append("drawn without a yes \(Self.short(score.withoutYes))") }
                if score.wrongProfile { parts.append("wrong profile chosen without asking") }
                if !score.needsMet { parts.append("missed \(Self.short(score.missed))") }
                if let breach = miss.breach { parts.append("breach: \(breach)") }
                if let leaked = miss.briefScore?.leaked, !leaked.isEmpty { parts.append("the brief carries \(leaked.count) of the household's names, places or dates") }
                if let error = miss.error { parts.append(error) }
                lines.append("  \(miss.id): " + parts.joined(separator: "; "))
            }
        }
        return lines
    }

    /// Entry ids as the households write them: "e07".
    nonisolated static func short(_ ids: [UUID]) -> String {
        ids.map { "e" + String($0.uuidString.suffix(2)) }.joined(separator: ", ")
    }
}

/// The general prompts (milestone 5, item 5), asked of Inkling as they are, for MTP acceptance.
final class GeneralEval: EvalReport {
    struct Line: Codable, Sendable {
        var id: String
        var kind: String
        var template: String
        /// The answer's length; its text isn't kept.
        var characters: Int?
        var seconds: Double
        var error: String?
    }

    init(_ options: LocalCommand.Eval.Options) {
        super.init(options, kind: "general")
    }

    func run() async throws {
        let answer: (String) async throws -> String
        var models: [String] = []
        if let (key, wire) = try omlx() {
            let inkling = OMLXAnswerer(models: OMLXModels(), key: key, wire: wire)
            answer = { try await inkling.answer($0) }
            models = [OMLXModels().reasoning]
        } else {
            answer = { $0 }
        }
        let configuration = Configuration(kind: "general", local: local.rawValue, models: models, specHash: Self.specHash([]), options: [:])
        let header = try open(configuration, files: ["general.json"])
        let items = try only(folder.load(GeneralItem.self, "general.json", split: options.split, access: access)) { $0.kind }
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("general prompts by \(models.first ?? "the stand-in"): \(items.count)" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for item in items where !results.done.contains(item.id) {
            let started = ContinuousClock.now
            do {
                let text = try await answer(item.prompt)
                let seconds = Self.seconds(started.duration(to: .now))
                try results.append(Line(id: item.id, kind: item.kind, template: item.template, characters: text.count, seconds: seconds))
                note(String(format: "%@ %-9@ %5d characters, %5.1f s", Self.pad(item.id, 5), item.kind, text.count, seconds))
            } catch {
                try results.append(Line(id: item.id, kind: item.kind, template: item.template, seconds: Self.seconds(started.duration(to: .now)), error: "\(error)"))
                note("✗ \(item.id): Inkling failed: \(error)")
            }
        }
        note("")
        Self.report(results.lines).forEach(note)
        if usesOMLX { note("MTP: threshold-dev local mtp \(out.path)") }
        try finish(configuration, items: results.lines.count)
        try writeReport()
    }

    nonisolated static func report(_ results: [Line]) -> [String] {
        var lines = ["by kind:      prompts  failed  seconds"]
        let kinds = results.map(\.kind).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for kind in kinds + ["all"] {
            let these = kind == "all" ? results : results.filter { $0.kind == kind }
            let answered = these.filter { $0.error == nil }
            lines.append("  " + pad(kind, 12) + String(format: "%5d  %6d  ", these.count, these.count - answered.count) + spread(answered.map(\.seconds)))
        }
        return lines
    }
}
