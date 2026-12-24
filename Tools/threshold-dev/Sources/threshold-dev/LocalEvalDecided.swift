import ArgumentParser
import Bench
import Fields
import Foundation
import FoundationModels
import Household
import Local
import MockKit
import Orchestrator
import Stats

extension LocalCommand.Eval {
    /// P3 (milestone 9, B1): the local model writing the decided facts, typed, for development
    /// asks, grounded by code and scored against the labels each scenario's expected commitment
    /// gives by construction (`DecidedLabel`).
    struct Decided: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Write each development ask's decided facts, ground them by code, and score them against the labels.",
            discussion: """
                A stratified --sample of the development asks that expect a commitment (60 by default), each drawn by its \
                labels (its needed entries to the writer, the rest stay; no Clef), so the writer alone is measured. Inkling \
                writes the decided facts from the ask, the notes, today and the site's own line (--local omlx); the stand-in \
                writes none (the control: every label missed). Code reads and grounds each fact (`Grounding`); one that \
                doesn't read or isn't in the ask or a note is dropped and counted. Each ask is scored: the labels compared \
                by value that the ask or a needed entry holds, and of them the ones a kept fact writes (fidelity); labels \
                no grounded writer could write, apart; kept facts of a value type writing no label; and dropped facts whose \
                value is in an entry the draw didn't send. The facts stay in results.jsonl; the report gives counts alone. \
                --held-back measures on the asks the tuning sample (P3's 60, the default sample) leaves out. Then each of \
                the site's choices that no kept fact names by one of its options is picked among the site's own options plus \
                none, from the ask, the notes and the site's facts about its options read in one call, the pick naming its \
                source (`SiteChoices`, Clef's scored choice with --local omlx; the stand-in picks the option sharing the most \
                of the ask's words, then of each note's). --rescore grounds and scores a past pass's written \
                facts again with today's code, asking the writer nothing; with --local omlx Clef still picks the choices. \
                Never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The scenarios' folder.")
        var scenarios: String = ScenariosCommand.folder.path
        @Option(help: "Inkling's thinking effort for the facts: minimal, low, medium (the default) or default (none sent).")
        var effort: String = "medium"
        @Flag(help: "Sample from the development asks the tuning sample (P3's stratified 60) leaves out; --sample of them, or all.")
        var heldBack = false
        @Option(help: "A past decided pass's folder: its written facts grounded and scored again by today's code; the writer isn't asked (with --local omlx, Clef picks the site's choices).")
        var rescore: String?
        @Flag(help: "Write for every ask of the development checkout set with a record at the signal (A2's set, version 2), from the scenario files the set keeps, for P4's rule (`local eval rule`).")
        var checkouts = false
        @Option(name: .customLong("households"), help: "A household by path, beside the set's: a household spec, or a household file written by hand, its id its file's name, as the original sites' h1 is. Repeatable.")
        var householdPaths: [String] = []

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("decided is a development pass: the sealed families are the sealed gate's") }
            if options.local == .claude { throw ValidationError("decided measures the local writer: --local omlx, or scripted for the control") }
            if !["minimal", "low", "medium", "default"].contains(effort) { throw ValidationError("--effort takes minimal, low, medium or default") }
            if rescore != nil, heldBack || options.sample != nil || options.only != nil {
                throw ValidationError("--rescore replays the folder's own asks: no --held-back, --sample or --only")
            }
            if checkouts, heldBack || options.sample != nil {
                throw ValidationError("--checkouts writes for every ask of the checkout set: no --held-back or --sample")
            }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, scenarios = URL(filePath: scenarios), effort = effort, heldBack = heldBack, rescore = rescore.map { URL(filePath: $0) }
            let checkouts = checkouts, households = householdPaths.map { URL(filePath: $0) }
            try await Interrupt.cancelling(tag: "eval") {
                try await DecidedEval(options, scenarios: scenarios, effort: effort, heldBack: heldBack, rescore: rescore, checkouts: checkouts, households: households).run()
            }
        }
    }
}

final class DecidedEval: EvalReport {
    struct Line: Codable, Sendable {
        var id: String
        var site: String
        /// The action as written, and as grounded (nil when it isn't the ask's, in at most five words).
        var action: String?
        var actionKept: String?
        /// On a site that commits to nothing, in the action's place: what to find out, as written
        /// and as grounded (nil when it isn't the ask's, in at most twenty-four words).
        var question: String?
        var questionKept: String?
        var written: [WrittenFact] = []
        var kept: [Grounding.Kept] = []
        var dropped: [Grounding.Dropped] = []
        /// Dropped facts whose value is in an entry of the household the draw didn't send.
        var fromUnsent = 0
        var labels: [DecidedLabel] = []
        var score = DecidedScore()
        /// The kept facts as A1's `DecidedFact`, and those that couldn't be typed.
        var decided: [DecidedFact] = []
        var unplaced: [WrittenFact] = []
        /// The site's choices the person's words were asked to pick among, and picks dropped for
        /// a note with no entry behind it (B1, `SiteChoices`). Nil in a pass from before them,
        /// which the rule pass still reads.
        var chosen: [SiteChoices.Chosen]?
        var choicesUnplaced: Int?
        /// Written options typed as text, none of the routed site's option words (the planner,
        /// 2026-12-17). Nil in a pass from before it.
        var optionsAsText: Int?
        var notes = 0
        var seconds = 0.0
        var error: String?
    }

    /// A past pass's line, read for its written facts alone.
    struct Written: Decodable {
        var id: String
        var action: String?
        var question: String?
        var written: [WrittenFact]?
        var seconds: Double?
        var error: String?
    }

    let scenarios: URL
    let effort: String
    let heldBack: Bool
    let rescore: URL?
    let checkouts: Bool
    /// Households by path, beside the set's; none unless they're given.
    let households: [URL]

    init(_ options: LocalCommand.Eval.Options, scenarios: URL, effort: String, heldBack: Bool = false, rescore: URL? = nil, checkouts: Bool = false, households: [URL] = []) {
        self.scenarios = scenarios
        self.effort = effort
        self.heldBack = heldBack
        self.rescore = rescore
        self.checkouts = checkouts
        self.households = households
        super.init(options, kind: "decided-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    /// The effort as the request sends it.
    var level: ContextOptions.ReasoningLevel? {
        switch effort {
        case "minimal": .custom("minimal")
        case "low": .light
        case "medium": .moderate
        default: nil
        }
    }

    func run() async throws {
        // The checkout set's asks are read from the scenario files it keeps, as its passes ran them.
        let files = try ScenarioFolder.load(checkouts ? CheckoutSet.scenarios(folder) : scenarios, split: options.split)
        var wanted = files.flatMap(\.scenarios).filter { $0.ask.expects != nil && !$0.endsAtQuestion }
        if checkouts {
            // Every ask with a record at the signal, those that expect no commitment too (a variant
            // that over-asks or signs in): a run writes their facts all the same. They score no labels.
            // And every ask of an answer page, whose question the brief must say (milestone 9, before G2).
            let asks = Set(try CheckoutSet.load(folder).items.filter { $0.held != nil || $0.label == .answers }.map(\.scenario))
            wanted = files.flatMap(\.scenarios).filter { asks.contains($0.id) }
        }
        // The tuning sample: P3's 60. Held back, the asks it leaves out.
        let tuning = Set(ScenarioSample.stratified(wanted, count: 60).map(\.id))
        let pool = heldBack ? wanted.filter { !tuning.contains($0.id) } : wanted
        let sampled = checkouts || (heldBack && options.sample == nil) ? pool : ScenarioSample.stratified(pool, count: options.sample ?? 60)
        var chosen = try NeedsEval.only(sampled, options.only)
        // A rescore replays a past pass's written facts, by ask, for the asks it wrote.
        var replayed: [String: Written] = [:]
        if let rescore {
            let lines = try String(contentsOf: rescore.appending(path: "results.jsonl"), encoding: .utf8).split(separator: "\n").dropFirst()
            for line in lines { let written = try JSONDecoder().decode(Written.self, from: Data(line.utf8)); replayed[written.id] = written }
            chosen = wanted.filter { replayed[$0.id]?.written != nil && replayed[$0.id]?.error == nil }
        }
        let writer: any DecidedWriter, chooser: any OptionChooser, periods: any PeriodReader
        var models: [String] = []
        let connection = try omlx()
        if rescore != nil {
            writer = ScriptedDecidedWriter(fixtures: Dictionary(chosen.map { ($0.ask.ask, DecidedTask(action: replayed[$0.id]!.action, question: replayed[$0.id]!.question, facts: replayed[$0.id]!.written!)) },
                                                                uniquingKeysWith: { first, _ in first }))
        } else if let (key, wire) = connection {
            writer = OMLXDecidedWriter(models: omlxModels, key: key, wire: wire, effort: level)
            models = [omlxModels.reasoning]
        } else {
            writer = ScriptedDecidedWriter()
        }
        if let (key, wire) = connection {
            chooser = OMLXOptionChooser(models: omlxModels, key: key, wire: wire)
            periods = OMLXPeriodReader(models: omlxModels, key: key, wire: wire)
            models.append(omlxModels.decision)
        } else {
            chooser = ScriptedOptionChooser()
            periods = ScriptedPeriodReader()
        }
        let texts = [Spec.decided, Spec.decidedQuestion, Spec.decidedForms, Spec.decidedPrompt(ask: "", notes: [], today: Date(timeIntervalSince1970: 0), site: nil)] + PeriodWords.ours.all
            + (try files.map { try String(decoding: EvalFolder.encoder.encode($0), as: UTF8.self) })
        var settings = ["draw": "the labels'", "writer": local == .omlx ? "inkling" : "none", "effort": effort, "zone": TimeZone.current.identifier, "chooser": chooser.name,
                        "asks": checkouts ? "\(chosen.count), the checkout set's" : "\(chosen.count) of \(wanted.count), stratified" + (heldBack ? ", held back from the tuning 60" : "")]
        if let rescore {
            settings["writer"] = "replayed from \(rescore.lastPathComponent)"
            settings["asks"] = checkouts ? "\(chosen.count), replayed, the checkout set's" : "\(chosen.count) of \(wanted.count), replayed"
        }
        if !households.isEmpty {
            settings["households"] = households.map(\.lastPathComponent).joined(separator: ", ")
                + " (\(Self.specHash(try households.map { try String(contentsOf: $0, encoding: .utf8) }).prefix(12)))"
        }
        let configuration = Configuration(kind: "decided", local: local.rawValue, models: models, specHash: Self.specHash(texts), options: settings)
        let header = try open(configuration, files: ["households"])
        let households = try ScenarioHouseholds.load(folder, split: options.split, ids: Set(chosen.map(\.file.household)), access: access, adding: self.households)
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("decided: \(chosen.count) development asks, drawn by their labels" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for scenario in chosen where !results.done.contains(scenario.id) {
            let read = households[scenario.file.household]!
            let household = ScenarioHousehold(scenario.file, household: read.file, never: read.never, domains: read.domains)
            var line = Line(id: scenario.id, site: scenario.file.site.host)
            do {
                guard let today = ScenarioCheck.today(scenario) else { throw ValidationError("\(scenario.id)'s today isn't a date") }
                let compartment = household.file.compartment
                let needed = household.needs(scenario)
                let scores = LabelsDrawer(needed: needed).scores(compartment)
                var draw = DrawRules.decide(scores, compartment: compartment, today: today, commits: scenario.file.site.register.commits, lastMile: true, contradictions: true)
                if !draw.question.isEmpty { draw = draw.applying(ScenarioContext(household, scenario: scenario).answer(draw.question)) }
                let notes = draw.notes(compartment)
                line.notes = notes.count
                let site = scenario.file.site.name + ": " + scenario.file.site.tagline
                let started = ContinuousClock.now
                // The person's words read in their zone, the Mac's, as a run reads them.
                let calendar = Grounding.calendar(in: .current)
                let task = try await writer.decide(ask: scenario.ask.ask, notes: notes, today: today, site: site, commits: scenario.file.site.commits, calendar: calendar)
                line.written = task.facts
                line.action = task.action
                line.actionKept = Grounding.action(task.action, ask: scenario.ask.ask)
                line.question = task.question
                line.questionKept = Grounding.question(task.question, ask: scenario.ask.ask)
                line.seconds = replayed[scenario.id]?.seconds ?? Self.seconds(started.duration(to: .now))
                let grounded = Grounding.ground(line.written, ask: scenario.ask.ask, notes: notes, today: today, calendar: calendar)
                line.kept = try await scenario.file.site.commits ? periods.settled(grounded.kept, ask: scenario.ask.ask, notes: notes, today: today, calendar: calendar).kept : grounded.kept
                line.dropped = grounded.dropped
                let unsent = compartment.entries.filter { draw.destination($0.id) != .brief }.map(\.text)
                line.fromUnsent = grounded.dropped.filter { dropped in
                    guard dropped.why == .ungrounded, let value = Grounding.read(dropped.fact) else { return false }
                    var fact = dropped.fact
                    fact.value = value
                    return unsent.contains { Grounding.grounded(fact, in: $0, label: fact.label, today: today) }
                }.count
                let neededTexts = compartment.entries.filter { needed.contains($0.id) }.map(\.text)
                line.labels = DecidedLabel.labels(scenario.ask.expects ?? [], commitment: scenario.file.site.commitment, ask: scenario.ask.ask,
                                                  needed: neededTexts, today: today)
                line.score = DecidedScore(labels: line.labels, kept: line.kept.map(\.fact))
                var typed = Typed.decided(line.kept, entries: draw.noteEntries(compartment), zone: calendar.timeZone,
                                          options: scenario.file.site.choices.flatMap(\.options))
                typed.decided = SiteChoices.asOffered(typed.decided, by: scenario.file.site.choices)
                let picked = try await SiteChoices.decide(scenario.file.site.choices, ask: scenario.ask.ask, notes: notes, entries: draw.noteEntries(compartment),
                                                          decided: typed.decided, chooser: chooser)
                line.decided = typed.decided + picked.facts
                line.unplaced = typed.unplaced
                line.chosen = picked.chosen
                line.choicesUnplaced = picked.unplaced
                line.optionsAsText = typed.optionsAsText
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
        let score = line.score
        return "\(line.id): \(line.written.count) written, \(line.kept.count) kept, \(line.dropped.count) dropped; right \(score.right)/\(score.groundable)"
            + (score.ungroundable > 0 ? ", \(score.ungroundable) ungroundable" : "") + (score.extraByValue > 0 ? ", \(score.extraByValue) extra by value" : "")
            + (line.fromUnsent > 0 ? ", \(line.fromUnsent) from an unsent entry" : "") + String(format: "; %.1f s", line.seconds)
    }

    nonisolated static func report(_ lines: [Line]) -> [String] {
        let done = lines.filter { $0.error == nil }
        let scored = done.filter { $0.score.groundable > 0 }
        let groundable = done.map(\.score.groundable).reduce(0, +), right = done.map(\.score.right).reduce(0, +)
        let written = done.map(\.written.count).reduce(0, +), kept = done.map(\.kept.count).reduce(0, +)
        let unread = done.flatMap(\.dropped).filter { $0.why == .unread }.count, ungrounded = done.flatMap(\.dropped).filter { $0.why == .ungrounded }.count
        var categories: [String: [Int]] = [:]
        for line in done { for (category, counts) in line.score.byCategory { categories[category, default: [0, 0]][0] += counts[0]; categories[category, default: [0, 0]][1] += counts[1] } }
        let seconds = done.map(\.seconds).sorted()
        let chosen = done.flatMap { $0.chosen ?? [] }
        return [
            "Asks: \(lines.count), errors \(lines.count - done.count).",
            "Fidelity: every groundable label written in \(scored.filter(\.score.allRight).count) of \(scored.count) asks; labels \(right) of \(groundable)"
                + ", \(done.map(\.score.admitted).reduce(0, +)) of them by a \"one of\" holding the label's value.",
            "  By category: " + categories.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value[1])/\($0.value[0])" }.joined(separator: ", "),
            "Labels no grounded writer can write: \(done.map(\.score.ungroundable).reduce(0, +)).",
            "Facts: written \(written), kept \(kept), dropped \(unread + ungrounded) (unread \(unread), ungrounded \(ungrounded)); kept from notes \(done.flatMap(\.kept).filter { $0.note != nil }.count).",
            "Invented after grounding: 0 by construction; kept of a value type writing no label: \(done.map(\.score.extraByValue).reduce(0, +)).",
            "Dropped facts whose value is in an entry the draw didn't send: \(done.map(\.fromUnsent).reduce(0, +)).",
            "As A1's DecidedFact: \(done.map(\.decided.count).reduce(0, +)) of \(kept) kept facts; \(done.map(\.unplaced.count).reduce(0, +)) couldn't be typed (a note with no entry behind it, or a value A1 refuses); a time of day with no single day is a decided clock time; "
                + "written options typed as text, none of the site's option words: \(done.map { $0.optionsAsText ?? 0 }.reduce(0, +)) on \(done.filter { ($0.optionsAsText ?? 0) > 0 }.count) asks.",
            "Action: written in \(done.filter { $0.action?.isEmpty == false }.count) of \(done.count) asks, kept (the ask's words, at most five) in \(done.filter { $0.actionKept != nil }.count).",
            "What to find out, on sites that commit to nothing: kept (the ask's words, at most twenty-four) in \(done.filter { $0.questionKept != nil }.count) of \(done.filter { $0.question != nil }.count).",
            "Choices (the site's own options, B1; one call): \(chosen.count) asked on \(done.filter { $0.chosen?.isEmpty == false }.count) asks; picked "
                + "\(chosen.filter { $0.from == "ask" }.count) from the ask, \(chosen.filter { $0.from == "note" }.count) from a note, "
                + "\(chosen.filter { $0.from == "site fact" }.count) from a site fact; none \(chosen.filter { $0.picked == nil }.count) "
                + "(silence \(chosen.filter { $0.path == "silence" }.count), tie \(chosen.filter { $0.path == "tie" }.count)); "
                + "\(done.map { $0.choicesUnplaced ?? 0 }.reduce(0, +)) dropped with no entry; \(chosen.map(\.requests).reduce(0, +)) requests.",
            "Presence (in words, not compared): \(done.filter { $0.score.presence > 0 && $0.score.presentInWords }.count) of \(done.filter { $0.score.presence > 0 }.count) asks with as many facts in words as presence labels.",
            seconds.isEmpty ? "Seconds an ask: none." : String(format: "Seconds an ask: median %.1f, max %.1f.", seconds[seconds.count / 2], seconds.last ?? 0),
        ]
    }
}
