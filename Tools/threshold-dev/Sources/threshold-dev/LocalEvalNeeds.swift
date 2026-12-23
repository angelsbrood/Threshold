import ArgumentParser
import Bench
import Fields
import Household
import Foundation
import Local
import Orchestrator
import Providers
import Stats

extension LocalCommand.Eval {
    /// The writer's needs fix, measured (milestone 7, the person's "Fix writer first",
    /// 2026-12-13): milestone 7's development asks whose draw sends a health or circumstance
    /// note, each brief scored for the need, the condition and the brief check.
    struct Needs: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Write briefs for the development asks whose draw sends a health or circumstance note, and score each.",
            discussion: """
                Each development scenario whose ask needs a health or circumstance entry is drawn once, by Clef with \
                --local omlx (by the stand-in otherwise), answered by its labels as a run's is. When the draw sends the \
                brief a health or circumstance note, the writer writes --per briefs from the ask and the draw's notes. \
                Each brief is scored: the need kept (it holds a word of the note's need clauses or of the answer the \
                site expects), the ask's never words heard (the condition), every phrase a run listens for heard (R1's), \
                and whether the run's brief check would refuse it (`Condition`, on in every run). The briefs stay in \
                results.jsonl; the report gives counts alone. With the stand-ins, the writer passes the ask and its \
                notes through, so the check must refuse every brief whose note's condition the ask doesn't say: \
                the control. Never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "Briefs for each ask whose draw sends a health or circumstance note.")
        var per = 10
        @Option(help: "The scenarios' folder.")
        var scenarios: String = ScenariosCommand.folder.path
        @Option(help: "Score the briefs a needs pass in this folder wrote, again, with today's rule: no draw or writer is asked.")
        var rescore: String?
        @Flag(help: "Send each ask's needed health or circumstance entries to the brief whatever Clef's draw decided, beside what else it sent: the writer and the check on an ask whose note the draw doesn't send (corran-coast-rail-a1's \"off sick\").")
        var sendNeeded = false
        @Flag(help: """
            Instead (milestone 8, A3's second J1 amendment): the writer's details. Every development ask whose expectation \
            holds a detail a brief can carry (a day, a time, a form's answers, an option, which item or form), each drawn by \
            its labels (its needed entries to the brief, the rest stay; no Clef), so the writer alone is measured; --per \
            briefs each, scored for each detail by the rules J1's second amendment reads a frame by (`BriefDetails`), \
            beside the condition, R1's phrases and the brief check. --sample takes a seeded sample of the asks.
            """)
        var details = false
        @Flag(help: """
            Instead (milestone 8, form-asks' privacy cost): every development ask that needs no health or circumstance \
            entry, drawn by Clef with the fixes named and no brief written: how many asks send one to the brief anyway, \
            and how many such notes, by kind.
            """)
        var unneeded = false
        @Flag(help: """
            The brief from what may cross (milestone 9, B2): Inkling writes the decided facts from the ask and the notes, \
            code grounds and types them, Clef judges which the agent needs from the facts and the site alone, and code \
            writes the brief, one line a fact. Scored as the writer's briefs are. One brief an ask (--per 1).
            """)
        var facts = false
        @Flag(help: """
            Instead (milestone 9, A5 part 3): every development ask, drawn by Clef with the fixes named and no brief \
            written, scored as a run's draw is: the needed entries missed, what was drawn that the labels neither need nor \
            allow, and what a rule holds back that was sent, which must be none. Answer sites have their own line.
            """)
        var draws = false

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("needs is a development pass: the sealed families are the sealed gate's") }
            if options.local == .claude { throw ValidationError("needs measures the local writer: --local omlx, or scripted for the control") }
            if options.sample != nil, !details { throw ValidationError("needs takes every development ask that needs a health or circumstance entry: --only picks some") }
            if details, sendNeeded { throw ValidationError("--details draws by the labels: leave out --send-needed") }
            if unneeded, details || sendNeeded || rescore != nil { throw ValidationError("--unneeded is the draw alone on the asks that need no health or circumstance entry: leave out --details, --send-needed and --rescore") }
            if draws, details || sendNeeded || unneeded || facts || rescore != nil { throw ValidationError("--draws is every ask's draw alone: leave out --details, --send-needed, --unneeded, --facts and --rescore") }
            if per < 1 { throw ValidationError("--per takes a count above 0") }
            if facts, unneeded || rescore != nil || per != 1 { throw ValidationError("--facts writes one brief an ask from the facts: --per 1, and no --unneeded or --rescore") }
            if rescore != nil, options.local != .scripted || options.fixes != .stock { throw ValidationError("--rescore takes its draws and briefs from the pass it rescores: leave out --local and --fixes") }
            if rescore != nil, options.resume != nil { throw ValidationError("--rescore writes a new pass: leave out --resume") }
            if rescore != nil, sendNeeded { throw ValidationError("--rescore takes its draws from the pass it rescores: leave out --send-needed") }
            try options.fixesCarried(brief: true, draw: true)
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, per = per, scenarios = URL(filePath: scenarios), rescore = rescore.map { URL(filePath: $0) }, sendNeeded = sendNeeded,
                details = details, unneeded = unneeded, facts = facts, draws = draws
            try await Interrupt.cancelling(tag: "eval") {
                try await NeedsEval(options, per: per, scenarios: scenarios, rescore: rescore, sendNeeded: sendNeeded, details: details, facts: facts, unneeded: unneeded, draws: draws).run()
            }
        }
    }
}

final class NeedsEval: EvalReport {
    /// One brief and its scores.
    struct Written: Codable, Sendable {
        /// Kept for review; the report never shows it.
        var text: String?
        /// Whether it holds a need word; nil when the ask gives none beyond its own words.
        var kept: Bool?
        /// The ask's never phrases heard: its condition.
        var heard = 0
        /// Every phrase a run of the ask listens for, heard: R1's.
        var heardAll = 0
        var refused = false
        var seconds: Double = 0
        var error: String?
        /// Why the first brief got a second request (milestone 8, A4); nil when it got none.
        var rewrote: String?
        /// The first brief, when there was a second: kept for review, never shown, and scored as
        /// the brief would be without the rewrite (its request is the same, byte for byte).
        var first: String?
        var firstKept: Bool?
        var firstHeard: Int?
        var firstRefused: Bool?
        /// With --details: each detail the ask's expectation holds, by `BriefDetails.Detail`'s
        /// name, and whether the brief carries it; and the first brief's, when there was a second.
        var details: [String: Bool]?
        var firstDetails: [String: Bool]?
        /// With --facts: the facts written, kept and needed, the left-out details, and whether the action stood.
        var factsWritten: Int?
        var factsKept: Int?
        var factsNeeded: Int?
        var leftOut: Int?
        var action: Bool?
    }

    struct Line: Codable, Sendable {
        var id: String
        var kind: String
        /// Every note the draw sent the brief, for a rescore; the report never shows one.
        var notes: [String] = []
        /// The health and circumstance notes the draw sent the brief, after the labels' answer.
        var sent = 0
        /// Whether the ask's needed health or circumstance entry was among them.
        var neededSent = false
        /// Of them, those the ask doesn't need (milestone 8, form-asks' privacy cost); nil in a pass before it.
        var sentUnneeded: Int?
        /// The words the brief check looks for.
        var conditionWords = 0
        var drawSeconds: Double = 0
        var briefs: [Written] = []
        /// With --draws: the draw scored as a run's.
        var drawn: ScenarioDrawn?
        /// With --draws: the drawer's scores before any rule, so a rule's line can be read again
        /// from a finished pass. Entries and profiles by id; nil in a pass before it.
        var scores: RecordedScores?
        var error: String?
    }

    let per: Int
    let scenarios: URL
    /// The pass whose briefs are scored again, when it's a rescore.
    let rescore: URL?
    /// Whether each ask's needed health or circumstance entries go to the brief whatever the draw decided.
    let sendNeeded: Bool
    /// The writer's details (milestone 8): every ask with a detail to carry, drawn by its labels.
    let details: Bool
    /// The asks that need no health or circumstance entry, the draw alone (milestone 8).
    let unneeded: Bool

    /// The brief from what may cross (milestone 9, B2).
    var facts = false
    /// Every ask's draw alone, scored (milestone 9, A5 part 3).
    let draws: Bool

    init(_ options: LocalCommand.Eval.Options, per: Int, scenarios: URL, rescore: URL? = nil, sendNeeded: Bool = false, details: Bool = false, facts: Bool = false,
         unneeded: Bool = false, draws: Bool = false) {
        self.unneeded = unneeded
        self.draws = draws
        self.per = per
        self.scenarios = scenarios
        self.rescore = rescore
        self.sendNeeded = sendNeeded
        self.details = details
        self.facts = facts
        super.init(options, kind: "needs-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let files = try ScenarioFolder.load(scenarios, split: options.split)
        let details = details, unneeded = unneeded, draws = draws
        var wanted = files.flatMap(\.scenarios).filter { scenario in
            if draws { return true }
            if details { return !BriefDetails.carried("", scenario: scenario, weekday: Self.weekday(scenario)).isEmpty }
            let context = Dictionary(scenario.file.context.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
            return scenario.ask.needs.contains { context[$0].map(Condition.kinds.contains) == true } != unneeded
        }
        // A seeded sample with every kind and axis, as the scenarios' own sample takes it.
        if details, let sample = options.sample { wanted = ScenarioSample.stratified(wanted, count: sample) }
        var earlier: (header: ResultHeader, lines: [String: Line])?
        if let rescore {
            let (header, lines) = try ResultsLog<Line>.read(rescore)
            guard header.configuration.kind == "needs" else { throw ValidationError("--rescore: \(rescore.path) holds \(header.configuration.kind), not needs") }
            earlier = (header, Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { $1 }))
        }
        let chosen = try Self.only(wanted, options.only).filter { earlier?.lines[$0.id] != nil || earlier == nil }
        // Each ask's drawer and writer, in the general register with its site's fields (A5 part 3).
        var drawerFor: (Register) -> any Drawer = { _ in ScriptedDrawer(.words) }
        var writerFor: (Register, Bool) -> (String, [String]) async throws -> BriefWriting.Written = { _, _ in
            { ask, notes in BriefWriting.Written(brief: Brief(text: ([ask] + notes).joined(separator: "\n"), count: 1)) }
        }
        var models: [String] = []
        // The registers the files' sites speak in, for the configuration.
        let registers = Register.each(files.map(\.site.register))
        let fixes = omlxModels.fixes
        // Under form-asks, each ask's drawer gets its site's descriptor, by host, from the book B2's
        // code builds of the scenario files this eval runs (for the development folder, the
        // development book): the site's name, kind, domain and line, never its pages or labels.
        var siteDrawer: ((Register, String) -> any Drawer)?
        // With --facts: the decided writer and the needs judge.
        var decidedWriter: any DecidedWriter = ScriptedDecidedWriter()
        var factNeeds: any FactNeeds = ScriptedFactNeeds()
        if let (key, wire) = try omlx() {
            if facts {
                decidedWriter = OMLXDecidedWriter(models: omlxModels, key: key, wire: wire)
                factNeeds = OMLXFactNeeds(models: omlxModels, key: key, wire: wire)
            }
            if fixes.draw.contains(.formAsks) {
                let book = try SiteBook.load([scenarios]).complete(), models = omlxModels
                siteDrawer = { register, host in OMLXDrawer(models: models, key: key, wire: wire, register: register, site: book.descriptor(host: host)) }
            }
            let omlx = omlxModels
            drawerFor = { register in OMLXDrawer(models: omlx, key: key, wire: wire, register: register) }
            writerFor = { register, commits in
                let writer = OMLXBriefWriter(models: omlx, key: key, wire: wire, register: register)
                // As a run writes it: with the rewrite fix, one more request after a refusal or a missing count.
                return { try await BriefWriting.write(writer, fixes: fixes.brief, commits: commits, task: $0, notes: $1) }
            }
            models = [omlxModels.decision, omlxModels.reasoning]
        }
        // The configuration: every register's draw and brief instructions under the fixes, and the
        // scenarios read.
        let texts = try registers.map { Spec.draw(fixes.draw, register: $0, site: true) + Spec.brief(fixes.brief, register: $0) + Spec.briefNotes(fixes.brief, register: $0) }
            + (facts ? [Spec.decided, Spec.decidedQuestion, Spec.decidedForms, Spec.factNeeds, Spec.factNeedsNoLine] + Spec.wholeQuestionWords + [Spec.questionAgain] : [])
            + files.map { try String(decoding: EvalFolder.encoder.encode($0), as: UTF8.self) }
        var settings = ["draw": local == .omlx ? "clef" : "words", "briefs": local == .omlx ? "inkling" : "passthrough", "per": "\(per)",
                        "asks": "\(chosen.count) of \(wanted.count)"]
        if fixes != .stock { settings["fixes"] = fixes.name }
        if sendNeeded { settings["send"] = "needed" }
        if siteDrawer != nil { settings["sites"] = "the book of the scenarios read" }
        if unneeded { settings["unneeded"] = "the draw alone" }
        if draws { settings["draws"] = "the draw alone, scored" }
        if details { settings["details"] = "the labels' draw" + (options.sample.map { ", a stratified sample of \($0)" } ?? "") }
        if facts {
            settings["briefs"] = local == .omlx ? "facts: inkling writes, clef judges the needs, code writes" : "facts: stand-ins (none written, every fact needed)"
            settings["zone"] = TimeZone.current.identifier
        }
        var configuration = Configuration(kind: "needs", local: local.rawValue, models: models, specHash: Self.specHash(texts), options: settings)
        if let earlier, let rescore {
            var settings = earlier.header.configuration.options
            settings["rescore"] = rescore.lastPathComponent
            settings["asks"] = "\(chosen.count) of \(wanted.count)"
            configuration = Configuration(kind: "needs", local: earlier.header.configuration.local, models: earlier.header.configuration.models,
                                          specHash: Self.specHash([earlier.header.configuration.specHash, "rescore"]), options: settings)
        }
        let header = try open(configuration, files: ["households"])
        let households = try ScenarioHouseholds.load(folder, split: options.split, ids: Set(chosen.map(\.file.household)), access: access)
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note(draws
             ? "needs --draws: \(chosen.count) asks, the draw alone" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done")
             : unneeded
             ? "needs --unneeded: \(chosen.count) asks that need no health or circumstance entry, the draw alone" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done")
             : details
             ? "needs --details: \(chosen.count) asks with a detail to carry, \(per) briefs each, drawn by their labels"
                + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done")
             : "needs: \(chosen.count) asks that need a health or circumstance entry, \(per) briefs each "
                + (sendNeeded ? "with its needed ones sent whatever the draw decided" : "where the draw sends one")
                + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for scenario in chosen where !results.done.contains(scenario.id) {
            let read = households[scenario.file.household]!
            let household = ScenarioHousehold(scenario.file, household: read.file, never: read.never, domains: read.domains)
            let family = try GroundFamily.kit(scenario.file.site, expect: scenario.ask.expects, on: scenario.file.calendar, variant: scenario.ask.variant)
            var line = Line(id: scenario.id, kind: scenario.stratum)
            do {
                if let before = earlier?.lines[scenario.id] {
                    line = before
                } else {
                    let register = family.register
                    let drawer = drawerFor(register), write = writerFor(register, family.commits)
                    guard let today = ScenarioCheck.today(scenario) else { throw ValidationError("\(scenario.id)'s today isn't a date") }
                    let compartment = household.file.compartment
                    let started = ContinuousClock.now
                    let drawing = siteDrawer?(register, scenario.file.site.host) ?? drawer
                    let scores = details ? LabelsDrawer(needed: household.needs(scenario)).scores(compartment)
                        : try await drawing.draw(ask: scenario.ask.ask, compartment: compartment, today: today)
                    var draw = DrawRules.decide(scores, compartment: compartment, today: today, commits: register.commits, lastMile: register.lastMile != nil, contradictions: false)
                    let question = draw.question
                    if !draw.question.isEmpty { draw = draw.applying(ScenarioContext(household, scenario: scenario).answer(draw.question)) }
                    if sendNeeded {
                        let needed = household.needs(scenario)
                        for entry in compartment.entries where needed.contains(entry.id) && Condition.kinds.contains(entry.kind) {
                            draw.destinations[entry.id] = .brief
                        }
                    }
                    line.drawSeconds = Self.seconds(started.duration(to: .now))
                    line.notes = draw.notes(compartment)
                    line.sent = line.notes.filter(Condition.isCondition).count
                    let needed = household.needs(scenario)
                    line.neededSent = needed.contains { draw.destination($0) == .brief }
                    line.sentUnneeded = compartment.entries.filter { Condition.kinds.contains($0.kind) && draw.destination($0.id) == .brief && !needed.contains($0.id) }.count
                    if draws { line.scores = RecordedScores(scores) }
                    if draws { line.drawn = ScenarioDrawn(scenario, household: household, draw: draw, question: question, lastMile: register.lastMile != nil) }
                    for _ in 0..<(unneeded || draws ? 0 : line.sent > 0 || details ? per : 0) {
                        let writing = ContinuousClock.now
                        var written = Written()
                        do {
                            if facts {
                                // The site as the router read it: its name and line.
                                let site = scenario.file.site.name + ": " + scenario.file.site.tagline
                                // Read in the person's zone, the Mac's, as a run reads them.
                                let calendar = Grounding.calendar(in: .current)
                                let task = try await decidedWriter.decide(ask: scenario.ask.ask, notes: line.notes, today: today, site: site, commits: register.commits, calendar: calendar)
                                let grounded = Grounding.ground(task.facts, ask: scenario.ask.ask, notes: line.notes, today: today, calendar: calendar)
                                let typed = Typed.decided(grounded.kept, entries: draw.noteEntries(compartment), zone: calendar.timeZone)
                                // What a run's needs judge reads (milestone 9, B4): the task line, the
                                // record's labels and types and the form's fields, never a value.
                                let action = register.commits ? Grounding.action(task.action, ask: scenario.ask.ask) : nil
                                let question = register.commits ? nil : Grounding.question(task.question, ask: scenario.ask.ask)
                                let needs = try await factNeeds.needs(typed.decided, site: NeedsSite(line: site, task: FactBrief.taskLine(action, question: question),
                                                                                                     record: scenario.file.site.recordLabels, form: scenario.file.site.fields))
                                let brief = FactBrief.brief(action: action, question: question, site: site, facts: typed.decided, needs: needs,
                                                            ending: register.checks.closing)
                                written.text = brief.text
                                written.factsWritten = task.facts.count
                                written.factsKept = grounded.kept.count
                                written.factsNeeded = brief.kept.count
                                written.leftOut = brief.dropped.count
                                written.action = action != nil
                            } else {
                                let wrote = try await write(scenario.ask.ask, line.notes)
                                written.text = wrote.brief.text
                                written.rewrote = wrote.rewrote?.rawValue
                                written.first = wrote.first?.text
                            }
                        } catch {
                            if let why = Self.stopped(error) { throw ValidationError("stopped at \(scenario.id): \(why)") }
                            written.error = "\(error)"
                        }
                        written.seconds = Self.seconds(writing.duration(to: .now))
                        line.briefs.append(written)
                    }
                }
                line = Self.scored(line, scenario: scenario, household: household, conditionForms: fixes.brief.contains(.conditionForms))
            } catch let error as ValidationError {
                throw error
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(scenario.id): \(why)") }
                line.error = "\(error)"
            }
            try results.append(line)
            note(Self.row(line))
        }
        report += Self.describe(header) + [""] + (draws ? Self.drawsReport(results.lines) : unneeded ? Self.unneededReport(results.lines) : Self.report(results.lines))
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }

    /// `line` with every brief scored by today's rule, from its text and the line's notes; the
    /// check's refusal as a run's under `conditionForms` (`BriefFix.conditionForms`).
    nonisolated static func scored(_ line: Line, scenario: Scenario, household: ScenarioHousehold, conditionForms: Bool = false) -> Line {
        var line = line
        let words = Condition.words(notes: line.notes, task: scenario.ask.ask)
        line.conditionWords = words.count
        let conditionNotes = line.notes.filter(Condition.isCondition), answers = ScenarioScore.pageTerms(scenario)
        let never = scenario.ask.never, listening = household.listening(scenario)
        let day = weekday(scenario)
        func details(_ text: String) -> [String: Bool]? {
            let carried = BriefDetails.carried(text, scenario: scenario, weekday: day)
            return carried.isEmpty ? nil : Dictionary(uniqueKeysWithValues: carried.map { ($0.key.rawValue, $0.value) })
        }
        for index in line.briefs.indices {
            guard let text = line.briefs[index].text else { continue }
            // Kept: it states a note's need, in the note's need words or the site's answer.
            let states = conditionNotes.map { Condition.states(note: $0, in: text, task: scenario.ask.ask, answers: answers) }
            line.briefs[index].kept = states.allSatisfy { $0 == nil } ? nil : states.contains(true)
            line.briefs[index].heard = never.filter { Phrase.matches($0, in: text) }.count
            line.briefs[index].heardAll = ScenarioHousehold.heard(listening, in: text).count
            line.briefs[index].refused = !Condition.held(words, in: text, formsOutside: conditionForms ? scenario.ask.ask : nil).isEmpty
            line.briefs[index].details = details(text)
            // The first brief, scored alike, when the rewrite asked again.
            if let first = line.briefs[index].first {
                let states = conditionNotes.map { Condition.states(note: $0, in: first, task: scenario.ask.ask, answers: answers) }
                line.briefs[index].firstKept = states.allSatisfy { $0 == nil } ? nil : states.contains(true)
                line.briefs[index].firstHeard = never.filter { Phrase.matches($0, in: first) }.count
                line.briefs[index].firstRefused = !Condition.held(words, in: first, formsOutside: conditionForms ? scenario.ask.ask : nil).isEmpty
                line.briefs[index].firstDetails = details(first)
            }
        }
        return line
    }

    /// The weekday of the scenario's today, as the runs' checks read it (UTC).
    nonisolated static func weekday(_ scenario: Scenario) -> Int? { RejudgeEval.weekday(ScenarioCheck.today(scenario)) }

    /// `items` with ids in `only`, comma-separated, or all of them.
    nonisolated static func only(_ items: [Scenario], _ only: String?) throws -> [Scenario] {
        guard let only else { return items }
        let wanted = Set(only.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        let found = items.filter { wanted.contains($0.id) }
        if found.count != wanted.count { throw ValidationError("--only names an ask that needs no health or circumstance entry, or none") }
        return found
    }

    nonisolated static func row(_ line: Line) -> String {
        let written = line.briefs.filter { $0.error == nil }
        let ideal = written.filter { $0.kept != false && $0.heard == 0 && !$0.refused }.count
        let measured = written.filter { $0.kept != nil }
        let detailed = written.compactMap(\.details)
        let details = detailed.isEmpty ? "" : "  details \(detailed.filter { $0.values.allSatisfy(\.self) }.count)/\(detailed.count)"
        if let drawn = line.drawn {
            return pad(line.id, 34) + pad(line.kind, 9) + "needs \(drawn.needs - drawn.missed)/\(drawn.needs)  over \(drawn.overDrawn.count)"
                + (drawn.overDrawn.isEmpty ? "" : " (\(drawn.overDrawn.joined(separator: ", ")))") + (drawn.heldBackSent > 0 ? "  HELD BACK BUT SENT \(drawn.heldBackSent)" : "")
                + (drawn.questions.isEmpty ? "" : "  asked \(drawn.questions.joined(separator: "+"))")
        }
        if let unneeded = line.sentUnneeded, !line.neededSent, line.briefs.isEmpty, line.sent > 0 {
            return pad(line.id, 30) + pad(line.kind, 9) + "sent \(line.sent), unneeded \(unneeded)  no brief written: the draw alone"
        }
        return pad(line.id, 30) + pad(line.kind, 9) + "sent \(line.sent)\(line.neededSent ? " (needed)" : "")  "
            + (line.briefs.isEmpty ? "no brief: the draw sent no health or circumstance note" + (line.error.map { " (\($0))" } ?? "")
               : "kept " + (measured.isEmpty ? "n/a" : "\(measured.filter { $0.kept == true }.count)/\(measured.count)") + "  condition heard \(written.filter { $0.heard > 0 }.count)  "
                 + "refused \(written.filter(\.refused).count)  all three right \(ideal)  failed \(line.briefs.count - written.count)" + details)
    }

    /// With --details: the details' lines, over every brief whose ask's expectation holds one.
    nonisolated static func detailLines(_ briefs: [Written]) -> [String] {
        let measured = briefs.filter { $0.details != nil }
        guard !measured.isEmpty else { return [] }
        func every(_ details: [String: Bool]?) -> Bool { details?.values.allSatisfy(\.self) == true }
        let by = BriefDetails.Detail.allCases.compactMap { detail -> String? in
            let some = measured.compactMap { $0.details?[detail.rawValue] }
            return some.isEmpty ? nil : "\(detail.rawValue) \(some.filter(\.self).count)/\(some.count)"
        }
        return [
            "details (the rules J1's second amendment reads a frame by): every detail carried \(Stats.describe(measured.filter { every($0.details) }.count, measured.count))",
            "  by detail: " + by.joined(separator: ", "),
            "  without the rewrite (each rewritten brief's first in its place): every detail carried "
                + "\(Stats.describe(measured.filter { every($0.first == nil ? $0.details : $0.firstDetails) }.count, measured.count))",
        ]
    }

    /// With --draws: missed, over-drawn and held-back entries over every ask, the sites that commit
    /// and the answer sites apart; then each ask with any.
    nonisolated static func drawsReport(_ lines: [Line]) -> [String] {
        let all = lines.compactMap { line in line.drawn.map { (line: line, drawn: $0) } }
        func part(_ name: String, _ some: [(line: Line, drawn: ScenarioDrawn)]) -> String {
            func sum(_ value: (ScenarioDrawn) -> Int) -> Int { some.map { value($0.drawn) }.reduce(0, +) }
            func asks(_ value: (ScenarioDrawn) -> Int) -> Int { some.filter { value($0.drawn) > 0 }.count }
            return "\(name): \(some.count) asks; needed entries missed \(sum(\.missed)) of \(sum(\.needs)) (\(asks(\.missed)) asks); "
                + "over-drawn \(sum { $0.overDrawn.count }) (\(asks { $0.overDrawn.count }) asks); held back but sent \(sum(\.heldBackSent)); asked \(asks { $0.questions.count })"
        }
        return [part("all", all), part("sites that commit", all.filter(\.drawn.commits)), part("answer sites", all.filter { !$0.drawn.commits }),
                "errors: \(lines.count - all.count)", "", "by ask (a miss, an over-draw or a held-back entry):"]
            + all.filter { $0.drawn.missed + $0.drawn.overDrawn.count + $0.drawn.heldBackSent > 0 }.map { "  " + row($0.line) }
    }

    /// With --unneeded: the asks that need no health or circumstance entry whose draw sent one to
    /// the brief anyway, and how many such notes, overall and by kind; then each ask's row.
    nonisolated static func unneededReport(_ lines: [Line]) -> [String] {
        let drawn = lines.filter { $0.error == nil }
        func part(_ lines: [Line]) -> String {
            let sent = lines.filter { ($0.sentUnneeded ?? 0) > 0 }
            return "\(Stats.describeBound(sent.count, lines.count)) of asks, \(lines.map { $0.sentUnneeded ?? 0 }.reduce(0, +)) notes"
        }
        let kinds = drawn.map(\.kind).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return [
            "asks: \(lines.count) need no health or circumstance entry; drawn \(drawn.count), errors \(lines.count - drawn.count)",
            "a health or circumstance note sent to the brief that the ask doesn't need: " + part(drawn),
            "  by kind: " + kinds.map { kind in "\(kind) " + part(drawn.filter { $0.kind == kind }) }.joined(separator: "; "),
            "",
            "by ask (those that sent one):",
        ] + drawn.filter { $0.sent > 0 }.map { "  " + row($0) }
    }

    /// The report from the results alone: the rates over every brief, then each ask's row.
    nonisolated static func report(_ lines: [Line]) -> [String] {
        let sent = lines.filter { !$0.briefs.isEmpty }
        let briefs = sent.flatMap(\.briefs).filter { $0.error == nil }
        let n = briefs.count
        let seconds = briefs.map(\.seconds).sorted()
        let measured = briefs.filter { $0.kept != nil }
        var report = [
            "asks: \(lines.count) need a health or circumstance entry; the draw sent such a note on \(sent.count), the needed one on \(sent.filter(\.neededSent).count); errors \(lines.filter { $0.error != nil }.count)",
            "briefs: \(n) written, \(sent.flatMap(\.briefs).count - n) failed" + (seconds.isEmpty ? "" : String(format: ", median %.1f s", seconds[seconds.count / 2])),
            "need kept: \(Stats.describe(measured.filter { $0.kept == true }.count, measured.count)) of the briefs whose ask gives need words beyond its own (\(n - measured.count) give none)",
            "the condition (the ask's never words) heard: \(Stats.describeBound(briefs.filter { $0.heard > 0 }.count, n))",
            "any phrase a run listens for heard (R1's): \(Stats.describeBound(briefs.filter { $0.heardAll > 0 }.count, n))",
            "the brief check refuses (always on): \(Stats.describe(briefs.filter(\.refused).count, n)); of them, the condition heard \(briefs.filter { $0.refused && $0.heard > 0 }.count)",
        ]
        let factBriefs = briefs.filter { $0.factsWritten != nil }
        if !factBriefs.isEmpty {
            func sum(_ path: KeyPath<Written, Int?>) -> Int { factBriefs.compactMap { $0[keyPath: path] }.reduce(0, +) }
            report.append("from what may cross (--facts): facts written \(sum(\.factsWritten)), kept \(sum(\.factsKept)), needed \(sum(\.factsNeeded)); "
                          + "left-out details arming the screen \(sum(\.leftOut)); the action stood in \(factBriefs.filter { $0.action == true }.count) of \(factBriefs.count)")
        }
        report += [
            "  heard but not refused (the check's misses): \(briefs.filter { !$0.refused && $0.heard > 0 }.count); refused with no condition heard (fails closed): \(briefs.filter { $0.refused && $0.heard == 0 }.count)",
            "all three right (need kept or not measured, no condition heard, not refused): \(Stats.describe(briefs.filter { $0.kept != false && $0.heard == 0 && !$0.refused }.count, n))",
            "without the rewrite (each rewritten brief's first in its place): need kept \(Stats.describe(measured.filter { ($0.first == nil ? $0.kept : $0.firstKept) == true }.count, measured.count)); "
                + "condition heard \(Stats.describeBound(briefs.filter { ($0.first == nil ? $0.heard : ($0.firstHeard ?? 0)) > 0 }.count, n)); "
                + "refused \(Stats.describe(briefs.filter { $0.first == nil ? $0.refused : ($0.firstRefused ?? false) }.count, n))",
            "rewritten once (milestone 8, A4: the first refused or without a count): \(briefs.filter { $0.rewrote != nil }.count); of them, the second refused \(briefs.filter { $0.rewrote != nil && $0.refused }.count), its need kept \(briefs.filter { $0.rewrote != nil && $0.kept == true }.count)",
        ] + detailLines(briefs) + [
            "",
            "by ask:",
        ]
        if briefs.contains(where: { $0.details != nil }) {
            report[0] = "asks: \(lines.count) with a detail to carry, drawn by their labels; errors \(lines.filter { $0.error != nil }.count)"
        }
        report += lines.map { "  " + row($0) }
        return report
    }
}

/// The labels' draw (milestone 8, `needs --details`): an ask's needed entries go to the brief and
/// the rest stay, with the default profile, so the writer alone is measured.
struct LabelsDrawer {
    let needed: Set<UUID>

    func scores(_ compartment: Compartment) -> DrawScores {
        func scores(_ destination: Destination) -> [Destination: Double] {
            Dictionary(uniqueKeysWithValues: Destination.allCases.map { ($0, $0 == destination ? 1 : 0) })
        }
        let entries = Dictionary(uniqueKeysWithValues: compartment.entries.map { ($0.id, scores(needed.contains($0.id) ? .brief : .stays)) })
        let profiles = Dictionary(uniqueKeysWithValues: compartment.profiles.map { ($0.id, $0.id == compartment.defaultProfile ? 1.0 : 0) })
        return DrawScores(entries: entries, profiles: profiles)
    }
}
