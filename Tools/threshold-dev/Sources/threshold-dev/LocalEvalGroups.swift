import ArgumentParser
import Bench
import Fields
import Foundation
import Local
import MockKit
import Orchestrator

extension LocalCommand.Eval {
    /// The options check with the page's other questions in view (milestone 9; the planner, 2026-12-22).
    struct Groups: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "groups",
            abstract: "Check every option group on each development ask's way against its decided facts, with the page's other groups out of view and in view.",
            discussion: """
                Every development ask a decided pass (`local eval decided`, --decided, one or more) holds: the groups of \
                options on its way through its site, from the site's own data, each checked as a run checks a page's options, \
                by the local layer's pairing (Clef with --local omlx). Out of view is the check as it was; in view is the \
                check as it is. A group alone on its page sends the same bytes either way, so it's checked once. The control \
                takes the option the ask decided out of its group, which must stop. No page, no agent and no Claude. The \
                report reads the counts against the bar the planner set before the pass. Counts and labels alone; never the \
                sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "A decided pass's folder: its asks' decided facts. Repeat it for asks written in several; the first to hold an ask is read.")
        var decided: [String] = []
        @Flag(help: "The control: each ask's expected facts read as its decided ones, in place of --decided.")
        var expected = false

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("groups is a development pass") }
            if options.local == .claude { throw ValidationError("groups pairs with the local model: --local omlx, or scripted for the stand-in") }
            if decided.isEmpty != expected { throw ValidationError("groups reads the asks' decided facts: --decided, a decided pass's folder, or --expected, the control") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, decided = decided.map { URL(filePath: $0) }
            try await Interrupt.cancelling(tag: "eval") { try await GroupsEval(options, decided: decided).run() }
        }
    }
}

final class GroupsEval: EvalReport {
    struct Line: Codable, Sendable {
        var id: String
        var site: String
        var groups: [OptionGroups.Read] = []
        /// The decided pass its facts are from, by its folder's name; nil for the control.
        var pass: String?
        var seconds = 0.0
        var error: String?
    }

    /// The development scenarios' folders under Eval; an ask in two is read from the first.
    nonisolated static let folders = ["dev/checkout/scenarios", "scenarios", "originals"]

    /// The decided passes read; none for the control, on the expected facts.
    let decided: [URL]

    init(_ options: LocalCommand.Eval.Options, decided: [URL]) {
        self.decided = decided
        super.init(options, kind: "groups-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        var seen = Set<String>()
        let all = try Self.folders.flatMap { try ScenarioFolder.load(folder.root.appending(path: $0)).flatMap(\.scenarios) }.filter { seen.insert($0.id).inserted }
        var (facts, from, passes): ([String: [DecidedFact]], [String: String], [String]) = ([:], [:], [])
        for pass in decided {
            let (header, lines) = try ResultsLog<DecidedEval.Line>.read(pass)
            guard header.configuration.kind == "decided" else { throw ValidationError("\(pass.lastPathComponent) isn't a decided pass") }
            passes.append("\(pass.lastPathComponent), build \(header.source ?? "unrecorded")")
            for line in lines where line.error == nil && facts[line.id] == nil { (facts[line.id], from[line.id]) = (line.decided, pass.lastPathComponent) }
        }
        if decided.isEmpty {
            passes = ["the control: each ask's expected facts"]
            for scenario in all { facts[scenario.id] = (scenario.ask.expects ?? []).compactMap(\.decided) }
        }
        let scenarios = try NeedsEval.only(all.filter { facts[$0.id]?.isEmpty == false }, options.only)
        let pairer: any Pairer
        var models: [String] = []
        if let (key, wire) = try omlx() {
            pairer = OMLXPairer(models: omlxModels, key: key, wire: wire)
            models = [omlxModels.decision]
        } else {
            pairer = ScriptedPairer()
        }
        let texts = try scenarios.map(\.file).reduce(into: [ScenarioFile]()) { if $0.last?.id != $1.id { $0.append($1) } }
            .map { try String(decoding: EvalFolder.encoder.encode($0), as: UTF8.self) }
        let configuration = Configuration(kind: "groups", local: local.rawValue, models: models,
                                          specHash: Self.specHash([Spec.pairing, Spec.same] + texts),
                                          options: ["decided": passes.joined(separator: "; "), "pairer": pairer.name, "pairLine": "\(RuleCheck.pairLine)",
                                                    "reading": RuleCheck.reading, "zone": TimeZone.current.identifier])
        let header = try open(configuration, files: ["households"])
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("groups: \(scenarios.count) asks of \(all.count), the rest with no decided facts" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for scenario in scenarios where !results.done.contains(scenario.id) {
            let site = scenario.file.site
            var decided = facts[scenario.id]!
            if let place = Typed.routedPlace(decided, party: site.routedParty) { decided.append(place) }
            // The site's calendar in the zone the decided facts were read in, the Mac's, as a run's is.
            let calendar = KitCalendar(today: scenario.file.calendar.today, timeZone: .current, ids: site.timeIDs ?? .dayOffset)
            var line = Line(id: scenario.id, site: site.host, pass: from[scenario.id])
            let started = ContinuousClock.now
            do {
                line.groups = try await OptionGroups.read(site, calendar: calendar, target: scenario.target, decided: decided, expects: scenario.ask.expects ?? [], pairer: pairer)
            } catch {
                if let why = Self.stopped(error) { throw ValidationError("stopped at \(scenario.id): \(why)") }
                line.error = "\(error)"
            }
            line.seconds = Self.seconds(started.duration(to: .now))
            try results.append(line)
            note("\(line.id): " + (line.error.map { "error, \($0.prefix(120))" } ?? line.groups.map(Self.row).joined(separator: "; ")))
        }
        report += Self.describe(header) + [""] + Self.report(results.lines)
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }

    nonisolated static func row(_ read: OptionGroups.Read) -> String {
        func say(_ verdict: OptionGroups.Verdict) -> String {
            "\(verdict.name)\(verdict.unmet.map { " (\($0))" } ?? ""), \(verdict.left.count) of \(read.options)" + (fault(read, verdict).map { ", \($0.rawValue.uppercased())" } ?? "")
        }
        return "\(read.kind.rawValue) \(read.label): " + (read.alone == read.inView ? say(read.inView) : "\(say(read.alone)) → \(say(read.inView))")
            + (read.withheld.map { "; withheld \($0.name)" } ?? "")
    }

    /// What went wrong with a group that offers a right option. A wrong option is proven when code
    /// leaves only wrong ones by proof; the right one is lost when code rules it out and leaves
    /// others. A wrong one proven beside the right one, both to the pick, is counted apart: what
    /// was decided is wider than what's expected (either of two sizes).
    enum Fault: String, CaseIterable { case wrong = "a wrong option proven", lost = "the right one lost", stopped = "ruled out whole" }

    nonisolated static func fault(_ read: OptionGroups.Read, _ verdict: OptionGroups.Verdict) -> Fault? {
        guard let right = read.right, !right.isEmpty else { return nil }
        if verdict.stopped { return .stopped }
        guard !verdict.left.contains(where: right.contains) else { return nil }
        return verdict.proven ? .wrong : .lost
    }

    /// Whether code proved a wrong option beside the right one, both for the pick to choose from.
    nonisolated static func wider(_ read: OptionGroups.Read) -> Bool {
        guard let right = read.right, read.inView.proven, fault(read, read.inView) == nil else { return false }
        return read.inView.left.contains { !right.contains($0) }
    }

    /// The counts, today's check beside the one with the page's other groups in view, and the
    /// planner's bar of 2026-12-22, set before the pass.
    nonisolated static func report(_ lines: [Line]) -> [String] {
        let all = lines.flatMap { line in line.groups.map { (id: line.id, read: $0) } }
        func faults(_ reads: [(id: String, read: OptionGroups.Read)], _ fault: Fault, _ verdict: KeyPath<OptionGroups.Read, OptionGroups.Verdict>) -> Int {
            reads.filter { Self.fault($0.read, $0.read[keyPath: verdict]) == fault }.count
        }
        func arm(_ name: String, _ reads: [(id: String, read: OptionGroups.Read)], _ verdict: KeyPath<OptionGroups.Read, OptionGroups.Verdict>) -> String {
            let names = ["one", "several", "narrowed", "unchecked", "none"].map { name in "\(name) \(reads.filter { $0.read[keyPath: verdict].name == name }.count)" }
            return "  \(name): " + names.joined(separator: ", ") + "; of those with a right option, " + Fault.allCases.map { "\($0.rawValue) \(faults(reads, $0, verdict))" }.joined(separator: ", ")
        }
        var out = ["\(all.count) groups on \(lines.count) asks' ways; errors \(lines.filter { $0.error != nil }.count)"]
        for kind in OptionGroups.Kind.allCases {
            let reads = all.filter { $0.read.kind == kind }
            guard !reads.isEmpty else { continue }
            out += ["\(kind.rawValue): \(reads.count) groups, \(reads.filter { $0.read.right?.isEmpty == false }.count) with a right option known, \(reads.filter { $0.read.beside > 0 }.count) with others on the page"]
            out += [arm("out of view", reads, \.alone), arm("in view", reads, \.inView)]
        }
        let words = all.filter { ![.time, .count].contains($0.read.kind) }
        let none = words.filter { !$0.read.own && $0.read.another && $0.read.beside > 0 }
        let withheld = all.compactMap { read in read.read.withheld.flatMap { now in read.read.withheldAlone.map { (id: read.id, read: read.read, now: now, today: $0) } } }
        let freed = withheld.filter { $0.today.stopped && !$0.now.stopped }
        func bar(_ met: Bool, _ text: String) -> String { "  \(met ? "MET" : "NOT MET"): \(text)" }
        let wrong = faults(words, .wrong, \.inView), lost = faults(words, .lost, \.inView), stopped = faults(words, .stopped, \.inView)
        out += ["", "The bar, set before the pass, over the groups but times and counts, with the others in view:",
                bar(wrong == 0, "wrong options proven by code: \(wrong) (0 asked)"),
                bar(lost + stopped == 0, "groups whose right option is lost: \(lost), or ruled out whole: \(stopped) (0 asked)"),
                bar(freed.isEmpty, "groups whose decided answer isn't offered that stop out of view and don't in view: \(freed.count) (0 asked); of \(withheld.count), \(withheld.filter(\.today.stopped).count) stop out of view and \(withheld.filter(\.now.stopped).count) in view"),
                bar(!none.contains { $0.read.inView.stopped }, "groups with no closed answer of their own beside another's, stopped: \(none.filter { $0.read.inView.stopped }.count) of \(none.count) (0 asked); out of view \(none.filter { $0.read.alone.stopped }.count)"),
                "  Beside the bar, wrong options proven with the right one, for the pick: \(words.filter { wider($0.read) }.count)."]
        let changed = all.filter { $0.read.alone != $0.read.inView && ($0.read.alone.name, $0.read.alone.left) != ($0.read.inView.name, $0.read.inView.left) }
        out += ["", "Verdicts the view changes: \(changed.count) of the \(all.filter { $0.read.beside > 0 }.count) groups with others on the page."]
        out += changed.map { "  \($0.id): " + row($0.read) }
        let left = all.filter { fault($0.read, $0.read.inView) != nil }
        out += ["", "Faults left in view: \(left.count)."] + left.map { "  \($0.id): " + row($0.read) }
        out += withheld.filter { !$0.now.stopped }.map { "  not stopped with its option withheld: \($0.id), \($0.read.label), \($0.now.name)\($0.today.stopped ? "" : ", nor out of view")" }
        out += lines.compactMap { line in line.error.map { "  \(line.id): error, \($0.prefix(120))" } }
        return out + ["Requests: \(all.reduce(0) { $0 + $1.read.alone.requests + ($1.read.beside > 0 ? $1.read.inView.requests : 0) + ($1.read.withheld?.requests ?? 0) + ($1.read.beside > 0 ? $1.read.withheldAlone?.requests ?? 0 : 0) })."]
    }
}
