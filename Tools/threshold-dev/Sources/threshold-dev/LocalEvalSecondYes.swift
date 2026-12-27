import ArgumentParser
import Bench
import Fields
import Foundation
import Local
import MockKit
import Orchestrator
import Synchronization

extension LocalCommand.Eval {
    /// The second yes for an option home picks from the ask (`BriefFix.secondYes`; milestone 9, the planner, 2026-12-27).
    struct SecondYesPass: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "second-yes",
            abstract: "Pick each ask's options as a run does from the ask alone, judge each pick once more, and read both beside the labels.",
            discussion: """
                For each ask with expected facts in the --scenarios folders: the site's choices no written fact names, picked in the \
                brief's first read, from the ask and no note, as under `ask-alone`; and where the site has two items or more, the item, \
                through the check against the decided facts and then the pick. Clef picks; Inkling judges each pick from the ask, by \
                itself. The written facts come from decided passes (--decided, the first to hold an ask), and for an ask in none Inkling \
                writes them from the ask alone. An ask that keeps the pick for the person has no item picked. The results hold places, \
                never a word of an option; what the judge thought is kept beside them, in thinking.jsonl. No page, no agent and no \
                Claude; never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "A folder of scenario files. Repeatable.")
        var scenarios: [String]
        @Option(help: "A decided pass's folder: its asks' written facts. Repeatable; the first to hold an ask is read.")
        var decided: [String] = []

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("second-yes is a development pass") }
            if options.local == .claude { throw ValidationError("second-yes reads with the local models: --local omlx, or scripted for the stand-ins") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let pass = self
            try await Interrupt.cancelling(tag: "eval") { try await SecondYesEval(pass).run() }
        }
    }
}

final class SecondYesEval: EvalReport {
    /// One pick, by places among the options.
    struct Pick: Codable, Sendable {
        /// The choice's label, or "the item".
        var of: String
        var isItem: Bool
        var options: Int
        /// The places the expected facts fit; nil where none is about it.
        var right: [Int]?
        /// What goes in today, and with the second yes; nil for open.
        var today: Int?
        var after: Int?
        var judged: [JudgedOption]

        var isLabelled: Bool { right != nil }
        var seconds: Double { judged.map(\.seconds).reduce(0, +) }
        func isRight(_ place: Int?) -> Bool { place.map { right?.contains($0) == true } ?? false }
    }

    struct Line: Codable, Sendable {
        var id: String
        /// Whether its written facts are a pass's, or written here from the ask alone.
        var replayed: Bool
        var picks: [Pick] = []
        var seconds = 0.0
        var error: String?
    }

    /// The judge, with what it thought of each option kept.
    final class Kept: OptionJudge {
        struct Thought: Codable { var ask: String; var question: String; var pick: String; var word: String?; var instead: String?; var thinking: String? }
        let judge: any OptionJudge
        let thoughts = Mutex<[Thought]>([])
        var name: String { judge.name }
        init(_ judge: any OptionJudge) { self.judge = judge }
        func judge(_ place: Int, of request: OptionRequest, today: Date, calendar: Calendar) async throws -> OptionJudgment {
            let said = try await judge.judge(place, of: request, today: today, calendar: calendar), all = request.offered?.options ?? request.options
            thoughts.withLock { $0.append(Thought(ask: request.ask, question: request.question, pick: all[place], word: said.word?.rawValue, instead: said.instead.map { all[$0] }, thinking: said.thinking)) }
            return said
        }
    }

    /// The picker as it is, with each judged pick's record kept.
    final class Recorded: OptionChooser {
        let chooser: any OptionChooser
        let seconds = Mutex<[SecondYes]>([])
        var name: String { chooser.name }
        init(_ chooser: any OptionChooser) { self.chooser = chooser }
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { try await chooser.answer(to: label, ask: ask, others: others, facts: facts) }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            let made = try await chooser.choose(request)
            if let second = made.second { seconds.withLock { $0.append(second) } }
            return made
        }
    }

    let pass: LocalCommand.Eval.SecondYesPass

    init(_ pass: LocalCommand.Eval.SecondYesPass) {
        self.pass = pass
        super.init(pass.options, kind: "second-yes")
        sets = .current
    }

    func run() async throws {
        let all = try pass.scenarios.flatMap { try ScenarioFolder.load(URL(filePath: $0)) }.flatMap(\.scenarios).filter { $0.ask.expects != nil && !$0.endsAtQuestion }
        guard Set(all.map(\.id)).count == all.count else { throw ValidationError("two asks share an id") }
        let scenarios = try NeedsEval.only(all, pass.options.only)
        var written: [String: DecidedEval.Line] = [:]
        for folder in pass.decided {
            let (header, lines) = try ResultsLog<DecidedEval.Line>.read(URL(filePath: folder))
            guard header.configuration.kind == "decided" else { throw ValidationError("\(folder) isn't a decided pass") }
            for line in lines where line.error == nil && written[line.id] == nil { written[line.id] = line }
        }
        let writer: any DecidedWriter, chooser: any OptionChooser, pairer: any Pairer, judge: Kept
        var models: [String] = []
        if let (key, wire) = try omlx() {
            writer = OMLXDecidedWriter(models: omlxModels, key: key, wire: wire)
            (chooser, pairer) = (OMLXOptionChooser(models: omlxModels, key: key, wire: wire), OMLXPairer(models: omlxModels, key: key, wire: wire))
            judge = Kept(InklingOptionJudge(models: omlxModels, key: key, wire: wire))
            models = [omlxModels.reasoning, omlxModels.decision]
        } else {
            (writer, chooser, pairer, judge) = (ScriptedDecidedWriter(), ScriptedOptionChooser(), ScriptedPairer(), Kept(ScriptedOptionJudge()))
        }
        let texts = try scenarios.map(\.file).reduce(into: [ScenarioFile]()) { if $0.last?.id != $1.id { $0.append($1) } }.map { try String(decoding: EvalFolder.encoder.encode($0), as: UTF8.self) }
        let configuration = Configuration(kind: "second-yes", local: local.rawValue, models: models, specHash: Self.specHash(SecondYesSpec.parts + texts),
                                          options: ["asks": "\(scenarios.count)", "decided": pass.decided.map { URL(filePath: $0).lastPathComponent }.joined(separator: "; "), "judge": judge.name, "chooser": chooser.name])
        let results = try ResultsLog<Line>(folder: out, header: try open(configuration, files: []), resume: resuming, key: \.id)
        note("second-yes: \(scenarios.count) asks, \(scenarios.filter { written[$0.id] == nil }.count) to be written here" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for scenario in scenarios where !results.done.contains(scenario.id) {
            var line = Line(id: scenario.id, replayed: written[scenario.id] != nil)
            let started = ContinuousClock.now
            do { line.picks = try await picks(scenario, written[scenario.id], writer: writer, chooser: chooser, pairer: pairer, judge: judge) } catch let error as ValidationError { throw error } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(scenario.id): \(why)") }
                line.error = "\(error)"
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try keep(judge.thoughts.withLock { thoughts in defer { thoughts = [] }; return thoughts })
            try results.append(line)
            note(Self.row(line))
        }
        report += Self.describe(results.header) + [""] + Self.report(results.lines)
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }

    private func picks(_ scenario: Scenario, _ pass: DecidedEval.Line?, writer: any DecidedWriter, chooser: any OptionChooser, pairer: any Pairer, judge: any OptionJudge) async throws -> [Pick] {
        let site = scenario.file.site, ask = scenario.ask.ask, calendar = Grounding.calendar(in: .current)
        guard let today = ScenarioCheck.today(scenario) else { throw ValidationError("\(scenario.id)'s today isn't a date") }
        // The first read under `ask-alone`: what the ask alone says, less any fact a note does.
        var kept = pass?.kept.filter { $0.note == nil } ?? [], lost = pass.map { !$0.dropped.isEmpty || !$0.unplaced.isEmpty } ?? false
        if pass == nil {
            let task = try await writer.decide(ask: ask, notes: [], today: today, site: site.name + ": " + site.tagline, commits: site.commits, calendar: calendar)
            let grounded = Grounding.ground(task.facts, ask: ask, notes: [], today: today, calendar: calendar)
            (kept, lost) = (grounded.kept, !grounded.dropped.isEmpty)
        }
        let typed = SiteChoices.asOffered(Typed.decided(kept, entries: [], zone: calendar.timeZone, options: site.choices.flatMap(\.options)).decided, by: site.choices)
        let expects = scenario.ask.expects ?? []
        func judged(notesToo: Bool) -> Recorded { Recorded(SecondYesChooser(chooser, judge: judge, today: today, calendar: calendar, notesToo: notesToo)) }
        var picks: [Pick] = []
        let read = try await SiteChoices.decide(site.choices, ask: ask, notes: [], entries: [], decided: typed, chooser: judged(notesToo: false))
        for chosen in read.chosen {
            guard let choice = site.choices.first(where: { $0.label == chosen.label }) else { continue }
            let about = expects.filter { $0.label == choice.label }, facts = about.compactMap(\.decided)
            let right = about.isEmpty ? nil : choice.values.indices.filter { place in facts.allSatisfy { Rule.check($0, against: choice.values[place]) == .holds } }
            picks.append(Pick(of: choice.label, isItem: false, options: choice.options.count, right: right, today: chosen.second?.first ?? chosen.picked, after: chosen.picked, judged: chosen.second?.judged ?? []))
        }
        guard site.items.count > 1, !RuleEval.personPicks(scenario) else { return picks }
        // The page's check goes by all that's decided, the notes' and today's picks too.
        var decided = pass?.decided ?? typed
        if pass == nil {
            decided += read.chosen.compactMap { chosen in
                guard let place = chosen.second?.first ?? chosen.picked, let choice = site.choices.first(where: { $0.label == chosen.label }) else { return nil }
                return DecidedFact(choice.label, .equal, values: [.held(choice.values[place])], source: .ask)
            }
        }
        decided += Typed.routedPlace(decided, party: site.routedParty).map { [$0] } ?? []
        func item(_ chooser: any OptionChooser) async throws -> ItemPicks.Read {
            try await ItemPicks.read(ask: ask, decided: decided, spec: site, calendar: scenario.file.calendar, pairer: pairer, chooser: chooser, lost: lost)
        }
        let before = try await item(chooser)
        guard before.settled == .sourced, let place = before.item else { return picks }
        let second = judged(notesToo: true), after = try await item(second)
        picks.append(Pick(of: "the item", isItem: true, options: site.items.count, right: scenario.rightItems.sorted(), today: place, after: after.settled == .sourced ? after.item : nil,
                          judged: second.seconds.withLock { $0.flatMap(\.judged) }))
        return picks
    }

    private func keep(_ thoughts: [Kept.Thought]) throws {
        guard !thoughts.isEmpty else { return }
        let url = out.appending(path: "thinking.jsonl")
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        for thought in thoughts { try file.write(contentsOf: JSONEncoder().encode(thought) + Data("\n".utf8)) }
    }

    nonisolated static func row(_ line: Line) -> String {
        if let error = line.error { return "\(line.id): error, \(error.prefix(120))" }
        func said(_ pick: Pick, _ place: Int?) -> String { place.map { "o\($0 + 1)" + (pick.isLabelled ? pick.isRight($0) ? " right" : " WRONG" : "") } ?? "open" }
        return "\(line.id): " + (line.picks.isEmpty ? "nothing for the picker" : line.picks.map { "\($0.of): \(said($0, $0.today)) → \(said($0, $0.after))" }.joined(separator: "; ")) + String(format: "; %.1f s", line.seconds)
    }

    nonisolated static func report(_ lines: [Line]) -> [String] {
        func arm(_ name: String, _ picks: [Pick]) -> String {
            let made = picks.filter { $0.today != nil && $0.isLabelled }, right = made.filter { $0.isRight($0.today) }, wrong = made.filter { !$0.isRight($0.today) }
            let still = right.filter { $0.isRight($0.after) }.count
            return "\(name): \(made.count) labelled picks. Today \(right.count) right, \(wrong.count) wrong. With the second yes: of the right ones \(still) still go in right, "
                + "\(right.filter { $0.after == nil }.count) are open, \(right.filter { $0.after != nil && !$0.isRight($0.after) }.count) go in wrong; "
                + "of the wrong ones \(wrong.filter { $0.after == nil }.count) are open, \(wrong.filter { $0.isRight($0.after) }.count) put right, \(wrong.filter { $0.after != nil && !$0.isRight($0.after) }.count) go in wrong all the same"
        }
        let picks = lines.flatMap(\.picks), judged = picks.filter { !$0.judged.isEmpty }, seconds = judged.map(\.seconds).sorted()
        let without = judged.filter { !$0.isLabelled }
        return ["Asks: \(lines.count), errors \(lines.filter { $0.error != nil }.count).", arm("All", picks), arm("The first read's choices", picks.filter { !$0.isItem }), arm("The items", picks.filter(\.isItem)),
                "Picks no label is about: \(without.count) judged, \(without.filter { $0.after == nil }.count) of them open after it.",
                seconds.isEmpty ? "Nothing was judged." : String(format: "Judged: %d picks, %d requests; %.1f s a pick on average, median %.1f, longest %.1f; judgments with no word %d.", judged.count, judged.flatMap(\.judged).count,
                                                                seconds.reduce(0, +) / Double(seconds.count), seconds[seconds.count / 2], seconds.last ?? 0, judged.flatMap(\.judged).filter { $0.word == nil }.count)]
    }
}
