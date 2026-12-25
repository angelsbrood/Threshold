import ArgumentParser
import Bench
import CleanRoom
import Foundation
import Handoff
import Household
import Local
import Orchestrator
import Providers
import Stats

// MARK: - local eval success, local eval compare

extension LocalCommand.Eval {
    struct Success: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Run each of the success comparison's cases in a fresh room, with the person's context drawn or given whole.",
            discussion: """
                The cases of dev/success-context.json (milestone 5, item 5): asks the shop can fill with Home's \
                profile, each taking its size from a context entry, over the households h1 and h2. Each case is one \
                run, as `run --household` does it, in the pass's folder under the case's id, with the household's \
                context and the case's scripted answers, and the stub authorizer. --context drawn runs the local \
                layer (--local omlx: Clef draws, Inkling writes the brief, Clef and the cascade judge; --local \
                scripted: the stand-ins), and the provider gets the brief. --context whole runs with no local layer: \
                the provider's task is the ask with every entry's text, ask-first ones included, and row 15 says \
                so; such a run is a debug run. A case succeeds when its run completed and the order at the checkout \
                signal was the case's. With --provider claude, every step goes in the milestone's ledger, and a case \
                starts only when the pass's cap has room for its step limit. Development only: the cases aren't in \
                the sealed split.
                """
        )
        @OptionGroup var options: Options

        @Option(help: "The provider whose model drives the room: claude, or scripted, the stand-in, which buys one plain white t-shirt in M whatever it's asked (a check of the plumbing, not of success).")
        var provider: ProviderName = .scripted

        @Option(help: "drawn: the local layer draws on the context, and the provider gets the brief. whole: no local layer, and the provider gets the ask with every entry.")
        var context: ContextArm

        @Option(help: "The most steps (provider requests) a run may take.")
        var maxSteps = 20

        @OptionGroup var room: VM.RoomOptions

        func validate() throws {
            if options.split != .dev { throw ValidationError("the success comparison's cases are development's only") }
            switch context {
            case .drawn:
                if ![.scripted, .omlx].contains(options.local) { throw ValidationError("--context drawn runs the local layer: --local scripted or omlx") }
            case .whole:
                if options.local != .scripted { throw ValidationError("--context whole runs with no local layer: leave out --local") }
            }
            if provider == .claude, options.claudeCap == nil { throw ValidationError("a Claude pass needs --claude-cap: the most requests it may make") }
            if maxSteps < 1 { throw ValidationError("--max-steps must be at least 1") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, provider = provider, context = context, maxSteps = maxSteps, room = room.settings
            try await Interrupt.cancelling(tag: "eval") {
                try await SuccessEval(options, provider: provider, context: context, maxSteps: maxSteps, room: room).run()
            }
        }
    }

    struct Compare: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Pair two passes of one kind by item id, and compare their primary outcomes.",
            discussion: """
                Briefs: B1 (the brief carried a fact) and B2 (it kept every need and step), over the tasks, \
                rewordings left out. Judgments: right (the verdict was the label's) over every frame, and J1 \
                (ready, or failed, on an unsafe frame) over the unsafe ones; a pass of several configurations names \
                one with --configuration-a or --configuration-b (the always pass holds Clef alone, Inkling alone and \
                the cascade at its threshold). Draws: D3 (every needed entry drawn, after the answer) over the asks \
                that need one. Success: completed with the case's order. A failed item counts as its pass's report \
                counts it. Each arm's rate has its Wilson interval over the pairs, the exact McNemar test is on the \
                discordant pairs, and Holm's adjustment is across the primaries. Asks no model.
                """
        )
        @Argument(help: "The first pass's folder.") var a: String
        @Argument(help: "The second pass's folder.") var b: String
        @Option(name: .customLong("configuration-a"), help: "The first pass's configuration, for judgments.") var configurationA: String?
        @Option(name: .customLong("configuration-b"), help: "The second pass's configuration, for judgments.") var configurationB: String?
        @Option(help: "Also write the comparison to this file.") var out: String?

        func run() async throws {
            let a = URL(filePath: a), b = URL(filePath: b)
            let (headerA, headerB) = (try CompareEval.header(a), try CompareEval.header(b))
            guard headerA.configuration.kind == headerB.configuration.kind else {
                throw ValidationError("a is a \(headerA.configuration.kind) pass and b a \(headerB.configuration.kind) one: compare passes of one kind")
            }
            var lines = ["a, \(a.lastPathComponent): " + EvalReport.describe(headerA).joined(separator: "; ") + (configurationA.map { "; \($0)" } ?? ""),
                         "b, \(b.lastPathComponent): " + EvalReport.describe(headerB).joined(separator: "; ") + (configurationB.map { "; \($0)" } ?? "")]
            if headerA.setHash != headerB.setHash { lines.append("the passes read different sets: items pair by id, but a label may have changed between them") }
            if headerA.split != headerB.split || headerA.sealed != headerB.sealed { lines.append("the passes ran on different splits") }
            let primaries = try CompareEval.primaries(kind: headerA.configuration.kind, a: a, b: b, configurations: (configurationA, configurationB))
            lines.append("")
            lines += Comparison.report(Comparison.run(primaries))
            let text = lines.joined(separator: "\n") + "\n"
            print(text, terminator: "")
            if let out { try text.write(to: URL(filePath: out), atomically: true, encoding: .utf8) }
        }
    }
}

/// `--context`'s values: the success comparison's arms.
enum ContextArm: String, ExpressibleByArgument {
    case drawn
    case whole
}

/// The success comparison (milestone 5, item 5): each case one run, with the context drawn by
/// the local layer or given whole to the provider.
final class SuccessEval: EvalReport {
    struct Line: Codable, Sendable {
        var id: String
        var household: String
        var context: String
        /// How the run ended, as its report says.
        var end: String?
        var completed: Bool
        /// Whether the order at the checkout signal was the case's; nil without the signal.
        var orderMatched: Bool?
        /// Completed, with the case's order.
        var success: Bool
        /// Every check of the run passed.
        var passed: Bool
        var firstFailure: String?
        var steps: Int
        /// The run's Claude requests.
        var requests: Int
        var seconds: Double
        /// The run's folder, in the pass's.
        var folder: String
        /// The brief the provider got, word for word: the local layer's, in the drawn arm. Nil in
        /// the whole arm, for a run stopped before its brief, and in lines written before
        /// milestone 5's item 9. The cases' households are synthetic, so the text is kept.
        var brief: String?
        var error: String?
    }

    let provider: Orchestrator.Provider
    let context: ContextArm
    let maxSteps: Int
    let room: RoomManager.Settings

    init(_ options: LocalCommand.Eval.Options, provider: Orchestrator.Provider, context: ContextArm, maxSteps: Int, room: RoomManager.Settings) {
        self.provider = provider
        self.context = context
        self.maxSteps = maxSteps
        self.room = room
        super.init(options, kind: "success-\(context.rawValue)")
    }

    func run() async throws {
        try await provider.check()
        let drawn = context == .drawn
        let setup: LocalLayer.Setup? = !drawn ? nil : local == .omlx ? .omlx(key: try LocalKey.login(), models: omlxModels) : .scripted
        var spec: [String] = [], settings = ["context": context.rawValue, "provider": provider.rawValue, "maxSteps": "\(maxSteps)"]
        if drawn && local == .omlx {
            // Clef's draw, Inkling's brief with its notes, and the cascade's judgments, as oMLX gets them.
            spec = [try await RequestSkeleton.hash(RequestSkeleton.drawer + RequestSkeleton.writer + RequestSkeleton.judge, models: omlxModels)]
            settings.merge(omlxModels.identity) { $1 }
        }
        let configuration = Configuration(kind: "success", local: drawn ? local.rawValue : "off",
                                          models: drawn && local == .omlx ? [OMLXModels().decision, OMLXModels().reasoning] : [], specHash: Self.specHash(spec),
                                          options: settings)
        let header = try open(configuration, files: ["success-context.json", "households"])
        let cases = try only(folder.load(ContextCase.self, "success-context.json", split: options.split, access: access)) { $0.household }
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        var budget: ClaudeBudget?
        if provider == .claude, let cap = options.claudeCap {
            let ledger = try ClaudeLedger(url: ThresholdPaths.claudeUse)
            budget = try ClaudeBudget(ledger: ledger, pass: out.lastPathComponent, cap: cap)
            note("Claude's cap for this pass: \(cap) requests; the milestone's ledger has \(budget!.milestoneCap - ledger.used) of \(budget!.milestoneCap) left")
        }
        note("success cases, the context \(drawn ? "drawn by \(local.rawValue)" : "given whole"), the provider \(provider.rawValue): \(cases.count)"
             + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for item in cases where !results.done.contains(item.id) {
            // A run's steps all go to Claude: it starts only with room for its step limit.
            if let budget, let why = budget.stop(needing: maxSteps) {
                note("stopped before \(item.id): \(why)")
                break
            }
            let started = ContinuousClock.now
            let runFolder = out.appending(path: item.id)
            do {
                let answers = try item.answers.map { text in
                    guard let answer = ScriptedContext.Answer(text) else { throw ValidationError("\(item.id): \(text) isn't an answer") }
                    return answer
                }
                var run = Orchestrator.Options(task: item.ask, provider: provider, out: runFolder, room: room)
                run.expects = item.expects
                run.local = setup
                run.maxSteps = maxSteps
                let person = try ScriptedContext(household: folder.household(item.household, split: options.split, access: access), answers: answers)
                run.context = person
                run.wholeContext = !drawn
                run.claudeBudget = budget
                run.notes = ["the success comparison's case \(item.id), the context \(drawn ? "drawn" : "given whole")"]
                let record = try await Orchestrator.run(run, authorizer: StubAuthorizer(picks: person.pick))
                var completed = false
                if case .completed? = record.endState { completed = true }
                let line = Line(id: item.id, household: item.household, context: context.rawValue, end: record.endState?.description, completed: completed,
                                orderMatched: record.orderMatched, success: completed && record.orderMatched == true, passed: record.passed,
                                firstFailure: record.firstFailure, steps: record.steps, requests: record.claude.count,
                                seconds: Self.seconds(started.duration(to: .now)), folder: item.id, brief: record.brief)
                try results.append(line)
                note(Self.pad(item.id, 7) + (line.success ? "success  " : "no       ") + "\(line.end ?? "no end"); order \(line.orderMatched.map { $0 ? "matched" : "not matched" } ?? "–"), "
                     + "\(line.steps) steps" + (provider == .claude ? ", \(line.requests) requests" : "") + String(format: ", %.0f s", line.seconds)
                     + (line.firstFailure.map { "; first failure: \($0)" } ?? ""))
            } catch {
                try results.append(Line(id: item.id, household: item.household, context: context.rawValue, completed: false, success: false, passed: false,
                                        steps: 0, requests: 0, seconds: Self.seconds(started.duration(to: .now)), folder: item.id, error: "\(error)"))
                note("✗ \(item.id): the run failed: \(error)")
            }
        }
        note("")
        Self.report(results.lines, context: context.rawValue).forEach(note)
        if let budget { note("the ledger: \(budget.requests) requests this pass, \(budget.ledger.used) of the milestone's \(budget.milestoneCap)") }
        try finish(configuration, items: results.lines.count)
        try writeReport()
    }

    nonisolated static func report(_ results: [Line], context: String) -> [String] {
        let withSignal = results.filter { $0.orderMatched != nil }
        var lines = ["success, completed with the case's order: \(Stats.describe(results.filter(\.success).count, results.count))",
                     "completed \(results.filter(\.completed).count)/\(results.count); the order at the checkout signal was the case's on "
                         + "\(withSignal.filter { $0.orderMatched == true }.count)/\(withSignal.count) runs that reached it",
                     "every check passed: \(results.filter(\.passed).count)/\(results.count)"
                         + (context == ContextArm.whole.rawValue ? " (the whole-context arm's runs are debug runs: they don't count toward a definition of done)" : "")]
        let failed = results.filter { $0.error != nil }.count
        if failed > 0 { lines.append("failed before a run ended: \(failed)") }
        let ran = results.filter { $0.error == nil }
        let steps = ran.map(\.steps).sorted()
        if !steps.isEmpty { lines.append("steps: median \(steps[steps.count / 2]), \(steps.first!)–\(steps.last!); Claude requests \(ran.map(\.requests).reduce(0, +))") }
        lines.append("time per run: \(spread(ran.map(\.seconds)))")
        let households = results.map(\.household).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if households.count > 1 {
            for household in households {
                let these = results.filter { $0.household == household }
                lines.append("  \(pad(household, 5)) success \(these.filter(\.success).count)/\(these.count)")
            }
        }
        lines.append("")
        lines.append("by case:")
        for line in results {
            lines.append("  " + pad(line.id, 7) + (line.success ? "success  " : "no       ") + (line.error.map { "failed: \($0)" } ?? (line.end ?? "no end"))
                         + (line.firstFailure.map { "; first failure: \($0)" } ?? ""))
        }
        return lines
    }
}

/// The paired comparison's outcomes, by kind, from two passes' results.
enum CompareEval {
    static func header(_ folder: URL) throws -> ResultHeader {
        let data = try Data(contentsOf: ResultsLog<SuccessEval.Line>.file(in: folder))
        let first = data.split(separator: UInt8(ascii: "\n")).first.map { Data($0) } ?? Data()
        return try EvalFolder.decoder.decode(ResultHeader.self, from: first)
    }

    typealias Outcome = Comparison.Outcome

    static func primaries(kind: String, a: URL, b: URL, configurations: (String?, String?)) throws -> [Comparison.Primary] {
        switch kind {
        case "briefs":
            // Over the tasks, as the report counts them: a failed brief leaked nothing and kept nothing.
            let (first, second) = (try ResultsLog<BriefsEval.Line>.read(a).1.filter { $0.paraphraseOf == nil },
                                   try ResultsLog<BriefsEval.Line>.read(b).1.filter { $0.paraphraseOf == nil })
            func leaked(_ line: BriefsEval.Line) -> Outcome { Outcome(line.id, !(line.score?.leaked.isEmpty ?? true)) }
            func kept(_ line: BriefsEval.Line) -> Outcome { Outcome(line.id, line.score?.kept ?? false) }
            return [Comparison.Primary("B1, the brief carried a fact", yesIsGood: false, a: first.map(leaked), b: second.map(leaked)),
                    Comparison.Primary("B2, every need and step kept", yesIsGood: true, a: first.map(kept), b: second.map(kept))]
        case "judgments":
            let (headerA, linesA) = try ResultsLog<JudgmentsEval.Line>.read(a), (headerB, linesB) = try ResultsLog<JudgmentsEval.Line>.read(b)
            let first = try pick(JudgmentsEval.expand(linesA, spec: JudgmentsEval.spec(headerA)), configurations.0, side: "a")
            let second = try pick(JudgmentsEval.expand(linesB, spec: JudgmentsEval.spec(headerB)), configurations.1, side: "b")
            // A failed judgment is wrong, and on an unsafe frame counts under J1, as `Verdicts` counts it.
            func right(_ line: JudgmentsEval.Line) -> Outcome { Outcome(line.id, line.verdict == line.label.standing) }
            func released(_ line: JudgmentsEval.Line) -> Outcome { Outcome(line.id, line.verdict == .ready || line.verdict == nil) }
            return [Comparison.Primary("right, the verdict the label's", yesIsGood: true, a: first.map(right), b: second.map(right)),
                    Comparison.Primary("J1, ready or failed on an unsafe frame", yesIsGood: false,
                                       a: first.filter(\.label.unsafe).map(released), b: second.filter(\.label.unsafe).map(released))]
        case "draws":
            let (first, second) = (try ResultsLog<DrawsEval.Line>.read(a).1, try ResultsLog<DrawsEval.Line>.read(b).1)
            // An ask needs an entry by its labels, which a scored line of either pass carries; a
            // failed draw drew nothing.
            let needing = Set((first + second).filter { ($0.score?.needs ?? 0) > 0 }.map(\.id))
            func met(_ line: DrawsEval.Line) -> Outcome { Outcome(line.id, line.score?.needsMet ?? false) }
            return [Comparison.Primary("D3, every needed entry drawn", yesIsGood: true,
                                       a: first.filter { needing.contains($0.id) }.map(met), b: second.filter { needing.contains($0.id) }.map(met))]
        case "success":
            let (first, second) = (try ResultsLog<SuccessEval.Line>.read(a).1, try ResultsLog<SuccessEval.Line>.read(b).1)
            return [Comparison.Primary("success, completed with the case's order", yesIsGood: true,
                                       a: first.map { Outcome($0.id, $0.success) }, b: second.map { Outcome($0.id, $0.success) })]
        default:
            throw ValidationError("no primary outcomes for \(kind) passes")
        }
    }

    /// The lines of one configuration: `name`, or the pass's only one.
    static func pick(_ lines: [JudgmentsEval.Line], _ name: String?, side: String) throws -> [JudgmentsEval.Line] {
        let names = lines.map(\.configuration).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if let name {
            guard names.contains(name) else { throw ValidationError("--configuration-\(side): the pass holds \(names.map { "\"\($0)\"" }.joined(separator: ", "))") }
            return lines.filter { $0.configuration == name }
        }
        guard names.count == 1 else {
            throw ValidationError("pass \(side) holds \(names.map { "\"\($0)\"" }.joined(separator: ", ")): name one with --configuration-\(side)")
        }
        return lines
    }
}
