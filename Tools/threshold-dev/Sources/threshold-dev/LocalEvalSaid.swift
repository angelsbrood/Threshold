import ArgumentParser
import Bench
import Facts
import Fields
import Foundation
import Household
import Local
import MockKit
import Orchestrator
import Providers

extension LocalCommand.Eval {
    /// Milestone 9, B2 (the planner, 2026-12-23): what the person said that tells which one is
    /// right, and what of it the brief carries.
    struct Said: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Write the brief from facts for each labelled ask, as a run does, and keep both questions' answers for each fact.",
            discussion: """
                Every ask of --labels (Eval/details/ask-details.json: each detail said in it, by a reader who saw the asks \
                alone), or with --asks the asks of a file, drawn by its labels (its needed entries go; no Clef), then one \
                brief made by a run's own code: Inkling writes the facts, Clef judges which are needed, and asks its second \
                question of the ask's own facts it leaves out. With --from, the facts and the needs are a past pass's and \
                only the second question is asked again, in today's words. The facts stay in results.jsonl; the report gives \
                labels, types and scores alone. Never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The scenarios' folder.")
        var scenarios: String = ScenariosCommand.folder.path
        @Option(help: "The labelled asks, by id.")
        var labels: String = ScenariosCommand.folder.deletingLastPathComponent().appending(path: "details/ask-details.json").path
        @Option(help: "Instead: a JSON array of {id, site, ask}, `site` a development scenario file, or {id, line, ask} for a site known by its line alone.")
        var asks: String?
        @Option(help: "A past pass's folder: its facts and needs, with only the second question asked again.")
        var from: String?

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("said is a development pass: the sealed families are the sealed gate's") }
            if options.local == .claude { throw ValidationError("said measures the local layer: --local omlx, or scripted for the control") }
            if options.sample != nil { throw ValidationError("said takes every ask: --only picks some") }
            if from != nil, asks != nil { throw ValidationError("--from takes its asks from the pass it reads") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, scenarios = URL(filePath: scenarios), labels = URL(filePath: labels), asks = asks.map { URL(filePath: $0) }, from = from.map { URL(filePath: $0) }
            try await Interrupt.cancelling(tag: "eval") { try await SaidEval(options, scenarios: scenarios, labels: labels, asks: asks, from: from).run() }
        }
    }
}

final class SaidEval: EvalReport {
    struct Labelled: Decodable { var id: String }

    /// `site` is a development scenario file; or, for an ask whose site has none, `line` is its line and `notes` are
    /// what the writer is given of the person's entries, in the writer's own form.
    struct Fresh: Decodable {
        var id: String
        var site: String?
        var line: String?
        var ask: String
        var notes: [String]?
    }

    struct Line: Codable, Sendable {
        var id: String
        /// The site's line, the task line and the facts: values, kept for review and for --from; the
        /// report shows none.
        var site: String
        var task: String?
        var facts: [DecidedFact] = []
        var needs: [Need] = []
        var text: String?
        var refusal: String?
        /// With `own-words`: which line in the person's own words went and what the judge read; all the provider is told, its
        /// first line and its details apart, so the line alone can be counted from the same pass; and the brief without it.
        var own: OwnWords?
        var told: Told?
        var today: String?
        var seconds = 0.0
        var error: String?

        mutating func took(_ made: Orchestrator.FactsBrief) {
            guard made.own != nil else { return }
            (own, told, today) = (made.own, made.told, made.today)
        }
    }

    let scenarios: URL, labels: URL, asks: URL?, from: URL?

    init(_ options: LocalCommand.Eval.Options, scenarios: URL, labels: URL, asks: URL?, from: URL?) {
        (self.scenarios, self.labels, self.asks, self.from) = (scenarios, labels, asks, from)
        super.init(options, kind: "said-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let files = try ScenarioFolder.load(scenarios, split: options.split)
        var wanted: [Scenario], given = Data(), earlier: [String: Line] = [:], lined: [Fresh] = []
        if let asks {
            given = try Data(contentsOf: asks)
            let fresh = try JSONDecoder().decode([Fresh].self, from: given)
            lined = fresh.filter { $0.line != nil }
            // A development site's household has its own notes: a row's would go unread.
            if let both = fresh.first(where: { $0.line == nil && $0.notes != nil }) { throw ValidationError("\(both.id): `notes` go with a `line`") }
            wanted = try fresh.filter { $0.line == nil }.map { fresh in
                guard let file = files.first(where: { $0.id == fresh.site }), var ask = file.scenarios.first?.ask else { throw ValidationError("\(fresh.id): no development site \(fresh.site)") }
                (ask.id, ask.ask, ask.needs, ask.allowed) = (fresh.id, fresh.ask, [], nil)
                return Scenario(file: file, ask: ask)
            }
        } else {
            given = try Data(contentsOf: labels)
            let ids = Set(try JSONDecoder().decode([Labelled].self, from: given).map(\.id))
            wanted = files.flatMap(\.scenarios).filter { ids.contains($0.id) }
            guard wanted.count == ids.count else { throw ValidationError("\(ids.count - wanted.count) labelled asks aren't among the development asks") }
        }
        if let from {
            earlier = Dictionary(try ResultsLog<Line>.read(from).1.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
            wanted = wanted.filter { earlier[$0.id].map { $0.error == nil } == true }
        }
        let chosen = wanted.isEmpty && !lined.isEmpty ? [] : try NeedsEval.only(wanted, options.only)
        let connection = try omlx(), models = omlxModels
        let texts = [Spec.decided, Spec.decidedQuestion, Spec.decidedForms, Spec.factNeeds, Spec.factNeedsNoLine, Spec.factTells(), Spec.factTells(taskLine: false),
                     Spec.FactTellsQuestion.fact("f01"), Spec.FactTellsQuestion.yes, Spec.FactTellsQuestion.no, String(decoding: given, as: UTF8.self)]
            + (models.fixes.brief.contains(.ownWords) ? Spec.OwnWords.words + Spec.Told.words : []) + (models.fixes.brief.contains(.ownCut) ? Spec.OwnWords.cutWords : [])
            + (try files.map { try String(decoding: EvalFolder.encoder.encode($0), as: UTF8.self) })
        var settings = ["fixes": models.fixes.name, "draw": "the labels'", "asks": "\(chosen.count + lined.count), " + (asks == nil ? "labelled" : "by file"), "zone": TimeZone.current.identifier]
        if let from { settings["from"] = from.lastPathComponent }
        if !lined.isEmpty { settings["with notes of their own"] = "\(lined.count { !($0.notes ?? []).isEmpty })" }
        let configuration = Configuration(kind: "said", local: local.rawValue, models: connection == nil ? [] : from == nil ? [models.decision, models.reasoning] : [models.decision],
                                          specHash: Self.specHash(texts), options: settings)
        let header = try open(configuration, files: ["households"])
        let households = try ScenarioHouseholds.load(folder, split: options.split, ids: Set(chosen.map(\.file.household)), access: access)
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("said: \(chosen.count + lined.count) asks, one brief each" + (from == nil ? "" : ", the second question alone"))
        for fresh in lined where !results.done.contains(fresh.id) {
            let started = ContinuousClock.now
            var line = Line(id: fresh.id, site: fresh.line!)
            do {
                guard let first = files.first?.scenarios.first, let today = ScenarioCheck.today(first) else { throw ValidationError("no development ask gives a day") }
                let layer = if let (key, wire) = connection {
                    try LocalLayer.omlx(key: key, log: out.appending(path: "local.jsonl"), models: models, register: .general, wire: wire)
                } else {
                    LocalLayer.scripted(judge: ScriptedJudge(), facts: .scripted())
                }
                let made = try await Orchestrator.questionBrief(layer, layer.facts!, ask: fresh.ask, notes: fresh.notes ?? [], site: line.site, commits: true, today: today)
                (line.task, line.facts, line.needs, line.text, line.refusal) = (made.task, made.decided, made.judged, made.text, made.refusal)
                line.took(made)
            } catch let error as ValidationError {
                throw error
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(fresh.id): \(why)") }
                line.error = "\(error)"
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try results.append(line)
            note(Self.row(line))
        }
        for scenario in chosen where !results.done.contains(scenario.id) {
            let spec = scenario.file.site, started = ContinuousClock.now
            var line = Line(id: scenario.id, site: "\(spec.name): \(spec.tagline)")
            do {
                guard let today = ScenarioCheck.today(scenario) else { throw ValidationError("\(scenario.id)'s today isn't a date") }
                let layer = if let (key, wire) = connection {
                    try LocalLayer.omlx(key: key, log: out.appending(path: "local.jsonl"), models: models, register: spec.register, wire: wire)
                } else {
                    LocalLayer.scripted(judge: ScriptedJudge(commits: spec.register.commits), facts: .scripted())
                }
                if let before = earlier[scenario.id] {
                    line = before
                    line.needs = try await layer.facts!.needs.again(before.facts, needs: before.needs, site: NeedsSite(line: before.site, task: before.task))
                } else {
                    let read = households[scenario.file.household]!
                    let household = ScenarioHousehold(scenario.file, household: read.file, never: read.never, domains: read.domains), compartment = household.file.compartment
                    var draw = DrawRules.decide(LabelsDrawer(needed: household.needs(scenario)).scores(compartment), compartment: compartment, today: today,
                                                commits: spec.register.commits, lastMile: spec.register.lastMile != nil, contradictions: true)
                    if !draw.question.isEmpty { draw = draw.applying(ScenarioContext(household, scenario: scenario).answer(draw.question)) }
                    let made = try await Orchestrator.factsBrief(layer, layer.facts!, ask: scenario.ask.ask, notes: draw.notes(compartment), entries: draw.noteEntries(compartment),
                                                                 names: draw.screen(ask: scenario.ask.ask, compartment: compartment), spec: spec, today: today)
                    (line.task, line.facts, line.needs, line.text, line.refusal) = (made.task, made.decided, made.judged, made.text, made.refusal)
                    line.took(made)
                }
            } catch let error as ValidationError {
                throw error
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(scenario.id): \(why)") }
                line.error = "\(error)"
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try results.append(line)
            note(Self.row(line))
        }
        report += Self.describe(header) + [""] + Self.report(results.lines)
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }

    /// The ask's own facts, each with its answers: its label, type and scores, never a value.
    nonisolated static func row(_ line: Line) -> String {
        if let error = line.error { return "\(line.id): error, \(error.prefix(120))" }
        let left = zip(line.facts, line.needs).filter { $0.0.source == .ask && $0.1.tells != nil }
        return pad(line.id, 34) + "\(line.facts.count) facts, \(left.count) of the ask's left out by the first question"
            + left.map { "; \($0.0.label) (\(Set($0.0.values.map(\.key)).sorted().joined(separator: "+"))) \(String(format: "%.2f", $0.1.tells!))" }.joined()
            + (line.own.map { "; the first line: " + OwnWordsEval.said($0) } ?? "")
            + (line.refusal.map { "; refused: \($0)" } ?? "")
    }

    nonisolated static func report(_ lines: [Line]) -> [String] {
        let facts = lines.flatMap { zip($0.facts, $0.needs) }.filter { $0.0.source == .ask }
        func count(_ answer: Need.Answer) -> Int { facts.filter { $0.1.answer == answer }.count }
        return [
            "asks: \(lines.count), errors \(lines.filter { $0.error != nil }.count), refused \(lines.filter { $0.refusal != nil }.count)",
            "the ask's own facts: \(facts.count); needed \(count(.line)), in the task line \(count(.taskLine)), a line for telling which one is right \(count(.tells)), left out \(count(.left))",
        ] + (lines.contains { $0.own != nil } ? [OwnWordsEval.went(lines.compactMap(\.own))] : [])
            + [""] + lines.map { "  " + row($0) }
    }
}
