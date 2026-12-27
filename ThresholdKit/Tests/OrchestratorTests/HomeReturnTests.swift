import CleanRoom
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
        for words in ["Wedding notice", "the wedding one"] { #expect(try await Self.plan(Self.off(0, words), shown: [all, found], says: 0).0 == .failure(.noneFits), "it stands there already: \(words)") }
        #expect(try await Self.plan(Self.off(0, "None"), shown: []).0 == .failure(.notShown))
        // With its price beside it, an option is still the one that begins with the line's words; where two do, none is.
        let priced = Self.shown("Notice", ["Wedding notice, $30", "Anniversary notice, $20"], at: "/form")
        #expect(try await Self.plan(Self.off(0, "Anniversary notice"), shown: [priced]).0.get().place == 1)
        #expect(HomeReturn.place(of: "Wedding notice", in: ["Wedding notice, small", "Wedding notice, large"]) == nil && HomeReturn.place(of: "", in: ["", "a"]) == nil)
        #expect(HomeReturn.place(of: "Wedding", in: ["Weddings", "Birthday"]) == nil)
        for (words, options, place) in [("Grade 2", ["Grade 2.5", "Grade 21"], nil), ("Grade 2", ["Grade 2: cello", "Grade 21"], 0), ("Post", ["Post (free)", "Post, $4"], nil), ("Post", ["Post, $4", "post"], 1)] as [(String, [String], Int?)] {
            #expect(HomeReturn.place(of: words, in: options) == place, "\(words) \(options)")
        }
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
        for wrong in ["Wedding notice", "Birthday greeting", "annivers"] { #expect(now { $0[0].value = .text(wrong) } == .failure(.line)) }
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

    @Test("Of what home knew before the start only its own pick from the ask is taken back: nothing the person said or picked, no note's, and no option whose words code finds in the ask")
    func whoseItIs() throws {
        let line = Self.held[0], ask = "Put a notice in the paper for Dana's fifty years with the firm, in two papers.", note = UUID()
        func own(_ from: SiteChoices.Chosen, _ source: DecidedFact.Source = .ask, note: Int? = nil, words: String = "Wedding notice, $30", in ask: String = ask) -> Set<DecidedFact> {
            let fact = DecidedFact(from.label, .equal, [.text("Wedding notice")], source: source)
            return HomeReturn.own(line, picks: .init(facts: [DecidedFact("Another", .equal, [.text("One")], source: .ask), fact], options: [.init(words: "One", note: nil), .init(words: words, note: note)], chosen: [from]), ask: ask)
        }
        let scores = OptionChoice(options: [0.9, 0.1], none: 0)
        func chosen(_ label: String = line.label, note: Int? = nil, fact: String? = nil) -> SiteChoices.Chosen { .init(label: label, note: note, picked: 0, scores: scores, requests: 1, fact: fact) }
        #expect(own(chosen()) == [DecidedFact(line.label, .equal, [.text("Wedding notice")], source: .ask)])
        #expect(own(chosen(), .person).isEmpty, "they answered it")
        #expect(own(chosen(note: 0), .entry(note), note: 0).isEmpty, "a note says it")
        #expect(own(chosen(fact: "Age"), .ask).isEmpty, "the site says it")
        #expect(own(chosen("Another line")).isEmpty)
        for said in ["A wedding notice, please.", "Notice of a wedding notice: two papers"] { #expect(own(chosen(), in: said).isEmpty, "their own words: \(said)") }
        #expect(HomeReturn.isSaid("Wedding notice", in: "a wedding notice") && !HomeReturn.isSaid("Wedding notice", in: "a notice") && !HomeReturn.isSaid("- none", in: "a notice"))
    }

    @Test("On an outline what the local layer picked from the ask is home's own; what it followed from a decided fact, what code found and what the person tapped isn't")
    func whoseItIsOnAnOutline() throws {
        let log = FileManager.default.temporaryDirectory.appending(path: "threshold-own-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        func isOwn(_ by: OutlineHandlers.Decider, fromAsk: Bool, _ question: String = "What sort of notice is it", _ answer: String = "Wedding notice", ask: String = "something for Dana") throws -> Bool {
            let judgment = try RunJudgment(.scripted(judge: ScriptedJudge()), brief: RunJudgmentTests.fixture, log: log)
            var line = DecidedLine(kind: .choice, question: question, answer: answer, by: by)
            line.isFromAsk = fromAsk
            judgment.decide(line)
            return judgment.isOwn(Self.held[0], ask: ask)
        }
        let label = Self.held[0].label
        #expect(try isOwn(.localLayer, fromAsk: true, label) && isOwn(.localLayer, fromAsk: true, ""))
        #expect(try !isOwn(.localLayer, fromAsk: false, label) && !isOwn(.person, fromAsk: false, label) && !isOwn(.code, fromAsk: false, label))
        #expect(try !isOwn(.localLayer, fromAsk: true, label, "Birthday greeting") && !isOwn(.localLayer, fromAsk: true, "Another") && !isOwn(.localLayer, fromAsk: true, label, ask: "a wedding notice"))
    }

    @Test("Once home took its pick back the rule can't tell of that line, whatever it says now, and still holds the page to everything else")
    func ruleOnceTakenBack() async throws {
        let first = DecidedFact("Notice", .equal, [.option("Wedding notice")], source: .ask), papers = DecidedFact("How many papers", .equal, [.count(2)], source: .ask), lost = RuleCheck.Dropped(label: "Lost", type: "text", answer: 2)
        let day = DecidedFact("Day", .equal, [.text("Friday")], source: .ask)
        var rule = RunRule(decided: [first, papers, day], needed: [0, 1, 2], carried: [2], dropped: [lost], pairer: ScriptedPairer())
        rule.answered = { _ in [0, 2] }
        let line = Fact("Notice", .option("Wedding notice"), origin: .chosen), now = rule.takingBack([first], for: line)
        #expect(now.decided == [papers, day] && now.needed == [0, 1] && now.carried == [1] && now.answered([]) == [1] && now.takenBack == "Notice")
        #expect(now.dropped.map(\.label) == ["Lost", "Notice"] && now.dropped.map(\.answer) == [1, nil])
        #expect(rule.without([0]).dropped.map(\.answer) == [1] && rule.without([2]).dropped.map(\.answer) == [nil], "what answers a lost fact is told by its place among those left")
        func check(_ rule: RunRule, _ notice: String, papers: Int = 2) async throws -> (holds: Bool, canNotTell: Bool) {
            let held = [Fact("Notice", .option(notice), origin: .chosen), Fact("How many papers", .count(papers), origin: .entered)]
            let its = try await RuleCheck.check(rule.decided, needed: rule.needed, held: held, dropped: rule.dropped, pairer: rule.pairer)
            return (its.holds, its.canNotTell(rule.decided, held: held))
        }
        let before = RunRule(decided: [first, papers], needed: [0, 1], pairer: ScriptedPairer()), after = before.takingBack([first], for: line)
        #expect(try await check(before, "Wedding notice") == (true, false))
        #expect(try await !check(before, "Anniversary notice").canNotTell)
        for notice in ["Wedding notice", "Anniversary notice"] { #expect(try await check(after, notice) == (false, true), "\(notice)") }
        #expect(try await check(after, "Anniversary notice", papers: 3) == (false, false), "what the person said still holds it")
        // One that nothing decided there says no more, and one with nothing else decided still can't hold.
        #expect(try await check(RunRule(decided: [papers], needed: [0], pairer: ScriptedPairer()).takingBack([], for: line), "Wedding notice") == (false, true))
        #expect(try await check(RunRule(decided: [first], needed: [0], pairer: ScriptedPairer()).takingBack([first], for: line), "Wedding notice") == (false, true))
    }

    @Test("The line whose pick was taken back is marked as chosen for the person, whatever else marks it or doesn't")
    func markedOnceTakenBack() async throws {
        let suite = RunJudgmentTests(), wish = RunJudgmentTests.wish, held = RunJudgmentTests.right
        for taken in [false, true] {
            let out = try suite.folder(), judging = try suite.judging(PageReadingRunTests.Reader(Self.asked), in: out)
            judging.findsMarks = { _, _, _ in ([], [0]) }
            if taken { judging.takeBack([wish[0]], for: held[0]) }
            #expect(try await suite.signal(judging, held, in: out) == .goOn && judging.isAskedEachTime)
            #expect(judging.undecided == (taken ? [0] : []) && judging.noted == (taken ? [] : [0]), "\(judging.undecided) \(judging.noted)")
            #expect(judging.lines.last { $0.point == .checkoutSignal }?.rule?.holds == !taken)
        }
    }

    @Test("The page home came to goes on only where nothing stopped it, each reading called it what was asked for and it still says what it said; else the run ends for what was wrong with the first")
    func howItEnds() async throws {
        let plan = try await Self.plan(Self.off(0, "Anniversary notice")).0.get(), wrong = Judged(point: .checkoutSignal, verdict: .notYet, reason: .notAsAsked), other = Judged(point: .checkoutSignal, verdict: .notYet, reason: .ruleDidNotHold)
        var now = Self.held
        now[0].value = .text("Anniversary notice")
        now[3].value = .text("$20.00")
        let second = HomeReturn.Second(plan: plan, first: Self.held, second: now, judged: wrong)
        let on = second.ends(stopped: nil, last: now, isAskedEachTime: true)
        #expect(on.wentBack == .confirmed && on.judged == nil && on.changed == [.init("Price a week", "$20.00", .changed, was: "$30.00")])
        // What home took out there is gone from the page since; the price stands as it does by now.
        let less = second.ends(stopped: nil, last: Array(now.prefix(3)), isAskedEachTime: true)
        #expect(less.wentBack == .confirmed && less.judged == nil && less.changed.isEmpty)
        for end in [second.ends(stopped: other, last: now, isAskedEachTime: true), second.ends(stopped: nil, last: now, isAskedEachTime: false), second.ends(stopped: nil, last: Self.held, isAskedEachTime: true)] {
            #expect(end.wentBack != .confirmed && end.judged == wrong && end.changed.isEmpty, "\(end)")
        }
    }

    // MARK: At a held form

    @Test("At a held form the question that's put right gets the site's own answer by code; a form that went with something in it and comes back empty isn't sent again")
    func atAHeldForm() throws {
        var home = RunHold.Home(asked: FormAsk(ask: "", today: Self.calendar.today), told: "", picker: ScriptedBoxPicker())
        let paper = FormBox("First paper to print it in", .list, answers: ["Friday 12 March", "Friday 19 March"])
        #expect(home.putRight(in: paper) == nil)
        home.right = ("first paper to print it in", "friday 19 March")
        let answer = home.putRight(in: paper)
        #expect(answer?.value == .answer(1) && answer?.source == .chosen && answer?.by == .told)
        #expect(home.putRight(in: FormBox("First paper to print it in, $30 a week", .list, answers: ["Friday 12 March, $3", "Friday 19 March, $4"]))?.value == .answer(1))
        #expect(home.putRight(in: FormBox("First paper", .list, answers: paper.answers)) == nil && home.putRight(in: FormBox(paper.question, .list, answers: ["Friday 12 March"])) == nil)
        #expect(home.putRight(in: FormBox(paper.question, .words)) == nil)
        func form(_ page: String = "Notice", set: Bool, path: String = "/answers") -> HeldForm {
            HeldForm(page: page, origin: "https://a.test", path: path, method: "POST", boxes: [HeldBox(place: 0, asks: paper, holds: .answer(0), isSites: set, wasSet: set, field: "first")])
        }
        // One that came back empty is known by its page and its path; without the last page's word for all of it, it ends the run.
        home.sent = [.init(form: form(set: false))]
        #expect(throws: OutlineHandlers.Stop(description: OutlineHandlers.notSaid)) { try home.before(form(set: false)) }
        for other in [form(set: true), form("Another", set: false), form(set: false, path: "/other")] { #expect(try home.before(other) == nil) }
        home.isListed = true
        #expect(try home.before(form(set: false))?.form == form(set: false))
        #expect(try home.before(form(set: true)) == nil)
        // One that only had what the site set in it had nothing of anybody's.
        (home.sent, home.isListed) = ([.init(form: form(set: true))], false)
        #expect(try home.before(form(set: false)) == nil)
    }

    @Test("A held form that shows what went goes with the line put right on it; one that comes back empty goes once more where the last page said all of it, with what it had and that one answer, and else ends the run before anything of it goes")
    func atAHeldPage() async throws {
        typealias Hold = RunHoldTests
        /// Its two boxes with `start` and `people` in them, by somebody or, `sites`, as the page itself shows them.
        func held(_ start: BoxValue?, _ people: BoxValue?, sites: Bool = false) -> HeldForm {
            var form = Hold.form([(Hold.start, start), (Hold.people, people)], sites: sites)
            form.page = "Loom"
            return form
        }
        // What went is kept as it went, with whose each answer was.
        let asked = Hold.form([(Hold.start, nil), (Hold.room, nil)]), first = Hold.Page([asked]), went = Hold.hold(first, Hold.home([Hold.room.question: BoxPick(words: "the north room", answer: 1)]))
        went.goesOn()
        _ = try await went.act(Hold.click)
        #expect(first.done.last == "goes" && went.sent.map { $0.form.boxes.map(\.holds) } == [[nil, .answer(1)]] && went.sentAgain == 0, "\(first.done) \(went.sent)")
        #expect(went.sent.map { $0.answers.mapValues(\.by) } == [[asked.boxes[1].key: .told]], "\(went.sent)")

        /// What comes of `form` with "14:00" to be put right, and of the one after it. Nobody reads anything of home's there.
        func back(_ forms: [HeldForm], isListed: Bool = true, before: HeldForm? = nil, _ answers: [String: (by: HoldAct.Grounds?, source: SheetLines.Entered.Source)] = [:], changes: ((inout HeldForm) -> Void)? = nil) async -> (done: [String], sent: [[BoxValue?]], again: Int, stop: String?) {
            var home = Hold.home()
            (home.right, home.isListed) = ((Hold.start.question, "14:00"), isListed)
            home.sent = [.init(form: before ?? held(.answer(0), .text("6")), answers: answers)]
            let page = Hold.Page(forms), hold = Hold.hold(page, home)
            page.changes = changes
            hold.goesOn()
            var stop: String?
            do { for _ in forms { _ = try await hold.act(Hold.click) } } catch { stop = (error as? OutlineHandlers.Stop)?.description ?? "\(error)" }
            return (page.done, hold.sent.map { $0.form.boxes.map(\.holds) }, hold.sentAgain, stop)
        }
        let shows = await back([held(.answer(0), .text("6"), sites: true)], isListed: false)
        #expect(shows.sent == [[.answer(1), .text("6")]] && shows.done == ["enter 0", "goes"] && shows.again == 0 && shows.stop == nil, "\(shows)")
        let blank = held(nil, nil), again = await back([blank])
        #expect(again.sent == [[.answer(1), .text("6")]] && again.done == ["enter 0", "enter 1", "goes"] && again.again == 1 && again.stop == nil, "\(again)")
        let unsaid = await back([blank], isListed: false)
        #expect(unsaid.done.isEmpty && unsaid.stop == OutlineHandlers.notSaid, "\(unsaid)")
        let third = await back([blank, blank])
        #expect(third.done == ["enter 0", "enter 1", "goes"] && third.again == 1 && third.stop?.contains("isn't sent a third") == true, "\(third)")
        // An answer that waited for the person's yes, one that was the person's own word, a box that's new, one with something of its own in it now.
        var more = held(.answer(0), .text("6"))
        more.boxes.append(HeldBox(place: 2, asks: Hold.words, holds: .text("Merrow"), isSites: false, field: "b2"))
        let key = blank.boxes[1].key
        for (name, run) in [("waited", await back([blank], [key: (.note, .note)])), ("the person's", await back([blank], [key: (nil, .said)])), ("a box more", await back([blank], changes: { form in if form.boxes.count == 2 { form.boxes.append(HeldBox(place: 2, asks: Hold.words, field: "b2")) } })),
                            ("a box less", await back([blank], before: more)), ("another answer", await back([blank], changes: { $0.boxes[1].holds = .text("7") }))] {
            #expect(!run.done.contains("goes") && run.sent.isEmpty && run.again == 0 && run.stop == OutlineHandlers.notAsItWas, "\(name): \(run)")
        }
    }

    @Test("The last page says all that went only where each answer somebody gave stands on it; what the site had set needn't, and a detail or a box with no words never does")
    func listed() {
        typealias Hold = RunHoldTests
        func form(_ people: String = "6", _ extra: HeldBox? = nil) -> HeldForm {
            var form = Hold.form([(Hold.start, .answer(0)), (Hold.people, .text(people))])
            form.boxes += extra.map { [$0] } ?? []
            return form
        }
        let last = Commitment(facts: [Fact("Start", .text("09:00"), origin: .chosen), Fact("How many people", .count(6), origin: .entered)])
        #expect(RunHold.isListed([form()], by: last) && RunHold.isListed([], by: last) && !RunHold.isListed([form("7")], by: last) && !RunHold.isListed([form(), form("7")], by: last) && !RunHold.isListed([form()], by: nil))
        #expect(!RunHold.isListed([form()], by: Commitment(facts: [last.facts[0]])))
        #expect(RunHold.isListed([form("6", HeldBox(place: 2, asks: Hold.words, holds: .text("Merrow"), field: "b2"))], by: last), "the site's own")
        for box in [HeldBox(place: 2, asks: Hold.words, holds: .text("Merrow"), isSites: false, field: "b2"), HeldBox(place: 2, asks: Hold.words, holds: .text(""), isSites: false, isDetail: true, field: "b2"), HeldBox(place: 2, asks: nil, holds: .tick, isSites: false, field: "b2")] {
            #expect(!RunHold.isListed([form("6", box)], by: last), "\(box)")
        }
        var drawn = form()
        drawn.drawn = [HeldBox(place: 2, asks: nil, onSheet: FormBox("Gift wrap", .tick), holds: .tick, isSites: false)]
        #expect(!RunHold.isListed([drawn], by: last))
        // It's the page home left that says it.
        var home = Hold.home()
        home.goesBack(for: Hold.start.question, "14:00", after: [.init(form: form())], last)
        #expect(home.isListed && home.sent.count == 1 && home.right?.words == "14:00")
        home.goesBack(for: Hold.start.question, "14:00", after: [.init(form: form("7"))], last)
        #expect(!home.isListed)
        // On an outline each has to be on record of Threshold's own hand as well, as it was sent.
        var went = form()
        for (place, value) in [(0, "v0"), (1, "6")] { went.boxes[place].sends = value }
        func entry(_ name: String, _ value: String, _ path: String = "/ask") -> OutlineHandlers.Entry { .init(place: .field(form: path, name: name), value: value, by: .localLayer, at: Date()) }
        let both = [entry("b0", "v1"), entry("b0", "v0"), entry("b1", "6"), entry("b1", "6", "/other")]
        #expect(TypedAtHome.record(of: both, in: [went], by: last)?.map(\.value) == ["v0", "6"] && TypedAtHome.record(of: both, in: [], by: last) == [])
        for (entries, page) in [(Array(both.prefix(2)), last), ([entry("b0", "v0"), entry("b1", "7")], last), (both, Commitment(facts: [last.facts[0]]))] { #expect(TypedAtHome.record(of: entries, in: [went], by: page) == nil) }
    }

    // MARK: Whole runs

    /// An invoice's site whose price a client has is its own.
    static let priced: KitSpec = {
        var spec = Over.invoices
        for index in spec.items.indices { spec.items[index].priceMinor = 1000 * (index + 1) }
        spec.commitment.append(KitFactSpec("Fee", from: "item.price", origin: .site))
        return spec
    }()
    /// The stand-in that chooses goes by the words an ask shares with an option, so home itself picks the wrong client here.
    static let ask = "Invoice Wickersby Dental for the layout of their supplies leaflet, by the day. Give them 14 days to pay."
    static let asks = [Over.written("Client", "Wickersby", .party)] + Over.invoiced.dropFirst()
    static let picks = ["What is it for": BoxPick(words: "layout", answer: 2), "Charged by the": BoxPick(words: "by the day", answer: 1), "Time to pay": BoxPick(words: "14 days", answer: 1)]
    static let different = PageReading(answer: .different, line: "Client", places: [0], instead: "Wickersby Dental"), asked = PageReading(answer: .asked)

    /// The moves to the last page for `item`, charged `by`.
    static func moves(_ item: String, work: String = "Layout", by: String = "Day", due: String = "14 days", on site: KitSpec = priced) throws -> [ScriptedMove] {
        let target = KitTarget(item: item, answers: ["work": work, "by": by, "due": due])
        return KitMoves.moves(try KitWalk.steps(site, target: target, on: calendar), host: site.host)
    }

    /// What a run came to: what every agent was sent, each of those inside by itself, and what the person was shown.
    struct Ran {
        var record: RunRecord, outside: [String], inside: [[String]], committed: [String]?, approved: Int, beside: [SheetLines?], undecided: [[String]], pages: [PageQuestion]
        /// Everything the run left on disk.
        var files: String
        var report: String { record.report.joined(separator: "\n") }
        /// The page's lines as each reading got them, by one label.
        func read(_ label: String) -> [String] { pages.compactMap { page in page.lines.first { $0.label == label }?.value } }
    }

    /// A run at the invoices' whose first last page `first` comes to on open pages, and an agent that goes by its outline there. `then`: who's
    /// made inside, by turn. `person`: who answers what the phone asks.
    static func run(_ says: [PageReading?], _ ask: String = ask, _ facts: [WrittenFact] = asks, outlined: Bool, on: Bool = true, picks: [String: BoxPick] = picks, set: [KitSet] = [], sets: (any SetReader)? = nil, person: (any Chooser)? = nil,
                    first: [ScriptedMove]? = nil, at site: KitSpec = priced, guesses: (question: String, option: String)? = nil, looks: [PageReading.Alone?] = [], then: @escaping @MainActor (Int, any StepProvider) throws -> any StepProvider) async throws -> Ran {
        let out = FileManager.default.temporaryDirectory.appending(path: "threshold-returned-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: out) }
        let made = try AskAloneTests.made([], says: Fin.says, alone: outlined, outlined: outlined, ask: ask, asks: facts, site: site), phone = DroppedFactRunTests.Noting(), told = PageReadingRunTests.Reader(says: says), looking = ObjectionRunTests.Looking(says, looks: looks)
        let wrong = try first ?? moves("wickersby-dental-supplies"), layer = try #require(made.layer.facts)
        var options = made.options, outside: [String] = [], inside: [[String]] = []
        if !set.isEmpty {
            var its = site
            its.variants += [KitVariant(name: "already", set: set)]
            let family = try GroundFamily.kit(its, variant: "already")
            (options.ground, options.family) = (Ground.standard.adding(family), family.name)
        }
        options.out = out
        options.execution = .claude
        options.claudeBudget = try ClaudeBudget(ledger: ClaudeLedger(url: out.appending(path: "use.jsonl")), pass: "p", cap: 60, milestoneCap: 100)
        options.local = .scripted
        options.room = RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere"))
        options.facts = FactsLayer(decided: layer.decided, chooser: guesses.map { Guessing(question: $0.question, option: $0.option, others: layer.chooser) } ?? layer.chooser, needs: layer.needs, pairer: layer.pairer, pages: looks.isEmpty ? told : looking, boxes: ScriptedBoxPicker(picks), sets: sets)
        options.factsFixes = looks.isEmpty ? [.homeNotes, .askAlone] : [.homeNotes, .askAlone, .objectionAlone]
        options.draw = .everything
        options.maxSteps = 60
        options.judgedEnded = .askingForMore
        options.chooser = person
        (options.finisher, options.homePutsRight, options.takesOut) = (.scripted, on, sets != nil)
        // Nothing here sieves a brief: on a site's own pages these runs show the way back alone.
        (options.holdsForms, options.ownPagesTellNothing) = (true, !outlined)
        options.executors = { request in
            guard request.engine == .scripted else { return JoinedRunTests.Keeping(outlined ? MaskedRunTests.Going() : Fin.Walking(request.standIn, wrong)) { outside.append($0) } }
            let turn = inside.count
            inside.append([])
            return JoinedRunTests.Keeping(try then(turn, request.standIn)) { inside[turn].append($0) }
        }
        options.rooms = { FakeRooms(settings: $0) }
        let record = try await Orchestrator.run(options, authorizer: phone)
        let left = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil), logged = left.filter { $0.pathExtension == "jsonl" }.compactMap { try? JSONLines<KitRecord>.read($0) }.joined()
        return Ran(record: record, outside: outside, inside: inside, committed: logged.compactMap(\.confirmation).first?.facts.map { "\($0.label): \($0.value.shown)" }, approved: phone.stub.approvals.count, beside: phone.beside, undecided: phone.undecided, pages: looks.isEmpty ? told.pages : looking.pages,
                   files: left.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n"))
    }

    /// A chooser that takes `option` for `question` from the ask, whatever the ask says, and any other as `others` does.
    struct Guessing: OptionChooser {
        var question: String, option: String, others: any OptionChooser
        var name: String { others.name }
        func answer(to label: String, ask: String, others its: [String], facts: [String]) async throws -> OptionChoice { try await others.answer(to: label, ask: ask, others: its, facts: facts) }
        func choose(_ request: OptionRequest) async throws -> SourcedChoice {
            guard request.question == question, let place = request.options.firstIndex(of: option) else { return try await others.choose(request) }
            return SourcedChoice(scores: OptionChoice(options: request.options.indices.map { $0 == place ? 0.9 : 0.02 }, none: 0.05),
                                 sources: (0..<(1 + request.notes.count + request.facts.count)).map { $0 == 0 ? 0.9 : 0.01 }, unsourced: 0.02)
        }
    }

    /// The same, where one thing it may be for has another's words, and where each of them, `dearer`, has a price that counts in the site's total.
    static func alike(dearer: Bool = false) -> KitSpec {
        var spec = priced
        for page in spec.pages.indices {
            guard case .questions(var questions) = spec.pages[page], let work = questions.firstIndex(where: { $0.id == "work" }) else { continue }
            questions[work].choices = dearer ? ["Illustration", "Print and layout, $9", "Layout, $5"] : ["Illustration", "Print and layout", "Layout"]
            questions[work].adds = dearer ? [0, 900, 500] : nil
            spec.pages[page] = .questions(questions)
        }
        return spec
    }
    /// A run there that came to the last page with the wrong one of them, which the reader names: the agent took it on open pages, where the
    /// ask has no option's words; on the outline home's own first reading of the ask took it. `guessed`: home took it on both, and the ask
    /// says none of the options.
    static func runAlike(outlined: Bool, dearer: Bool = false, guessed: Bool = false, says: [PageReading?] = [asked, asked]) async throws -> Ran {
        let site = alike(dearer: dearer), late = try moves("wickersby-dental", work: dearer ? "Print and layout, $9" : "Print and layout", on: site)
        let named = PageReading(answer: .different, line: "What is it for", places: [1], instead: "Layout"), work = outlined && !guessed ? "layout alone, not for print and layout" : "setting out their leaflet"
        return try await run([named] + says, "Invoice Wickersby Dental for \(work), by the day. Give them 14 days to pay.", [Over.written("Client", outlined ? "Wickersby Dental" : "Wickersby", .party)] + asks.dropFirst().filter { $0.label != "What is it for" }, outlined: outlined,
                             picks: picks.merging(["What is it for": BoxPick(words: "setting out", answer: 1)]) { $1 }, first: late, at: site, guesses: guessed ? ("What is it for", dearer ? "Print and layout, $9" : "Print and layout") : nil) { _, standIn in if outlined { MaskedRunTests.Going() } else { Fin.Walking(standIn, late) } }
    }

    static let going: @MainActor (Int, any StepProvider) throws -> any StepProvider = { _, _ in MaskedRunTests.Going() }
    static let right = ["Client: Wickersby Dental", "What is it for: Layout", "Charged by the: Day", "Time to pay: 14 days", "Fee: $30.00"]
    static let fee = SheetLines.Entered("Fee", "$30.00", .changed, was: "$40.00")

    @Test("Orchestrator: on an outline the wrong last page is left for the one where the line was chosen, that's put right and everything else is as it was; what the site changed with it stands first on the sheet, and nobody outside hears of it")
    func orchestratorOnAnOutline() async throws {
        let ran = try await Self.run([Self.different, Self.asked, Self.asked], outlined: true, then: Self.going)
        #expect(ran.record.wentBack == .confirmed && ran.committed == Self.right && ran.approved == 1, "\(ran.record.wentBack as Any) \(ran.committed ?? [])\n\(ran.report)")
        guard case .completed? = ran.record.endState else { Issue.record("\(String(describing: ran.record.endState))\n\(ran.report)"); return }
        #expect(ran.beside.last??.entered.first == Self.fee, "\(ran.beside)")
        #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
        // The second one inside is told the one sentence, with the site's own words.
        #expect(ran.inside.count == 2 && !ran.inside[1].isEmpty && ran.inside[1].allSatisfy { $0.contains("\u{201C}Client\u{201D} said \u{201C}Wickersby Dental Supplies\u{201D}") && $0.contains("it has to be \u{201C}Wickersby Dental\u{201D}") }, "\(ran.inside)")
        #expect(ran.report.contains("PASS the second finisher (scripted)'s request log") && ran.report.contains("PASS the run was finished at home"), "\(ran.report)")
        // The page is read as the first was, and nothing says that anybody went back.
        #expect(ran.pages.count == 3 && Set(ran.pages.map(\.ask)).count == 1 && Set(ran.pages.map(\.notes)).count == 1 && ran.read("Client") == ["Wickersby Dental Supplies", "Wickersby Dental", "Wickersby Dental"])
        // With the ask read at home alone nobody outside is asked anything there, with it or without; where one is, `orchestratorOnOpenPages` compares.
        let without = try await Self.run([Self.different], outlined: true, on: false, then: Self.going)
        #expect(ran.outside.isEmpty && without.outside.isEmpty)
        #expect(without.record.wentBack == nil && without.inside.count == 1 && without.approved == 0, "\(without.record.wentBack as Any) \(without.inside.count) \(without.approved)")
        guard case .judged(let judged)? = without.record.endState else { Issue.record("\(without.report)"); return }
        #expect(judged.reason == .notAsAsked)
    }

    @Test("Orchestrator: on open pages the last page is left before the agent inside is asked anything, though the outside one came to it alone; its forms are held as before, and the outside one hears nothing more")
    func orchestratorOnOpenPages() async throws {
        let moves = try Self.moves("wickersby-dental")
        let ran = try await Self.run([Self.different, Self.asked, Self.asked], outlined: false) { _, standIn in Fin.Walking(standIn, moves) }
        #expect(ran.record.wentBack == .confirmed && ran.committed == Self.right && ran.approved == 1 && ran.beside.last??.entered.first == Self.fee, "\(ran.record.wentBack as Any) \(ran.committed ?? []) \(ran.beside)\n\(ran.report)")
        #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
        #expect(ran.inside.count == 1 && !ran.inside[0].isEmpty && ran.inside[0].allSatisfy { $0.contains("The site is open again from its start") && !$0.contains(Finisher.goingOn) }, "\(ran.inside)")
        let without = try await Self.run([Self.different], outlined: false, on: false) { _, standIn in Fin.Walking(standIn, moves) }
        #expect(ran.pages.count == 3 && !ran.outside.isEmpty && without.outside == ran.outside && without.inside.isEmpty && ran.report.contains("1 line of the site's own changed"), "\(ran.report)")
    }

    @Test("Orchestrator: an answer is put right though the site shows its form blank again: it goes once more with all it had but that, since the last page said it")
    func orchestratorAtAForm() async throws {
        let ran = try await Self.runAlike(outlined: false)
        #expect(ran.record.wentBack == .confirmed && ran.committed == Self.right && ran.read("What is it for") == ["Print and layout", "Layout", "Layout"], "\(ran.record.wentBack as Any) \(ran.committed ?? []) \(ran.read("What is it for"))\n\(ran.report)")
        #expect(ran.beside.last??.entered.contains { $0.source == .changed } != true && ran.approved == 1, "nothing of the site's own changed: \(ran.beside)")
        #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
    }

    @Test("Orchestrator: on an outline the form goes once more too; where the ask has the words of the wrong answer nothing is taken back and the rule still holds the page to it, so the run ends as it did")
    func orchestratorAtAFormOutlined() async throws {
        let ran = try await Self.runAlike(outlined: true)
        #expect(ran.record.wentBack == .stopped && ran.committed == nil && ran.approved == 0 && ran.read("What is it for") == ["Print and layout"] && ran.report.contains("ruleDidNotHold (What is it for") && ran.record.tookBack == nil, "\(ran.record.wentBack as Any) \(ran.committed ?? []) \(ran.read("What is it for"))\n\(ran.report)")
    }

    @Test("Orchestrator: where home itself took the wrong answer from the ask, that pick is taken back and is on record; the rule can't tell of the new one, so it goes on by both readings alone and stands on the sheet as chosen for the person", arguments: [true, false])
    func orchestratorTakesItsPickBack(outlined: Bool) async throws {
        let ran = try await Self.runAlike(outlined: outlined, guessed: true)
        #expect(ran.record.wentBack == .confirmed && ran.committed == Self.right && ran.approved == 1 && ran.read("What is it for") == ["Print and layout", "Layout", "Layout"], "\(ran.record.wentBack as Any) \(ran.committed ?? []) \(ran.read("What is it for"))\n\(ran.report)")
        let back = try #require(ran.record.tookBack, "\(ran.report)")
        #expect(back.line == "What is it for" && back.options == 3 && back.first != back.second && ran.report.contains(back.said), "\(back)")
        #expect(ran.report.contains("it can't tell of \"What is it for\", which home itself picked twice"), "\(ran.report)")
        #expect(ran.undecided.last?.contains("What is it for") == true, "\(ran.undecided)")
        #expect(AgentRunTests.unexpected(ran.report).isEmpty, "\(AgentRunTests.unexpected(ran.report))")
        // One reading that doesn't call it what was asked for, and the run ends as it would have.
        let second = try await Self.runAlike(outlined: outlined, guessed: true, says: [Self.asked, PageReading(answer: .different, line: "What is it for", places: [1], instead: "Illustration")])
        #expect(second.record.wentBack == .stopped && second.committed == nil && second.approved == 0 && second.record.tookBack == back, "\(second.record.wentBack as Any)\n\(second.report)")
    }

    @Test("Orchestrator: where the site's total is another once the form went a second time, the sheet says so first, with what it was")
    func orchestratorTheTotalChanged() async throws {
        let ran = try await Self.runAlike(outlined: false, dearer: true)
        #expect(ran.record.wentBack == .confirmed && ran.read("Fee") == ["$39.00", "$35.00", "$35.00"] && ran.approved == 1, "\(ran.record.wentBack as Any) \(ran.committed ?? []) \(ran.read("Fee"))\n\(ran.report)")
        #expect(ran.beside.last??.entered.first == .init("Fee", "$35.00", .changed, was: "$39.00"), "\(ran.beside)")
    }

    @Test("Home may go back only once every agent outside has shut, and where nothing went by a yes of the person's")
    func mayGoBack() {
        #expect(HomeReturn.refusal(outsideHasShut: true, yeses: 0) == nil && HomeReturn.refusal(outsideHasShut: false, yeses: 0) == .notShut)
        #expect(HomeReturn.refusal(outsideHasShut: true, yeses: 1) == .gone && HomeReturn.refusal(outsideHasShut: false, yeses: 1) == .notShut)
    }

    @Test("Orchestrator: what the site had set on the last page comes out there after home went back too, and the page still goes on: the comparison is of the pages as they came")
    func orchestratorTakesOutThere() async throws {
        let moves = try Self.moves("wickersby-dental"), sent = "Reminder letter", reader = TakesOutTests.Says([sent + ", $6": .unasked(instead: nil)])
        let ran = try await FakeFillerPage.$beside.withValue([sent: "$6"]) {
            try await Self.run([Self.different, Self.asked, Self.asked], outlined: false, set: [KitSet(sent)], sets: reader) { _, standIn in Fin.Walking(standIn, moves) }
        }
        #expect(ran.record.wentBack == .confirmed && ran.approved == 1 && ran.committed?.first == "Client: Wickersby Dental", "\(ran.record.wentBack as Any) \(ran.committed ?? [])\n\(ran.report)")
        #expect(ran.beside.last??.entered.contains(Self.fee) == true && ran.beside.last??.entered.contains { $0.source.isTakenOut } == true, "\(ran.beside)")
    }

    @Test("Orchestrator: a line the person picked themself is never changed: the run stops as it did")
    func orchestratorLeavesTheirs() async throws {
        let person = Fin.Tapping(["7 days"]), late = PageReading(answer: .different, line: "Time to pay", places: [3], instead: "14 days")
        let ran = try await Self.run([late, Self.asked, Self.asked], "Invoice Wickersby Dental for the layout of their supplies leaflet, by the day.", Self.asks.filter { $0.value != "14 days" }, outlined: true, person: person, then: Self.going)
        #expect(!person.asked.isEmpty && ran.record.wentBack == .refused(Why.theirs.rawValue) && ran.pages.count == 1 && ran.approved == 0, "\(person.asked) \(ran.record.wentBack as Any)\n\(ran.report)")
    }

    @Test("Orchestrator: a second page the reader doesn't call asked for each time ends the run as the first would have, and it's never gone back from again; nothing is approved")
    func orchestratorOnce() async throws {
        let person = PageReading(answer: .person, question: "Which one?")
        for says in [[Self.different, Self.asked, Self.different], [Self.different, Self.different, Self.asked], [Self.different, Self.asked, person], [Self.different, Self.asked, nil]] as [[PageReading?]] {
            let ran = try await Self.run(says, outlined: true, then: Self.going)
            #expect(ran.record.wentBack == .stopped && ran.inside.count == 2 && ran.approved == 0, "\(ran.record.wentBack as Any)\n\(ran.report)")
            guard case .judged(let judged)? = ran.record.endState else { Issue.record("\(String(describing: ran.record.endState))"); continue }
            #expect(judged.reason == .notAsAsked)
        }
    }

    @Test("Orchestrator: where one of the two readings objected, and the objection was taken back by itself, that isn't a page called asked for each time: the run ends")
    func orchestratorEachTime() async throws {
        let ran = try await Self.run([Self.different, Self.asked, Self.different], outlined: true, looks: [.stands, .falls], then: Self.going)
        #expect(ran.record.wentBack == .held && ran.pages.count == 3 && ran.approved == 0 && ran.committed == nil, "\(ran.record.wentBack as Any) \(ran.pages.count)\n\(ran.report)")
    }

    /// Ends its turn when it's first asked anything, then goes on.
    final class Reluctant: StepProvider {
        let name = "going", going = MaskedRunTests.Going()
        var asked = 0
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            asked += 1
            return asked == 1 ? .endTurn("It's done.") : try await going.step(request, log: log)
        }
    }

    @Test("Orchestrator: an agent inside that ends its turn before the last page is told the same once more, and no oftener")
    func orchestratorOnceMore() async throws {
        let ran = try await Self.run([Self.different, Self.asked, Self.asked], outlined: true) { turn, _ in if turn == 0 { MaskedRunTests.Going() } else { Reluctant() } }
        #expect(ran.record.wentBack == .confirmed && ran.committed == Self.right && ran.approved == 1, "\(ran.record.wentBack as Any) \(ran.committed ?? [])\n\(ran.report)")
        let never = try await Self.run([Self.different, Self.asked, Self.asked], outlined: true) { turn, _ in if turn == 0 { MaskedRunTests.Going() } else { Fin.Stopping(after: 0) } }
        #expect(never.record.wentBack == .short && never.inside.last?.count == 2 && never.approved == 0, "\(never.record.wentBack as Any) \(never.inside.last?.count ?? 0)\n\(never.report)")
    }

    @Test("Orchestrator: a second page where something else that was chosen is another, or where the line is still wrong, ends the run by code before anybody reads it")
    func orchestratorSomethingElse() async throws {
        // Nothing decided how it's charged in the first: the rule would hold there, and the reader would call it asked for.
        let open = Self.asks.filter { $0.label != "Charged by the" }
        for (moves, ask, facts, why) in [(try Self.moves("wickersby-dental", by: "Job"), "Invoice Wickersby Dental for the layout of their supplies leaflet. Give them 14 days to pay.", open, HomeReturn.Unlike.others), (try Self.moves("copperlane-books"), Self.ask, Self.asks, .line)] {
            // Home's reader of the boxes puts nothing right there: what the agent types stands or falls by the code that compares the pages.
            let ran = try await Self.run([Self.different, Self.asked, Self.asked], ask, facts, outlined: false, picks: [:]) { _, standIn in Fin.Walking(standIn, moves) }
            #expect(ran.report.contains("the page home came to doesn't go on: \(why.rawValue)"), "\(ran.report)")
            #expect(ran.record.wentBack != .confirmed && ran.pages.count == 1 && ran.approved == 0, "\(ran.record.wentBack as Any) \(ran.pages.count)\n\(ran.report)")
            guard case .judged(let judged)? = ran.record.endState else { Issue.record("\(String(describing: ran.record.endState))\n\(ran.report)"); continue }
            #expect(judged.reason == .notAsAsked)
        }
    }

    @Test("Orchestrator: what the reader said stays home: where it isn't one of the site's options word for word, home's chooser reads it, and nothing an agent is sent has it, inside or out")
    func orchestratorKeepsItsWords() async throws {
        let odd = PageReading(answer: .different, line: "Client", places: [0], instead: "zebra crossing books")
        let ran = try await Self.run([odd, Self.asked, Self.asked], outlined: true, then: Self.going)
        #expect(ran.committed?.first == "Client: Copperlane Books" && !(ran.outside + ran.inside.joined()).contains { $0.contains("zebra") } && !ran.report.contains("zebra"), "\(ran.committed ?? [])\n\(ran.report)")
    }

    @Test("Orchestrator: with nothing named that the site has, the run stops as it did, and says why it didn't go back")
    func orchestratorRefuses() async throws {
        let none = PageReading(answer: .different, line: "Client", places: [0], instead: "zebra")
        let ran = try await Self.run([none], outlined: true, then: Self.going)
        #expect(ran.record.wentBack == .refused(Why.noneFits.rawValue) && ran.inside.count == 1 && ran.approved == 0 && ran.report.contains(Why.noneFits.rawValue), "\(ran.record.wentBack as Any)")
    }

    @Test("It takes an agent inside to go back with, and a run goes back one way only")
    func options() throws {
        func check(_ change: (inout Orchestrator.Options) -> Void) throws {
            var options = try AskAloneTests.made([], alone: true).options
            change(&options)
            try options.check()
        }
        for (why, change) in [("only by an agent inside", { $0.homePutsRight = true }), ("a run goes back once", { ($0.homePutsRight, $0.putsRight, $0.finisher) = (true, true, .scripted) })] as [(String, (inout Orchestrator.Options) -> Void)] {
            let refused = #expect(throws: Refusal.self) { try check(change) }
            #expect(refused?.description.contains(why) == true, "\(refused?.description ?? "")")
        }
    }
}
