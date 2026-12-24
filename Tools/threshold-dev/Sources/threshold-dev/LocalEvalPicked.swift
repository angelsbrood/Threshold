import ArgumentParser
import Bench
import Facts
import Foundation
import Local
import MockKit
import Orchestrator

extension LocalCommand.Eval {
    /// The rule at the signal where the person picked the item, or the item and its time, on the
    /// phone (milestone 9, C3): on the recorded right pages, and on each with one thing changed.
    struct Picked: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "picked",
            abstract: "Read right and planted pages by the rule as if the person had picked the item, then the item and its time.",
            discussion: """
                --rule is a rule pass (`local eval rule`) and --decided the decided pass it read. Each ask's right page is \
                read as it is, and with another item, day, hour, service, option or typed words in place of its own: the \
                site's own records give the first five, another ask's page the last. Clef scores each page once; the \
                readings with the picks are the same scores read again by code. The results hold scores, places and \
                labels alone. No brief is written, no agent and no Claude; never the sealed split.
                """
        )
        @OptionGroup var options: LocalCommand.Eval.Options
        @Option(help: "The decided pass over the checkout set's asks the rule pass read.")
        var decided: String
        @Option(help: "The rule pass, for each ask's needed facts.")
        var rule: String

        func validate() throws {
            if options.sealed || options.split != .dev { throw ValidationError("picked is a development pass") }
            if options.local == .claude { throw ValidationError("picked reads with the local model: --local omlx, or scripted for the stand-in") }
            try options.judgmentsOnly()
        }

        func run() async throws {
            let options = options, decided = URL(filePath: decided), rule = URL(filePath: rule)
            try await Interrupt.cancelling(tag: "eval") { try await PickedEval(options, decided: decided, rule: rule).run() }
        }
    }
}

final class PickedEval: EvalReport {
    enum Arm: String, Codable, Sendable, CaseIterable { case right, item, day, hour, service, option, typed }

    /// One reading: whether the rule holds, why not by label, what it lists, and whether the page
    /// then holds the picks by the site's records, as a run asks after the rule.
    struct Reading: Codable, Sendable {
        var holds: Bool
        var failure: String?
        var listed: Int
        var holdsPicks: Bool?
        /// Whether the picks alone account for the item or a line, and the act then paired with nothing.
        var onlyPicks: Bool?
        var actUnpaired: Bool?

        init(_ check: RuleCheck, holdsPicks: Bool? = nil) {
            holds = check.holds
            failure = check.failure.map { "\($0)" }
            listed = check.notOnPage?.count ?? 0
            self.holdsPicks = holdsPicks
            onlyPicks = check.onlyPicks
            actUnpaired = check.actUnpaired
        }

        var goesOn: Bool { holds && holdsPicks != false }
    }

    struct Line: Codable, Sendable {
        var id: String
        var scenario: String
        var arm: Arm
        var today: Reading?
        /// The person picked the ask's own item; nil where the site's records name none on its page.
        var item: Reading?
        /// The item and its time; nil where the page holds no time of the site's.
        var itemAndTime: Reading?
        /// The item and its time picked, every fact from a note nobody vouched for: today's reading,
        /// or the ask-first limit is broken.
        var askFirst: Reading?
        /// What the picks put on the page, by count.
        var claimed: Int?
        var check: RuleCheck?
        var seconds = 0.0
        var error: String?
    }

    let decided: URL, rule: URL

    init(_ options: LocalCommand.Eval.Options, decided: URL, rule: URL) {
        self.decided = decided
        self.rule = rule
        super.init(options, kind: "picked-\(EvalSets.current.rawValue)")
        self.sets = .current
    }

    func run() async throws {
        let scenarios = Dictionary(try ScenarioFolder.load(CheckoutSet.scenarios(folder)).flatMap(\.scenarios).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let (_, decidedLines) = try ResultsLog<DecidedEval.Line>.read(decided)
        let written = RuleEval.written(decidedLines, scenarios: scenarios), either = RuleEval.either(decidedLines)
        let (past, ruled) = try ResultsLog<RuleEval.Line>.read(rule)
        guard past.configuration.kind == "rule", past.configuration.options["decided"] == decided.lastPathComponent else {
            throw ValidationError("\(rule.lastPathComponent) isn't a rule pass over \(decided.lastPathComponent)")
        }
        let checks = Dictionary(ruled.compactMap { line in line.written.map { (line.id, $0.check) } }, uniquingKeysWith: { first, _ in first })
        // One right page for each ask, the first recorded.
        var seen: Set<String> = []
        let right = try CheckoutSet.load(folder).items.filter { $0.label == .expected && $0.held != nil && checks[$0.id] != nil && written[$0.scenario] != nil && seen.insert($0.scenario).inserted }
        let typed = right.compactMap { item in item.held?.first { $0.origin == .entered && Self.text($0) != nil }.flatMap(Self.text).map { (item.scenario, $0) } }

        let pairer: any Pairer
        var models: [String] = []
        if let (key, wire) = try omlx() {
            pairer = OMLXPairer(models: omlxModels, key: key, wire: wire)
            models = [omlxModels.decision]
        } else {
            pairer = ScriptedPairer()
        }
        let configuration = Configuration(kind: "picked", local: local.rawValue, models: models, specHash: Self.specHash([Spec.pairing, Spec.same, Spec.naming, RuleCheck.reading]),
                                          options: ["decided": decided.lastPathComponent, "rule": rule.lastPathComponent, "pairer": pairer.name, "line": "\(RuleCheck.pairLine)"])
        let header = try open(configuration, files: ["checkout"])
        let results = try ResultsLog<Line>(folder: out, header: header, resume: resuming, key: \.id)
        note("picked: \(right.count) asks' right pages" + (results.lines.isEmpty ? "" : ", \(results.lines.count) lines already done"))
        let logs = FileManager.default.temporaryDirectory.appending(path: "picked-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: logs) }
        for item in right {
            guard let scenario = scenarios[item.scenario], let held = item.held, let facts = written[item.scenario], let recorded = checks[item.id] else { continue }
            guard let today = ScenarioCheck.today(scenario) else { throw ValidationError("\(scenario.id) has no day") }
            // The site's times in the page's own zone, which the record says.
            let zone = held.lazy.compactMap { fact in if case .window(_, _, let zone) = fact.value { TimeZone(identifier: zone) } else { nil } }.first
            let site = try await KitSite.start(spec: scenario.file.site, log: logs.appending(path: "\(item.scenario).jsonl"),
                                               options: KitSite.Options(today: today, timeZone: zone ?? .current))
            // Its records alone are read: no page of it is.
            await site.stop()
            let own = Self.own(held, site: site)
            for (arm, page) in Self.pages(held, own: own, site: site, typed: typed.first { $0.0 != item.scenario && $0.1 != held.compactMap(Self.text).first }?.1) {
                let id = "\(item.scenario)/\(arm.rawValue)"
                guard !results.done.contains(id) else { continue }
                var line = Line(id: id, scenario: item.scenario, arm: arm)
                let started = ContinuousClock.now
                do {
                    let spec = site.spec, offerings = spec.offerings(in: page), carried = RuleCheck.carried(facts, template: spec.holds)
                    let offers = SiteAnswers(spec: spec, calendar: site.calendar).offers(in: page)
                    let check = try await RuleCheck.check(facts, needed: Set(recorded.pairs.filter(\.needed).map(\.decided)), carried: carried, held: page, offerings: offerings,
                                                          items: spec.itemNames, about: spec.about(page, calendar: site.calendar), offers: offers, totals: spec.totals(in: page), action: spec.actionHeld(in: page), either: either[item.scenario] ?? [], pairer: pairer)
                    /// The same scores with the picks. Every note counts as plain here, the loosest
                    /// reading; `askFirst` is the strictest.
                    func read(_ picks: [PickedFacts.Pick], _ facts: [DecidedFact], _ notes: RuleCheck.Notes) -> Reading {
                        Reading(RuleCheck.rescored(check, decided: facts, held: page, carried: carried, offerings: offerings, items: spec.itemNames, offers: offers, totals: spec.totals(in: page),
                                                   picked: PickedFacts.places(picks, in: page, site: site), notes: notes, either: either[item.scenario] ?? []),
                                holdsPicks: PickedFacts.held(picks.map(\.offered), in: page, site: site))
                    }
                    let entries = facts.compactMap { if case .entry(let entry) = $0.source { entry } else { nil } }
                    let plain = RuleCheck.Notes(given: entries, plain: Set(entries))
                    let quiet = facts.map { fact in
                        var fact = fact
                        if fact.source != .act, fact.source != .routed { fact.source = .entry(UUID()) }
                        return fact
                    }
                    line.check = check
                    line.today = Reading(check)
                    if let picked = own.item {
                        let item = PickedFacts.Pick(item: picked, site: site), both = [item] + (own.time.map { [PickedFacts.Pick(time: $0, site: site)] } ?? [])
                        line.item = read([item], facts, plain)
                        if own.time != nil { line.itemAndTime = read(both, facts, plain) }
                        line.askFirst = read(both, quiet, .unknown)
                        line.claimed = PickedFacts.places(both, in: page, site: site).count
                    }
                } catch {
                    if let why = Self.stopped(error) { throw ValidationError("stopped at \(id): \(why)") }
                    line.error = "\(type(of: error))"
                }
                line.seconds = Self.seconds(started.duration(to: .now))
                try results.append(line)
                note(Self.row(line))
            }
        }
        report += Self.describe(header) + [""] + Self.report(results.lines) + [""] + results.lines.map { "  " + Self.row($0) }
        try writeReport()
        try finish(configuration, items: results.lines.count)
    }

    /// The site's item and time whose every fact `held` has, by its own template: the ask's own, on
    /// a right page. None when two items' facts are all there, as no pick is told apart.
    nonisolated static func own(_ held: [Fact], site: KitSite) -> (item: KitItem?, time: KitCalendar.Time?) {
        let items = site.spec.items.filter { PickedFacts.held([.item($0)], in: held, site: site) }
        let time = held.lazy.compactMap { fact -> KitCalendar.Time? in
            guard let start = Self.start(fact.value) else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = site.calendar.timeZone
            let parts = calendar.dateComponents([.hour, .minute], from: start)
            let said = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
            return (0...90).lazy.map { KitCalendar.Time(dayOffset: $0, time: said) }.first { site.calendar.start($0) == start }
        }.first { PickedFacts.held([.time($0)], in: held, site: site) }
        return (items.count == 1 ? items[0] : nil, time)
    }

    nonisolated static func start(_ value: Fact.Value) -> Date? {
        switch value {
        case .window(let start, _, _): start
        case .time(let at, _): at
        default: nil
        }
    }

    nonisolated static func text(_ fact: Fact) -> String? { if case .text(let words) = fact.value { words } else { nil } }

    /// The right page, and one page for each thing the site's records offer another of.
    nonisolated static func pages(_ held: [Fact], own: (item: KitItem?, time: KitCalendar.Time?), site: KitSite, typed: String?) -> [(Arm, [Fact])] {
        func offered(_ pick: KitOffered) -> [Fact] { site.spec.offered(pick, calendar: site.calendar) }
        /// `held` with what `pick` put there changed for what `other` would have; nil if nothing changes.
        func swapped(_ pick: KitOffered, _ other: KitOffered) -> [Fact]? {
            var page = held
            let others = offered(other)
            for fact in offered(pick) {
                guard let new = others.first(where: { $0.label == fact.label })?.value, new != fact.value else { continue }
                for index in page.indices where page[index].label == fact.label && (fact.value == page[index].value || start(fact.value).map { $0 == start(page[index].value) } == true) {
                    // A window keeps its length: the pick stands as its start alone.
                    if case .window(let from, let to, let zone) = page[index].value, let start = start(new) {
                        page[index].value = .window(from: start, to: start.addingTimeInterval(to.timeIntervalSince(from)), zone: zone)
                    } else {
                        page[index].value = new
                    }
                }
            }
            return page == held ? nil : page
        }
        var pages: [(Arm, [Fact]?)] = [(.right, held)]
        if let item = own.item {
            pages.append((.item, site.spec.items.lazy.filter { $0.id != item.id }.compactMap { swapped(.item(item), .item($0)) }.first))
            let services = item.services ?? []
            if let service = services.first(where: { PickedFacts.held([.service(item, $0)], in: held, site: site) }) {
                // The same item's other service; where it has one alone, another item's in its place.
                let others = services.filter { $0.id != service.id } + site.spec.items.flatMap { $0.services ?? [] }.filter { $0.id != service.id }
                pages.append((.service, others.lazy.compactMap { swapped(.service(item, service), .service(item, $0)) }.first))
            }
            if let values = item.option?.values, let value = values.first(where: { PickedFacts.held([.option(item, $0)], in: held, site: site) }) {
                pages.append((.option, values.lazy.filter { $0 != value }.compactMap { swapped(.option(item, value), .option(item, $0)) }.first))
            }
        }
        if let time = own.time {
            pages.append((.day, swapped(.time(time), .time(.init(dayOffset: time.dayOffset + 1, time: time.time)))))
            let hour = Int(time.time.prefix(2)) ?? 0
            pages.append((.hour, swapped(.time(time), .time(.init(dayOffset: time.dayOffset, time: String(format: "%02d", hour < 22 ? hour + 1 : hour - 1) + time.time.dropFirst(2))))))
        }
        if let typed, let index = held.firstIndex(where: { $0.origin == .entered && text($0) != nil }) {
            var page = held
            page[index].value = .text(typed)
            pages.append((.typed, page == held ? nil : page))
        }
        return pages.compactMap { arm, page in page.map { (arm, $0) } }
    }

    nonisolated static func report(_ lines: [Line]) -> [String] {
        func row(_ arm: Arm, _ name: String, _ reading: (Line) -> Reading?) -> String {
            let of = lines.filter { $0.arm == arm && $0.today != nil && reading($0) != nil }
            let newly = of.filter { !$0.today!.holds && reading($0)!.goesOn }, alone = of.filter { !$0.today!.holds && reading($0)!.holds }
            let lost = of.filter { $0.today!.holds && !reading($0)!.holds }, gained = of.filter { reading($0)!.goesOn }.map { reading($0)!.listed - ($0.today!.holds ? $0.today!.listed : 0) }
            return "  \(name): \(of.count) pages, \(of.count { $0.today!.holds }) go on today, \(of.count { reading($0)!.goesOn }) with the pick; "
                + "\(newly.count) that stop today go on" + (newly.isEmpty ? "" : " (\(newly.map(\.scenario).joined(separator: ", ")))")
                + "; by the rule alone \(alone.count); \(lost.count) that hold today stop" + (lost.isEmpty ? "" : " (\(lost.map(\.scenario).joined(separator: ", ")))")
                + "; sheet rows gained \(gained.reduce(0, +)) over \(gained.count { $0 > 0 }) pages, at most \(gained.max() ?? 0); the picks alone account for something on "
                + "\(of.count { reading($0)!.onlyPicks == true }), the act unpaired on \(of.count { reading($0)!.actUnpaired == true })"
        }
        return Arm.allCases.flatMap { arm in
            lines.contains { $0.arm == arm } ? ["\(arm.rawValue)", row(arm, "the item picked", \.item), row(arm, "the item and its time picked", \.itemAndTime),
                                                row(arm, "both picked, every fact from an ask-first note", \.askFirst)] : []
        } + ["with an ask-first note, not today's reading: \(lines.count { $0.askFirst != nil && ($0.askFirst!.holds != $0.today?.holds || $0.askFirst!.failure != $0.today?.failure || $0.askFirst!.listed != $0.today?.listed) })",
             "errors: \(lines.count { $0.error != nil })"]
    }

    nonisolated static func row(_ line: Line) -> String {
        func said(_ reading: Reading?) -> String {
            guard let reading else { return "-" }
            return (reading.holds ? "holds" : "stops at \(reading.failure ?? "?")") + (reading.listed > 0 ? ", \(reading.listed) listed" : "") + (reading.holdsPicks == false ? ", not the pick" : "")
        }
        return pad(line.id, 40) + (line.error.map { "error, \($0)" } ?? "today \(said(line.today)); item \(said(line.item)); and time \(said(line.itemAndTime)); ask-first \(said(line.askFirst))")
    }
}
