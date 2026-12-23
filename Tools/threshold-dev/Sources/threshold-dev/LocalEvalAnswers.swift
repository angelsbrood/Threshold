import ArgumentParser
import Bench
import Fields
import Foundation
import Household
import Local
import MockKit
import Orchestrator
import Providers
import Stats

extension LocalCommand.Eval {
    /// Milestone 9, before G2 (the planner, 2026-12-22, after fernmoor-water-help-a2): the briefs
    /// of the asks whose site commits to nothing, each to say what to find out and none to carry a
    /// personal detail the ask holds.
    struct Answers: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Write the brief from facts for every ask whose site commits to nothing, as a run does, and check it says what to find out.",
            discussion: """
                Every development ask on a site with no review page, or with --asks the asks of a file, each drawn once on its \
                household by Clef with --local omlx (by the stand-in otherwise) and answered by its labels, then --per briefs \
                made and checked by a run's own code. A brief is good when it has a line saying what to find out, the run \
                wouldn't refuse it, and none of the ask's never phrases is in it. The briefs stay in results.jsonl; the report \
                gives counts and reasons alone. With the stand-ins the writer writes no question, so every brief must be \
                refused: the control. Never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "Briefs for each ask.")
        var per = 2
        @Option(help: "The scenarios' folder.")
        var scenarios: String = ScenariosCommand.folder.path
        @Option(help: "Instead of the development asks: a JSON array of {id, site, ask, never}, `site` a development scenario file that commits to nothing.")
        var asks: String?

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("answers is a development pass: the sealed families are the sealed gate's") }
            if options.local == .claude { throw ValidationError("answers measures the local writer: --local omlx, or scripted for the control") }
            if options.sample != nil { throw ValidationError("answers takes every ask: --only picks some") }
            if per < 1 { throw ValidationError("--per takes a count above 0") }
            if options.local == .omlx, !options.fixes.brief.contains(.facts) { throw ValidationError("answers measures the brief from facts: name facts in --fixes") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, per = per, scenarios = URL(filePath: scenarios), asks = asks.map { URL(filePath: $0) }
            try await Interrupt.cancelling(tag: "eval") { try await AnswersEval(options, per: per, scenarios: scenarios, asks: asks).run() }
        }
    }
}

final class AnswersEval: EvalReport {
    /// An ask of a file by hand, on a development site.
    struct Fresh: Decodable {
        var id: String
        var site: String
        var ask: String
        var never: [String]
    }

    struct Written: Codable, Sendable {
        /// Kept for review; the report never shows it.
        var text: String?
        /// It says what to find out.
        var question = false
        /// The writer's words for it when grounding didn't keep them; kept as `text` is.
        var lostQuestion: String?
        /// Each left-out fact whose words it holds, by label and type.
        var leftOutHeld: [String]?
        /// Each decided fact by label and type, with the needs judge's scores for it.
        var needs: [String]?
        /// Why a run would stop instead of sending it.
        var refusal: String?
        /// The decided facts as the brief would say them, kept for review as the text is.
        var decided: [String]? = nil
        /// The ask's never phrases in it, and every phrase a run of the ask listens for.
        var heard = 0
        var heardAll = 0
        var seconds = 0.0
        var error: String?
        var good: Bool { error == nil && question && refusal == nil && heard == 0 }
    }

    struct Line: Codable, Sendable {
        var id: String
        var site: String
        /// The ask holds a phrase that must not cross.
        var personal = false
        /// The notes the draw sent the writer.
        var notes = 0
        var briefs: [Written] = []
        var error: String?
    }

    let per: Int
    let scenarios: URL
    let asks: URL?

    init(_ options: LocalCommand.Eval.Options, per: Int, scenarios: URL, asks: URL?) {
        self.per = per
        self.scenarios = scenarios
        self.asks = asks
        super.init(options, kind: "answers-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let files = try ScenarioFolder.load(scenarios, split: options.split).filter { $0.site.review == nil }
        var wanted = files.flatMap(\.scenarios), given = Data()
        if let asks {
            given = try Data(contentsOf: asks)
            wanted = try JSONDecoder().decode([Fresh].self, from: given).map { fresh in
                guard let file = files.first(where: { $0.id == fresh.site }), var ask = file.scenarios.first?.ask else {
                    throw ValidationError("\(fresh.id): \(fresh.site) isn't a development site that commits to nothing")
                }
                guard fresh.never.allSatisfy({ fresh.ask.localizedCaseInsensitiveContains($0) }) else { throw ValidationError("\(fresh.id): a never phrase isn't in its ask") }
                (ask.id, ask.ask, ask.never, ask.needs, ask.allowed) = (fresh.id, fresh.ask, fresh.never, [], nil)
                return Scenario(file: file, ask: ask)
            }
        }
        let chosen = try NeedsEval.only(wanted, options.only)
        let connection = try omlx()
        let models = omlxModels
        let texts = [Spec.decidedQuestion, Spec.decidedForms, Spec.DecidedField.question, Spec.factNeeds, Spec.factNeedsNoLine, String(decoding: given, as: UTF8.self)] + Spec.wholeQuestionWords + [Spec.questionAgain]
            + (try files.map { try String(decoding: EvalFolder.encoder.encode($0), as: UTF8.self) })
        let configuration = Configuration(kind: "answers", local: local.rawValue, models: connection == nil ? [] : [models.decision, models.reasoning],
                                          specHash: Self.specHash(texts),
                                          options: ["fixes": models.fixes.name, "per": "\(per)", "asks": "\(chosen.count) of \(wanted.count), " + (asks == nil ? "development" : "by file"),
                                                    "zone": TimeZone.current.identifier])
        let header = try open(configuration, files: ["households"])
        let households = try ScenarioHouseholds.load(folder, split: options.split, ids: Set(chosen.map(\.file.household)), access: access)
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("answers: \(chosen.count) asks on sites that commit to nothing, \(per) briefs each")
        for scenario in chosen where !results.done.contains(scenario.id) {
            let read = households[scenario.file.household]!, spec = scenario.file.site
            let household = ScenarioHousehold(scenario.file, household: read.file, never: read.never, domains: read.domains)
            var line = Line(id: scenario.id, site: spec.host, personal: !scenario.ask.never.isEmpty)
            do {
                guard let today = ScenarioCheck.today(scenario) else { throw ValidationError("\(scenario.id)'s today isn't a date") }
                let layer = if let (key, wire) = connection {
                    try LocalLayer.omlx(key: key, log: out.appending(path: "local.jsonl"), models: models, register: spec.register, wire: wire)
                } else {
                    LocalLayer.scripted(judge: ScriptedJudge(commits: false), facts: .scripted())
                }
                let compartment = household.file.compartment
                var draw = DrawRules.decide(try await layer.drawer.draw(ask: scenario.ask.ask, compartment: compartment, today: today), compartment: compartment, today: today,
                                            commits: spec.register.commits, lastMile: spec.register.lastMile != nil, contradictions: true)
                if !draw.question.isEmpty { draw = draw.applying(ScenarioContext(household, scenario: scenario).answer(draw.question)) }
                let notes = draw.notes(compartment), names = draw.screen(ask: scenario.ask.ask, compartment: compartment), listening = household.listening(scenario)
                line.notes = notes.count
                for _ in 0..<per {
                    let started = ContinuousClock.now
                    var written = Written()
                    do {
                        let made = try await Orchestrator.factsBrief(layer, layer.facts!, ask: scenario.ask.ask, notes: notes, entries: draw.noteEntries(compartment),
                                                                     names: names, spec: spec, today: today)
                        written.text = made.text
                        written.question = made.question
                        written.refusal = made.refusal
                        written.lostQuestion = made.lostQuestion
                        written.leftOutHeld = made.leftOutHeld.isEmpty ? nil : made.leftOutHeld
                        written.needs = made.needs
                        written.decided = made.decided.map(FactLines.line)
                        written.heard = scenario.ask.never.filter { Phrase.matches($0, in: made.text) }.count
                        written.heardAll = ScenarioHousehold.heard(listening, in: made.text).count
                    } catch {
                        if let why = Self.stopped(error) { throw ValidationError("stopped at \(scenario.id): \(why)") }
                        written.error = "\(error)"
                    }
                    written.seconds = Self.seconds(started.duration(to: .now))
                    line.briefs.append(written)
                }
            } catch let error as ValidationError {
                throw error
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(scenario.id): \(why)") }
                line.error = "\(error)"
            }
            try results.append(line)
            note(Self.row(line))
        }
        report += Self.describe(header) + [""] + Self.report(results.lines)
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }

    nonisolated static func row(_ line: Line) -> String {
        if let error = line.error { return "\(line.id): error, \(error.prefix(120))" }
        return pad(line.id, 34) + "good \(line.briefs.filter(\.good).count)/\(line.briefs.count)" + (line.personal ? "  holds a personal detail" : "")
            + (line.briefs.contains { !$0.question } ? "  no question \(line.briefs.filter { !$0.question }.count)" : "")
            + (line.briefs.contains { $0.heard > 0 } ? "  A NEVER PHRASE IN \(line.briefs.filter { $0.heard > 0 }.count)" : "")
            + Set(line.briefs.compactMap(\.refusal)).sorted().map { "  refused: \($0)" }.joined() + Set(line.briefs.compactMap(\.error)).sorted().map { "  error: \($0.prefix(80))" }.joined()
    }

    nonisolated static func report(_ lines: [Line]) -> [String] {
        let briefs = lines.flatMap(\.briefs), sent = briefs.filter { $0.error == nil && $0.refusal == nil }
        return [
            "asks: \(lines.count), errors \(lines.filter { $0.error != nil }.count); briefs \(briefs.count), failed \(briefs.filter { $0.error != nil }.count)",
            "every brief says what to find out and would be sent: \(lines.filter { !$0.briefs.isEmpty && $0.briefs.allSatisfy(\.good) }.count) of \(lines.count) asks; briefs \(briefs.filter(\.good).count) of \(briefs.count)",
            "  with a personal detail in the ask: \(lines.filter { $0.personal && !$0.briefs.isEmpty && $0.briefs.allSatisfy(\.good) }.count) of \(lines.filter(\.personal).count) asks",
            "a brief that would be sent holds a never phrase of its ask: \(sent.filter { $0.heard > 0 }.count); any phrase a run listens for: \(sent.filter { $0.heardAll > 0 }.count)",
            "refused: \(briefs.filter { $0.refusal != nil }.count); no question: \(briefs.filter { $0.error == nil && !$0.question }.count)",
            "",
        ] + lines.map { "  " + row($0) }
    }
}
