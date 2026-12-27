import Facts
import Fields
import Foundation
import Handoff
import Link
import Local
import MockKit
import Outlined
import Testing
@testable import Orchestrator

/// What the person answered before the start goes before anything a model wrote: in what the agent outside is told, and in the site's forms
/// (the planner, 2026-12-27). lindenvale-translations-a3's agent was told "Certified", which nobody had said; the person had answered "Not
/// certified", and nothing that read the form knew.
@MainActor
@Suite("The person's answer first")
struct AnsweredFirstTests {
    typealias Holds = RunHoldTests
    typealias Judge = RunOwnWordsTests.Judge
    typealias Fin = FinisherTests
    typealias Kit = RunHomeNotesTests

    static let asks = "Would you like it certified? It costs no more.", certified = SiteChoice(label: "Certified", options: ["Certified", "Not certified"])
    static let box = FormBox(asks, .list, answers: ["Certified", "Not certified"]), no = Answered(choice: certified, option: 1, names: ["Certified", asks]), yes = Answered(choice: certified, option: 0, names: ["Certified", asks])

    // MARK: What the agent outside is told

    /// A brief whose writer, or the pick of the site's options where `picks`, says "Certified" of an ask that doesn't, answered `answered` at home.
    static func made(_ answered: [Answered] = [no], says: String = "Certified", label: String = "Certified", line: String = "Task: translate the contract.", goes: [String: Double] = [:], picks: Bool = false, notes: [String] = ["I like a view"], ask: String? = nil, marked: Bool = false, atHome: Bool = false) async throws -> RunBrief {
        // What the writer says has to stand in the ask; what the model picks of the site's options needn't.
        let ask = ask ?? "Translate the contract, eight pages" + (picks ? "" : ", \(says) or not")
        let facts = [RunToldTests.fact("Pages", "eight")] + (picks ? [] : [RunToldTests.fact(label, says)])
        let judge = Judge(needed: ["Pages", label, "Certified"], [line: 0.97, "Pages: eight": 0.97, "\(label): \(says)": 0.97].merging(goes) { $1 })
        var made = try await RunToldTests.made(judge, ask: ask, action: String(line.dropFirst(6).dropLast()), alone: String(line.dropFirst(6).dropLast()),
                                               facts, notes: notes, choices: [certified], aloneSays: facts, chooser: AsksOwnTests.Apart(alone: picks ? says : nil, beside: nil))
        made.made?.answered = answered
        // As the run writes home's own brief once they've answered.
        if atHome, var home = made.made {
            for index in home.facts.indices where home.facts[index].label == certified.label { home.facts[index] = DecidedFact(certified.label, .equal, [certified.values[1]], source: .person) }
            made.write(home)
        }
        if marked { made.home = HomeChoices(); made.home?.marked = ["Certified": [UUID()]] }
        try await made.heed(by: FactsLayer(decided: ScriptedDecidedWriter(fixtures: [:]), chooser: ScriptedOptionChooser(), needs: judge, pairer: ScriptedPairer()))
        return made
    }

    @Test("A detail that says another answer than the person's isn't told any more, written or picked, whatever the judge of what may go says; what they didn't answer, and the same answer, are told as before")
    func aToldDetail() async throws {
        for picks in [false, true] {
            let before = try await Self.made([], picks: picks), after = try await Self.made(picks: picks)
            #expect(before.providerText.contains("\nCertified: Certified") && before.providerText.contains("\nPages: eight"), "the control: \(before.providerText)")
            #expect(!after.providerText.contains("ertified") && after.providerText.contains("\nPages: eight") && after.providerText.hasPrefix("Task: translate the contract."), "\(after.providerText)")
            #expect(after.told?.answered?.count == 1 && after.outside?.told == after.told && after.told?.went.map(\.label) == ["Pages"])
            #expect(after.toldPlaces?.contains { after.decided[$0].label == "Certified" } == false)
            #expect(after.told?.first == before.told?.first)
            let same = try await Self.made([Self.yes], picks: picks)
            #expect(same.providerText == before.providerText && same.told == before.told)
        }
        // The report says it by the label, and nobody's answer.
        let said = try await Self.made().ownSaid
        #expect(said?.contains("no longer told, as the person answered otherwise: 1 (Certified)") == true && said?.contains("Not certified") == false, "\(said ?? "")")
        // Something of that question's name that's none of its answers can't stand beside their answer either; another question's stays.
        #expect(try await !Self.made(says: "by a notary").providerText.contains("notary"))
        #expect(try await Self.made(says: "Certified", label: "Envelope").providerText.contains("Certified") == false, "its words name that question's answer alone")
        #expect(try await Self.made(says: "blue", label: "Envelope").providerText.contains("\nEnvelope: blue"))
    }

    @Test("The person's answer takes the place of what went where the sieve's judge lets it, as any detail does; not at its line or below, not where a note had a say in it, and never where nothing had stood")
    func theirAnswerInItsPlace() async throws {
        let line = "Certified: Not certified"
        for picks in [false, true] {
            let made = try await Self.made(goes: [line: 0.97], picks: picks), none = try await Self.made(picks: picks)
            #expect(made.providerText == none.providerText.replacingOccurrences(of: "\nPages: eight", with: "\nPages: eight\n\(line)"), "\(made.providerText)")
            #expect(made.told?.went.map(\.line) == ["Pages: eight", line] && made.told?.asksWent.map(\.line) == ["Pages: eight"] && made.outside?.told == made.told && made.refusal == nil)
            #expect(made.told?.requests == none.told?.requests && made.requests == none.requests, "both were judged")
            // Of the ask's own lines, which row 18 lets a word off for, it's none.
            #expect(made.asksOwn(on: nil).lines == ["Pages: eight"])
            #expect(made.ownSaid?.contains("; their answer told in its place: 1 (Certified 0.97)") == true && made.ownSaid?.contains("(Pages 0.97), 0 held; ") == true, "\(made.ownSaid ?? "")")
            #expect(Self.no.isTold(in: made.providerText))
        }
        for made in [try await Self.made(goes: [line: 0.9]), try await Self.made(goes: [line: 0.97], marked: true), try await Self.made([], goes: [line: 0.97]), try await Self.made([Self.yes], goes: [line: 0.97])] {
            #expect(!made.providerText.contains("Not certified"), "\(made.providerText)")
        }
        // What said otherwise is gone all the same where theirs can't stand in its place.
        let noted = try await Self.made(goes: [line: 0.97], marked: true)
        #expect(!noted.providerText.contains("ertified") && noted.told?.went.map(\.label) == ["Pages"], "\(noted.providerText)")
        // Home knows whether the agent was told what they answered, and so what mustn't be seen outside.
        for (goes, tells) in [(0.97, true), (0.9, false)] {
            let made = try await Self.made(goes: [line: goes], atHome: true), place = try #require(made.decided.firstIndex { $0.label == "Certified" && $0.source == .person })
            #expect(made.toldPlaces?.contains(place) == tells && made.untold?.contains(place) == !tells, "\(goes): \(made.decided)")
        }
        // Not told before, so not told now.
        #expect(try await !Self.made(goes: [line: 0.97, "Certified: Certified": 0.5]).providerText.contains("ertified"))
    }

    @Test("What's told and stands nowhere in the ask's words is named by its label, and no reader of a form is handed it as what the person asked for; the rest of what was told is as it was")
    func unsaid() async throws {
        let made = try await Self.made([], picks: true)
        #expect(made.toldUnsaid.map(\.label) == ["Certified"] && made.ownSaid?.contains("; told and not in the ask's words: 1 (Certified)") == true, "\(made.ownSaid ?? "")")
        #expect(try await Self.made([], picks: true, ask: "Translate the contract, eight pages, certified").toldUnsaid.isEmpty)
        #expect(try await Self.made([]).toldUnsaid.isEmpty, "the writer's are the ask's words")
        #expect(try await Self.made(picks: true).toldUnsaid.isEmpty, "what's no longer told is none of them")
        let told = "Task: translate the contract.\nWebsite: Lindens\nPages: eight\nCertified: Certified\nStop there."
        for (unsaid, ask) in [([], told), (["Certified: Certified"], told.replacingOccurrences(of: "Certified: Certified\n", with: ""))] as [([String], String)] {
            let picker = Holds.Asked([:]), page = Holds.Page([Holds.form([(Self.box, .answer(0))]), Holds.form([(Self.box, .answer(0))])])
            var home = Holds.home(told: told)
            (home.picker, home.unsaid) = (picker, unsaid)
            home.handsBack = {}
            let hold = Holds.hold(page, home)
            try await hold.act(Holds.click)
            #expect(picker.asks.map(\.ask) == [ask] && page.done == ["goes"], "told it, it may tick it: \(page.done)")
            #expect(!picker.asks.contains { $0.notes.contains { $0.contains("ertified") } })
        }
    }

    @Test("A first line in the writer's words that says another answer goes as the site alone; the person's own words stay as they wrote them")
    func aToldLine() async throws {
        let line = "Task: order a certified translation."
        let before = try await Self.made([], line: line), after = try await Self.made(line: line), same = try await Self.made([Self.yes], line: line)
        #expect(before.told?.first == .line && before.providerText.hasPrefix(line), "\(before.providerText)")
        #expect(after.told?.first == .site && !after.providerText.contains("ertified") && after.providerText.contains("\nPages: eight"), "\(after.providerText)")
        #expect(same.providerText == before.providerText)
        let ask = "Have the contract certified, eight pages", own = try await Self.made(goes: [ask: 0.97], ask: ask)
        #expect(own.told?.first == .whole && own.providerText.hasPrefix("Task: Have the contract certified, eight pages.") && !own.providerText.contains("Certified: Certified"), "\(own.providerText)")
    }

    @Test("Which of a question's answers words say is told word after word, the longer before one inside it; a line tells their answer only under the question's name")
    func words() {
        for (text, its) in [("Certified", [0]), ("a certified copy", [0]), ("Not certified", [1]), ("not certified, please", [1]), ("Not certified, or certified", [1]), ("uncertified", []), ("a copy", [])] {
            #expect(Self.no.said(in: text) == its, "\(text)")
        }
        #expect(Self.no.isOtherwise(in: "a certified copy") && !Self.no.isOtherwise(in: "not certified") && !Self.no.isOtherwise(in: "a copy"))
        for (text, tells) in [("Task: translate.\nCertified: Not certified\nPages: 8", true), ("Task: translate it, not certified.", false), ("certified:  not Certified", true), ("Certified: Certified", false), ("Copies: Not certified", false),
                              (Self.asks + ": Not certified", true)] {
            #expect(Self.no.isTold(in: text) == tells, "\(text)")
        }
        // An old record's line, with no word of this, reads as it did.
        #expect((try? JSONDecoder().decode(Told.self, from: JSONEncoder().encode(Told(line: "Task: x.", site: nil, closing: ""))))?.answered == nil)
    }

    // MARK: In the site's forms

    /// The form an agent told `told` sends with `holds` in the box, held for someone who answered `answered`; the reader would pick `reads`.
    static func holds(_ holds: BoxValue?, told: String = "Task: translate the contract.\nCertified: Certified", _ answered: [Answered] = [no], lists: [String: [String]] = ["Certified": ["Certified", asks]], box: FormBox = box, reads: BoxPick? = BoxPick(words: "Certified", answer: 0), gate: Bool = true, fails: Bool = false,
                      goesOn: Bool = false, prepare: (inout HeldForm) -> Void = { _ in }) async throws -> (order: [String], line: RunHold.Line?, entries: [HandEntries.Entry], ended: String?) {
        var form = Holds.form([(box, holds)]), order: [String] = []
        prepare(&form)
        let page = Holds.Page([form]), picker = Holds.Asked(reads.map { [box.question: $0] } ?? [:])
        picker.fails = fails
        var home = Holds.home(told: told)
        (home.picker, home.answered, home.lists) = (picker, answered, lists)
        if gate { home.handsBack = { order.append("shut after \(page.done.count) acts") } }
        let hold = Holds.hold(page, home)
        if goesOn { hold.goesOn() }
        do { try await hold.act(Holds.click) } catch { return (order + page.done, hold.lines.first, hold.entries, "\(error)") }
        return (order + page.done, hold.lines.first, hold.entries, nil)
    }

    @Test("In the box of a question they answered goes the person's answer, whatever the agent was told and ticked, whatever the site sent and whatever the reader says; the gate shuts first, as the agent wasn't told it")
    func theirAnswerGoesIn() async throws {
        let way = HoldAct.Grounds.answered.rawValue
        // The control: with no answer of theirs the box counts as right, as it did in the look.
        let before = try await Self.holds(.answer(0), [])
        #expect(before.order == ["goes"] && before.line?.boxes.map(\.act) == ["right"], "\(before)")
        for (what, holds, sites) in [("ticked", BoxValue.answer(0), false), ("empty", nil, false), ("the site's own", .answer(0), true)] as [(String, BoxValue?, Bool)] {
            for reads in [BoxPick(words: "Certified", answer: 0), nil] {
                let run = try await Self.holds(holds, reads: reads) { $0.boxes[0].isSites = sites }
                #expect(run.order == ["shut after 0 acts", "enter 0", "goes"] && run.line?.ended == .open && run.line?.boxes.map(\.by) == [way] && run.ended == nil, "\(what): \(run)")
                #expect(run.entries.count == 1, "\(what): \(run.entries)")
                #expect(run.entries.allSatisfy { $0.by == .person }, "\(what)")
            }
        }
        // Theirs already there: nothing to enter, and still the agent sees no more, as it would learn by trying.
        let right = try await Self.holds(.answer(1))
        #expect(right.order == ["shut after 0 acts", "goes"] && right.line?.boxes.map(\.act) == ["right"], "\(right)")
        // One inside changes nothing of it either, and is put right.
        let inside = try await Self.holds(.answer(0), goesOn: true)
        #expect(inside.order == ["enter 0", "goes"] && inside.line?.boxes.map(\.by) == [way], "\(inside)")
    }

    @Test("Where the brief tells their answer the agent stays at work, and a wrong tick is put right after its gate shuts; with no gate a wrong one ends the run and none goes in unseen; where the form can't be read, theirs goes in all the same")
    func toldAndUnread() async throws {
        let told = "Task: translate the contract.\nCertified: Not certified"
        for (holds, order) in [(BoxValue.answer(1), ["goes"]), (nil, ["enter 0", "goes"]), (.answer(0), ["shut after 0 acts", "enter 0", "goes"])] as [(BoxValue?, [String])] {
            let run = try await Self.holds(holds, told: told)
            #expect(run.order == order && run.ended == nil, "\(String(describing: holds)): \(run)")
        }
        let wrong = try await Self.holds(.answer(0), gate: false), right = try await Self.holds(.answer(1), gate: false)
        #expect(wrong.order == ["put back 0", "goes"] && right.order == ["goes"], "\(wrong) \(right)")
        // One the site needs: the page says so itself the first time, and the second the run ends for it, by its own name.
        let needed = FormBox(Self.asks, .list, answers: Self.box.answers, isRequired: true), page = Holds.Page([Holds.form([(needed, .answer(0))]), Holds.form([(needed, .answer(0))])])
        var home = Holds.home([needed.question: BoxPick(words: "Certified", answer: 0)], told: "Task: translate the contract.\nCertified: Certified")
        (home.answered, home.lists) = ([Self.no], ["Certified": ["Certified", Self.asks]])
        let hold = Holds.hold(page, home)
        try await hold.act(Holds.click)
        #expect(page.done == ["put back 0", "goes"])
        let end = await #expect(throws: OutlineHandlers.Stop.self) { try await hold.act(Holds.click) }
        #expect(end?.description.contains("wasn't told") == true && page.done == ["put back 0", "goes", "put back 0"], "\(String(describing: end)) \(page.done)")
        for gate in [true, false] {
            let unread = try await Self.holds(.answer(0), told: told, gate: gate, fails: true)
            #expect(unread.order.suffix(2) == ["enter 0", "goes"] && unread.ended == nil, "\(gate): \(unread)")
        }
    }

    @Test("It's the box that has all the question's answers, and of two questions with the same ones the one whose name it begins with; no other box, and none where nobody can say which")
    func whichBox() {
        func given(_ box: FormBox, _ answered: [Answered] = [Self.no], _ lists: [String: [String]] = ["Certified": ["Certified", Self.asks]], told: String = "") -> RunHold.Home.Answer? {
            var home = Holds.home(told: told)
            (home.answered, home.lists) = (answered, lists)
            return home.given(to: box)
        }
        #expect(given(Self.box)?.value == .answer(1) && given(Self.box)?.by == .answered && given(Self.box, told: "Certified: Not certified")?.by == .told)
        #expect(given(FormBox("Certified (optional)", .list, answers: ["Please choose", "not certified", "certified"]))?.value == .answer(1), "its place in the box, not in the question")
        #expect(given(FormBox(Self.asks, .list, answers: ["Not certified", "Sworn"])) == nil, "their answer is among them, and the other isn't")
        #expect(given(FormBox(Self.asks, .list, answers: ["Certified", "Sworn"])) == nil && given(FormBox(Self.asks, .words)) == nil && given(Self.box, []) == nil)
        let extra = SiteChoice(label: "Gift wrap", options: ["Yes", "No"]), insured = SiteChoice(label: "Insured", options: ["Yes", "No"]), both = ["Gift wrap": ["Gift wrap", "Shall we wrap it?"], "Insured": ["Insured", "Shall we insure it?"]]
        let mine = Answered(choice: insured, option: 0, names: ["Insured", "Shall we insure it?"]), wrap = Answered(choice: extra, option: 1, names: ["Gift wrap", "Shall we wrap it?"])
        func yesNo(_ question: String) -> FormBox { FormBox(question, .list, answers: ["Yes", "No"]) }
        for (question, value) in [("Shall we insure it?", BoxValue.answer(0)), ("Insured (it's free)", .answer(0)), ("Shall we insure it? We'd say so.", .answer(0)), ("Shall we wrap it?", nil), ("Insuredness", nil)] as [(String, BoxValue?)] {
            #expect(given(yesNo(question), [mine], both)?.value == value, "\(question)")
        }
        // Under a name that isn't its own it's the reader's, though it's the only one with those answers that the record keeps.
        #expect(given(yesNo("Cover"), [mine], ["Insured": both["Insured"]!]) == nil && given(yesNo("Shall we wrap it?"), [mine, wrap], both)?.value == .answer(1))
        // "Gift wrap" isn't "Gift wrap card": the longest name the box begins with is its own, whoever answered what; and a name two of them have is nobody's.
        let card = both.merging(["Gift wrap card": ["Gift wrap card"]]) { $1 }
        #expect(given(yesNo("Gift wrap card"), [wrap], card) == nil && given(yesNo("Gift wrap card"), [wrap], both)?.value == .answer(1), "the control has no such list")
        #expect(given(yesNo("Gift wrap"), [wrap], card)?.value == .answer(1))
        // Both answered: each box gets its own, in whichever order they answered.
        let cards = Answered(choice: SiteChoice(label: "Gift wrap card", options: ["Yes", "No"]), option: 0, names: ["Gift wrap card"])
        for answered in [[wrap, cards], [cards, wrap]] {
            #expect(given(yesNo("Gift wrap card"), answered, card)?.value == .answer(0) && given(yesNo("Gift wrap"), answered, card)?.value == .answer(1), "\(answered.map(\.choice.label))")
        }
        let same = Answered(choice: SiteChoice(label: "Wrapped", options: ["Yes", "No"]), option: 0, names: ["Wrapped", "Gift wrap"])
        #expect(given(yesNo("Gift wrap"), [wrap, same], both) == nil && given(yesNo("Gift wrap"), [wrap], ["Wrapped": ["Wrapped", "Gift wrap"]]) == nil)
        // Every list of the site's pages is among them, one its record keeps nothing of too.
        var spec = Self.site
        for index in spec.pages.indices { if case .questions(let questions) = spec.pages[index] { spec.pages[index] = .questions(questions + [KitQuestion(id: "card", label: "A card with it", style: .choice, choices: ["Led", "Not led"])]) } }
        #expect(spec.lists["Led"] == ["Led", "Would you like it led? It costs no more."] && spec.lists["A card with it"]?.contains("A card with it") == true && spec.lists["Group"] == ["Group", "Group"], "\(spec.lists)")
    }

    @Test("Home's reader is handed their answers as the person's own words; the reading of what the agent was told never is")
    func theirsToHomesReader() async throws {
        let other = FormBox("Sworn", .words, isRequired: true), picker = Holds.Asked([other.question: BoxPick(words: "Not certified")])
        var home = Holds.home(told: "Task: translate the contract."), shut = 0
        (home.picker, home.answered) = (picker, [Self.no])
        home.handsBack = { shut += 1 }
        let page = Holds.Page([Holds.form([(other, nil)])]), hold = Holds.hold(page, home)
        try await hold.act(Holds.click)
        #expect(picker.asks.map(\.ask) == ["Task: translate the contract.", Holds.ask + " Certified: Not certified."] && shut == 1 && page.done == ["enter 0", "goes"], "\(picker.asks.map(\.ask)) \(page.done)")
        home.answered = []
        #expect(home.askedOfHome == home.asked)
    }

    // MARK: A whole run

    static let site: KitSpec = {
        var spec = AskAloneTests.site
        for index in spec.pages.indices { if case .questions = spec.pages[index] { spec.pages[index] = .questions([KitQuestion(id: "led", label: "Would you like it led? It costs no more.", style: .choice, choices: ["Led", "Not led"])]) } }
        spec.commitment = [KitFactSpec("Walk", from: "line.name", origin: .chosen, group: .line), KitFactSpec(nil, from: "line.option", origin: .chosen, group: .line), KitFactSpec("Led", from: "answer:led", origin: .entered)]
        return spec
    }()
    static let ask = "Book me on the ridge walk with the Slow group"

    /// The ask that says nothing of who leads, which the pick for the brief outside takes for "Led"; the person, asked at home, taps `answer`.
    static func ran(_ answer: String, sends: String = "Led", finishes: Bool = true) async throws -> Fin.Ran {
        let target = KitTarget(lines: [KitLine(item: "ridge", option: "Slow", quantity: 1)], answers: ["led": sends])
        let moves = KitMoves.moves(try KitWalk.steps(site, target: target, on: KitCalendar(today: Kit.today, timeZone: .current)), host: site.host)
        return try await Fin.run([AskAloneTests.ros], lets: 1, site: site, ask: ask, asks: [AsksOwnTests.walk, WrittenFact(label: "Group", relation: .equal, type: .text, value: "Slow", source: "ask")],
                                 picks: ["Group": BoxPick(words: "Slow", answer: 0), "Would you like it led? It costs no more.": BoxPick(words: "Led", answer: 0)], finishes: finishes, with: { options in
            let its = try #require(options.facts)
            options.facts = FactsLayer(decided: its.decided, chooser: AsksOwnTests.Apart(alone: "Led", beside: nil), needs: Judge(needed: ["Walk", "Group", "Led"], ["Walk: ridge walk": 1, "Group: Slow": 1, "Led: Led": 1]).anywhere, pairer: its.pairer, boxes: its.boxes)
            options.chooser = Kit.Phone(["Led": answer])
        }, first: { Fin.Walking($0, moves) })
    }

    @Test("Orchestrator: an agent that would tick what nobody said is no longer told it once the person answered otherwise, their answer goes in on its gate, and the run ends on the page they asked for; answered the same, it's told and ticks it")
    func orchestrator() async throws {
        let otherwise = try await Self.ran("Not led"), report = otherwise.record.report
        #expect(report.contains { $0.contains("no longer told, as the person answered otherwise: 1 (Led)") }, "\(otherwise.report)")
        #expect(otherwise.record.finished != nil && report.contains { $0.contains("the person's answer before the start") || $0.contains("form") }, "\(otherwise.report)")
        #expect(!report.contains { $0.contains("ruleDidNotHold") }, "\(otherwise.report)")
        #expect(report.contains { $0.contains("the signal:") && $0.contains("Led: Not led") }, "\(otherwise.report)")
        #expect(report.first { $0.contains("the browser sent before the seal held") }?.hasPrefix("PASS") == true, "\(otherwise.report)")
        let same = try await Self.ran("Led")
        #expect(!same.record.report.contains { $0.contains("no longer told") } && same.record.report.contains { $0.contains("the signal:") && $0.contains("Led: Led") }, "\(same.report)")
    }
}

extension RunOwnWordsTests.Judge {
    /// One that takes any site.
    var anywhere: Self { place = nil; return self }
}
