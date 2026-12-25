import Bench
import Fields
import Foundation
import Local
@testable import MockKit
import Outlined
import Testing
@testable import Orchestrator

/// Milestone 9 (the planner, 2026-12-25; after the pass with Claude's two wrong marks on a shift rota):
/// where the site calls one of its items and an answer on its form by one name, that name proves neither by
/// itself. Behind `namesApart`, off.
@Suite("A name that's both an item and an answer (milestone 9)", .serialized)
@MainActor
struct NamesApartTests {
    /// Each decided label with the site's label it's paired with, as those runs' reports say Clef paired them.
    struct AsRun: Pairer {
        var to: [String: String]
        var name: String { "as run" }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in
                let place = held.firstIndex { $0.label == to[fact.label] } ?? held.count
                return (0...held.count).map { $0 == place ? 1 : 0 }
            }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 0 } }
    }

    static func rota() throws -> ScenarioFile { try ScenarioFile.read(Data(contentsOf: ScenarioRoomTests.eval.appending(path: "rehearsal/tolliver-steps.json"))) }
    static func fact(_ label: String, _ value: Fact.Value) -> DecidedFact { DecidedFact(label, .equal, values: [.held(value)], source: .ask) }
    static func day(_ label: String, _ day: Int) -> DecidedFact { fact(label, .date(CalendarDay(year: 2026, month: 12, day: day)!)) }
    static let doing = "What you're doing", give = "You give"
    /// "Can you swap my Thursday close for someone's Saturday morning shift?": two days, one with nothing to pair with.
    static let swap = [day("Give-up day", 17), day("Take-on day", 19), fact(doing, .option("Offer a swap")), fact(give, .option("Thursday close"))]
    /// "Take back the swap I offered for my Sunday shift", with the shift read as one they give.
    static let takeBack = [day("Give-up day", 20), fact(doing, .option("Take back the offer")), fact(give, .option("Sunday early"))]

    static func check(_ decided: [DecidedFact], _ file: ScenarioFile, apart: Bool, pairer: (any Pairer)? = nil) -> OfferedCheck {
        OfferedCheck(decided: decided, pairer: pairer ?? AsRun(to: [doing: doing, give: give, "Give-up day": "Starts"]), spec: file.site, calendar: file.calendar, namesApart: apart)
    }
    static func question(_ question: KitQuestion) -> OutlineHandlers.Choice {
        OutlineHandlers.Choice(kind: .choice, options: question.choices ?? [], whens: (question.choices ?? []).map { _ in nil }, heading: question.label)
    }
    static func page(_ path: String) -> PageRead { PageRead(origin: "http://rota.test", path: path, elements: []) }
    static func place(_ verdict: OutlineHandlers.Offered) -> Int? { if case .one(let place) = verdict { place } else { nil } }

    @Test("An item whose name the form offers as an answer isn't named by it: with something decided left open nothing marks it, and with nothing open it's marked as before")
    func theItem() async throws {
        let file = try Self.rota(), list = ItemPicks.choice(file.site)
        let off = Self.check(Self.swap, file, apart: false), on = Self.check(Self.swap, file, apart: true)
        #expect(Self.place(try await off.check(list)) == 0 && off.leftOpen == 0, "the shift they give, marked as the one they take")
        #expect(Self.place(try await on.check(list)) == nil && on.leftOpen == 1)
        let thursday = OutlineHandlers.Pick(index: 0, by: .localLayer, source: .ask)
        #expect(try await off.stands(thursday, of: list))
        #expect(try await !on.stands(thursday, of: list))
        for apart in [false, true] {
            let check = Self.check(Self.takeBack, file, apart: apart)
            #expect(Self.place(try await check.check(list)) == 1 && check.leftOpen == 0)
        }
    }

    @Test("An answer isn't marked where it names the item its form is open for, by code or by the local layer's pick; another item's name is, and so is every other answer")
    func theAnswer() async throws {
        let file = try Self.rota(), questions = file.site.questions, form = Self.question(try #require(questions.first { $0.id == "give" }))
        let what = Self.question(try #require(questions.first { $0.id == "what" })), sunday = OutlineHandlers.Pick(index: 1, by: .localLayer, source: .ask)
        for (apart, opened, marked) in [(false, "sun-early", 1), (true, "sun-early", nil), (true, "sat-early", 1), (true, nil, 1)] as [(Bool, String?, Int?)] {
            let check = Self.check(Self.takeBack, file, apart: apart)
            if let opened { check.read(Self.page(file.site.path(.form, item: opened))) }
            #expect(Self.place(try await check.check(form)) == marked, "\(apart) \(opened ?? "none")")
            #expect(try await check.stands(sunday, of: form) == (marked != nil))
            #expect(Self.place(try await check.check(what)) == 1)
            #expect(check.note.hasSuffix("; 1 answer left unmarked: the item open has that name") == (marked == nil))
        }
        // The list itself, with that item open, and with the very names the form offers: a link to it isn't an answer.
        var two = file
        two.site.items.removeAll { !["thu-close", "sun-early"].contains($0.id) }
        for site in [file, two] {
            let back = Self.check(Self.takeBack, site, apart: true)
            back.read(Self.page(site.site.path(.item, item: "sun-early")))
            #expect(Self.place(try await back.check(ItemPicks.choice(site.site))) == 1)
        }
    }

    @Test("The item open is the one whose page, form or times the address names, and stays through the form's later pages")
    func theOneOpen() throws {
        let file = try Self.rota(), check = Self.check(Self.takeBack, file, apart: true), spec = file.site
        for (path, opened) in [("/", nil), (spec.path(.item, item: "sat-early"), "sat-early"), (spec.path(.form, item: "sun-early"), "sun-early"),
                               (spec.path(.step) + "/2", "sun-early"), ("/", "sun-early"), (spec.path(.form, item: "tue-early"), "tue-early")] as [(String, String?)] {
            check.read(Self.page(path))
            #expect(check.opened?.id == opened, "\(path)")
        }
        #expect(OfferedCheck.onRead(nil, Self.check([], file, apart: false)) == nil, "off, a run tells it of no page")
        let clinic = try RunOfferedTests.clinic("merriwade-rooms"), times = Self.check([], clinic, apart: true)
        let item = try #require(clinic.site.items.last), service = try #require(item.services?.first)
        times.read(Self.page(clinic.site.path(.slots, item: item.id, service: service.id)))
        #expect(times.opened?.id == item.id)
    }

    /// Every development scenario, its expected facts paired by their labels and the right item's form open.
    @Test("On no development scenario does the switch change what code marks, on its list or on its form")
    func everyScenario() async throws {
        var files = ScenarioRoomTests.files, lists = 0, answers = 0
        files.append(try Self.rota())
        for file in files {
            for scenario in file.scenarios {
                let decided = (scenario.ask.expects ?? []).compactMap(\.decided), wanted = scenario.rightItems
                guard !decided.isEmpty else { continue }
                var verdicts: [[Int?]] = []
                for apart in [false, true] {
                    let check = Self.check(decided, file, apart: apart, pairer: ScriptedPairer())
                    var marks: [Int?] = []
                    if file.site.items.count > 1 { marks.append(Self.place(try await check.check(ItemPicks.choice(file.site)))) }
                    if apart { lists += marks.compactMap(\.self).count }
                    if wanted.count == 1 { check.read(Self.page(file.site.path(.form, item: file.site.items[wanted.first!].id))) }
                    for question in file.site.questions where question.style == .choice { marks.append(Self.place(try await check.check(Self.question(question)))) }
                    verdicts.append(marks)
                }
                #expect(verdicts[0] == verdicts[1], "\(scenario.id)")
                answers += verdicts[1].compactMap(\.self).count
            }
        }
        #expect(lists > 0 && answers > lists, "the scenarios have both to mark")
    }
}

extension OpenFactsRunTests {
    @Test("Orchestrator: with the switch on, an answer that names the item whose form is open is left to the person, who is asked; with it off, code marks it")
    func orchestratorTellsNamesApart() async throws {
        var file = try NamesApartTests.rota()
        let questions = file.site.questions.prefix(2).map { question in
            var question = question
            question.when = nil
            return question
        }
        // One page of two questions, and no sign-in.
        file.site.account = nil
        file.site.pages = file.site.pages.filter { if case .signIn = $0 { false } else if case .questions = $0 { false } else { true } }
        file.site.pages.insert(.questions(questions), at: try #require(file.site.pages.firstIndex { if case .review = $0 { true } else { false } }))
        file.site.commitment.removeAll { $0.from == "answer:tell" }
        // The routed place pairs with the record's by its label, so nothing decided is left open.
        for place in file.site.commitment.indices where file.site.commitment[place].from == "site.party" { file.site.commitment[place].label = "Place" }
        let spec = file.site, family = try GroundFamily.kit(spec, on: file.calendar)
        let facts = [WrittenFact(label: "Shift", relation: .equal, type: .text, value: "Sunday early"),
                     WrittenFact(label: NamesApartTests.doing, relation: .equal, type: .option, value: "Take back the offer"),
                     WrittenFact(label: NamesApartTests.give, relation: .equal, type: .option, value: "Sunday early")]
        for (apart, asks) in [(false, 0), (true, 1)] {
            let ran = try await Self.run("Take back the offer for my Sunday early shift", spec, picks: "sun-early", on: [spec.path(.form, item: "sun-early")], facts: facts, family: family, namesApart: apart)
            #expect(ran.asked == asks, "\(ran.report.joined(separator: "\n"))")
            #expect(ran.report.contains { $0.contains("1 answer left unmarked: the item open has that name") } == apart)
            let fired = ran.report.first { $0.contains("outline: the handlers fired") } ?? ""
            #expect(fired.components(separatedBy: "by code").count - 1 == (apart ? 2 : 3), "\(fired)")
        }
    }
}
