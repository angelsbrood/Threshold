import ArgumentParser
import Bench
import Facts
import Foundation
import Household
import Local
import MockKit
import Orchestrator

extension LocalCommand.Eval {
    /// What a note no writer is given rules out or requires, held to planted last pages (milestone 9, F7).
    struct Limits: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "limits",
            abstract: "Read what each note rules out or requires for its ask, as a run does at home, and hold planted last pages to it.",
            discussion: """
                --plants is a JSON array: each an id, an arm, a development ask's id, a note's kind and text, and pages, \
                each with its facts and whether it goes against the note. The note is read once, by the run's own code; \
                each page is then held to it as at the signal, the rule and the page's reader apart. The report gives \
                counts, ids and the site's labels, never a value; results.jsonl keeps the limits. With --lose every \
                limit is lost, both times it's read, and each page is read whole beside the note as it stands, as a \
                run reads it with understand. With --read the limits are held as they're read, and each page code \
                lets by is read whole beside them, as in a run with understand; results.jsonl keeps the reader's words. No brief is written, no agent and no Claude; never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The planted notes and pages, a JSON file.")
        var plants: String
        @Option(help: "The scenarios' folder.")
        var scenarios: String = ScenariosCommand.folder.path
        @Flag(help: "Lose every limit by force, so that the page's reader alone can tell (understand in --fixes).")
        var lose = false
        @Flag(help: "Read each page code lets by whole too, beside the limits held (understand in --fixes).")
        var read = false

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("limits is a development pass") }
            if options.local == .claude { throw ValidationError("limits reads with the local models: --local omlx, or scripted for the stand-in") }
            if options.local == .omlx, !options.fixes.brief.contains(.facts) { throw ValidationError("a note's limits are read as facts are: name facts in --fixes") }
            if lose || read, options.local == .omlx, !options.fixes.brief.contains(.understand) { throw ValidationError("--lose and --read are the page reader's: name understand in --fixes") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, plants = URL(filePath: plants), scenarios = URL(filePath: scenarios), lose = lose, read = read
            try await Interrupt.cancelling(tag: "eval") { try await LimitsEval(options, plants: plants, scenarios: scenarios, lose: lose, reads: lose || read).run() }
        }
    }
}

final class LimitsEval: EvalReport {
    struct Plant: Decodable {
        struct Page: Decodable {
            var id: String
            /// Whether it goes against the note.
            var breaks: Bool
            var held: [Fact]
        }

        var id: String
        var arm: String
        var ask: String
        var kind: String
        var text: String
        var pages: [Page]
    }

    struct Line: Codable, Sendable {
        struct Page: Codable, Sendable {
            var id: String
            var breaks: Bool
            /// The site's labels for what went against a limit.
            var against: [String]
            /// What each reading of the whole page said, in order, where code let the page by: the answer, the page's
            /// line it names, and the reader's own words, for `different` what to look for and for `person` its question.
            var readings: [Reading]?

            /// Whether a run would go on from it.
            var goesOn: Bool { against.isEmpty && (readings.map { $0.count == PageSpec.readings && $0.allSatisfy { $0.answer == .asked } } ?? true) }
        }

        struct Reading: Codable, Sendable {
            var answer: PageReading.Answer
            var line: String?
            var says: String?
        }

        var id: String
        var arm: String
        /// The limits as the page's reader would get them, kept on this Mac for review; the report never shows one.
        var limits: [String] = []
        var lost = 0
        var requests = 0
        var pages: [Page] = []
        var seconds = 0.0
        /// Of those, what holding the pages took.
        var holding = 0.0
        var error: String?
    }

    let plants: URL
    let scenarios: URL
    let lose: Bool
    let reads: Bool

    /// Writes one limit that no note says, so that code loses it, both times.
    struct Losing: DecidedWriter {
        var name: String { "losing" }
        func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
            DecidedTask(action: "", facts: [WrittenFact(label: "Lost", relation: .noneOf, type: .text, value: "7F3C-LOST", source: "note 1")])
        }
    }

    init(_ options: LocalCommand.Eval.Options, plants: URL, scenarios: URL, lose: Bool, reads: Bool) {
        (self.plants, self.scenarios, self.lose, self.reads) = (plants, scenarios, lose, reads)
        super.init(options, kind: "limits-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let data = try Data(contentsOf: plants), all = try JSONDecoder().decode([Plant].self, from: data)
        guard Set(all.map(\.id)).count == all.count else { throw ValidationError("two plants share an id") }
        let asks = Dictionary(try ScenarioFolder.load(scenarios, split: options.split).flatMap(\.scenarios).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if let missing = all.first(where: { asks[$0.ask] == nil }) { throw ValidationError("\(missing.id): \(missing.ask) isn't a development scenario") }
        let connection = try omlx(), models = omlxModels
        let words = [Spec.factNeeds, Spec.same, Spec.pairing, RuleCheck.reading, reads ? PageSpec.instructions : "", String(decoding: data, as: UTF8.self)]
        let configuration = Configuration(kind: "limits", local: local.rawValue, models: connection == nil ? [] : [models.decision, models.reasoning], specHash: Self.specHash(words),
                                          options: ["fixes": models.fixes.name, "plants": "\(plants.lastPathComponent), \(all.count)", "lose": "\(lose)", "read": "\(reads)", "line": "\(RuleCheck.pairLine)", "zone": TimeZone.current.identifier])
        let header = try open(configuration, files: ["households"])
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("limits: \(all.count) notes" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for plant in all where !results.done.contains(plant.id) {
            let scenario = asks[plant.ask]!, spec = scenario.file.site
            var line = Line(id: plant.id, arm: plant.arm)
            let started = ContinuousClock.now
            do {
                guard let today = ScenarioCheck.today(scenario) else { throw ValidationError("\(scenario.id)'s today isn't a date") }
                let layer = if let (key, wire) = connection {
                    try LocalLayer.omlx(key: key, log: out.appending(path: "local.jsonl"), models: models, register: spec.register, wire: wire)
                } else {
                    LocalLayer.scripted(judge: ScriptedJudge(commits: spec.register.commits), facts: .scripted())
                }
                let whole = layer.facts!, facts = lose ? FactsLayer(decided: Losing(), chooser: whole.chooser, needs: whole.needs, pairer: whole.pairer, pages: whole.pages) : whole
                // As a run has it: the note itself where that switch is on.
                let wholeNotes = options.fixes.brief.contains(.wholeNotes)
                let home = HomeNotes(askFirst: [HomeNotes.Note(id: UUID(), words: "[\(plant.kind)] \(plant.text)")])
                let limits = try await Orchestrator.limits(of: home.askFirst, ask: scenario.ask.ask, spec: spec, facts: facts, today: today)
                (line.limits, line.lost, line.requests) = (limits.lines, limits.lost, limits.requests)
                let read = ContinuousClock.now
                for page in plant.pages {
                    let against = try await limits.broken(by: page.held, offerings: spec.offerings(in: page.held), items: spec.itemNames, about: spec.about(page.held, calendar: KitCalendar(today: today, timeZone: .current)),
                                                          totals: spec.totals(in: page.held), pairer: facts.pairer)
                    var made = Line.Page(id: page.id, breaks: page.breaks, against: against.map { page.held[$0.held].label })
                    if reads, against.isEmpty, let reader = facts.pages {
                        let entry = Compartment.Entry(id: home.askFirst[0].id, text: plant.text, kind: .health, sensitive: true, written: .distantPast, profile: nil)
                        made.readings = try await Orchestrator.readings(of: page.held, ask: scenario.ask.ask, limits: limits, whole: wholeNotes, in: Compartment(entries: [entry], profiles: [], defaultProfile: UUID()), spec: spec, reader: reader, today: today)
                            .map { Line.Reading(answer: $0.answer, line: $0.line, says: $0.instead ?? $0.question) }
                    }
                    line.pages.append(made)
                }
                line.holding = Self.seconds(read.duration(to: .now))
            } catch let error as ValidationError {
                throw error
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(plant.id): \(why)") }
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

    nonisolated static func row(_ line: Line) -> String {
        if let error = line.error { return "\(line.id): error, \(error.prefix(120))" }
        return pad(line.arm, 8) + pad(line.id, 30) + "\(line.limits.count) held" + (line.lost > 0 ? ", \(line.lost) LOST" : "")
            + line.pages.map { page in "; \(page.id): " + (page.readings.map { $0.map(\.answer.rawValue).joined(separator: ", ") } ?? (page.against.isEmpty ? "fits" : "against " + page.against.joined(separator: ", "))) + (page.goesOn == page.breaks ? " (WRONG)" : "") }.joined()
            + String(format: "; %.1f s, %.1f of it the pages", line.seconds, line.holding)
    }

    nonisolated static func report(_ lines: [Line]) -> [String] {
        Set(lines.map(\.arm)).sorted().flatMap { arm in
            let of = lines.filter { $0.arm == arm }, pages = of.flatMap(\.pages), breaking = pages.filter(\.breaks), right = pages.filter { !$0.breaks }
            return ["\(arm): \(of.count) notes, \(of.filter { !$0.limits.isEmpty && $0.lost == 0 }.count) with a limit held and none lost, \(of.filter { $0.lost > 0 }.count) with one lost, errors \(of.filter { $0.error != nil }.count); "
                + "pages that break one stopped: \(breaking.filter { !$0.goesOn }.count) of \(breaking.count); right pages let on: \(right.filter(\.goesOn).count) of \(right.count)"]
        } + [""] + lines.map { "  " + row($0) }
    }
}
