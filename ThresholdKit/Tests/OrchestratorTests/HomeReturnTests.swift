import Facts
import Fields
import Foundation
import Handoff
@testable import Local
@testable import Loop
import MockKit
@testable import Orchestrator
import Outline
@testable import Outlined
@testable import Providers
import Testing

/// Going back once from the last page by home alone (milestone 9; the planner, 2026-12-27): which line may be put right and with what, what lets
/// the page it comes to go on, and whole runs on an outline and on open pages. Every model is a stand-in.
@Suite("Home goes back once to put the last page right", .serialized)
@MainActor
struct HomeReturnTests {
    typealias Over = HandOverTests
    typealias Fin = FinisherTests
    typealias Why = HomeReturn.Refusal

    static let site = Over.notices, calendar = KitCalendar(today: RunHomeNotesTests.today, timeZone: .current)
    static let held = [Fact("Notice", .text("Wedding notice"), origin: .chosen), Fact("First paper to print it in", .option("Friday 12 March"), origin: .entered),
                       Fact("How many weeks to print it", .count(2), origin: .entered), Fact("Price a week", .text("$30.00"), origin: .site)]

    static func off(_ place: Int, _ instead: String?) -> OffLine { OffLine(judge: .reader, held: place, instead: instead) }
    static func shown(_ heading: String, _ options: [String], at address: String = "/", links: Bool = false) -> OutlineHandlers.Shown {
        OutlineHandlers.Shown(address: address, asked: OutlineHandlers.Choice(kind: .choice, options: options, whens: options.map { _ in nil }, heading: heading, targets: options.map { links ? "/to/\($0)" : nil }), key: heading)
    }

    @MainActor final class Naming {
        var asked: [(words: String, label: String, options: [String])] = []
        var says: Int?
    }

    static func plan(_ off: OffLine?, held: [Fact] = held, theirs: Set<Int> = [], shown: [OutlineHandlers.Shown]? = nil, says: Int? = nil, site: KitSpec = site) async throws -> (Result<HomeReturn.Plan, Why>, Naming) {
        let naming = Naming()
        naming.says = says
        let back = HomeReturn(answers: SiteAnswers(spec: site, calendar: calendar)) { naming.asked.append(($0, $1, $2)); return naming.says }
        return (try await back.plan(for: off, held: held, theirs: theirs, shown: shown), naming)
    }

    // MARK: Which line, and with what

    @Test("On an open page the site's own other option is taken: the one the reader's words say, by code, or the one home's chooser reads in them; the words themselves are never what's put there")
    func onAnOpenPage() async throws {
        let (said, asked) = try await Self.plan(Self.off(0, "anniversary notice"))
        let plan = try said.get()
        #expect(plan.words == "Anniversary notice" && plan.was == "Wedding notice" && plan.label == "Notice" && plan.putRight == nil && asked.asked.isEmpty)
        let (read, asking) = try await Self.plan(Self.off(0, "the one for fifty years together"), says: 2)
        #expect(try read.get().words == "Anniversary notice" && asking.asked.count == 1 && asking.asked[0].options == ["Wedding notice", "Birthday greeting", "Anniversary notice"], "\(asking.asked)")
        // None, one that isn't there, or the one that stands there already.
        for says in [nil, 9, 0] as [Int?] { #expect(try await Self.plan(Self.off(0, "the one for fifty years together"), says: says).0 == .failure(.noneFits)) }
        #expect(try await Self.plan(Self.off(0, "wedding notice")).0 == .failure(.noneFits))
        // An answer on a form.
        #expect(try await Self.plan(Self.off(1, "Friday 19 March")).0.get().words == "Friday 19 March")
    }

    @Test("Only a line the reader itself named, of the person's side's choosing, that the person didn't pick, in no basket, with words that can be said")
    func whichLine() async throws {
        #expect(try await Self.plan(nil).0 == .failure(.noLine))
        #expect(try await Self.plan(Self.off(0, nil)).0 == .failure(.noLine))
        #expect(try await Self.plan(Self.off(0, "  ")).0 == .failure(.noLine))
        #expect(try await Self.plan(Self.off(9, "Anniversary notice")).0 == .failure(.noLine))
        #expect(try await Self.plan(OffLine(judge: .code, held: 0, decided: 0, instead: "Anniversary notice")).0 == .failure(.noLine))
        // Two lines of one label: which one, nobody said.
        #expect(try await Self.plan(Self.off(0, "Anniversary notice"), held: Self.held + [Self.held[0]]).0 == .failure(.noLine))
        #expect(try await Self.plan(Self.off(3, "$20.00")).0 == .failure(.notChosen))
        #expect(try await Self.plan(Self.off(0, "Anniversary notice"), theirs: [0]).0 == .failure(.theirs))
        // Words typed in a box are none of the site's options.
        #expect(try await Self.plan(Self.off(2, "3")).0 == .failure(.notShown))
        let basket = AskAloneTests.site, line = [Fact("Walk", .text("Ridge walk"), origin: .chosen, group: 1)]
        #expect(try await Self.plan(Self.off(0, "Shore walk"), held: line, site: basket).0 == .failure(.basket))
        var loud = Self.site
        loud.items[2].name = "Anniversary\u{201D} notice"
        #expect(try await Self.plan(Self.off(0, "Birthday greeting"), site: loud).0 == .failure(.unsayable))
    }

    @Test("On an outline it's the list the site calls by the line's name, else its links, else the one question that has it; of several pages of one list each thing once, from where it was last")
    func onAnOutline() async throws {
        let all = Self.shown("", ["Birthday greeting", "Wedding notice", "Anniversary notice"], links: true), found = Self.shown("", ["Wedding notice", "Wedding notice, large"], at: "/?q=w", links: true)
        let question = Self.shown("Second notice", ["None", "Wedding notice"], at: "/form"), other = Self.shown("Third notice", ["None", "Wedding notice"], at: "/form")
        let (said, _) = try await Self.plan(Self.off(0, "Anniversary notice"), shown: [all, question, found])
        #expect(try said.get().putRight == .init(all, place: 2) && said.get().words == "Anniversary notice" && said.get().says == ["Wedding notice", "Wedding notice, large", "Birthday greeting", "Anniversary notice"])
        #expect(try await Self.plan(Self.off(0, "Wedding notice, large"), shown: [all, found]).0.get().putRight == .init(found, place: 1))
        // By its name first, though a list of links has the words too.
        let named = Self.shown("Notice", ["Wedding notice", "None"], at: "/form")
        #expect(try await Self.plan(Self.off(0, "None"), shown: [all, named]).0.get().putRight == .init(named, place: 1))
        #expect(try await Self.plan(Self.off(0, "None"), shown: [question]).0.get().putRight == .init(question, place: 0))
        #expect(try await Self.plan(Self.off(0, "None"), shown: [question, other]).0 == .failure(.notShown))
        #expect(try await Self.plan(Self.off(0, "None"), shown: []).0 == .failure(.notShown))
        // With its price beside it, an option is still the one that begins with the line's words; where two do, none is.
        let priced = Self.shown("Notice", ["Wedding notice, $30", "Anniversary notice, $20"], at: "/form")
        #expect(try await Self.plan(Self.off(0, "Anniversary notice"), shown: [priced]).0.get().place == 1)
        #expect(HomeReturn.place(of: "Wedding notice", in: ["Wedding notice, small", "Wedding notice, large"]) == nil && HomeReturn.place(of: "", in: ["", "a"]) == nil)
        #expect(HomeReturn.place(of: "Wedding", in: ["Weddings", "Birthday"]) == nil)
    }

    // MARK: The page it comes to

    @Test("It passes by code only where the line says what was picked, everything else somebody chose or typed is as it was, and what changed besides is the site's own, which is marked")
    func whatPasses() async throws {
        let plan = try await Self.plan(Self.off(0, "Anniversary notice")).0.get()
        func now(_ change: (inout [Fact]) -> Void = { _ in }) -> Result<[SheetLines.Entered], HomeReturn.Unlike> {
            var facts = Self.held
            facts[0].value = .text("Anniversary notice")
            change(&facts)
            return HomeReturn.changes(plan, from: Self.held, to: facts)
        }
        #expect(now() == .success([]))
        #expect(now { $0[3].value = .text("$20.00") } == .success([.init("Price a week", "$20.00", .changed, was: "$30.00")]))
        #expect(now { $0.swapAt(0, 3) } == .success([]))
        for wrong in ["Wedding notice", "Birthday greeting", "anniversary"] { #expect(now { $0[0].value = .text(wrong) } == .failure(.line)) }
        #expect(now { $0.append($0[0]) } == .failure(.line) && now { $0.removeFirst() } == .failure(.line))
        #expect(now { $0[1].value = .option("Friday 19 March") } == .failure(.others) && now { $0[2].value = .count(3) } == .failure(.others))
        // The site's now, or ours now: whoever set it, it isn't the line that was judged.
        #expect(now { $0[1].origin = .site; $0[1].value = .option("Friday 19 March") } == .failure(.others) && now { $0[3].origin = .chosen } == .failure(.others))
        #expect(now { $0.removeLast() } == .failure(.others) && now { $0.append(Fact("Late fee", .text("$5.00"), origin: .site)) } == .failure(.others))
        #expect(now { $0.append(Fact("Price a week", .text("$5.00"), origin: .site)) } == .failure(.others))
        // Home took something out on that page after that: the line is held to what was picked there too, and what the site changed is said as it stands.
        var second = Self.held
        (second[0].value, second[3].value) = (.text("Anniversary notice"), .text("$25.00"))
        func last(_ change: (inout [Fact]) -> Void) -> Result<[SheetLines.Entered], HomeReturn.Unlike> {
            var facts = second
            change(&facts)
            return HomeReturn.changes(plan, from: Self.held, to: second, last: facts)
        }
        #expect(last { $0[3].value = .text("$20.00") } == .success([.init("Price a week", "$20.00", .changed, was: "$30.00")]))
        #expect(last { $0[3].value = .text("$30.00") } == .success([]) && last { $0.removeLast() } == .success([]) && last { $0.remove(at: 2) } == .success([.init("Price a week", "$25.00", .changed, was: "$30.00")]))
        #expect(last { $0[0].value = .text("Wedding notice") } == .failure(.line) && last { $0.removeFirst() } == .failure(.line))
    }

    @Test("A line is the person's where they tapped it on a page or on the phone, or answered it before the start")
    func theirs() throws {
        let log = FileManager.default.temporaryDirectory.appending(path: "threshold-theirs-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        let judgment = try RunJudgment(.scripted(judge: ScriptedJudge()), brief: RunJudgmentTests.fixture, log: log)
        #expect(judgment.theirs(in: Self.held, picked: [], answered: []).isEmpty && judgment.theirs(in: Self.held, picked: [3], answered: []) == [3])
        #expect(judgment.theirs(in: Self.held, picked: [], answered: [DecidedFact("First paper to print it in", .equal, [.option("Friday 12 March")], source: .person)]) == [1])
        judgment.decide(DecidedLine(kind: .choice, question: "What sort of notice is it", answer: "Wedding notice", by: .person))
        #expect(judgment.theirs(in: Self.held, picked: [], answered: []) == [0])
        judgment.decide(DecidedLine(kind: .choice, question: "What sort of notice is it", answer: "Wedding notice", by: .localLayer))
        judgment.decide(DecidedLine(kind: .choice, question: "Another", answer: "Friday 12 March", by: .localLayer))
        #expect(judgment.theirs(in: Self.held, picked: [], answered: []) == [0], "the same answer read again is still theirs")
    }

    // MARK: At a held form

    @Test("At a held form the question that's put right gets the site's own answer by code; a form that went with something in it and comes back empty isn't sent again")
    func atAHeldForm() {
        var home = RunHold.Home(asked: FormAsk(ask: "", today: Self.calendar.today), told: "", picker: ScriptedBoxPicker())
        let paper = FormBox("First paper to print it in", .list, answers: ["Friday 12 March", "Friday 19 March"])
        #expect(home.putRight(in: paper) == nil)
        home.right = ("first paper to print it in", "friday 19 March")
        let answer = home.putRight(in: paper)
        #expect(answer?.value == .answer(1) && answer?.source == .chosen && answer?.by == .told)
        #expect(home.putRight(in: FormBox("First paper", .list, answers: paper.answers)) == nil && home.putRight(in: FormBox(paper.question, .list, answers: ["Friday 12 March"])) == nil)
        #expect(home.putRight(in: FormBox(paper.question, .words)) == nil)
        func form(_ page: String = "Notice", set: Bool, path: String = "/answers") -> HeldForm {
            HeldForm(page: page, origin: "https://a.test", path: path, method: "POST", boxes: [HeldBox(place: 0, asks: paper, holds: .answer(0), isSites: set, wasSet: set, field: "first")])
        }
        home.sent = [.init(page: "Notice", path: "/answers", filled: [form(set: true).boxes[0].key])]
        #expect(home.isGoneForGood(form(set: false)) && !home.isGoneForGood(form(set: true)) && !home.isGoneForGood(form("Another", set: false)) && !home.isGoneForGood(form(set: false, path: "/other")))
        home.sent = [.init(page: "Notice", path: "/answers", filled: [])]
        #expect(!home.isGoneForGood(form(set: false)))
    }

    // MARK: Whole runs

    /// An invoice's site whose price a client has is its own.
    static let priced: KitSpec = {
        var spec = Over.invoices
        for index in spec.items.indices { spec.items[index].priceMinor = 1000 * (index + 1) }
        spec.commitment.append(KitFactSpec("Fee", from: "item.price", origin: .site))
        return spec
    }()
    static let ask = "Invoice Wickersby for layout, by the day. Give them 14 days to pay."
    static let asks = [Over.written("Client", "Wickersby", .party)] + Over.invoiced.dropFirst()
    static let picks = ["What is it for": BoxPick(words: "layout", answer: 2), "Charged by the": BoxPick(words: "by the day", answer: 1), "Time to pay": BoxPick(words: "14 days", answer: 1)]
    static let different = PageReading(answer: .different, line: "Client", places: [0], instead: "Wickersby Dental"), asked = PageReading(answer: .asked)

    /// The moves to the last page for `item`, charged `by`.
    static func moves(_ item: String, by: String = "Day") throws -> [ScriptedMove] {
        let target = KitTarget(item: item, answers: ["work": "Layout", "by": by, "due": "14 days"])
        return KitMoves.moves(try KitWalk.steps(priced, target: target, on: calendar), host: priced.host)
    }

    @MainActor final class Made {
        var all: [any StepProvider] = []
        var sheets: [SheetLines?] = []
    }

    /// A run whose first last page has the wrong client. `then`: who's made inside, by turn.
    static func run(_ says: [PageReading?], outlined: Bool, on: Bool = true, with: @escaping @MainActor (inout Orchestrator.Options) -> Void = { _ in }, then: @escaping @MainActor (Int, any StepProvider) throws -> any StepProvider) async throws -> (ran: Over.Ran, reader: PageReadingRunTests.Reader, made: Made) {
        let reader = PageReadingRunTests.Reader(says: says), made = Made()
        let wrong = try moves("wickersby-dental-supplies")
        let ran = try await Over.run(priced, ask, asks, outlined: outlined, picks: picks, with: { options in
            let layer = options.facts!
            options.facts = FactsLayer(decided: layer.decided, chooser: layer.chooser, needs: layer.needs, pairer: layer.pairer, pages: reader, boxes: layer.boxes)
            options.homePutsRight = on
            with(&options)
        }, first: { standIn -> any StepProvider in outlined ? MaskedRunTests.Going() as any StepProvider : Fin.Walking(standIn, wrong) }, then: { standIn in
            let one = try then(made.all.count, standIn)
            made.all.append(one)
            return one
        })
        return (ran, reader, made)
    }

    @Test("Orchestrator: on an outline the wrong last page is left for the one where the line was chosen, that's put right and everything else is as it was; what the site changed with it stands first on the sheet, and nobody outside hears of it")
    func orchestratorOnAnOutline() async throws {
        let (ran, reader, made) = try await Self.run([Self.different, Self.asked, Self.asked], outlined: true) { _, _ in Fin.Hearing() }
        #expect(ran.record.wentBack == .confirmed && ran.committed == ["Client: Wickersby Dental", "What is it for: Layout", "Charged by the: Day", "Time to pay: 14 days", "Fee: $30.00"], "\(ran.record.wentBack as Any) \(ran.committed ?? []) \(ran.pages)\n\(ran.report)")
        guard case .completed? = ran.record.endState else { Issue.record("\(String(describing: ran.record.endState))\n\(ran.report)"); return }
        #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
        // The second one inside is told the one sentence, with the site's own words.
        let told = (made.all.last as? Fin.Hearing)?.told ?? []
        #expect(made.all.count == 2 && !told.isEmpty && told.allSatisfy { $0.contains("\u{201C}Client\u{201D} said \u{201C}Wickersby Dental Supplies\u{201D}") && $0.contains("it has to be \u{201C}Wickersby Dental\u{201D}") }, "\(told)")
        #expect(ran.report.contains("PASS the second finisher (scripted)'s request log") && ran.report.contains("PASS the run was finished at home"), "\(ran.report)")
        // The page is read as the first was, and nothing says that anybody went back.
        #expect(reader.pages.count == 3 && Set(reader.pages.map(\.ask)).count == 1 && Set(reader.pages.map(\.notes)).count == 1 && reader.pages.map { $0.lines[0].value } == ["Wickersby Dental Supplies", "Wickersby Dental", "Wickersby Dental"])
        // The outside agent gets the same without it, to the byte.
        let without = try await Self.run([Self.different], outlined: true, on: false) { _, _ in Fin.Hearing() }
        #expect(without.ran.sent == ran.sent && without.ran.record.wentBack == nil && without.made.all.count == 1 && without.ran.committed == nil)
        guard case .judged(let judged)? = without.ran.record.endState else { Issue.record("\(without.ran.report)"); return }
        #expect(judged.reason == .notAsAsked)
    }

    @Test("Orchestrator: on open pages the last page is left before the agent inside is asked anything, though the outside one came to it alone, whose gate stays shut; its forms are held as before, and the sheet says what the site changed")
    func orchestratorOnOpenPages() async throws {
        let right = try Self.moves("wickersby-dental")
        let (ran, reader, made) = try await Self.run([Self.different, Self.asked, Self.asked], outlined: false) { _, standIn in Fin.Walking(standIn, right) }
        #expect(ran.record.wentBack == .confirmed && ran.committed?.first == "Client: Wickersby Dental" && ran.committed?.last == "Fee: $30.00", "\(ran.record.wentBack as Any) \(ran.committed ?? []) \(ran.pages)\n\(ran.report)")
        #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
        let told = (made.all.last as? Fin.Walking)?.told ?? []
        #expect(made.all.count == 1 && told.allSatisfy { $0.contains("The site is open again from its start") && !$0.contains(Finisher.goingOn) } && !told.isEmpty)
        #expect(ran.inside == 0 && ran.second == 0 && reader.pages.count == 3)
        #expect(ran.report.contains("1 line of the site's own changed"), "\(ran.report)")
    }

    @Test("Orchestrator: a second page the reader doesn't call asked for each time ends the run as the first would have, and it's never gone back from again; nothing is committed")
    func orchestratorOnce() async throws {
        let person = PageReading(answer: .person, question: "Which one?")
        for says in [[Self.different, Self.asked, Self.different], [Self.different, Self.different, Self.asked], [Self.different, Self.asked, person], [Self.different, Self.asked, nil]] as [[PageReading?]] {
            let (ran, _, made) = try await Self.run(says, outlined: true) { _, _ in Fin.Hearing() }
            #expect(ran.record.wentBack == .stopped && made.all.count == 2 && ran.committed == nil, "\(ran.record.wentBack as Any)\n\(ran.report)")
            guard case .judged(let judged)? = ran.record.endState else { Issue.record("\(String(describing: ran.record.endState))"); continue }
            #expect(judged.reason == .notAsAsked && judged.failed == "Client")
        }
    }

    @Test("Orchestrator: a second page where something else that was chosen is another, or where the line is still wrong, ends the run by code before anybody reads it")
    func orchestratorSomethingElse() async throws {
        for moves in [try Self.moves("wickersby-dental", by: "Job"), try Self.moves("copperlane-books")] {
            // Home's reader of the boxes puts nothing right there: what the agent types stands or falls by the code that compares the pages.
            let (ran, reader, _) = try await Self.run([Self.different, Self.asked, Self.asked], outlined: false, with: { options in
                let layer = options.facts!
                options.facts = FactsLayer(decided: layer.decided, chooser: layer.chooser, needs: layer.needs, pairer: layer.pairer, pages: layer.pages, boxes: ScriptedBoxPicker([:]))
            }) { _, standIn in Fin.Walking(standIn, moves) }
            #expect(ran.record.wentBack != .confirmed && reader.pages.count == 1 && ran.committed == nil, "\(ran.record.wentBack as Any) \(reader.pages.count)\n\(ran.report)")
            guard case .judged(let judged)? = ran.record.endState else { Issue.record("\(String(describing: ran.record.endState))\n\(ran.report)"); continue }
            #expect(judged.reason == .notAsAsked)
        }
    }

    @Test("Orchestrator: what the reader said stays home: where it isn't one of the site's options word for word, home's chooser reads it, and it's in no report, no log and nothing an agent is told")
    func orchestratorKeepsItsWords() async throws {
        let odd = PageReading(answer: .different, line: "Client", places: [0], instead: "zebra crossing books")
        let (ran, _, made) = try await Self.run([odd, Self.asked, Self.asked], outlined: true) { _, _ in Fin.Hearing() }
        let told = made.all.compactMap { ($0 as? Fin.Hearing)?.told }.joined()
        #expect(ran.committed?.first == "Client: Copperlane Books" && !told.contains { $0.contains("zebra") } && !ran.report.contains("zebra"), "\(ran.committed ?? [])\n\(ran.report)")
    }

    @Test("Orchestrator: with nothing named that the site has, the run stops as it did, and says why it didn't go back")
    func orchestratorRefuses() async throws {
        let none = PageReading(answer: .different, line: "Client", places: [0], instead: "zebra")
        let (ran, _, made) = try await Self.run([none], outlined: true) { _, _ in Fin.Hearing() }
        #expect(ran.record.wentBack == .refused(Why.noneFits.rawValue) && made.all.count == 1 && ran.committed == nil && ran.report.contains(Why.noneFits.rawValue), "\(ran.record.wentBack as Any)")
    }

    @Test("It takes an agent inside to go back with, and a run goes back one way only")
    func options() throws {
        func check(_ change: (inout Orchestrator.Options) -> Void) throws {
            var options = try AskAloneTests.made([], alone: true).options
            change(&options)
            try options.check()
        }
        #expect(throws: Refusal.self) { try check { $0.homePutsRight = true } }
        #expect(throws: Refusal.self) { try check { ($0.homePutsRight, $0.putsRight, $0.finisher) = (true, true, .scripted) } }
    }
}
