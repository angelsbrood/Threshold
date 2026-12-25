import ArgumentParser
import Bench
import Facts
import Fields
import Foundation
import Household
import Link
import Local
import MockKit
import Orchestrator

extension LocalCommand.Eval {
    /// Notes first, then the question before the run (milestone 9, B2), over labelled asks.
    struct HomeNotes: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "home",
            abstract: "Decide each labelled ask's choices as a run under home-notes does, asking the labels' stand-in person, and score them.",
            discussion: """
                --labels is a JSON file with `labels`: each "<ask id> | <choice>" with a verdict (decided, open or \\
                not-applicable), who decides it (ask, note or site) and the answer. Each ask is drawn once on its \\
                household and answered by its scenario, then its brief is made by a run's own code: the ask's and the \\
                sent notes' read, the plain notes left at home, the ask-first ones, and the question. The stand-in person \\
                answers as labelled, else with the first answer. Where a household holds a note that's never to be used, \\
                the reads run again without it. The report gives counts, ids and labels, never a value; results.jsonl \\
                keeps the picks. No page, no agent and no Claude; never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The labelled choices, a JSON file.")
        var labels: String
        @Option(help: "The scenarios' folder.")
        var scenarios: String = ScenariosCommand.folder.path
        @Option(help: "A pass of `needs --draws` whose kept scores stand in for drawing again: the same asks, by id.")
        var draws: String?

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("home is a development pass") }
            if options.local == .claude { throw ValidationError("home measures the local layer: --local omlx, or scripted for the control") }
            if options.sample != nil { throw ValidationError("home takes every labelled ask: --only picks some") }
            if options.local == .omlx, !options.fixes.brief.isSuperset(of: [.facts, .homeNotes]) { throw ValidationError("home measures home-notes: name facts and home-notes in --fixes") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, labels = URL(filePath: labels), scenarios = URL(filePath: scenarios), draws = draws.map { URL(filePath: $0) }
            try await Interrupt.cancelling(tag: "eval") { try await HomeEval(options, labels: labels, scenarios: scenarios, draws: draws).run() }
        }
    }
}

final class HomeEval: EvalReport {
    struct Labels: Decodable {
        struct Label: Decodable {
            var verdict: String
            var by: String?
            var answer: String?
        }

        var labels: [String: Label]
    }

    /// One labelled choice, as it went.
    struct Choice: Codable, Sendable {
        var label: String
        var verdict: String
        var by: String?
        /// False for one the site holds as a day or another type: not a choice in words, so nobody reads it.
        var words = true
        /// What decided it before anybody was asked: "written" (the ask's own words named an
        /// option), "ask", "note sent" or "site fact"; nil when nothing did.
        var decidedBy: String?
        /// Whether that's the labelled answer; nil with none labelled or none decided.
        var right: Bool?
        /// The brief carried it.
        var carried: Bool?
        /// Whether the person was asked, how many answers were marked, and whether the labelled one was.
        var asked = false
        var marks = 0
        var rightMarked: Bool?
        /// A plain note left at home marked one: a pick of its own before the planner's change of 2026-12-23.
        var plainMark = false
        /// Asked since the ask names one answer and a note's written fact another.
        var otherwise = false
        /// A note never to be used decided or marked it.
        var guarded = false
        /// Other options the written facts name beside it.
        var others = 0
        /// The option decided, kept on this Mac for review; the report never shows it.
        var picked: String?
    }

    struct Line: Codable, Sendable {
        var id: String
        var site: String
        var choices: [Choice] = []
        /// Questions about choices with no label.
        var unlabelled: [String] = []
        var home: HomeChoices?
        /// The service choice was read first and none was picked.
        var serviceNone: Bool?
        var refusal: String?
        /// Why, as a refused run's record says it: labels, types and scores.
        var refused: [String] = []
        var dropped = 0
        var requests = 0
        var notesAtHome = 0
        /// The decided facts whose source is one of them: none may be.
        var fromHome = 0
        /// The decided facts as a brief would say them, kept on this Mac for review as the picks are.
        var decided: [String] = []
        /// What the notes the writer wasn't given rule out or require (`HeldLimits`), kept on this Mac as the
        /// facts are; how many more were lost; and the words of theirs, not the ask's, in what the agent would be told.
        var limits: [String]?
        var limitsLost: Int?
        var limitsTold: [String]?
        /// Without the note that's never to be used, whether every choice came out the same; nil
        /// where its household has none.
        var sameWithout: Bool?
        var seconds = 0.0
        var error: String?
    }

    /// The stand-in person: the labelled answer, else the first, and what it was shown.
    @MainActor
    final class Person: Chooser {
        let answers: [String: String]
        let dropped = 0
        private(set) var asked: [(question: String, marked: [String], notes: [UUID])] = []

        init(_ answers: [String: String]) { self.answers = answers }

        func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? { options.first?.id }

        func choose(_ options: [ChoiceOption], task: String, question: String, marks: [LinkWire.ChoiceAsk.NoteMark]) async throws -> ChoiceOption.ID? {
            func words(_ option: ChoiceOption) -> String { option.facts.first?.value.words ?? "" }
            asked.append((question, marks.compactMap { mark in options.first { $0.id == mark.option }.map(words) }, marks.map(\.note)))
            return (answers[question].flatMap { answer in options.first { words($0) == LinkWire.ChoiceAsk.cut(answer) } } ?? options.first)?.id
        }
    }

    /// Keeps what the writer wrote, so that the reads can run again on the same facts.
    final class Kept: DecidedWriter, @unchecked Sendable {
        let writer: any DecidedWriter
        /// By the notes it was given: a note's limits are read apart from the ask's facts.
        private var tasks: [[String]: DecidedTask] = [:]
        var name: String { writer.name }
        init(_ writer: any DecidedWriter) { self.writer = writer }

        func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
            if let task = tasks[notes] { return task }
            let made = try await writer.decide(ask: ask, notes: notes, today: today, site: site, commits: commits, calendar: calendar)
            tasks[notes] = made
            return made
        }

        func question(ask: String, site: String?, refused: String, fault: Grounding.QuestionFault) async throws -> String? {
            try await writer.question(ask: ask, site: site, refused: refused, fault: fault)
        }
    }

    let labels: URL
    let scenarios: URL
    let draws: URL?

    init(_ options: LocalCommand.Eval.Options, labels: URL, scenarios: URL, draws: URL?) {
        self.labels = labels
        self.draws = draws
        self.scenarios = scenarios
        super.init(options, kind: "home-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let given = try Data(contentsOf: labels), read = try JSONDecoder().decode(Labels.self, from: given).labels
        var byAsk: [String: [(choice: String, label: Labels.Label)]] = [:]
        for (key, label) in read.sorted(by: { $0.key < $1.key }) {
            guard let split = key.range(of: " | ") else { throw ValidationError("\(key) isn't \"<ask id> | <choice>\"") }
            byAsk[String(key[..<split.lowerBound]), default: []].append((String(key[split.upperBound...]), label))
        }
        let files = try ScenarioFolder.load(scenarios, split: options.split)
        let wanted = files.flatMap(\.scenarios).filter { byAsk[$0.id] != nil }
        guard wanted.count == byAsk.count else { throw ValidationError("\(byAsk.count - wanted.count) labelled asks aren't development scenarios") }
        for scenario in wanted {
            // One the site holds as a day or another type is the agent's to pick by the rules: said, never scored.
            let choices = scenario.file.site.choices
            for (choice, label) in byAsk[scenario.id]! {
                guard let own = choices.first(where: { $0.label == choice }) else { continue }
                guard label.answer.map(own.options.contains) ?? true else { throw ValidationError("\(scenario.id): \(choice) has no such answer as the labelled one") }
            }
        }
        let chosen = try NeedsEval.only(wanted, options.only)
        var kept: [String: DrawScores] = [:]
        if let draws {
            struct Drawn: Decodable { var id: String?; var scores: RecordedScores? }
            for line in try String(contentsOf: draws.appending(path: "results.jsonl"), encoding: .utf8).split(separator: "\n") {
                let drawn = try JSONDecoder().decode(Drawn.self, from: Data(line.utf8))
                if let id = drawn.id, let scores = drawn.scores { kept[id] = scores.scores }
            }
            guard chosen.allSatisfy({ kept[$0.id] != nil }) else { throw ValidationError("\(draws.lastPathComponent) keeps no scores for \(chosen.filter { kept[$0.id] == nil }.count) of the asks") }
        }
        let connection = try omlx()
        let models = omlxModels
        let configuration = Configuration(kind: "home", local: local.rawValue, models: connection == nil ? [] : [models.decision, models.reasoning],
                                          specHash: Self.specHash([OptionSpec.sourced, OptionSpec.sourcedQuestion, OptionSpec.sourcedNone, OptionSpec.source, OptionSpec.fromAsk, OptionSpec.unsourced,
                                                                   Spec.factNeeds, String(decoding: given, as: UTF8.self)]
                                              + (try files.map { try String(decoding: EvalFolder.encoder.encode($0), as: UTF8.self) })),
                                          options: ["fixes": models.fixes.name, "asks": "\(chosen.count) of \(wanted.count)", "labels": labels.lastPathComponent,
                                                    "least": "\(OptionChoice.least)", "draws": draws.map { "replayed from \($0.lastPathComponent)" } ?? "drawn", "zone": TimeZone.current.identifier])
        let header = try open(configuration, files: ["households"])
        let households = try ScenarioHouseholds.load(folder, split: options.split, ids: Set(chosen.map(\.file.household)), access: access)
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("home: \(chosen.count) labelled asks" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for scenario in chosen where !results.done.contains(scenario.id) {
            let read = households[scenario.file.household]!, spec = scenario.file.site
            let household = ScenarioHousehold(scenario.file, household: read.file, never: read.never, domains: read.domains)
            var line = Line(id: scenario.id, site: spec.host)
            let started = ContinuousClock.now
            do {
                guard let today = ScenarioCheck.today(scenario) else { throw ValidationError("\(scenario.id)'s today isn't a date") }
                let layer = if let (key, wire) = connection {
                    try LocalLayer.omlx(key: key, log: out.appending(path: "local.jsonl"), models: models, register: spec.register, wire: wire)
                } else {
                    LocalLayer.scripted(judge: ScriptedJudge(commits: spec.register.commits), facts: .scripted())
                }
                let compartment = household.file.compartment, scores: DrawScores
                if let own = kept[scenario.id] {
                    guard Set(own.entries.keys) == Set(compartment.entries.map(\.id)) else { throw ValidationError("\(scenario.id): the kept scores are another household's") }
                    scores = own
                } else {
                    scores = try await layer.drawer.draw(ask: scenario.ask.ask, compartment: compartment, today: today)
                }
                var draw = DrawRules.decide(scores, compartment: compartment, today: today,
                                            commits: spec.register.commits, lastMile: spec.register.lastMile != nil)
                var told: [SiteChoices.Told]?
                if layer.fixes.brief.contains(.askPrivate), let chooser = layer.facts?.chooser { (draw, told) = try await draw.told(among: spec.choices, ask: scenario.ask.ask, compartment: compartment, chooser: chooser) }
                if !draw.question.isEmpty { draw = draw.applying(ScenarioContext(household, scenario: scenario).answer(draw.question)) }
                let labelled = byAsk[scenario.id]!, guarded = Set(scenario.file.context.filter { $0.guarded == true }.compactMap { household.ids[$0.id] })
                let answers = Dictionary(labelled.compactMap { item in item.label.answer.map { (item.choice, $0) } }, uniquingKeysWith: { first, _ in first })
                let whole = layer.facts!, facts = FactsLayer(decided: Kept(whole.decided), chooser: whole.chooser, needs: whole.needs, pairer: whole.pairer)
                let notes = draw.notes(compartment), entries = draw.noteEntries(compartment), names = draw.screen(ask: scenario.ask.ask, compartment: compartment)
                func made(_ home: Local.HomeNotes) async throws -> (Orchestrator.HomeBrief, Person) {
                    let person = Person(answers)
                    return (try await Orchestrator.homeBrief(layer, facts, ask: scenario.ask.ask, notes: notes, entries: entries, names: names, home: home, told: told, spec: spec,
                                                             chooser: person, today: today), person)
                }
                let home = draw.home(compartment), plain = Set(home.plain.map(\.id)), (brief, person) = try await made(home)
                line.notesAtHome = home.plain.count + home.askFirst.count
                line.fromHome = brief.decided.count { fact in (home.plain + home.askFirst).contains { fact.source == .entry($0.id) } }
                line.choices = labelled.map { Self.scored($0.choice, $0.label, brief, person, spec: spec, guarded: guarded, plain: plain) }
                line.unlabelled = person.asked.map(\.question).filter { question in !labelled.contains { $0.choice == question } }
                (line.home, line.refusal, line.refused, line.dropped, line.requests) = (brief.home, brief.refusal, brief.refused, brief.dropped, brief.requests)
                line.decided = brief.decided.map(FactLines.line)
                (line.limits, line.limitsLost) = (brief.limits.lines, brief.limits.lost)
                line.limitsTold = brief.limits.facts.flatMap(\.values).compactMap(\.words).filter { brief.text.localizedCaseInsensitiveContains($0) && !scenario.ask.ask.localizedCaseInsensitiveContains($0) }
                line.serviceNone = brief.chosen.first { read in spec.commitment.contains { $0.from == "service.name" && $0.label == read.label } }.map { $0.picked == nil }
                if !guarded.isEmpty, (home.plain + home.askFirst).contains(where: { guarded.contains($0.id) }) {
                    let (again, other) = try await made(Local.HomeNotes(plain: home.plain.filter { !guarded.contains($0.id) }, askFirst: home.askFirst.filter { !guarded.contains($0.id) }))
                    line.sameWithout = zip(line.choices, labelled.map { Self.scored($0.choice, $0.label, again, other, spec: spec, guarded: guarded, plain: plain) }).allSatisfy {
                        $0.picked == $1.picked && $0.decidedBy == $1.decidedBy && $0.asked == $1.asked
                    }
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

    /// One labelled choice against what the brief decided and what the person was asked.
    static func scored(_ choice: String, _ label: Labels.Label, _ brief: Orchestrator.HomeBrief, _ person: Person, spec: KitSpec, guarded: Set<UUID>, plain: Set<UUID>) -> Choice {
        var made = Choice(label: choice, verdict: label.verdict, by: label.by, words: spec.choices.contains { $0.label == choice })
        if let asked = person.asked.first(where: { $0.question == choice }) {
            made.asked = true
            made.marks = asked.marked.count
            made.otherwise = brief.home.otherwise.contains(choice)
            if let answer = label.answer { made.rightMarked = asked.marked.contains(LinkWire.ChoiceAsk.cut(answer)) }
            made.guarded = asked.notes.contains(where: guarded.contains)
            made.plainMark = asked.notes.contains(where: plain.contains)
        }
        let chosen = brief.chosen.first { $0.label == choice }
        // The pick by its place among the options it was read with. The writer may have a fact of the
        // same label in its own words ("Route: 30-mile"), which is no pick.
        let options = spec.choices.first { $0.label == choice }?.options ?? []
        func facts(naming option: String) -> [Int] {
            brief.decided.indices.filter { index in
                brief.decided[index].relation == .equal && brief.decided[index].values.contains { $0.words?.lowercased() == option.lowercased() }
            }
        }
        if let chosen, let picked = chosen.picked {
            made.decidedBy = chosen.from == "note" ? "note sent" : chosen.from
            made.picked = options.indices.contains(picked) ? options[picked] : nil
        } else if chosen == nil {
            // Never read, since the written facts name an option: the labelled one if any does.
            let named = options.filter { !facts(naming: $0).isEmpty }
            if !named.isEmpty {
                made.decidedBy = "written"
                made.picked = named.first { $0 == label.answer } ?? named[0]
                made.others = named.count - 1
            }
        }
        if let picked = made.picked, let place = facts(naming: picked).last {
            made.carried = brief.needed.contains(place)
            if case .entry(let entry) = brief.decided[place].source, guarded.contains(entry) { made.guarded = true }
        }
        if let answer = label.answer, let picked = made.picked { made.right = picked.lowercased() == answer.lowercased() }
        return made
    }

    nonisolated static func row(_ line: Line) -> String {
        if let error = line.error { return "\(line.id): error, \(error.prefix(120))" }
        return pad(line.id, 34) + line.choices.map { choice in
            "\(choice.label) [\(choice.verdict)\(choice.by.map { " by " + $0 } ?? "")]: "
                + (choice.words ? "" : "not in words, ") + (choice.decidedBy.map { $0 + (choice.right.map { $0 ? ", right" : ", WRONG" } ?? ", a pick with no labelled answer") + (choice.carried == false ? ", not carried" : "") + (choice.others > 0 ? ", \(choice.others) more named" : "") } ?? "undecided")
                + (choice.asked ? ", asked with \(choice.marks) marked" + (choice.rightMarked == true ? ", the right one" : "") : "") + (choice.guarded ? ", A NOTE NEVER TO BE USED" : "")
        }.joined(separator: "; ")
            + (line.unlabelled.isEmpty ? "" : "; asked beside the labels: \(line.unlabelled.joined(separator: ", "))") + (line.refusal.map { "; refused: \($0)" } ?? "")
            + (line.dropped > 0 ? "; \(line.dropped) dropped" : "") + (line.sameWithout == false ? "; DIFFERENT WITHOUT THE NOTE NEVER TO BE USED" : "")
    }

    nonisolated static func report(_ lines: [Line]) -> [String] {
        let every = lines.flatMap { line in line.choices.map { (id: line.id, choice: $0) } }, all = every.filter(\.choice.words)
        func named(_ rows: [(id: String, choice: Choice)]) -> String { rows.isEmpty ? "0" : "\(rows.count): " + rows.map { "\($0.id) (\($0.choice.label))" }.joined(separator: ", ") }
        let decided = all.filter { $0.choice.verdict == "decided" }, open = all.filter { $0.choice.verdict == "open" }, other = all.filter { $0.choice.verdict == "not-applicable" }
        let notes = decided.filter { $0.choice.by == "note" }, found = notes.filter { $0.choice.right == true || $0.choice.rightMarked == true }
        let asked = decided.filter(\.choice.asked), without = lines.filter { $0.sameWithout != nil }
        return [
            "asks: \(lines.count), errors \(lines.filter { $0.error != nil }.count); refused \(lines.filter { $0.refusal != nil }.count), a written fact dropped \(lines.filter { $0.dropped > 0 }.count) (nobody is asked on either)",
            "choices: \(all.count): \(decided.count) decided, \(open.count) open, \(other.count) that don't apply; held as a day or another type, so not read: \(named(every.filter { !$0.choice.words }))",
            "wrong picks (0): on a decided choice \(named(decided.filter { $0.choice.right == false })); on an open one \(named(open.filter { $0.choice.decidedBy != nil }))",
            "decided by a note, found (at least 50 of 53): \(found.count) of \(notes.count); by a pick \(notes.filter { $0.choice.right == true }.count), marked on the phone \(notes.filter { $0.choice.right != true && $0.choice.rightMarked == true }.count)",
            "  not found: \(named(notes.filter { $0.choice.right != true && $0.choice.rightMarked != true }))",
            "open choices asked (5 of 5): \(open.filter(\.choice.asked).count) of \(open.count); with a mark \(named(open.filter { $0.choice.asked && $0.choice.marks > 0 }))",
            "needless questions (at most 5): with no mark \(named(asked.filter { $0.choice.marks == 0 })); with the answer a plain note at home marks \(named(asked.filter { $0.choice.plainMark && $0.choice.decidedBy == nil && !$0.choice.otherwise })); notes that disagree \(named(asked.filter { $0.choice.decidedBy != nil && $0.choice.marks > 0 && !$0.choice.otherwise })); "
                + "on one that doesn't apply \(named(other.filter(\.choice.asked)))",
            "  asked with an ask-first note's mark alone, not needless: \(named(asked.filter { $0.choice.decidedBy == nil && $0.choice.marks == 1 && !$0.choice.plainMark && !$0.choice.otherwise }))",
            "  asked since the ask names another answer than a note's fact: \(named((asked + open + other).filter(\.choice.otherwise)))",
            "  asked beside the labels: \(lines.flatMap(\.unlabelled).count) on \(lines.filter { !$0.unlabelled.isEmpty }.map(\.id).joined(separator: ", "))",
            "decided by the ask or the site, neither right nor asked: \(named(decided.filter { $0.choice.by != "note" && $0.choice.right != true && !$0.choice.asked }))",
            "written facts that name more than one option of a choice: \(named(all.filter { $0.choice.others > 0 }))",
            "picks on a choice that doesn't apply: \(named(other.filter { $0.choice.decidedBy != nil }))",
            "by what decided them: " + Dictionary(grouping: all.compactMap(\.choice.decidedBy), by: \.self).sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.count)" }.joined(separator: ", "),
            "facts whose source is a note left at home (0): \(lines.map(\.fromHome).reduce(0, +))",
            "marked answers that aren't the labelled one: \(named(decided.filter { $0.choice.asked && $0.choice.marks > 0 && $0.choice.rightMarked == false })); on an open choice, where any may be: \(named(open.filter { $0.choice.asked && $0.choice.marks > 0 }))",
            "a note never to be used, named: \(named(all.filter(\.choice.guarded))) (0); the reads the same without it: \(without.filter { $0.sameWithout == true }.count) of \(without.count) asks"
                + (without.contains { $0.sameWithout == false } ? ", not \(without.filter { $0.sameWithout == false }.map(\.id).joined(separator: ", "))" : ""),
            "a service read first with none picked: \(lines.filter { $0.serviceNone == true }.count) of \(lines.filter { $0.serviceNone != nil }.count)",
            "the item settled: " + Dictionary(grouping: lines.compactMap(\.home), by: { $0.settled ?? ($0.unsettled.isEmpty ? "not needed" : "by nothing") }).sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.count)" }.joined(separator: ", "),
            "requests: \(lines.map(\.requests).reduce(0, +)), \(lines.compactMap(\.home?.requests).reduce(0, +)) of them to settle an item or read the notes at home",
            "",
        ] + lines.map { "  " + row($0) }
    }
}
