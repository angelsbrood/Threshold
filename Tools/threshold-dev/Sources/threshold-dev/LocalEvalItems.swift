import ArgumentParser
import Bench
import Fields
import Foundation
import Local
import MockKit
import Orchestrator

extension LocalCommand.Eval {
    /// The item-links measurement (milestone 9; the planner, 2026-12-22).
    struct Items: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "items",
            abstract: "Put each development site's items through the options check and the sourced pick, and read the picks beside the expected facts.",
            discussion: """
                Whether a listing's item links should be a choice Threshold settles, measured before anything is built. Every \
                development ask with expected facts on a site that lists two items or more as cards: the options are the \
                site's items as its record holds them, checked against the ask's decided facts as a run checks a page's \
                options, and then, when code settles none, given to the local layer's sourced pick (Clef with --local omlx). \
                No page, no agent and no Claude. The decided facts come from decided passes (`local eval decided`), one or \
                more with --decided; --list prints the asks they must cover, for that command's --only. An item is right when \
                the site's record of it would hold every expected fact. The report reads the counts against the bar the \
                planner set before the pass. Counts and labels alone; never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "A decided pass's folder: its asks' decided facts. Repeat it for asks written in several; the first to hold an ask is read.")
        var decided: [String] = []
        @Flag(help: "The control: each ask's expected facts read as its decided ones, in place of --decided.")
        var expected = false
        @Flag(help: "Print the measurement's asks, by folder, comma-separated, and stop.")
        var list = false

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("items is a development pass") }
            if options.local == .claude { throw ValidationError("items picks with the local model: --local omlx, or scripted for the stand-in") }
            if !list, decided.isEmpty != expected { throw ValidationError("items reads the asks' decided facts: --decided, a decided pass's folder, or --expected, the control") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            if list {
                for name in ItemsEval.folders {
                    let asks = try ItemsEval.asks(EvalFolder(URL(filePath: options.set)), name)
                    print("\(name) (\(asks.count)): " + asks.map(\.id).joined(separator: ","))
                }
                return
            }
            let options = options, decided = decided.map { URL(filePath: $0) }
            try await Interrupt.cancelling(tag: "eval") { try await ItemsEval(options, decided: decided).run() }
        }
    }
}

final class ItemsEval: EvalReport {
    struct Line: Codable, Sendable {
        var id: String
        var site: String
        var items: Int
        /// The places of the right items, and whether an expected fact names the item.
        var right: [Int]
        var named: Bool
        /// Whether the ask hands the pick to the person (its `options`).
        var personPicks: Bool
        var decided: Int
        /// The decided pass its facts are from, by its folder's name; nil for the control.
        var pass: String?
        var read: ItemPicks.Read?
        /// How many lines the expected facts ask for: 0 where the record holds none.
        var lines: Int
        /// Whether code proves the right item from the expected facts, paired by label: the control
        /// beside the pass, asking no model.
        var control: Bool
        /// Why code proves none here when it does in the control.
        var miss: Miss?
        var seconds = 0.0
        var error: String?

        /// Why code didn't prove an item the control does, read from the decided pass's own record of
        /// what was written, kept and dropped, by the rule's comparison with the item's name.
        enum Miss: String, Codable, Sendable, CaseIterable {
            case absent = "no fact written that names it, or none that pairs with it"
            case dropped = "written, then dropped by grounding"
            /// The pass doesn't record which fact paired, so this can't tell the item in other words
            /// from a fact about something else, such as an answer to one of the form's questions.
            case otherWords = "a fact paired with its name, in other words or about something else"
            case typed = "typed or related otherwise"
            case unpaired = "written as expected, but not paired with the item"
            case unsettled = "written as expected, but another decided fact wasn't settled by code"
        }

        /// Whether the item picked is a right one; nil for none picked.
        var isRight: Bool? { read?.item.map(right.contains) }
    }

    /// The development scenarios' folders under Eval.
    nonisolated static let folders = ["scenarios", "originals"]

    nonisolated static func asks(_ folder: EvalFolder, _ name: String) throws -> [Scenario] {
        try ScenarioFolder.load(folder.root.appending(path: name)).flatMap(\.scenarios).filter(\.choosesAnItem)
    }

    /// The decided passes read; none for the control, on the expected facts.
    let decided: [URL]

    /// The cause of a miss: `name`, the right item's, against the ask's decided facts and the
    /// written ones grounding dropped.
    nonisolated static func miss(_ name: String, decided: [DecidedFact], dropped: [Grounding.Dropped], read: ItemPicks.Read) -> Line.Miss {
        let folded = Rule.folded(name)
        if decided.contains(where: { ($0.relation == .equal || $0.relation == .oneOf) && Rule.check($0, against: .text(name)) == .holds }) {
            return read.namePaired ? .unsettled : .unpaired
        }
        if decided.contains(where: { $0.values.contains { Rule.folded($0.words ?? "") == folded } }) { return .typed }
        if dropped.contains(where: { Rule.folded($0.fact.value) == folded }) { return .dropped }
        return read.namePaired ? .otherWords : .absent
    }

    init(_ options: LocalCommand.Eval.Options, decided: [URL]) {
        self.decided = decided
        super.init(options, kind: "items-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let scenarios = try NeedsEval.only(try Self.folders.flatMap { try Self.asks(folder, $0) }, options.only)
        // Each ask's decided facts as a run's pages are checked against them: the written and
        // chosen facts and the routed place, never the act (`RunBrief.decidedForPages`).
        var facts: [String: [DecidedFact]] = [:], from: [String: String] = [:], dropped: [String: [Grounding.Dropped]] = [:]
        // The asks whose pass lost a written fact, grounded or typed (`RunBrief.droppedFacts`).
        var lost: Set<String> = []
        var passes: [String] = []
        for pass in decided {
            let (header, lines) = try ResultsLog<DecidedEval.Line>.read(pass)
            guard header.configuration.kind == "decided" else { throw ValidationError("\(pass.lastPathComponent) isn't a decided pass") }
            passes.append("\(pass.lastPathComponent), build \(header.source ?? "unrecorded")")
            for line in lines where line.error == nil && facts[line.id] == nil {
                (facts[line.id], from[line.id], dropped[line.id]) = (line.decided, pass.lastPathComponent, line.dropped)
                if !line.dropped.isEmpty || !line.unplaced.isEmpty { lost.insert(line.id) }
            }
        }
        if decided.isEmpty {
            passes = ["the control: each ask's expected facts"]
            for scenario in scenarios { facts[scenario.id] = (scenario.ask.expects ?? []).compactMap(\.decided) }
        }
        let missing = scenarios.filter { facts[$0.id] == nil }.map(\.id)
        guard missing.isEmpty else {
            throw ValidationError("\(missing.count) of \(scenarios.count) asks have no decided facts in --decided; write them with `local eval decided --sample \(scenarios.count) --only \(missing.joined(separator: ","))`")
        }
        let pairer: any Pairer, chooser: any OptionChooser
        var models: [String] = []
        if let (key, wire) = try omlx() {
            pairer = OMLXPairer(models: omlxModels, key: key, wire: wire)
            chooser = OMLXOptionChooser(models: omlxModels, key: key, wire: wire)
            models = [omlxModels.decision]
        } else {
            pairer = ScriptedPairer()
            chooser = ScriptedOptionChooser()
        }
        let texts = try scenarios.map(\.file).reduce(into: [ScenarioFile]()) { if $0.last?.id != $1.id { $0.append($1) } }
            .map { try String(decoding: EvalFolder.encoder.encode($0), as: UTF8.self) }
        let configuration = Configuration(kind: "items", local: local.rawValue, models: models,
                                          specHash: Self.specHash([Spec.pairing, Spec.same] + texts),
                                          options: ["decided": passes.joined(separator: "; "), "pairer": pairer.name, "chooser": chooser.name,
                                                    "pairLine": "\(RuleCheck.pairLine)", "reading": RuleCheck.reading])
        let header = try open(configuration, files: ["households"])
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("items: \(scenarios.count) asks" + (results.lines.isEmpty ? "" : ", \(results.lines.count) already done"))
        for scenario in scenarios where !results.done.contains(scenario.id) {
            let site = scenario.file.site
            let place = Typed.routedPlace(facts[scenario.id]!, party: site.routedParty)
            let decided = facts[scenario.id]! + (place.map { [$0] } ?? [])
            var line = Line(id: scenario.id, site: site.host, items: site.items.count, right: scenario.rightItems.sorted(), named: scenario.namesItsItem,
                            personPicks: RuleEval.personPicks(scenario), decided: decided.count, pass: from[scenario.id],
                            lines: scenario.target?.lines?.count ?? 0, control: false)
            let started = ContinuousClock.now
            do {
                let control = try await ItemPicks.read(ask: scenario.ask.ask, decided: (scenario.ask.expects ?? []).compactMap(\.decided), spec: site,
                                                       calendar: scenario.file.calendar, pairer: ScriptedPairer(), chooser: ScriptedOptionChooser())
                line.control = control.settled == .code && control.item.map(line.right.contains) == true
                let read = try await ItemPicks.read(ask: scenario.ask.ask, decided: decided, spec: site, calendar: scenario.file.calendar, pairer: pairer, chooser: chooser, lost: lost.contains(scenario.id))
                line.read = read
                if line.control, read.settled != .code, let item = line.right.first {
                    line.miss = Self.miss(site.items[item].name, decided: decided, dropped: dropped[scenario.id] ?? [], read: read)
                }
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

    nonisolated static func row(_ line: Line) -> String {
        guard let read = line.read else { return "\(line.id): error, \((line.error ?? "").prefix(120))" }
        let how = switch read.settled {
        case .code: "by code"
        case .sourced: "with a source, \(read.fromAsk == true ? "the ask" : "a decided fact")"
        case .person: "to the person"
        case .none: "no item holds \(read.unmet ?? "")"
        }
        return "\(line.id): \(line.isRight.map { $0 ? "right, " : "WRONG, " } ?? "")\(how); \(read.verdict), \(read.left) of \(line.items) left"
            + (read.recorded ? "" : ", the record types none") + "; \(read.requests) requests, " + String(format: "%.1f s", line.seconds)
    }

    /// The counts, those of each decided pass apart, and the planner's bar of 2026-12-22, set
    /// before the pass. An ask with an error
    /// counts against the bar: it settled nothing.
    nonisolated static func report(_ lines: [Line]) -> [String] {
        func count(_ lines: [Line], _ settled: ItemPicks.Settled, right: Bool? = nil) -> Int {
            lines.filter { $0.read?.settled == settled && (right == nil || $0.isRight == right) }.count
        }
        func arm(_ name: String, _ lines: [Line]) -> String {
            "\(name), \(lines.count) asks: by code \(count(lines, .code, right: true)) right, \(count(lines, .code, right: false)) wrong; "
                + "with a source \(count(lines, .sourced, right: true)) right, \(count(lines, .sourced, right: false)) wrong; "
                + "to the person \(count(lines, .person)); no item holds \(count(lines, .none)); errors \(lines.filter { $0.read == nil }.count)"
        }
        let named = lines.filter(\.named)
        let wrong = count(lines, .sourced, right: false), byCode = count(lines, .code, right: false)
        let rightByCode = count(named, .code, right: true), rightByPick = count(named, .sourced, right: true)
        let right = rightByCode + rightByPick, person = count(lines, .person)
        let errors = lines.filter { $0.read == nil }.count
        var out = ["The bar, set before the pass; every line, or no item link becomes a choice:"]
        func bar(_ met: Bool, _ text: String) { out.append("  \(met ? "MET" : "NOT MET"): \(text)") }
        // Whole numbers: 80% and 10% are read exactly, never rounded.
        bar(wrong == 0 && errors == 0, "wrong picks with a source: \(wrong) of \(lines.count) (0 asked)")
        bar(byCode == 0 && errors == 0, "wrong picks by code: \(byCode) of \(lines.count) (0 asked)")
        bar(!named.isEmpty && right * 100 >= named.count * 80,
            "right picks where an equal fact names the item: \(percent(right, named.count)), \(rightByCode) by code and \(rightByPick) by the pick (at least 80% asked)")
        bar(person * 100 <= lines.count * 10, "sent to the person: \(percent(person, lines.count)) (at most 10% asked)")

        out += ["", arm("All", lines), arm("An equal fact names the item", named), arm("None does", lines.filter { !$0.named })]
        out += [arm("The ask hands the pick to the person", lines.filter(\.personPicks))]
        out += [arm("The record types the items", lines.filter { $0.read?.recorded == true }), arm("The record types none", lines.filter { $0.read?.recorded == false }), ""]
        for pass in Set(lines.compactMap(\.pass)).sorted() {
            let own = lines.filter { $0.pass == pass }
            out += [arm("Facts from \(pass)", own), arm("  of them, an equal fact names the item", own.filter(\.named))]
        }

        let control = lines.filter(\.control), several = lines.filter { $0.lines > 1 }
        let causes = Line.Miss.allCases.compactMap { cause -> String? in
            let missed = control.filter { $0.miss == cause }.count
            return missed == 0 ? nil : "\(cause.rawValue) \(missed)"
        }
        out += ["", "Code beside the control (the expected facts, paired by label): \(count(control, .code, right: true)) of the \(control.count) items it proves there."]
        out += ["  Each miss by cause: " + (causes.isEmpty ? "none" : causes.joined(separator: "; ")) + "."]
        out += ["Asks for two lines or more: \(several.count) in this set; code marked one item as the whole answer in \(count(several, .code))."]

        let sources = lines.filter { $0.read?.settled == .sourced }
        let verdicts = ["one", "several", "narrowed", "none", "unchecked"].map { verdict in "\(verdict) \(lines.filter { $0.read?.verdict == verdict }.count)" }
        let unmet = Dictionary(grouping: lines.compactMap(\.read?.unmet), by: \.self).mapValues(\.count).sorted { ($1.value, $0.key) < ($0.value, $1.key) }
        let requests = lines.compactMap(\.read?.requests).reduce(0, +), seconds = lines.filter { $0.read != nil }.map(\.seconds)
        out += ["", "Every item is right by the expected facts, so no pick could be wrong: \(lines.filter { $0.right.count == $0.items }.count) asks. No item is: \(lines.filter(\.right.isEmpty).count)."]
        out += ["Sourced picks: from the ask \(sources.filter { $0.read?.fromAsk == true }.count), from a decided fact \(sources.filter { $0.read?.fromAsk == false }.count)."]
        out += ["The check: " + verdicts.joined(separator: ", ") + "."]
        out += ["No item holds, by the decided fact: " + (unmet.isEmpty ? "none" : unmet.map { "\($0.key) \($0.value)" }.joined(separator: ", ")) + "."]
        out += ["Requests: \(requests)" + (seconds.isEmpty ? "" : String(format: "; %.1f s an ask, %.1f at most", seconds.reduce(0, +) / Double(seconds.count), seconds.max()!)) + "."]
        out += ["", "Wrong, sent to the person, or stopped:"] + lines.filter { $0.isRight != true }.map { "  " + row($0) }
        out += ["", "Proven in the control and not here:"] + lines.compactMap { line in line.miss.map { "  \(line.id): \($0.rawValue)" } }
        return out
    }
}
