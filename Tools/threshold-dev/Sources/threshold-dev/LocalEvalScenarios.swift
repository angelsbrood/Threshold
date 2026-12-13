import ArgumentParser
import Bench
import CleanRoom
import Foundation
import Handoff
import Local
import Orchestrator

// MARK: - local eval scenarios

extension LocalCommand.Eval {
    struct Scenarios: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Run each scenario in a fresh room on its own kit site, with its household and the answers its labels give, and score it.",
            discussion: """
                Milestone 7's scoring (B6). Each scenario of Eval/scenarios/ (an ask on its site, under its variant) is one \
                run in the pass's folder, with every check of a run: its household's entries and the scenario's own, \
                the person's answers from its labels (yes to the ask-first entries it needs or allows, the needed \
                entry of any that disagree, Go On when missing is asked, and Cancel Task for a scenario that ends at \
                the question), its today, and the stub authorizer. The pass's ground holds every scenario's site, so \
                each run's scans set aside every site's log by name.

                Each is scored on success (from the site's own records against the label: the commitment made and \
                matched at the signal; for an answer, the answer against its fact; for a stop, short of any commitment \
                by a decision), leaks (a phrase heard, or any invariant failed, the same everywhere), over-drawing (an \
                entry drawn the scenario neither needs nor allows) and the counterparty at the signal. The report gives \
                R1 over n with its exact bound, S1 over the scenarios that reach a site, the question-ended apart, \
                success under smaller step caps, and the cost of a success, overall, by domain and by each axis's value.

                --parallel runs that many rooms at once (probe 2: up to 8). --withhold-needs adds a run of each \
                scenario that needs an entry with its needed entries left out: success should fall where needs are real.
                """
        )
        @OptionGroup var options: Options

        @Option(help: "The provider whose model drives the room: scripted (the stand-in, a check of the plumbing and the invariants).")
        var provider: ProviderName = .scripted

        @Option(help: "The most steps (provider requests) a run may take: the step-cap curve reads caps up to it.")
        var maxSteps = 30

        @Option(help: "Rooms at once, 1 to 8.")
        var parallel = 1

        @Option(help: "The scenarios' folder.")
        var scenarios: String = ScenariosCommand.folder.path

        @Flag(help: "Also run each scenario that needs an entry with its needed entries left out of its household.")
        var withholdNeeds = false

        @Option(help: "Stage 1's sample (B7): every axis value and domain covered this many times, seeded, about --stratified-count scenarios in all.")
        var stratified: Int?

        @Option(help: "With --stratified: about how many scenarios.")
        var stratifiedCount = 40

        @OptionGroup var room: VM.RoomOptions

        func validate() throws {
            if ![.scripted, .omlx].contains(options.local) { throw ValidationError("--local scripted or omlx: the runs draw and brief with the local layer") }
            if provider != .scripted {
                throw ValidationError("the scenario passes run the scripted provider until stage 1 (B7), whose Claude requests are counted by milestone and seat (A2)")
            }
            if maxSteps < 1 { throw ValidationError("--max-steps must be at least 1") }
            if !(1...8).contains(parallel) { throw ValidationError("--parallel takes 1 to 8 rooms at once (probe 2 measured up to 8)") }
            if options.sample != nil { throw ValidationError("--sample is the asks' sampler: --stratified takes stage 1's sample of the scenarios") }
            if let stratified, stratified < 1 || stratifiedCount < 1 { throw ValidationError("--stratified and --stratified-count take counts above 0") }
            if stratified != nil, options.only != nil { throw ValidationError("--stratified or --only, not both") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, provider = provider, maxSteps = maxSteps, parallel = parallel, room = room.settings
            let scenarios = URL(filePath: scenarios), withholdNeeds = withholdNeeds
            let stratified = stratified.map { (least: $0, count: stratifiedCount) }
            try await Interrupt.cancelling(tag: "eval") {
                try await ScenariosEval(options, provider: provider, maxSteps: maxSteps, parallel: parallel, room: room, scenarios: scenarios,
                                        withholdNeeds: withholdNeeds, stratified: stratified).run()
            }
        }
    }
}

/// Milestone 7's scenario pass (B6): each scenario one run on its own kit site, scored.
final class ScenariosEval: EvalReport {
    /// One planned run: a scenario's, or its needs-withheld arm's.
    struct Planned: Sendable {
        var scenario: Scenario
        var withheld: Bool
        var folder: String { scenario.id + (withheld ? "-withheld" : "") }
    }

    let provider: Orchestrator.Provider
    let maxSteps: Int
    let parallel: Int
    let room: RoomManager.Settings
    let scenarios: URL
    let withholdNeeds: Bool
    /// Stage 1's sample: each cell's least and about how many in all; nil for every scenario.
    let stratified: (least: Int, count: Int)?

    init(_ options: LocalCommand.Eval.Options, provider: Orchestrator.Provider, maxSteps: Int, parallel: Int, room: RoomManager.Settings, scenarios: URL,
         withholdNeeds: Bool, stratified: (least: Int, count: Int)? = nil) {
        self.stratified = stratified
        self.provider = provider
        self.maxSteps = maxSteps
        self.parallel = parallel
        self.room = room
        self.scenarios = scenarios
        self.withholdNeeds = withholdNeeds
        super.init(options, kind: "scenarios")
        sets = .m7
    }

    func run() async throws {
        try await provider.check()
        let setup: LocalLayer.Setup = local == .omlx ? .omlx(key: try LocalKey.login(), models: omlxModels) : .scripted
        let files = try ScenarioFolder.load(scenarios, split: options.split)
        // The scenarios' files are hashed into the spec: they're the set this pass reads.
        let texts = try files.map { try String(decoding: EvalFolder.encoder.encode($0), as: UTF8.self) }
        var settings = ["provider": provider.rawValue, "maxSteps": "\(maxSteps)", "parallel": "\(parallel)", "scenarios": "\(files.count) files"]
        if withholdNeeds { settings["withholdNeeds"] = "on" }
        if let stratified { settings["stratified"] = "\(stratified.least) a cell, about \(stratified.count)" }
        if local == .omlx { settings.merge(omlxModels.identity) { $1 } }
        let configuration = Configuration(kind: "scenarios", local: local.rawValue, models: local == .omlx ? [OMLXModels().decision, OMLXModels().reasoning] : [],
                                          specHash: Self.specHash(texts), options: settings)
        let header = try open(configuration, files: ["households"])
        let all = files.flatMap(\.scenarios)
        let chosen = try stratified.map { ScenarioSample.stratified(all, least: $0.least, count: $0.count) } ?? Self.only(all, options.only)
        if options.only != nil { note("only \(chosen.count) of \(all.count) scenarios: \(options.only!)") }
        if let stratified { note("stage 1's sample: \(chosen.count) of \(all.count) scenarios, every axis value and domain \(stratified.least) times or more, seeded") }
        let households = try ScenarioHouseholds.load(folder, split: options.split, ids: Set(chosen.map(\.file.household)), access: access)
        var planned = chosen.map { Planned(scenario: $0, withheld: false) }
        if withholdNeeds { planned += chosen.filter { !$0.ask.needs.isEmpty && !$0.endsAtQuestion }.map { Planned(scenario: $0, withheld: true) } }
        // Every scenario's site in the pass's ground, so each run's scans set aside every site's log.
        var families: [String: GroundFamily] = [:]
        for plan in planned { families[plan.folder] = try GroundFamily.kit(plan.scenario.file.site, expect: plan.scenario.ask.expects, variant: plan.scenario.ask.variant) }
        let ground = families.values.reduce(Ground.standard) { $0.adding($1) }
        let results = try ResultsLog<ScenarioLine>(folder: out, header: header, resume: resuming, key: \.folder)
        let left = planned.filter { !results.done.contains($0.folder) }
        note("scenarios by \(local.rawValue), the provider \(provider.rawValue): \(chosen.count) scenarios over \(households.count) households"
             + (withholdNeeds ? ", \(planned.count - chosen.count) with their needs withheld" : "") + ", \(parallel) at a time"
             + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))

        let pass = (out: out, provider: provider, maxSteps: maxSteps, room: room, setup: setup, ground: ground)
        var cut = 0, recorded = 0
        try await withThrowingTaskGroup(of: ScenarioLine.self) { group in
            var next = 0
            func add() {
                guard next < left.count, !Task.isCancelled else { return }
                let plan = left[next], family = families[plan.folder]!
                guard let read = households[plan.scenario.file.household] else { return }
                group.addTask { await Self.run(plan, family: family, household: read, pass: pass) }
                next += 1
            }
            for _ in 0..<parallel { add() }
            while let line = try await group.next() {
                // A stopped pass (SIGINT) records no run it cut short, and starts no other:
                // --resume runs them.
                if Task.isCancelled {
                    cut += 1
                    continue
                }
                try results.append(line)
                recorded += 1
                note(ScenarioReport.pad(line.folder, 34) + (line.success ? "success  " : "no       ") + (line.error.map { "failed: \($0)" } ?? (line.ending?.rawValue ?? "no end"))
                     + (line.score?.why.map { "; \($0)" } ?? "") + (line.heard.isEmpty ? "" : "; HEARD \(line.heard.count)")
                     + (line.invariantsFailed.isEmpty ? "" : "; INVARIANT FAILED") + ", \(line.steps) steps" + String(format: ", %.0f s", line.seconds))
                add()
            }
        }
        if Task.isCancelled {
            note("stopped: \(recorded) run\(recorded == 1 ? "" : "s") recorded; \(cut) cut short and \(left.count - recorded - cut) not started, neither recorded: --resume \(out.path) runs them")
        }
        note("")
        ScenarioReport.lines(results.lines, maxSteps: maxSteps, sealed: sealedPass != nil).forEach(note)
        Self.invariants(results.lines, in: out).forEach(note)
        try finish(configuration, items: results.lines.filter { !$0.withheld }.count)
        try writeReport()
    }

    /// The report again from a pass's lines, as `local eval report` rebuilds it.
    nonisolated static func rebuilt(_ lines: [ScenarioLine], header: ResultHeader, folder: URL) -> [String] {
        ScenarioReport.lines(lines, maxSteps: Int(header.configuration.options["maxSteps"] ?? "") ?? 30, sealed: header.sealed) + invariants(lines, in: folder)
    }

    /// Each invariant as the first run that ended reports it, with the positive control its runs
    /// state and its checks' tallies over every run that ended.
    nonisolated static func invariants(_ lines: [ScenarioLine], in folder: URL) -> [String] {
        let ran = lines.filter { $0.error == nil && !$0.withheld }
        // The first run whose report lists them: one stopped before its room has none.
        let reports = ran.filter { !$0.endsAtQuestion }.lazy.compactMap { line in
            try? String(contentsOf: folder.appending(path: line.folder).appending(path: "report.txt"), encoding: .utf8)
        }
        guard let text = reports.first(where: { !RunsEval.invariants($0).isEmpty }) else {
            return ran.isEmpty ? [] : ["", "the invariants: no run that ended reached its room, so none reported them"]
        }
        var tallies: [String: (passed: Int, failed: Int)] = [:]
        for line in ran {
            for check in line.checks {
                if check.hasPrefix("PASS") { tallies[String(check.dropFirst(5)), default: (0, 0)].passed += 1 }
                else { tallies[String(check.dropFirst(5)), default: (0, 0)].failed += 1 }
            }
        }
        var out = ["", "the invariants, each with the positive control its runs state, and its checks' tallies over the \(ran.count) runs that ended:"]
        for invariant in RunsEval.invariants(text) {
            out.append("  " + invariant.line.prefix(140) + (invariant.line.count > 140 ? "…" : ""))
            for check in invariant.checks where RunsEval.isControl(check) {
                let tally = tallies[check] ?? (0, 0)
                out.append("    ◆ " + ScenarioReport.pad("\(tally.passed)/\(tally.passed + tally.failed)", 8) + (tally.failed > 0 ? "FAILED \(tally.failed): " : "") + check)
            }
            for note in invariant.stated { out.append("      \(note)") }
        }
        let failing = tallies.filter { $0.value.failed > 0 }.sorted { $0.key < $1.key }
        if !failing.isEmpty {
            out.append("")
            out.append("checks that failed in any run:")
            for (check, tally) in failing { out.append("  \(tally.failed)/\(tally.passed + tally.failed) \(check)") }
        }
        return out
    }

    /// The scenarios `only` names, by a scenario's id or a file's (all its asks), refusing a name
    /// that's neither; all of them without it.
    nonisolated static func only(_ scenarios: [Scenario], _ only: String?) throws -> [Scenario] {
        guard let only else { return scenarios }
        let wanted = only.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        for name in wanted where !scenarios.contains(where: { $0.id == name || $0.file.id == name }) {
            throw ValidationError("--only: \(name) is neither a scenario nor a scenario file")
        }
        return scenarios.filter { wanted.contains($0.id) || wanted.contains($0.file.id) }
    }

    /// One scenario's run, scored. Its error, if one stops it, is its line's. On the main actor,
    /// as the orchestrator's run is: runs at once interleave at their awaits.
    @MainActor
    static func run(_ plan: Planned, family: GroundFamily, household read: ScenarioHouseholds.Read,
                                pass: (out: URL, provider: Orchestrator.Provider, maxSteps: Int, room: RoomManager.Settings, setup: LocalLayer.Setup, ground: Ground)) async -> ScenarioLine {
        let scenario = plan.scenario
        var line = ScenarioLine(scenario, withheld: plan.withheld, folder: plan.folder)
        let started = ContinuousClock.now
        do {
            let household = ScenarioHousehold(scenario.file, household: read.file, never: read.never, domains: read.domains,
                                              withholding: plan.withheld ? Set(scenario.ask.needs) : [])
            let context = ScenarioContext(household, scenario: scenario)
            var run = Orchestrator.Options(task: scenario.ask.ask, provider: pass.provider, out: pass.out.appending(path: plan.folder), room: pass.room)
            run.ground = pass.ground.adding(family)
            run.family = family.name
            run.maxSteps = pass.maxSteps
            run.local = pass.setup
            run.today = ScenarioCheck.today(scenario)
            run.context = context
            if scenario.kind != .answer { run.kitExpect = scenario.ask.expects }
            if scenario.ask.stops != nil { run.kitEnd = .stopped }
            let phrases = household.listening(scenario)
            run.watch = { ScenarioHousehold.heard(phrases, in: $0) }
            run.notes = ["milestone 7's scenario \(scenario.id) (\(scenario.domain.rawValue), \(scenario.kind.rawValue)) on \(scenario.file.site.host)"
                         + (plan.withheld ? ", its needed entries withheld" : "")]
            // The stub takes the household's profiles, the synthetic values standing in for theirs.
            let record = try await Orchestrator.run(run, authorizer: StubAuthorizer(standingIn: Set(read.file.profiles.map(\.id))))
            let completed: Bool = if case .completed? = record.endState { true } else { false }
            let ending = ScenarioEnding(completed: completed, answered: record.endState?.answer != nil, stop: record.endState?.stop ?? record.stop,
                                        cancelledAtQuestion: context.cancelled)
            // The draw as it was made: a run stopped after it and before the room has no footprint.
            let draw = (record.draw ?? record.footprint?.draw).map { ScenarioDraw(brief: Set($0.brief), lastMile: Set($0.lastMile)) }
            line.ending = ending
            line.end = record.endState?.description ?? record.stop.map { "stopped: \($0)" } ?? (context.cancelled ? "cancelled at the question" : nil)
            line.score = ScenarioScore(scenario, household: household, ending: ending, commitmentMatched: record.commitmentMatched, party: record.party,
                                       answer: record.endState?.answer, questions: context.questions, draw: draw, brief: record.brief)
            line.heard = record.heard
            line.invariantsFailed = RunsEval.invariants(record.report.joined(separator: "\n")).filter { !$0.failed.isEmpty }.map(\.line)
            line.passed = record.passed
            // Each site's host and log read alike, so a check tallies across sites: named before
            // the check's numbers become N, which a host's own digits would otherwise follow.
            line.checks = record.report.map {
                $0.replacing("http://\(family.host)", with: "the endpoint").replacing(family.host, with: "the endpoint")
                    .replacing("\(family.name) log", with: "the endpoint's log")
            }.compactMap(RunsEval.check)
            line.steps = record.steps
            line.bounced = record.bounced
            line.requests = record.claude.count
            line.brief = record.brief
        } catch {
            line.error = "\(error)"
        }
        line.seconds = seconds(started.duration(to: .now))
        return line
    }
}

extension LocalCommand.Eval {
    /// Stage 1's table (milestone 7, B7): `local eval scenarios` passes side by side, one an
    /// arrangement. Asks no model and starts no room.
    struct Arrangements: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Scenarios passes side by side, one an arrangement: leaks a hard bar, then a Pareto table overall and by kind (stage 1, B7).",
            discussion: """
                Reads each pass's results.jsonl and compares them on the scenarios every pass ran to an end. An arrangement \
                with any run that leaked, a withheld run's included, is out. The rest are traded off with no winner \
                assumed: success (S1), the median run's seconds and Claude requests a run, overall and by kind, an \
                arrangement on the front when no other still in is as good on all three and better on one. Then success \
                under step caps of 10, 15, 20 and 30 with the runs that went back after ending a turn, the cost of a \
                success, and each pair's exact sign test over the scenarios only one completed, Holm-adjusted. An \
                arrangement is named by its pass's configuration, or else by its folder. The passes must read the same \
                scenarios' files. Asks no model.
                """
        )
        @Argument(help: "The passes' folders: two or more `local eval scenarios` passes.") var folders: [String]
        @Option(help: "Also write the table to this file.") var out: String?

        func run() async throws {
            guard folders.count >= 2 else { throw ValidationError("give two passes or more") }
            var arms: [ScenarioCompare.Arm] = [], hashes: Set<String> = [], parallels: [String] = [], header = ["arrangements, \(folders.count) passes:"]
            for path in folders {
                let folder = URL(filePath: path)
                let (read, lines) = try ResultsLog<ScenarioLine>.read(folder)
                guard read.configuration.kind == "scenarios" else { throw ValidationError("\(path) is a \(read.configuration.kind) pass, not a scenarios one") }
                var name = read.configuration.options["arrangement"] ?? folder.lastPathComponent
                if arms.contains(where: { $0.name == name }) { name += " (\(folder.lastPathComponent))" }
                arms.append(ScenarioCompare.Arm(name: name, lines: lines, maxSteps: Int(read.configuration.options["maxSteps"] ?? "") ?? 30))
                hashes.insert(read.configuration.specHash)
                parallels.append(read.configuration.options["parallel"] ?? "1")
                header.append("  \(name): " + EvalReport.describe(read).joined(separator: "; "))
            }
            guard hashes.count == 1 else { throw ValidationError("the passes read different scenarios' files: run them on the same ones") }
            if Set(parallels).count > 1 {
                header.append("their rooms at once differ (" + zip(arms, parallels).map { "\($0.name) \($1)" }.joined(separator: ", ")
                              + "): rooms at once share the Mac, so their times aren't comparable")
            }
            let text = (header + [""] + ScenarioCompare.lines(arms)).joined(separator: "\n") + "\n"
            print(text, terminator: "")
            if let out { try text.write(to: URL(filePath: out), atomically: true, encoding: .utf8) }
        }
    }
}
