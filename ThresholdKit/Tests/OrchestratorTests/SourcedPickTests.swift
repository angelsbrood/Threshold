import Bench
import Fields
import Foundation
import Local
import MockKit
import Outline
import Outlined
import Testing
@testable import Orchestrator

/// Milestone 9, C3 (the planner, 2026-12-18): the local layer's pick on an outline is the one
/// sourced call, the ask and the brief's decided facts read together, and it's recorded beside the
/// person's picks with what it follows from; a pick that names no source is none and goes on as
/// before. A row typed from the page carries the site's item id only when its name is exactly one
/// item's. Nothing decided keeps the page as the site set it, and no one is asked.
@MainActor
struct SourcedPickTests {
    /// A chooser that answers with one sourced choice, and keeps what it was asked.
    final class Fixed: OptionChooser, @unchecked Sendable {
        let name = "fixed"
        let made: SourcedChoice
        private(set) var requests: [OptionRequest] = []
        init(_ made: SourcedChoice) { self.made = made }
        func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { made.scores }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            requests.append(request)
            return made
        }
    }

    /// The second of three options, from source `source` of `count` (nil: nothing given names one).
    static func second(source: Int?, of count: Int) -> SourcedChoice {
        SourcedChoice(scores: OptionChoice(options: [0, 0.9, 0.1], none: 0), sources: (0..<count).map { $0 == source ? 0.8 : 0.1 }, unsourced: source == nil ? 0.9 : 0.1)
    }

    /// A form's choice question on a development site, served, and its choice as the handler gives it.
    static func form() throws -> (site: KitSite, choice: OutlineHandlers.Choice, question: KitQuestion, folder: URL) {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = try ScenarioFile.read(Data(contentsOf: root.appending(path: "Eval/scenarios/brook-energy.json")))
        let folder = FileManager.default.temporaryDirectory.appending(path: "SourcedPickTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let site = try KitInProcess.start(spec: file.site, log: folder.appending(path: "form.jsonl"), options: KitSite.Options(today: RunShowtimesTests.today)).site
        let question = try #require(file.site.questions.first { $0.style == .choice && ($0.choices?.count ?? 0) >= 3 })
        let choices = try #require(question.choices)
        return (site, OutlineHandlers.Choice(kind: .choice, options: Array(choices.prefix(3)), whens: [nil, nil, nil], heading: question.label), question, folder)
    }

    @Test("A pick from the ask is recorded beside the person's, by the site's id for the option, and the person isn't asked")
    func fromTheAsk() async throws {
        let (site, choice, question, folder) = try Self.form()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chooser = Fixed(Self.second(source: 0, of: 1))
        let local = RunChooser((chooser: chooser, wire: nil))
        let phone = ScriptedPhoneChooser(picks: [], now: RunShowtimesTests.today)
        let made = RunShowtimes(chooser: phone, site: site, task: "Switch my energy")
        let picked = try await made.wrapping { try await local.pick(ask: "Switch my energy", $0) }(choice)
        #expect(picked == OutlineHandlers.Pick(index: 1, by: .localLayer, source: .ask))
        #expect(made.sourcedPicks == [.init(id: RunShowtimes.answerID(question.id, choice.options[1]), source: .ask)])
        #expect(made.others.isEmpty && made.otherPicks.isEmpty && phone.sent == nil)
    }

    @Test("The brief's decided facts reach the pick as notes, and a pick one leads to names it by its label")
    func fromADecidedFact() async throws {
        let (site, choice, _, folder) = try Self.form()
        defer { try? FileManager.default.removeItem(at: folder) }
        let decided = [DecidedFact("Tariff", .equal, [.text("Fixed")], source: .ask), DecidedFact("Budget", .atMost, [.money(Money(minorUnits: 9000, currency: "GBP"))], source: .ask)]
        let chooser = Fixed(Self.second(source: 2, of: 3))
        let local = RunChooser((chooser: chooser, wire: nil))
        let made = RunShowtimes(chooser: ScriptedPhoneChooser(picks: [], now: RunShowtimesTests.today), site: site, task: "")
        let picked = try await made.wrapping { try await local.pick(ask: "Switch my energy", decided: decided, $0) }(choice)
        #expect(picked?.source == .decided("Budget") && made.sourcedPicks.map(\.source) == [.decided("Budget")])
        #expect(chooser.requests.first?.notes == ["Tariff: Fixed", "Budget ≤ £90.00"] && chooser.requests.first?.ask == "Switch my energy")
    }

    @Test("A pick that names no source is none: not recorded, and the choice goes to the person as before")
    func unsourced() async throws {
        let (site, choice, question, folder) = try Self.form()
        defer { try? FileManager.default.removeItem(at: folder) }
        let local = RunChooser((chooser: Fixed(Self.second(source: nil, of: 1)), wire: nil))
        let phone = ScriptedPhoneChooser(picks: [RunShowtimes.answerID(question.id, choice.options[2])], now: RunShowtimesTests.today)
        let made = RunShowtimes(chooser: phone, site: site, task: "")
        let picked = try await made.wrapping { try await local.pick(ask: "Switch my energy", $0) }(choice)
        #expect(picked == OutlineHandlers.Pick(index: 2, by: .person))
        #expect(made.sourcedPicks.isEmpty && made.others.count == 1 && made.otherPicks == [RunShowtimes.answerID(question.id, choice.options[2])])
    }

    @Test("The report counts the local layer's picks by what they follow from and the id their rows carry, with no words")
    func reported() {
        let items: Set<String> = ["item-1", "item-2"]
        let picks = [RunShowtimes.SourcedPick(id: "item-1", source: .ask), .init(id: RunShowtimes.answerID("q-1", "Fixed"), source: .decided("Tariff")),
                     .init(id: nil, source: .decided("Budget"))]
        let line = RunShowtimes.sourced(picks, items: items)
        #expect(line == "the local layer picked 3 choices on the outline, 1 from the ask and 2 from a decided fact: 1 by an item's id in the site's records, which the rule reads; "
                + "1 by a form answer's id; 1 by no id, the option's words not exactly one item's name")
        for words in ["Fixed", "Tariff", "Budget", "item-1", "q-1"] { #expect(line?.contains(words) == false, "\(words)") }
        // Control: no pick, no line.
        #expect(RunShowtimes.sourced([], items: items) == nil)
    }

    @Test("Nothing decided and nothing picked, on a control the site set or one not required: no one is asked")
    func keepsThePage() async throws {
        let (site, choice, _, folder) = try Self.form()
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = ScriptedPhoneChooser(picks: [], now: RunShowtimesTests.today)
        let made = RunShowtimes(chooser: phone, site: site, task: "")
        var preset = choice
        preset.preset = 0
        #expect(try await made.wrapping { _ in nil }(preset) == nil)
        var optional = choice
        optional.required = false
        #expect(try await made.wrapping { _ in nil }(optional) == nil)
        #expect(made.others.isEmpty && phone.sent == nil)
        // Control: required with nothing set, the person is asked as before.
        #expect(try await made.wrapping { _ in nil }(choice) == OutlineHandlers.Pick(index: 0, by: .person) && made.others.count == 1)
    }

    @Test("A row typed from the page carries the site's item id when its name is exactly one item's after folding; none or two, no id")
    func itemByName() throws {
        let (spec, _) = try RunShowtimesTests.scenario()
        func sharing(_ name: String, in spec: KitSpec) -> Int { spec.items.filter { Rule.folded($0.name) == Rule.folded(name) }.count }
        let item = try #require(spec.items.first { sharing($0.name, in: spec) == 1 })
        #expect(RunShowtimes.item(named: item.name, in: spec) == item.id)
        // A film shown more than once shares its name among items: no id.
        let shown = try #require(spec.items.first { sharing($0.name, in: spec) > 1 })
        #expect(RunShowtimes.item(named: shown.name, in: spec) == nil)
        // Folding case, accents and spacing only.
        #expect(RunShowtimes.item(named: "  " + item.name.uppercased() + " ", in: spec) == item.id)
        #expect(RunShowtimes.item(named: item.name + " extra", in: spec) == nil)
        #expect(RunShowtimes.item(named: "Nothing on the menu", in: spec) == nil)
        // Mutation: two items with the name: no id.
        var twice = spec
        var copy = item
        copy.id = item.id + "-again"
        twice.items.append(copy)
        #expect(RunShowtimes.item(named: item.name, in: twice) == nil)
    }

    @Test("A picked row whose words aren't exactly an item's name carries the id of the item its row was built from, the local layer's pick or the person's, and the rule reads it")
    func itemByItsRow() async throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = try ScenarioFile.read(Data(contentsOf: root.appending(path: "Eval/scenarios/orchard-larder.json")))
        let folder = FileManager.default.temporaryDirectory.appending(path: "SourcedPickTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let site = try KitInProcess.start(spec: file.site, log: folder.appending(path: "rows.jsonl"), options: KitSite.Options(today: RunShowtimesTests.today)).site
        let spec = site.spec
        let items = Array(spec.items.prefix(3))
        try #require(items.count == 3)
        // Each row is a link to its item, in words that are more than its name.
        let words = items.map { "\($0.name), see more" }
        #expect(words.allSatisfy { RunShowtimes.item(named: $0, in: spec) == nil }, "the control: the words name no item")
        let choice = OutlineHandlers.Choice(kind: .choice, options: words, whens: [nil, nil, nil], heading: "Choose one",
                                            targets: items.map { spec.path(.item, item: $0.id) })
        let local = RunChooser((chooser: Fixed(Self.second(source: 0, of: 1)), wire: nil))
        let byLocal = RunShowtimes(chooser: ScriptedPhoneChooser(picks: [], now: RunShowtimesTests.today), site: site, task: "")
        #expect(try await byLocal.wrapping { try await local.pick(ask: "The second one", $0) }(choice) == OutlineHandlers.Pick(index: 1, by: .localLayer, source: .ask))
        #expect(byLocal.sourcedPicks == [.init(id: items[1].id, source: .ask)])
        #expect(RunRule.picks(from: byLocal, site: spec, held: []) == [RuleCheck.Pick(item: items[1].name, source: .ask)])
        let byPerson = RunShowtimes(chooser: ScriptedPhoneChooser(picks: [items[2].id], now: RunShowtimesTests.today), site: site, task: "")
        #expect(try await byPerson.wrapping { _ in nil }(choice) == OutlineHandlers.Pick(index: 2, by: .person))
        #expect(byPerson.otherPicks == [items[2].id])
        #expect(RunRule.picks(from: byPerson, site: spec, held: []) == [RuleCheck.Pick(item: items[2].name, source: .person)])
        // Control: the same words with no link to an item carry no id, and the rule reads no pick.
        var bare = choice
        bare.targets = [nil, nil, nil]
        let unlinked = RunShowtimes(chooser: ScriptedPhoneChooser(picks: [], now: RunShowtimesTests.today), site: site, task: "")
        _ = try await unlinked.wrapping { try await local.pick(ask: "The second one", $0) }(bare)
        #expect(unlinked.sourcedPicks == [.init(id: nil, source: .ask)] && RunRule.picks(from: unlinked, site: spec, held: []).isEmpty)
    }

    @Test("Options the site's records don't type are typed from the page as \"question: option\", and the rule checks the decided facts against them")
    func typedFromThePage() async throws {
        let file = try RunOfferedTests.clinic()
        let choice = OutlineHandlers.Choice(kind: .choice, options: ["Small", "Medium", "Large"], whens: [nil, nil, nil], heading: "Size")
        #expect(OfferedCheck.typed(choice, spec: file.site, calendar: file.calendar) == ["Small", "Medium", "Large"].map { [Fact("Size", .option($0), origin: .site)] })
        // A decided text equal after folding holds by code: the one chosen.
        let text = OfferedCheck(decided: [DecidedFact("Size", .equal, [.text("medium")], source: .ask)], pairer: ScriptedPairer(), spec: file.site, calendar: file.calendar)
        #expect(try await text.check(choice) == .one(1))
        // A decided option the page doesn't offer fails by code: the run stops, naming it.
        let missing = OfferedCheck(decided: [DecidedFact("Size", .equal, [.option("Extra large")], source: .ask)], pairer: ScriptedPairer(), spec: file.site, calendar: file.calendar)
        #expect(try await missing.check(choice) == .none("Size ="))
        // No question to name it by, or a group of counts: not typed, and unchecked as before.
        var unnamed = choice
        unnamed.heading = " "
        #expect(OfferedCheck.typed(unnamed, spec: file.site, calendar: file.calendar) == nil)
        var counts = choice
        counts.kind = .count
        #expect(OfferedCheck.typed(counts, spec: file.site, calendar: file.calendar) == nil)
    }
}
