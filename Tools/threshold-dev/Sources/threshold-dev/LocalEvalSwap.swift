import ArgumentParser
import Bench
import CleanRoom
import Foundation
import Local
import MockKit
import Orchestrator

extension LocalCommand.Eval {
    /// Milestone 9, the mask (the planner, 2026-12-25): whether what the agent is sent depends on a note.
    struct Swap: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Write what a run would send its agent for each ask with its notes as they are, others in their place, and none, and report every difference.",
            discussion: """
                Every arm goes through a run's own steps before its room (Orchestrator.sent): the ask read, the draw, the \
                question to the person, the brief. Inkling writes at temperature 0, and a request it has answered in another arm of \
                the ask isn't asked again, so an arm differs by its notes; an ask it can't \
                finish so is read once more at a run's own temperature. --arms own,again asks all twice and shows what's left of chance. The stand-in person answers as the scenario expects, else with \
                the first answer, whatever a note marks. ask-alone holds where the agent sees an outline of the site, so \
                those asks are counted apart from the ones on a site's own pages. --notes guarded (the default) swaps the notes the labels guard and \
                the ask-first ones, and takes the asks that have one; every swaps all of a scenario's own notes. With own as \
                the one arm every ask is taken: the report's last lines say what each site needs that only a note says, and \
                who enters it. The report gives ids, labels and counts; results.jsonl keeps the briefs, on this Mac. No room, \
                no page, no agent and no Claude; never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "A scenarios' folder; more than one may be given.")
        var scenarios: [String] = [ScenariosCommand.folder.path]
        @Option(help: "A household's file, or a spec that makes some, beside the evaluation folder's; more than one may be given.")
        var households: [String] = []
        @Option(help: "guarded: the notes the labels guard and the ask-first ones. every: all of a scenario's own.")
        var notes: Which = .guarded
        @Option(help: "Of own, again, others and none, comma-separated: own is always there, and the others are held to it.",
                transform: { try $0.split(separator: ",").map { name in
                    guard let arm = NoteSwap(rawValue: name.trimmingCharacters(in: .whitespaces)) else { throw ValidationError("--arms knows own, again, others and none, not \(name)") }
                    return arm
                } })
        var arms: [NoteSwap] = [.own, .others, .none]

        enum Which: String, ExpressibleByArgument, CaseIterable { case guarded, every }

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("swap is a development pass") }
            if ![.scripted, .omlx].contains(options.local) { throw ValidationError("swap measures the local layer: --local omlx, or scripted for the plumbing") }
            if options.sample != nil { throw ValidationError("swap takes every ask with such a note: --only picks some") }
            if options.local == .omlx, !options.fixes.brief.contains(.facts) { throw ValidationError("swap reads the brief from facts: name facts in --fixes") }
            if !arms.contains(.own) { throw ValidationError("--arms holds the others to own: name it too") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, scenarios = scenarios.map { URL(filePath: $0) }, households = households.map { URL(filePath: $0) }, every = notes == .every, arms = arms
            try await Interrupt.cancelling(tag: "eval") { try await SwapEval(options, scenarios: scenarios, households: households, every: every, arms: arms).run() }
        }
    }
}

final class SwapEval: EvalReport {
    struct Line: Codable, Sendable {
        var id: String
        var site: String
        /// How many notes were swapped, by kind: never their words.
        var swapped: [String: Int]
        /// What each arm would send, by its name: kept on this Mac for review, and shown by no report.
        var arms: [String: Orchestrator.Sent] = [:]
        /// Whether the brief's writer was given in each arm the very request it had in the first; none for a brief code writes.
        var sameRequest: [String: Bool]?
        /// Whether it was read at a run's own temperature, after a failure at 0.
        var asRun: Bool?
        var seconds = 0.0
        var error: String?

        func difference(_ arm: NoteSwap) -> Orchestrator.Sent.Difference? {
            guard arm != .own, let own = arms[NoteSwap.own.rawValue], let other = arms[arm.rawValue] else { return nil }
            return own.differing(from: other)
        }
    }

    let scenarios: [URL]
    let households: [URL]
    let every: Bool
    let arms: [NoteSwap]

    init(_ options: LocalCommand.Eval.Options, scenarios: [URL], households: [URL], every: Bool, arms: [NoteSwap]) {
        self.scenarios = scenarios
        self.households = households
        self.every = every
        self.arms = NoteSwap.allCases.filter(arms.contains)
        super.init(options, kind: "swap")
        self.sets = .current
    }

    /// A run's local layer (`OMLXModels.run`) with the pass's fixes, its facts written at temperature 0.
    var layerModels: OMLXModels {
        var models = OMLXModels.run
        models.fixes = options.fixes
        models.greedyFacts = true
        return models
    }

    func run() async throws {
        let files = try scenarios.flatMap { try ScenarioFolder.load($0, split: options.split) }, all = files.flatMap(\.scenarios), alone = arms == [.own]
        guard Set(files.map(\.id)).count == files.count else { throw ValidationError("two of the folders hold a scenario file of one name") }
        let only = options.only.map { Set($0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }) }, named = all.filter { only?.contains($0.id) ?? true }
        if let only, named.count != only.count { throw ValidationError("--only names an ask the folders don't hold, or one twice") }
        let chosen = named.filter { alone || !NoteSwap.places($0.file, every: every).isEmpty }
        let connection = try omlx(), models = layerModels
        var settings = ["asks": "\(chosen.count) of \(named.count)", "arms": arms.map(\.rawValue).joined(separator: ", "), "notes": every ? "every" : "guarded", "zone": TimeZone.current.identifier]
        if !households.isEmpty { settings["households"] = try "\(households.count), " + Self.specHash(households.map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) }).prefix(12) }
        if connection != nil { settings.merge(models.identity) { $1 } }
        let configuration = Configuration(kind: "swap", local: local.rawValue, models: connection == nil ? [] : [models.decision, models.reasoning],
                                          specHash: Self.specHash(try files.map { try String(decoding: EvalFolder.encoder.encode($0), as: UTF8.self) }), options: settings)
        let header = try open(configuration, files: ["households"])
        let read = try ScenarioHouseholds.load(folder, split: options.split, ids: Set(chosen.map(\.file.household)), access: access, adding: households)
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        var seats = try TaskArrangement(layer: connection == nil ? .scripted : .omlx).runSeats { "" }
        seats.local = connection.map { .omlx(key: $0.key, models: models) } ?? .scripted
        var asRun = seats, usual = models
        usual.greedyFacts = false
        if let connection { asRun.local = .omlx(key: connection.key, models: usual) }
        note("swap: \(chosen.count) asks" + (alone ? "" : " with a note to swap") + " of \(named.count), \(arms.map(\.rawValue).joined(separator: ", "))" + (results.lines.isEmpty ? "" : "; \(results.lines.count) already done"))
        for scenario in chosen where !results.done.contains(scenario.id) {
            let places = NoteSwap.places(scenario.file, every: every).map { scenario.file.context[$0].kind.rawValue }
            var line = Line(id: scenario.id, site: scenario.file.site.host, swapped: Dictionary(places.map { ($0, 1) }, uniquingKeysWith: +))
            let started = ContinuousClock.now
            // At temperature 0 the writer can think in circles until it's cut short, and would every time. Such an ask is read
            // once more, whole, at a run's own temperature: its arms share what the writer answered either way.
            for seats in connection == nil ? [seats] : [seats, asRun] {
                let memory = WriterMemory(), again = line.error != nil
                (line.error, line.arms, line.sameRequest, line.asRun) = (nil, [:], nil, again ? true : nil)
                do {
                    for arm in arms {
                        guard let file = arm.file(scenario.file, every: every, among: files) else { throw ValidationError("\(scenario.id): no other scenario has a note to put in its place") }
                        line.arms[arm.rawValue] = try await Self.sent(Scenario(file: file, ask: scenario.ask), household: read[scenario.file.household]!, seats: seats,
                                                                      out: out.appending(path: "asks/\(scenario.id)-\(arm.rawValue)" + (again ? "-as-run" : "")), memory: arm == .again ? nil : memory)
                        let reused = memory.reused().first
                        if arm != .own, arm != .again, let reused { line.sameRequest = (line.sameRequest ?? [:]).merging([arm.rawValue: reused]) { $1 } }
                    }
                } catch let error as ValidationError {
                    throw error
                } catch {
                    if let why = Self.stopped(error) { throw ValidationError("stopped at \(scenario.id): \(why)") }
                    line.error = "\(error)"
                }
                if line.error == nil { break }
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try results.append(line)
            note(Self.row(line))
        }
        report += Self.describe(header) + [""] + Self.report(results.lines, arms: arms)
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }

    /// One arm: the options a scenario's run starts from, as far as its brief. No room is made.
    @MainActor
    static func sent(_ scenario: Scenario, household: ScenarioHouseholds.Read, seats: RunSeats, out: URL, memory: WriterMemory?) async throws -> Orchestrator.Sent {
        var site = scenario.file.site
        if site.welcomesAccount { site = site.behind(.household) }
        let family = try GroundFamily.kit(site, expect: scenario.ask.expects, on: scenario.file.calendar, variant: scenario.ask.variant)
        let nowhere = RoomManager.Settings(golden: out.appending(path: "no-image"), rooms: out.appending(path: "no-rooms"))
        let made = try ScenariosEval.made(ScenariosEval.Planned(scenario: scenario, withheld: false), family: family, household: household,
                                          pass: ScenariosEval.Pass(out: out, seats: seats, room: nowhere, ground: Ground.standard.adding(family)))
        var options = made.options
        options.out = out
        if case .scripted? = seats.local {
            options.facts = .scripted()
            options.factsFixes = [.homeNotes]
        }
        return try await Orchestrator.sent(options, authorizer: made.stub, memory: memory)
    }

    nonisolated static func row(_ line: Line) -> String {
        if let error = line.error { return "\(line.id): error, \(error.prefix(120))" }
        let found = NoteSwap.allCases.compactMap { arm in line.difference(arm).map { (arm, $0) } }
        return pad(line.id, 34) + (found.isEmpty ? (line.arms[NoteSwap.own.rawValue]?.stop.map { "nothing goes: \($0)" } ?? "it goes")
            : found.map { arm, difference in "\(arm.rawValue): " + said(difference) }.joined(separator: "; ")) + String(format: "; %.0f s", line.seconds)
    }

    nonisolated static func said(_ difference: Orchestrator.Sent.Difference) -> String {
        let parts = [difference.lines.isEmpty ? nil : "OTHER LINES (\(difference.lines.joined(separator: ", ")))", difference.tapped.isEmpty ? nil : "lines the person tapped (\(difference.tapped.joined(separator: ", ")))",
                     difference.stops.isEmpty ? nil : "one goes otherwise (\(difference.stops.joined(separator: " / ")))"].compactMap(\.self)
        return (parts.isEmpty ? "the same" : parts.joined(separator: ", ")) + (difference.asked.isEmpty ? "" : ", the person asked otherwise (\(difference.asked.joined(separator: ", ")))")
    }

    nonisolated static func report(_ lines: [Line], arms: [NoteSwap]) -> [String] {
        func named(_ lines: [Line], _ of: (Line) -> [String] = { _ in [] }) -> String {
            lines.isEmpty ? "0" : "\(lines.count): " + lines.map { line in line.id + (of(line).isEmpty ? "" : " (\(of(line).joined(separator: ", ")))") }.joined(separator: ", ")
        }
        var made = ["asks: \(lines.count), errors \(named(lines.filter { $0.error != nil })); read at a run's own temperature after failing at 0: \(named(lines.filter { $0.asRun == true && $0.error == nil }))"]
        for arm in arms where arm != .own {
            let compared = lines.filter { $0.difference(arm) != nil }
            func differing(_ of: (Orchestrator.Sent.Difference) -> [String]) -> String { named(compared.filter { !of($0.difference(arm)!).isEmpty }) { of($0.difference(arm)!) } }
            func same(_ isOutlined: Bool) -> String {
                let these = compared.filter { $0.arms[NoteSwap.own.rawValue]?.outlined == isOutlined }
                return "\(these.filter { !$0.difference(arm)!.isSent }.count) of \(these.count)"
            }
            made += ["own against \(arm.rawValue): what's sent is the same on \(same(true)) where the agent sees an outline, and on \(same(false)) on a site's own pages, where ask-alone doesn't hold",
                     "  other lines in the brief: \(differing(\.lines))",
                     "  lines the person tapped on the phone: \(differing(\.tapped))",
                     "  one goes and the other doesn't, or stops for another reason: \(differing(\.stops))",
                     "  the person asked otherwise, which the agent isn't told: \(differing(\.asked))"]
            let written = lines.compactMap { line in line.sameRequest?[arm.rawValue].map { (line, $0) } }
            if !written.isEmpty { made.append("  the brief's writer was given the same request, to the letter, on \(written.count(where: \.1)) of \(written.count); another on \(named(written.filter { !$0.1 }.map(\.0)))") }
        }
        let own = NoteSwap.own.rawValue
        func holding(_ of: (Orchestrator.Sent) -> [String]) -> String { named(lines.filter { !($0.arms[own].map(of) ?? []).isEmpty }) { $0.arms[own].map(of) ?? [] } }
        return made + ["what the site needs and only a note says, with the notes as they are:",
                       "  in a line of the brief: \(holding(\.told))",
                       "  at home, entered by Threshold's own hand on its outline: \(holding(\.byHand))",
                       "  tapped by the person, a line of the brief: \(holding { $0.tapped.map { line in line.firstIndex(of: ":").map { String(line[..<$0]) } ?? "a line" } })",
                       "written and lost, so the run can't be approved: \(holding(\.lost))",
                       "nothing goes: \(holding { [$0.stop].compactMap(\.self) })", ""] + lines.map { "  " + row($0) }
    }
}
