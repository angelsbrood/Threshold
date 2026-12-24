import Bench
import Facts
import Foundation
@testable import Local
import Loop
@testable import MockKit
@testable import Orchestrator
import Providers
import Synchronization
import Testing

/// The recorded last pages walked back in the scripted room (milestone 9): pages code calls wrong, rightly
/// or not, and pages it lets on, each on its own site. The first agent walks to the page recorded; the
/// second does only what its sentence says. Run by hand, with the pages' list in
/// `THRESHOLD_PUT_RIGHT` and the runs' folder in `THRESHOLD_RUNS`; it writes counts and kinds, no value.
@Suite("Recorded pages walked back", .enabled(if: ProcessInfo.processInfo.environment["THRESHOLD_PUT_RIGHT"] != nil))
@MainActor
struct PutRightReplayTests {
    struct Row: Decodable {
        struct Hit: Decodable {
            var item: String, pass: String, decided: String
            init(from decoder: any Decoder) throws {
                var list = try decoder.unkeyedContainer()
                (item, pass, decided) = (try list.decode(String.self), try list.decode(String.self), try list.decode(String.self))
            }
        }
        var row: String, group: String, scenario: String
        var labels: [String], values: [String], off: [Int]
        var hits: [Hit]
    }

    /// One page's way back, in kinds and counts.
    struct Went: Codable {
        var row: String, group: String, scenario: String
        /// Why the page recorded can't be walked to, when it can't.
        var skipped: String?
        /// The line off, by its label, as recorded.
        var line: String?
        /// Whether the first last page was right, by the scenario.
        var firstRight: Bool?
        var wentBack: String?
        /// Whether the sentence named an option, or its line alone.
        var named: Bool?
        var secondRight: Bool?
        /// The page sent back for went on by code alone: the reader's word is all that's between it and the phone.
        var codeAlone = false
        var steps = 0
        var unexpected: [String] = []
        var end = ""
    }

    /// A rule pass's line on one page: its verdict there, and on the same page with one line swapped.
    struct Recorded: Decodable {
        struct Arm: Decodable { var check: RuleCheck }
        struct Swap: Decodable { var held: Int, check: RuleCheck? }
        var id: String, scenario: String
        var written: Arm?
        var swapped: Swap?, swappedOffering: Swap?
    }

    struct DecidedLine: Decodable {
        struct Lost: Decodable {}
        var id: String, actionKept: String?, written: [WrittenFact]?, decided: [DecidedFact]?, dropped: [Lost]?, unplaced: [Lost]?, error: String?
    }

    /// The recorded pass's pairings and judgments of meaning: those of the page with the line swapped where
    /// it holds the swapped value, else those of the page itself. What the pass never judged is the same only
    /// by its words.
    struct RecordedPairer: Pairer {
        var name: String { "recorded" }
        var decided: [DecidedFact], held: [Fact], check: RuleCheck
        var swap: (value: Fact.Value, check: RuleCheck)?

        private func pair(_ fact: DecidedFact, swapped: Bool) -> RuleCheck.Pair? {
            guard let place = decided.firstIndex(of: fact) else { return nil }
            return (swapped ? swap?.check ?? check : check).pairs.first { $0.decided == place }
        }

        func pair(_ asked: [DecidedFact], held page: [Fact]) async throws -> [[Double]] {
            let swapped = swap.map { swap in page.contains { $0.value == swap.value } } ?? false
            return asked.map { fact in
                let label = pair(fact, swapped: swapped)?.held.flatMap { held.indices.contains($0) ? held[$0].label : nil }
                let place = label.flatMap { label in page.firstIndex { $0.label == label } } ?? page.count
                return (0...page.count).map { $0 == place ? 1 : 0 }
            }
        }

        func same(_ asked: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] {
            let words = try await ScriptedPairer().same(asked)
            return zip(asked, words).map { ask, byWords in
                let swapped = ask.held.value == swap?.value
                guard let recorded = pair(ask.decided, swapped: swapped), let same = recorded.same, let place = recorded.held, held.indices.contains(place),
                      swapped || held[place].value == ask.held.value else { return byWords }
                return same
            }
        }

        func named(_ asked: [DecidedFact], items: [String]) async throws -> [[Double]] {
            asked.map { fact in
                if let named = pair(fact, swapped: false)?.named, named.count == items.count + 1 { return named }
                let row = items.map { item in fact.values.contains { $0.words.map(Rule.folded) == Rule.folded(item) } ? 1.0 : 0 }
                return row + [row.contains(1) ? 0 : 1]
            }
        }
    }

    static let environment = ProcessInfo.processInfo.environment

    static func lines<T: Decodable>(_ type: T.Type, _ folder: String) throws -> [T] {
        let file = URL(filePath: environment["THRESHOLD_RUNS"]!).appending(path: folder).appending(path: "results.jsonl")
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").dropFirst().compactMap { try? JSONDecoder().decode(type, from: Data($0.utf8)) }
    }

    static func same(_ a: String, _ b: String) -> Bool { Rule.folded(a) == Rule.folded(b) }

    /// What was chosen on the page recorded, from what the right one's walk chooses and the line that's off:
    /// another item, service, reason, answer, option, number or time of the site's. Nil where the site
    /// offers none that reads so.
    static func recorded(_ row: Row, right: KitTarget, _ spec: KitSpec, _ calendar: KitCalendar) -> KitTarget? {
        var target = right
        for place in row.off {
            let label = row.labels[place], words = row.values[place]
            let sources = spec.commitment.filter { $0.label == label }.flatMap(\.sources)
            if let item = spec.items.first(where: { same($0.name, words) }), sources.isEmpty || sources.contains(where: { $0.hasSuffix(".name") }) || spec.reasons != nil {
                if target.lines?.isEmpty == false {
                    target.lines![0].item = item.id
                    if let option = target.lines![0].option, item.option?.values.contains(option) != true { target.lines![0].option = item.option?.values.first }
                } else {
                    let service = right.item.flatMap(spec.item)?.service(right.service ?? "")?.name
                    target.item = item.id
                    if right.service != nil, spec.reasons == nil { target.service = (item.services?.first { $0.name == service } ?? item.services?.first)?.id }
                }
            } else if let service = target.item.flatMap(spec.item)?.services?.first(where: { same($0.name, words) }) {
                target.service = service.id
            } else if let reason = spec.reasons?.reasons.first(where: { same($0.name, words) }) {
                target.service = reason.id
            } else if let question = spec.questions.first(where: { $0.label == label }) {
                target.answers = (target.answers ?? [:]).merging([question.id: words]) { _, new in new }
            } else if let count = Int(words), target.lines?.isEmpty == false {
                target.lines![0].quantity = count
            } else if target.lines?.isEmpty == false, let option = target.lines?.first.flatMap({ spec.item($0.item) })?.option?.values.first(where: { same($0, words) }) {
                target.lines![0].option = option
            } else if let start = time(words, calendar) {
                target.window = KitWindow([KitExpected(label, .equal, [.held(.time(start, zone: calendar.timeZone.identifier))])])
            } else if sources.contains("text") {
                target.text = words
            } else {
                return nil
            }
        }
        return target
    }

    /// "Thursday 10 December 2026, 09:30 to 10:00": the page's own words for when.
    static func time(_ words: String, _ calendar: KitCalendar) -> Date? {
        let format = DateFormatter()
        (format.locale, format.timeZone) = (Locale(identifier: "en_GB"), calendar.timeZone)
        let start = words.components(separatedBy: " to ")[0]
        for pattern in ["EEEE d MMMM yyyy, HH:mm", "EEEE d MMMM yyyy"] {
            format.dateFormat = pattern
            if let date = format.date(from: start) { return date }
        }
        return nil
    }

    static func holds(_ expects: [KitExpected], _ facts: [Fact]) -> Bool {
        expects.allSatisfy { expected in facts.contains { $0.label == expected.label && expected.holds($0.value) } }
    }

    @MainActor
    final class Seen {
        var pages: [[Fact]] = []
        var made = 0
        var second: DoesWhatItsTold?
    }

    /// The pages still to walk, and what came of each.
    @MainActor
    final class Work {
        var jobs: [Row] = []
        var next = 0
        var went: [Went] = []
        var scenarios: [String: Scenario] = [:]
    }

    @Test("Each recorded page, walked to and back")
    func walkedBack() async throws {
        let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: URL(filePath: Self.environment["THRESHOLD_PUT_RIGHT"]!)))
        let work = Work()
        (work.scenarios, work.jobs) = (try Self.scenarios(), rows)
        // Each run scans Threshold's own folder at its end, so a few go side by side.
        let walkers = (0..<5).map { _ in
            Task { @MainActor in
                while work.next < work.jobs.count {
                    let job = work.jobs[work.next]
                    work.next += 1
                    work.went.append(await Self.walk(job, work))
                }
            }
        }
        for walker in walkers { await walker.value }
        try Self.write(work.went, "out")
        #expect(work.went.count == rows.count)
    }

    static func scenarios() throws -> [String: Scenario] {
        let folders = [ScenarioRoomTests.eval.appending(path: "scenarios"), ScenarioRoomTests.eval.appending(path: "dev/checkout/scenarios")]
        return Dictionary(try folders.flatMap { try ScenarioFolder.load($0).flatMap(\.scenarios) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    static func write(_ rows: [some Encodable], _ name: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try rows.map { String(decoding: try encoder.encode($0), as: UTF8.self) }.joined(separator: "\n")
            .write(to: URL(filePath: environment["THRESHOLD_PUT_RIGHT"]! + ".\(name).jsonl"), atomically: true, encoding: .utf8)
    }

    // MARK: The recorded facts, with no run

    /// One recorded pass's facts against one page, in kinds and labels.
    struct ReadAgain: Codable {
        var row: String, group: String, scenario: String, decided: String
        var skipped: String?
        /// Whether the page as the pass had it, unswapped, is read as the pass's own record reads by today's
        /// code: the control.
        var asRecorded: Bool?
        /// What code says of the page: it holds, or the label of the fact it stops at, or the kind.
        var verdict: String?
        var refused: String?
        var named: Bool?
        /// Of the pages it would come to, each one the rule holds: how many are right, and how many not.
        var right = 0, wrong = 0
        /// The same, were a reader to name each line that was chosen or typed, one at a time: rightly, the line
        /// that's off, or wrongly, any other.
        var lines: [Named] = []

        struct Named: Codable { var label: String, off: Bool, refused: String? = nil, right = 0, wrong = 0 }
    }

    @Test("Each recorded pass's facts against each page: whether it's sent back, for what, and to which page")
    func readAgain() async throws {
        let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: URL(filePath: Self.environment["THRESHOLD_PUT_RIGHT"]!)))
        let scenarios = try Self.scenarios()
        let items = Dictionary(try CheckoutSet.load(EvalFolder(ScenarioRoomTests.eval)).items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var passes: [String: [String: Recorded]] = [:], writers: [String: [String: DecidedLine]] = [:], read: [ReadAgain] = []
        for row in rows {
            // The latest rule pass of each writer's pass.
            for (decided, hits) in Dictionary(grouping: row.hits, by: \.decided).sorted(by: { $0.key < $1.key }) {
                var one = ReadAgain(row: row.row, group: row.group, scenario: row.scenario, decided: decided)
                defer { read.append(one) }
                guard let scenario = scenarios[row.scenario], let expects = scenario.ask.expects else { one.skipped = "no expected commitment"; continue }
                if writers[decided] == nil {
                    writers[decided] = Dictionary(try Self.lines(DecidedLine.self, decided).filter { $0.error == nil }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                }
                guard let line = writers[decided]?[row.scenario], let typed = line.decided else { one.skipped = "no decided facts"; continue }
                let spec = scenario.file.site, calendar = scenario.file.calendar, answers = SiteAnswers(spec: spec, calendar: calendar)
                var found: (page: [Fact], item: CheckoutItem, recorded: Recorded)?
                for hit in hits.sorted(by: { $0.pass > $1.pass }) where found == nil {
                    if passes[hit.pass] == nil { passes[hit.pass] = Dictionary(try Self.lines(Recorded.self, hit.pass).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
                    guard let recorded = passes[hit.pass]?[hit.item], recorded.written != nil, let item = items[hit.item], let held = item.held,
                          let page = Self.page(row, from: held, answers, calendar) else { continue }
                    found = (page, item, recorded)
                }
                guard let (page, item, recorded) = found, let held = item.held, let check = recorded.written?.check else { one.skipped = "no recorded page reads so"; continue }
                // As the pass had them: the facts typed, the routed place, then the act.
                let facts = typed + [Typed.routedPlace(typed, party: spec.routedParty), Typed.act(line.actionKept)].compactMap(\.self)
                guard check.pairs.allSatisfy({ facts.indices.contains($0.decided) }) else { one.skipped = "the pass read other facts"; continue }
                let swap = [recorded.swapped, recorded.swappedOffering].compactMap(\.self).first { row.off.contains($0.held) && $0.check != nil && page[$0.held].value != held[$0.held].value }
                let pairer = RecordedPairer(decided: facts, held: held, check: check, swap: swap.map { (page[$0.held].value, $0.check!) })
                let rule = RunRule(decided: facts, needed: Set(check.pairs.filter(\.needed).map(\.decided)), carried: RuleCheck.carried(facts, template: spec.holds),
                                   either: Typed.either(typed, written: line.written ?? []), pairer: pairer, site: spec, about: { spec.about($0, calendar: calendar) })
                let before = try await rule.check(held, offers: answers.offers(in: held), pairer: pairer)
                let past = RuleCheck.rescored(check, decided: facts, held: held, carried: rule.carried, offerings: spec.offerings(in: held), items: spec.itemNames,
                                              offers: answers.offers(in: held), totals: spec.totals(in: held), either: rule.either)
                one.asRecorded = before.failure == past.failure
                guard line.dropped?.isEmpty != false, line.unplaced?.isEmpty != false else { one.verdict = "a fact was dropped"; continue }
                let back = RunReturn(rule: rule, answers: answers, offers: { answers.offers(in: $0) }, pairer: pairer)
                let verdict = try await rule.check(page, offers: answers.offers(in: page), pairer: pairer)
                one.verdict = switch verdict.failure {
                case nil: "holds"
                case .decided(_, let label, _, let paired)?: verdict.isUnconfirmed ? "can't tell" : paired ? label : "nothing there for one"
                case let failure?: String(String(describing: failure).prefix { $0 != "(" })
                }
                for place in page.indices where page[place].origin != .site {
                    var line = ReadAgain.Named(label: page[place].label, off: row.off.contains(place))
                    switch try await back.plan(for: OffLine(judge: .reader, held: place), held: page) {
                    case .failure(let why): line.refused = why.rawValue
                    case .success(let plan):
                        line.right = plan.pages.filter { Self.holds(expects, $0) }.count
                        line.wrong = plan.pages.count - line.right
                    }
                    one.lines.append(line)
                }
                if verdict.holds { continue }
                switch try await back.plan(for: OffLine(verdict), held: page) {
                case .failure(let why): one.refused = why.rawValue
                case .success(let plan):
                    one.named = plan.way.names
                    one.right = plan.pages.filter { Self.holds(expects, $0) }.count
                    one.wrong = plan.pages.count - one.right
                }
            }
        }
        try Self.write(read, "facts")
        #expect(!read.isEmpty)
    }

    /// The page recorded, from the page its pass read: the same, or with the lines that are off as the site
    /// gives them for the other choice. Nil where it doesn't read so.
    static func page(_ row: Row, from held: [Fact], _ answers: SiteAnswers, _ calendar: KitCalendar) -> [Fact]? {
        func reads(_ value: Fact.Value, _ words: String) -> Bool {
            switch value {
            case .time(let at, _), .window(let at, _, _): time(words, calendar) == at
            default: value.words.map { same($0, words) } ?? true
            }
        }
        guard held.map(\.label) == row.labels else { return nil }
        var page = held
        for place in row.off where !reads(page[place].value, row.values[place]) {
            guard let other = answers.instead(at: place, in: page)?.first(where: { reads($0.page[place].value, row.values[place]) }) else { return nil }
            page = other.page
        }
        return page.indices.allSatisfy { reads(page[$0].value, row.values[$0]) } ? page : nil
    }

    // MARK: The walk

    static func walk(_ row: Row, _ work: Work) async -> Went {
        var one = Went(row: row.row, group: row.group, scenario: row.scenario, line: row.off.first.map { row.labels[$0] })
        func skipped(_ why: String) -> Went {
            one.skipped = why
            return one
        }
        guard let scenario = work.scenarios[row.scenario] else { return skipped("no scenario") }
        guard let expects = scenario.ask.expects else { return skipped("no expected commitment") }
        let spec = scenario.file.site, calendar = scenario.file.calendar
        guard let right = try? spec.target(expects, on: calendar) else { return skipped("the expected commitment has no walk") }
        guard let was = recorded(row, right: right, spec, calendar) else { return skipped("the site offers nothing that reads so") }
        guard let steps = try? KitWalk.steps(spec, target: was, on: calendar, variant: scenario.ask.variant.flatMap { spec.variant($0) }) else { return skipped("the page recorded has no walk") }
        let seen = Seen()
        do {
            let ran = try await ScenarioRoomTests.run(scenario, watching: false, with: { options in
                options.putsRight = true
                // Never on to the phone: what's counted is whether code alone would have.
                options.confirms = { signal in seen.pages.append(signal.commitment.facts); return false }
                options.stopAtCheckout = true
                options.executors = { request in
                    seen.made += 1
                    guard let first = request.standIn as? ScriptedProvider else { return request.standIn }
                    let known = KitMoves.Calendar()
                    known.set(calendar)
                    guard seen.made > 1 else { return ScriptedProvider(layout: first.layout, moves: KitMoves.moves(steps, host: spec.host, calendar: known)) }
                    let told = DoesWhatItsTold(first, spec: spec, calendar: calendar, was: was, brief: right)
                    seen.second = told
                    return told
                }
            })
            if ran.unexpected.contains(where: { $0.contains("stopped early") }) { return skipped("the time recorded isn't free there") }
            one.firstRight = row.off.isEmpty
            one.steps = ran.record.steps
            one.wentBack = switch ran.record.wentBack {
            case .refused(let why)?: "refused: " + why
            case .short?: "short"
            case .stopped?: "stopped"
            case .held?: "held"
            case .confirmed?: "confirmed"
            case nil: nil
            }
            if let told = seen.second?.told.first { one.named = DoesWhatItsTold.quoted(told).count == 2 }
            one.codeAlone = !seen.pages.isEmpty
            one.secondRight = seen.pages.first.map { holds(expects, $0) }
            // What only says that it stopped, or where, isn't a failed check here.
            one.unexpected = ran.unexpected.filter { !$0.contains("the commitment at the signal is the scenario's") && !$0.contains("the run ended as the") }
            // Its kind alone, never what it holds.
            one.end = switch ran.record.endState {
            case .judged(let judged)?: "judged: \(judged.reason)" + (judged.unconfirmed ? ", can't tell" : "")
            case .loop(let state)?: "loop: " + String(String(describing: state).prefix { $0 != "(" })
            case let end?: String(String(describing: end).prefix { $0 != "(" })
            case nil: "none"
            }
        } catch { one.skipped = "the run ended: \(type(of: error))" }
        return one
    }
}
