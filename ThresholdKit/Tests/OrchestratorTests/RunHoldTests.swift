import CleanRoom
import Envelope
import Fields
import Foundation
import Handoff
import Household
import Link
import Local
import Loop
import MockKit
@testable import Orchestrator
import Outlined
import Providers
import Testing

/// Stepping in (milestone 9; the planner, 2026-12-25): every form the agent is about to send is held, looked at at home and
/// let go. That it's looked at is code's alone, and so is what may go in.
@Suite("A run's held forms", .serialized)
@MainActor
struct RunHoldTests {
    nonisolated static let today = Date(timeIntervalSince1970: 1_798_156_800)
    nonisolated static let ask = "Ask the weaving studio for a loom for 6 people, in the north room, on 4 January. I don't mind when."
    nonisolated static let told = "Ask the weaving studio for a loom in the north room, on 4 January."
    nonisolated static let note = "My loom is the Harrisville one."

    nonisolated static let people = FormBox("How many people", .number, isRequired: true)
    nonisolated static let room = FormBox("Which room", .list, answers: ["South room", "North room"])
    nonisolated static let start = FormBox("Start", .list, answers: ["09:00", "14:00"], isRequired: true)
    nonisolated static let words = FormBox("Anything else", .words)
    nonisolated static let loom = FormBox("Your loom", .words, isRequired: true)

    /// A page whose forms a test sets.
    final class Page: FormHold {
        var forms: [HeldForm]
        /// What each box was as the site sent it.
        var sent: [Int: BoxValue] = [:]
        var refused: Set<Int> = []
        var stays = false, unheld = 0
        /// A box put back takes the page elsewhere.
        var leaves = false
        /// What the page itself does to its form once something's been entered, and once a box is put back.
        var changes: ((inout HeldForm) -> Void)?, hides: ((inout HeldForm) -> Void)?
        private(set) var done: [String] = []
        private var isHeld = false

        init(_ forms: [HeldForm]) { self.forms = forms }
        func press() { isHeld = !forms.isEmpty }
        func ready() async throws {}
        func held(within patience: Duration) async throws -> HeldForm? { try await again() }
        func again() async throws -> HeldForm? {
            guard isHeld, var form = forms.first else { return nil }
            for place in form.boxes.indices {
                form.boxes[place].sends = switch form.boxes[place].holds {
                case .text(let text)?: text
                case .answer(let at)?: "v\(at)"
                case .tick?: "on"
                case nil: nil
                }
                if sent[place] != nil { form.boxes[place].wasSet = true }
            }
            return form
        }
        func enter(_ value: BoxValue, in box: HeldBox) async throws -> Bool {
            done.append("enter \(box.place)")
            guard !refused.contains(box.place) else { return false }
            forms[0].boxes[box.place].holds = value
            forms[0].boxes[box.place].isSites = false
            changes?(&forms[0])
            return true
        }
        func takeOut(_ box: HeldBox, for answer: Int?) async throws -> Bool {
            done.append("take out \(box.place)" + (answer.map { " for \($0)" } ?? ""))
            sent[box.place] = box.holds
            guard !refused.contains(box.place) else { return false }
            forms[0].boxes[box.place].holds = answer.map(BoxValue.answer)
            forms[0].boxes[box.place].isSites = false
            changes?(&forms[0])
            return true
        }
        func putBack(_ box: HeldBox) async throws {
            done.append("put back \(box.place)")
            forms[0].boxes[box.place].holds = sent[box.place]
            forms[0].boxes[box.place].isSites = true
            hides?(&forms[0])
            if leaves { isHeld = false }
        }
        func letGo() async throws -> Bool {
            let goes = isHeld && !stays
            done.append(goes ? "goes" : "stays")
            isHeld = false
            if goes { forms.removeFirst() }
            return goes
        }
        func tabStays(back: Bool) async throws -> Bool { !back }
        func asksSomething() async throws -> Bool { !forms.isEmpty }
        func stop() async throws { done.append("stops") }
        func close() {}
        /// The page at each look at it, the last of them for good.
        var nows: [Result<PageNow, any Error>] = []
        func now() async throws -> PageNow? { try (nows.count > 1 ? nows.removeFirst() : nows.first)?.get() }
    }

    /// A screen on which every click presses the form's button.
    final class Pressing: Screen {
        let width = 1280, height = 800
        let page: Page
        private(set) var acts = 0
        init(_ page: Page) { self.page = page }
        func screenshot() async throws -> Door.Image { Door.Image(width: width, height: height, png: Data()) }
        func act(_ action: Door.Action) async throws -> Door.ActResult {
            acts += 1
            if case .click = action { page.press() }
            return Door.ActResult(milliseconds: 1)
        }
    }

    /// Keeps the boxes it was asked about.
    final class Asked: BoxPicker, @unchecked Sendable {
        let name = "asked"
        let told: ScriptedBoxPicker
        var boxes: [[FormBox]] = [], asks: [FormAsk] = []
        var fails = false
        /// Which of its readings fail, counted from 0.
        var failsAt: Set<Int> = []
        init(_ told: [String: BoxPick]) { self.told = ScriptedBoxPicker(told) }
        func picks(for boxes: [FormBox], _ asked: FormAsk) async throws -> [BoxPick?] {
            self.boxes.append(boxes)
            asks.append(asked)
            if fails || failsAt.contains(asks.count - 1) { throw ToolCallError("no answer") }
            return try await told.picks(for: boxes, asked)
        }
    }

    /// Somebody at their iPhone, with their answers in turn; none left: they stop.
    final class Person: BoxAsker {
        var canAsk = true
        var replies: [LinkDesk.BoxReply]
        /// What happens on the page while they're asked.
        var meanwhile: (() -> Void)?
        private(set) var asked: [[LinkWire.BoxAsk.Box]] = [], sites: [String] = []
        init(_ replies: [Int]?...) { self.replies = replies.map { LinkDesk.BoxReply(answers: $0) } }
        func answers(to boxes: [LinkWire.BoxAsk.Box], of site: String) async throws -> LinkDesk.BoxReply {
            asked.append(boxes)
            sites.append(site)
            meanwhile?()
            return replies.isEmpty ? LinkDesk.BoxReply(answers: nil) : replies.removeFirst()
        }
    }

    static func home(_ picks: [String: BoxPick] = [:], told: String = told) -> RunHold.Home {
        RunHold.Home(asked: FormAsk(site: "Loom hall", ask: ask, notes: [note], entries: [FormAsk.Entry("name", whose: "Home")], today: today), errands: [0], told: told, picker: ScriptedBoxPicker(picks))
    }

    static func hold(_ page: Page, _ home: RunHold.Home, log: URL? = nil) -> RunHold {
        RunHold(Pressing(page), page: page, origin: "http://loom.threshold.test", home: home, log: log, patience: .zero)
    }

    static func form(_ boxes: [(FormBox?, BoxValue?)], sites: Bool = false) -> HeldForm {
        HeldForm(origin: "http://loom.threshold.test", path: "/ask", method: "POST", boxes: boxes.enumerated().map { HeldBox(place: $0, asks: $1.0, holds: $1.1, isSites: $1.1 == nil || sites, field: "b\($0)") })
    }

    static func check() -> RoomCheck { RoomCheck(out: FileManager.default.temporaryDirectory, tag: "test", host: "loom.threshold.test") }

    static let click = Door.Action.click(x: 200, y: 300, button: .left, count: 1)

    // MARK: What a box holds, told to the one inside (the planner, 2026-12-27, after the 50)

    @Test("The one inside is told what the box it typed in holds once the last key is there, or its time is up; the next step says nothing of it, one outside never hears it, and a page that can't be read costs no more than that word, but a run that's stopped stops")
    func holdsWhatWasTyped() async throws {
        struct Away: Error {}
        func made(_ nows: [Result<PageNow, any Error>], tells: Bool = true, patience: Duration = .seconds(20)) -> (Page, RunHold) {
            let page = Page([Self.form([(Self.loom, nil)])])
            page.nows = nows
            return (page, RunHold(Pressing(page), page: page, origin: "http://loom.threshold.test", home: Self.home(), tellsBoxes: tells, patience: patience))
        }
        func now(_ holds: String?) -> Result<PageNow, any Error> { .success(PageNow(state: "one", holds: holds)) }
        let words = Door.Action.type(text: "Harrisville"), (page, hold) = made([now("My Harr"), now("My Harrisville")])
        try await hold.act(words)
        #expect(hold.told == nil && page.nows.count == 2, "one outside: nobody looks")
        hold.goesOn()
        try await hold.act(words)
        #expect(hold.told == RunHold.says("My Harrisville"))
        #expect(try await hold.state() == "one")
        try await hold.act(.wait(milliseconds: 0))
        #expect(hold.told == nil)
        for (nows, patience, told) in [([now("Harr")], .zero, RunHold.says("Harr")), ([now("")], .zero, RunHold.says("")), ([now(nil)], .zero, nil), ([.failure(Away())], .zero, nil), ([], .zero, nil)] as [([Result<PageNow, any Error>], Duration, String?)] {
            let (_, hold) = made(nows, patience: patience)
            hold.goesOn()
            try await hold.act(words)
            #expect(hold.told == told)
        }
        let (_, away) = made([.failure(Away())]), (_, stopped) = made([.failure(CancellationError())]), (_, off) = made([now("Harrisville")], tells: false)
        for hold in [away, stopped, off] { hold.goesOn() }
        #expect(try await away.state() == nil)
        await #expect(throws: CancellationError.self) { try await stopped.act(words) }
        await #expect(throws: CancellationError.self) { try await stopped.state() }
        try await off.act(words)
        #expect(off.told == nil)
    }

    // MARK: What becomes of a box

    @Test("A box: what the person's words say goes in where the agent was told them. Where it wasn't, the ask's words and a note of the errand's go in only if the page is kept from it afterwards, and another note, or what's kept back on purpose, waits either way")
    func picked() {
        func act(_ holds: BoxValue?, by grounds: HoldAct.Grounds, handsBack: Bool = false, holdsTold: Bool = false) -> HoldAct {
            HoldAct.of(HeldBox(place: 0, asks: Self.people, holds: holds, isSites: holds == nil), pick: (.text("6"), grounds), isTold: holdsTold, isWhen: false, handsBack: handsBack)
        }
        for grounds in HoldAct.Grounds.allCases {
            for handsBack in [false, true] {
                let waits = [.note, .askFirst, .keptBack].contains(grounds), goesIn = grounds == .told || (handsBack && !waits)
                #expect(act(nil, by: grounds, handsBack: handsBack) == (goesIn ? .enter(.text("6")) : .leave(waits ? .waits : .keptHome)), "\(grounds) \(handsBack)")
                #expect(act(.text("4"), by: grounds, handsBack: handsBack) == (goesIn ? .enter(.text("6")) : .putBack), "a guess comes out whether or not what answers it may go in")
                for same in ["6", "6.0"] {
                    #expect(act(.text(same), by: grounds, handsBack: handsBack) == (waits ? .putBack : .leave(.right)), "a right guess of what waits tells no more than a wrong one")
                    #expect(act(.text(same), by: grounds, handsBack: handsBack, holdsTold: true) == .leave(.right))
                }
            }
        }
        for (one, other, isSame) in [("6", "6.0", true), ("0412", "412", false), ("2 Elm Road", "2 Oak Road", false), ("38 an hour", "38", false), ("Elm  road", "elm road", true)] {
            #expect(HoldAct.isSame(.text(one), .text(other)) == isSame, "\(one) and \(other)")
        }
        #expect(act(.text("4"), by: .told, holdsTold: true) == .enter(.text("6")), "the ask is read whole; the brief may have lost what made it 6")
    }

    @Test("A box nobody's words answer: a guess comes out, and what the agent was told, the site's own preset, an empty one and one of the site's times stay")
    func unpicked() {
        func act(_ holds: BoxValue?, isSites: Bool = false, isTold: Bool = false, isWhen: Bool = false) -> HoldAct {
            HoldAct.of(HeldBox(place: 0, asks: Self.start, holds: holds, isSites: isSites), pick: nil, isTold: isTold, isWhen: isWhen, handsBack: true)
        }
        #expect(act(.answer(1)) == .putBack && act(.answer(1), isTold: true) == .leave(.told) && act(.answer(1), isSites: true) == .leave(.sites))
        #expect(act(nil, isSites: true) == .leave(.empty) && act(.answer(1), isWhen: true) == .leave(.chosen))
    }

    @Test("A box the page doesn't show is never touched, a detail is never filled and comes out where the agent typed one, and what one wrote in a kind nothing here reads comes out once one inside goes on")
    func closed() {
        for (holds, isSites) in [(nil, true), (.text("4"), false)] as [(BoxValue?, Bool)] {
            let hidden = HeldBox(place: 0, asks: Self.people, holds: holds, isSites: isSites, isShown: false)
            #expect(HoldAct.of(hidden, pick: (.text("6"), .told), isTold: false, isWhen: false, handsBack: true) == .leave(.hidden))
            let detail = HeldBox(place: 0, asks: Self.words, holds: holds, isSites: isSites, isDetail: true), needed = HeldBox(place: 0, asks: Self.loom, holds: holds, isSites: isSites, isDetail: true)
            #expect(HoldAct.of(needed, pick: nil, isTold: false, isWhen: false, handsBack: true) == (holds == nil ? .leave(.release) : .putBack), "what the site won't do without is a field to release")
            #expect(HoldAct.of(detail, pick: (.text("6"), .told), isTold: true, isWhen: false, handsBack: true) == (holds == nil ? .leave(.detail) : .putBack))
            let other = HeldBox(place: 0, asks: nil, holds: holds, isSites: isSites)
            #expect(HoldAct.of(other, pick: nil, isTold: false, isWhen: false, handsBack: true) == (holds == nil ? .leave(.other) : .putBack))
            #expect(HoldAct.of(other, pick: nil, isTold: false, isWhen: false, handsBack: false) == .leave(.other))
        }
    }

    // MARK: A held form

    @Test("A form: the brief's own answer goes in, one the ask alone has stays at home, a guess comes out, and one of the site's times stays; then the form goes, and the agent is told the same")
    func looked() async throws {
        let page = Page([Self.form([(Self.people, .text("2")), (Self.room, nil), (Self.start, .answer(1)), (Self.words, .text("Two of us have done it before"))])])
        let hold = Self.hold(page, Self.home([Self.people.question: BoxPick(words: "6 people"), Self.room.question: BoxPick(words: "in the north room", answer: 1)]))
        try await hold.act(Self.click)
        #expect(page.done == ["put back 0", "enter 1", "put back 3", "goes"], "\(page.done)")
        #expect(hold.told == RunHold.afterEach)
        #expect(hold.lines.map { $0.boxes.map(\.act) } == [["taken out", "entered", "chosen for them", "taken out"]], "\(hold.lines)")
    }

    @Test("Where an agent inside goes on, what the outside one wasn't told goes in, and its gate is shut first, once")
    func handsBack() async throws {
        let page = Page([Self.form([(Self.people, .text("2")), (Self.loom, nil)])])
        var home = Self.home([Self.people.question: BoxPick(words: "6 people"), Self.loom.question: BoxPick(words: "the Harrisville one", note: 0)]), before: [[String]] = []
        home.handsBack = { before.append(page.done) }
        let hold = Self.hold(page, home)
        try await hold.act(Self.click)
        #expect(page.done == ["enter 0", "enter 1", "goes"] && before == [[]] && hold.isShut, "\(page.done) \(before)")
        #expect(hold.lines.map { $0.boxes.map(\.by) } == [["the ask", "a note of the errand's"]])
    }

    /// What an agent outside hears of a form it sends twice, which the site gives back once: every request it gets after its
    /// first press, while its gate is open, with all it's told and sees. `ended`: what the hold ended the run with, after which nothing comes.
    static func hears(_ typed: BoxValue?, _ pick: BoxPick?, box: FormBox = people, told: String = told, gate: Bool = true, prepare: (inout HeldForm) -> Void = { _ in }) async throws -> (heard: [String], done: [String], shutAt: Int?, ended: String?) {
        var form = Self.form([(box, typed)])
        prepare(&form)
        let page = Page([form, form])
        var home = Self.home(pick.map { [box.question: $0] } ?? [:], told: told), shutAt: Int?, isOpen = true, heard: [String] = []
        if gate { home.handsBack = { shutAt = page.done.count; isOpen = false } }
        let hold = Self.hold(page, home)
        for _ in 0..<2 {
            do { try await hold.act(Self.click) } catch { return (heard, page.done, shutAt, "\(error)") }
            guard isOpen else { break }
            heard.append("\(hold.told ?? "nothing"); \(page.forms.first.map { "\($0.boxes.map(\.holds))" } ?? "no form")")
        }
        return (heard, page.done, shutAt, nil)
    }

    @Test("What an agent could learn by guessing: whatever home enters, takes out or finds right, the outside agent hears nothing after it, and its gate is shut before the form goes")
    func guessing() async throws {
        let six = BoxPick(words: "6 people"), wrong = BoxValue.text("2"), right = BoxValue.text("6")
        // Not told: a wrong guess, a right one, none, and one nobody's words answer. The outside agent hears the same of each: nothing.
        let mine = BoxPick(words: "the Harrisville one", note: 0)
        for (what, typed, pick, box) in [("wrong", wrong, six, Self.people), ("right", right, six, Self.people), ("none", nil, six, Self.people), ("made up", wrong, nil, Self.people),
                                         ("a note's, wrong", .text("the blue one"), mine, Self.loom), ("a note's, right", .text("the Harrisville one"), mine, Self.loom)] as [(String, BoxValue?, BoxPick?, FormBox)] {
            let run = try await Self.hears(typed, pick, box: box)
            #expect(run.heard.isEmpty && run.shutAt == 0 && run.done.last == "goes" && run.ended == nil, "\(what): \(run)")
        }
        // The site's own preset, where it's what the person said: going on would tell as much.
        let preset = try await Self.hears(right, six) { $0.boxes[0].isSites = true }
        #expect(preset.heard.isEmpty && preset.shutAt == 0, "\(preset)")
        // A made-up detail comes out, and that's a change like any other.
        let detail = try await Self.hears(wrong, nil) { $0.boxes[0].isDetail = true }
        #expect(detail.heard.isEmpty && detail.shutAt == 0 && detail.done == ["put back 0", "goes"], "\(detail)")
        // One the site can do without counts like one it needs, left empty too, and so do its own preset nobody spoke of, a box to tick, one of
        // several lines and one of a kind nothing here reads.
        for (box, typed) in [(Self.words, .text("made up")), (Self.room, nil), (FormBox("Send me news", .tick), nil), (FormBox("Send me news", .tick), .tick)] as [(FormBox, BoxValue?)] {
            let run = try await Self.hears(typed, nil, box: box) { $0.boxes[0].isSites = typed == nil }
            #expect(run.heard.isEmpty && run.shutAt == 0 && run.ended == nil, "\(box.question): \(run)")
        }
        let own = try await Self.hears(.answer(0), nil, box: Self.room) { $0.boxes[0].isSites = true }
        #expect(own.heard.isEmpty && own.shutAt == 0 && own.done == ["goes"], "\(own)")
        for prepare in [{ $0.boxes[0].isLines = true }, { $0.boxes[0].asks = nil }] as [(inout HeldForm) -> Void] {
            let run = try await Self.hears(nil, six, told: "Hire a loom for 6 people.", prepare: prepare)
            #expect(run.heard.isEmpty && run.shutAt == 0 && run.done == ["goes"], "\(run)")
        }
        // The controls: a form that asks no more than it was told, whether it filled that in or not, one that asks nothing, words
        // the site can do without left empty, which nobody enters whatever they know, a detail left for the person's approval and a box the page doesn't show leave it at work; and with no gate the two guesses differ, a right one goes on where a
        // wrong one ends the run.
        for typed in [right, nil] {
            let run = try await Self.hears(typed, six, told: "Hire a loom for 6 people.")
            #expect(run.heard.count == 2 && run.shutAt == nil && run.done == (typed == nil ? ["enter 0", "goes", "enter 0", "goes"] : ["goes", "goes"]) && run.ended == nil, "\(run)")
        }
        for prepare in [{ $0.boxes = [] }, { $0.boxes[0].asks = Self.words }, { $0.boxes[0].isDetail = true }, { $0.boxes[0].isShown = false }] as [(inout HeldForm) -> Void] {
            let run = try await Self.hears(nil, six, prepare: prepare)
            #expect(run.heard.count == 2 && run.shutAt == nil && run.ended == nil, "\(run)")
        }
        let one = try await Self.hears(wrong, six, gate: false), other = try await Self.hears(right, six, gate: false)
        #expect(one.heard.count == 1 && one.ended?.contains("wasn't told") == true && other.heard.count == 2 && other.ended == nil && one.done != other.done, "\(one) \(other)")
    }

    @Test("When the outside agent's part ends is settled by what it was told and nothing else: whether home has the answer, has none, keeps it back or can't be read, the gate shuts at the same form, before home is read")
    func whateverHomeHas() async throws {
        let shown = Self.form([(Self.loom, .text("the blue one"))]), pick = BoxPick(words: "the Harrisville one", note: 0)
        func run(_ prepare: (inout RunHold.Home, Asked) -> Void = { _, _ in }) async throws -> (order: [String], line: RunHold.Line?, asks: [FormAsk]) {
            let page = Page([shown]), picker = Asked([Self.loom.question: pick])
            var home = Self.home(), order: [String] = []
            home.picker = picker
            home.handsBack = { order.append("shut after \(picker.asks.count) readings, \(page.done.count) acts") }
            prepare(&home, picker)
            let hold = Self.hold(page, home)
            try await hold.act(Self.click)
            return (order + page.done, hold.lines.first, picker.asks)
        }
        let has = try await run(), lacks = try await run { $0.asked.notes = []; $0.errands = []; _ = $1 }, asks = try await run { $0.askFirst = [0]; $0.errands = []; _ = $1 }
        let kept = try await run { $0.barred = ["Harrisville"]; _ = $1 }, fails = try await run { _, picker in picker.failsAt = [1] }
        for (what, one) in [("has", has), ("lacks", lacks), ("asks first", asks), ("keeps back", kept), ("can't be read", fails)] {
            #expect(one.order.first == "shut after 1 readings, 0 acts" && one.line?.ended == .open && one.line?.boxes.map(\.open) == [true], "\(what): \(one.order) \(String(describing: one.line))")
        }
        #expect(has.order.dropFirst() == ["enter 0", "goes"], "\(has.order)")
        // A guess comes out first, whatever home has.
        for one in [lacks, asks, kept, fails] { #expect(one.order.dropFirst() == ["put back 0", "goes"], "\(one.order)") }
        #expect(kept.line?.boxes.map(\.by) == ["kept back on purpose"] && asks.line?.boxes.map(\.by) == ["an ask-first note"], "\(String(describing: kept.line))")
        // Where what it was told can't be read against the form, nobody can say that it settles it.
        let unread = try await run { _, picker in picker.failsAt = [0] }
        #expect(unread.order == ["shut after 1 readings, 0 acts", "enter 0", "goes"] && unread.line?.ended == .unread, "\(unread.order)")
        // Up to then nothing of home's is read: neither the ask as the person wrote it, nor a note, nor whose details there are.
        let first = try #require(has.asks.first), then = try #require(has.asks.last)
        #expect(first.ask == Self.told && first.notes.isEmpty && Set(first.entries.map(\.name)) == Set(AutofillField.allCases.map(RunHold.name)) && first.entries.allSatisfy { $0.whose.isEmpty })
        #expect(has.asks.count == 2 && then.ask == Self.ask && then.notes == [Self.note] && then.entries.map(\.whose) == ["Home"])
    }

    @Test("What the agent was told and the page won't take ends its part too, before the person is asked, and nothing the one inside writes afterwards stands by its own word")
    func untaken() async throws {
        let person = Person([5]), page = Page([Self.form([(Self.people, nil)]), Self.form([(Self.people, .text("6")), (Self.words, .text("with the choir"))]), Self.form([(Self.room, .answer(1))])])
        var home = Self.asking(person, [Self.people.question: BoxPick(words: "6 people")], told: "Hire a loom for 6 people."), order: [String] = []
        home.handsBack = { order.append("shut, \(person.asked.count) asked") }
        page.refused = [0]
        person.meanwhile = { page.refused = [] }
        let hold = Self.hold(page, home)
        try await hold.act(Self.click)
        #expect(order == ["shut, 0 asked"] && person.asked.count == 1 && hold.lines.last?.ended == .untaken && page.done.last == "goes", "\(order) \(page.done)")
        // From here on home's reader has the last word on what stands in a form.
        hold.goesOn()
        for _ in 0..<2 { try await hold.act(Self.click) }
        #expect(hold.lines.suffix(2).map { $0.boxes.map(\.act) } == [["right", "taken out"], ["taken out"]], "\(hold.lines)")
        #expect(hold.lines.suffix(2).allSatisfy { $0.ended == nil && $0.went } && order.count == 1, "one that goes on ends nobody's part: \(page.done)")
    }

    /// What becomes of `value`, written in `box` by the agent inside, where home's reader gives `pick` for it.
    static func inside(_ value: BoxValue, in box: FormBox, _ pick: BoxPick? = nil, goesOn: Bool = true, prepare: (inout HeldForm) -> Void = { _ in }) async throws -> (done: [String], act: String?) {
        var form = Self.form([(box, value)])
        prepare(&form)
        let page = Page([form])
        var home = Self.home(pick.map { [box.question: $0] } ?? [:])
        if goesOn { home.handsBack = {} }
        let hold = Self.hold(page, home)
        if goesOn { hold.goesOn() }
        try await hold.act(Self.click)
        return (page.done, hold.lines.last?.boxes.first?.act)
    }

    @Test("What the agent inside writes in a box is a guess, though the ask says it word for word and a note too: it stays where home's reader gives that box the same, gives way to what the reader gives, or comes out")
    func insideGuesses() async throws {
        let aside = "I don't mind when", out = ["put back 0", "goes"], put = ["enter 0", "goes"]
        #expect(Self.ask.contains(aside) && !Self.told.contains(aside))
        // Words the site can do without, on one line or several: nothing goes in an empty one, and what's written there is looked at.
        for lines in [false, true] {
            func wrote(_ words: String, _ pick: BoxPick?, _ goesOn: Bool = true) async throws -> [String] { try await Self.inside(.text(words), in: Self.words, pick, goesOn: goesOn) { $0.boxes[0].isLines = lines }.done }
            #expect(try await wrote(aside, nil) == out)
            #expect(try await wrote(aside, BoxPick(words: aside)) == ["goes"])
            #expect(try await wrote("whenever", BoxPick(words: aside)) == put)
            // What the outside agent was told says nothing for one that knows more.
            #expect(try await wrote("in the north room", nil) == out)
            #expect(try await wrote("in the north room", nil, false) == ["goes"], "the control: the outside agent's own")
            // A note never goes in there, whoever wrote it.
            #expect(try await wrote(Self.note, BoxPick(words: Self.note, note: 0)) == out)
        }
        // An empty one takes nothing, though the reader gives it the ask's own words; nor does one of several lines whose words went in once
        // and that comes back empty.
        for (lines, held, done) in [(false, [nil], ["goes"]), (true, [nil], ["goes"]), (true, [.text("whenever"), nil], ["enter 0", "goes", "goes"])] as [(Bool, [BoxValue?], [String])] {
            let page = Page(held.map { value in
                var form = Self.form([(Self.words, value)])
                form.boxes[0].isLines = lines
                return form
            })
            var home = Self.home([Self.words.question: BoxPick(words: aside)])
            home.handsBack = {}
            let hold = Self.hold(page, home)
            hold.goesOn()
            for _ in held { try await hold.act(Self.click) }
            #expect(page.done == done, "\(page.done)")
        }
        // Where the site needs it, a note of the errand's may.
        #expect(try await Self.inside(.text("the Harrisville one"), in: Self.loom, BoxPick(words: "the Harrisville one", note: 0)).done == ["goes"])
        #expect(try await Self.inside(.text(aside), in: Self.loom, BoxPick(words: "the Harrisville one", note: 0)).done == put)
        // Of the site's own answers, one of its times stays and is marked; another stands only as home has it.
        #expect(try await Self.inside(.answer(1), in: Self.start) == (["goes"], "chosen for them"))
        #expect(try await Self.inside(.answer(0), in: Self.room, BoxPick(words: "in the north room", answer: 1)).done == put)
        #expect(try await Self.inside(.answer(0), in: Self.room).done == out)
        // A detail, and a box of a kind nobody reads.
        #expect(try await Self.inside(.text(""), in: Self.loom) { $0.boxes[0].isDetail = true }.done == out)
        #expect(try await Self.inside(.text(""), in: Self.words) { $0.boxes[0].asks = nil }.done == out)
        // The site's own stays, and so does what the page doesn't show: that may be the page's.
        #expect(try await Self.inside(.text(aside), in: Self.words) { $0.boxes[0].isSites = true }.done == ["goes"])
        #expect(try await Self.inside(.text(aside), in: Self.words) { $0.boxes[0].isShown = false }.done == ["goes"])
    }

    @Test("A search, a sign-in or another site's form that the agent inside sends is filled in by nobody, and keeps of what it wrote what home's reader gives the box or the outside agent was told already")
    func insidePasses() async throws {
        let aside = "I don't mind when", search = FormBox("Search", .words)
        for prepare in [{ $0.isSearch = true }, { $0.asksForAPassword = true }, { $0.sentTo = "http://other.threshold.test" }] as [(inout HeldForm) -> Void] {
            #expect(try await Self.inside(.text(aside), in: search, prepare: prepare) == (["put back 0", "goes"], "taken out"))
            #expect(try await Self.inside(.text("whenever"), in: search, BoxPick(words: aside), prepare: prepare).done == ["put back 0", "goes"], "nothing goes in")
            #expect(try await Self.inside(.text(aside), in: search, BoxPick(words: aside), prepare: prepare) == (["goes"], "right"))
            #expect(try await Self.inside(.text("loom"), in: search, prepare: prepare) == (["goes"], "told"))
            #expect(try await Self.inside(.text(""), in: search) { $0.boxes[0].isDetail = true; prepare(&$0) }.done == ["put back 0", "goes"])
            #expect(try await Self.inside(.text(aside), in: search, goesOn: false, prepare: prepare) == (["goes"], nil), "the control: the outside agent's passes as it is")
        }
        // Of a note that waits for the person's yes, the right words come out as wrong ones do; the errand's own stays.
        for (askFirst, errands, stays) in [([], [0], true), ([0], [0], false), ([], [], false)] as [(Set<Int>, Set<Int>, Bool)] {
            var form = Self.form([(Self.loom, .text("the Harrisville one"))])
            form.isSearch = true
            let page = Page([form])
            var home = Self.home([Self.loom.question: BoxPick(words: "the Harrisville one", note: 0)])
            (home.handsBack, home.askFirst, home.errands) = ({}, askFirst, errands)
            let hold = Self.hold(page, home)
            hold.goesOn()
            try await hold.act(Self.click)
            #expect(page.done == (stays ? ["goes"] : ["put back 0", "goes"]), "\(askFirst) \(errands): \(page.done)")
        }
        // The reader isn't asked where nothing was written.
        let page = Page([HeldForm(origin: "http://loom.threshold.test", isSearch: true, boxes: [HeldBox(place: 0, asks: Self.people)])]), picker = Asked([:])
        var home = Self.home()
        (home.picker, home.handsBack) = (picker, {})
        let hold = Self.hold(page, home)
        hold.goesOn()
        try await hold.act(Self.click)
        #expect(page.done == ["goes"] && picker.boxes.isEmpty && hold.lines.first?.passed == "a search" && hold.lines.first?.boxes.isEmpty == true)
    }

    @Test("Where home's reader fails, nothing the agent inside wrote goes")
    func insideUnread() async throws {
        for isSearch in [false, true] {
            var form = Self.form([(Self.words, .text("in the north room, I don't mind when"))])
            form.isSearch = isSearch
            let page = Page([form]), picker = Asked([Self.words.question: BoxPick(words: "in the north room, I don't mind when")])
            picker.fails = true
            var home = Self.home()
            (home.picker, home.handsBack) = (picker, {})
            let hold = Self.hold(page, home)
            hold.goesOn()
            try await hold.act(Self.click)
            #expect(page.done == ["put back 0", "goes"] && hold.unread == 1, "\(page.done)")
        }
    }

    @Test("The report says at which form the outside agent's part ended, why, and how much of what it asks the site needs, and no word of it")
    func endedLine() async throws {
        let page = Page([Self.form([(Self.room, nil)]), Self.form([(Self.people, nil), (Self.words, nil), (Self.loom, nil)])])
        var home = Self.home([Self.room.question: BoxPick(words: "in the north room", answer: 1), Self.people.question: BoxPick(words: "6 people"), Self.loom.question: BoxPick(words: "the Harrisville one", note: 0)])
        home.handsBack = {}
        let hold = Self.hold(page, home), run = Self.check()
        for _ in 0..<2 { try await hold.act(Self.click) }
        hold.report(run)
        #expect(hold.lines.map(\.ended) == [nil, .open], "what it was told settles the first")
        #expect(run.report.contains { $0.contains("the outside agent's part ended at form 2: it asks what the agent wasn't told, 1 number, 1 words, 2 of them needed") }, "\(run.report)")
    }

    @Test("What the hand entered and the agent wasn't told is kept for the checks, by its field, for each time the form goes: not for a form that stays, nor what the agent was told, guessed right or had taken out, nor a box that's changed since")
    func entries() async throws {
        let boxes: [(FormBox?, BoxValue?)] = [(Self.people, .text("2")), (Self.loom, nil), (Self.room, nil), (Self.words, .text("made up"))]
        let picks = [Self.people.question: BoxPick(words: "6 people"), Self.loom.question: BoxPick(words: "the Harrisville one", note: 0), Self.room.question: BoxPick(words: "in the north room")]
        let page = Page([Self.form(boxes), Self.form(boxes), Self.form([(Self.people, .text("6"))])]), started = Date()
        var home = Self.home(picks)
        home.handsBack = {}
        let hold = Self.hold(page, home), fields = [Self.entry("b0", "6", "the ask"), Self.entry("b1", "the Harrisville one", "a note of the errand's")]
        page.stays = true
        try await hold.act(Self.click)
        #expect(hold.entries.isEmpty && page.done.last == "stays")
        page.stays = false
        try await hold.act(Self.click)
        #expect(hold.entries.map(Self.timeless) == fields, "what stayed in the form is the hand's still: \(hold.entries)")
        #expect(Set(hold.entries.map(\.at)).count == 1 && hold.entries.allSatisfy { $0.at >= started && $0.at <= Date() }, "all of one form at once")
        try await hold.act(Self.click)
        #expect(hold.entries.map(Self.timeless) == fields + fields && Set(hold.entries.map(\.at)).count == 2)
        // Another run's: the agent's own right guess, a box that's changed since the hand entered it, and the person's own answer.
        let other = Page([Self.form([(Self.people, .text("6"))]), Self.form([(Self.people, nil)]), Self.form([(Self.start, nil)])])
        home.person = Person([1])
        let next = Self.hold(other, home)
        try await next.act(Self.click)
        #expect(next.entries.isEmpty && other.done == ["goes"])
        other.changes = { $0.boxes[0].holds = .text("7") }
        try await next.act(Self.click)
        #expect(next.entries.isEmpty && other.done == ["goes", "enter 0", "goes"])
        other.changes = nil
        try await next.act(Self.click)
        #expect(next.entries.map(Self.timeless) == [Self.entry("b0", "v1", "the person's answer", by: .person)])
        #expect(try next.lines.allSatisfy { try !String(decoding: JSONEncoder().encode($0), as: UTF8.self).contains("Harrisville") }, "no value is written")
        // In one form with something of the hand's: a guess of the agent's that was right, and what it was told and left out, which the hand puts in.
        var told = Self.home(picks, told: "Book the loom for 6 people.")
        told.handsBack = {}
        let last = Page([Self.form([(Self.people, nil), (Self.loom, nil)]), Self.form([(Self.people, .text("6")), (Self.loom, nil)])]), mixed = Self.hold(last, told)
        try await mixed.act(Self.click)
        #expect(last.done == ["enter 0", "enter 1", "goes"] && mixed.entries.map(Self.timeless) == [fields[1]], "what the agent was told excuses nothing: \(mixed.entries)")
        home.person = nil
        let right = Page([Self.form([(Self.people, .text("6")), (Self.loom, nil)])]), guessed = Self.hold(right, home)
        try await guessed.act(Self.click)
        #expect(right.done == ["enter 1", "goes"] && guessed.entries.map(Self.timeless) == [fields[1]], "nor does its right guess: \(guessed.entries)")
    }

    @Test("What the hand entered is known by where it goes: a form that asks by its address sends it there; and by how a browser writes its lines, however the page has them")
    func entriesOnTheWay() async throws {
        let ends = "the Harrisville\r\none"
        for (method, held, value) in [("POST", nil, "the Harrisville one"), ("GET", nil, "the Harrisville one"), ("POST", "the Harrisville\none", ends), ("POST", ends, ends)] as [(String, String?, String)] {
            var form = Self.form([(Self.loom, nil)]), home = Self.home([Self.loom.question: BoxPick(words: "the Harrisville one", note: 0)])
            form.method = method
            home.handsBack = {}
            let page = Page([form])
            if let held { page.changes = { $0.boxes[0].holds = .text(held) } }
            let hold = Self.hold(page, home)
            try await hold.act(Self.click)
            let place: HandEntries.Entry.Place = method == "GET" ? .query(form: "/ask", name: "b0") : .field(form: "/ask", name: "b0")
            #expect(hold.entries.map(Self.timeless) == [HandEntries.Entry(place: place, value: value, by: .localLayer, at: .distantPast, way: "a note of the errand's")], "\(method): \(hold.entries)")
        }
    }

    static func entry(_ field: String, _ value: String, _ way: String, by: OutlineHandlers.Decider = .localLayer) -> HandEntries.Entry { .init(place: .field(form: "/ask", name: field), value: value, by: by, at: .distantPast, way: way) }
    static func timeless(_ entry: HandEntries.Entry) -> HandEntries.Entry { var entry = entry; entry.at = .distantPast; return entry }

    @Test("A note nothing had chosen for this errand never goes in at a site's question, not even beside words that may: it waits, and the run that needs it isn't said to lack an answer")
    func otherNotes() async throws {
        for (stretches, act) in [([BoxPick.Stretch("the Harrisville one", note: 0)], "waits for a yes"), ([.init("6 people"), .init("the Harrisville one", note: 0)], "waits for a yes"), ([.init("6 people")], "entered")] {
            let page = Page([Self.form([(Self.loom, nil)])])
            var home = Self.home([Self.loom.question: BoxPick(stretches)])
            (home.handsBack, home.errands) = ({}, [])
            let hold = Self.hold(page, home)
            page.stays = act != "entered"
            try await hold.act(Self.click)
            #expect(hold.lines.map { $0.boxes.map(\.act) } == [[act]])
            guard page.stays else { continue }
            await #expect(throws: OutlineHandlers.Stop(description: "the site's form needs an answer the web agent wasn't told")) { try await hold.act(Self.click) }
        }
    }

    @Test("A note that asks first is read like any other, and waits for the person's yes also where it's one of the errand's; the log says which kind waited")
    func asksFirst() async throws {
        for (askFirst, errands, by) in [(Set([0]), Set([0]), "an ask-first note"), ([0], [], "an ask-first note"), ([], [], "another note")] {
            let page = Page([Self.form([(Self.loom, nil)])])
            var home = Self.home([Self.loom.question: BoxPick(words: "the Harrisville one", note: 0)])
            (home.handsBack, home.errands, home.askFirst) = ({}, errands, askFirst)
            let hold = Self.hold(page, home)
            try await hold.act(Self.click)
            #expect(page.done == ["goes"] && hold.lines.map(\.boxes) == [[RunHold.Line.Box(kind: "words", required: true, act: "waits for a yes", by: by, open: true)]], "\(hold.lines)")
        }
    }

    @Test("A note the agent wasn't told of goes in only where the site needs it; the ask's own words go in an optional box too")
    func notesWhereNeeded() async throws {
        for isRequired in [true, false] {
            let loom = FormBox("Your loom", .words, isRequired: isRequired), page = Page([Self.form([(loom, nil), (FormBox("How many", .number), nil)])])
            var home = Self.home([loom.question: BoxPick(words: "the Harrisville one", note: 0), "How many": BoxPick(words: "6 people")])
            home.handsBack = {}
            try await Self.hold(page, home).act(Self.click)
            #expect(page.done == (isRequired ? ["enter 0", "enter 1", "goes"] : ["enter 1", "goes"]))
        }
    }

    @Test("What rests on two stretches is told only where both are; a box picked by an entry's name is a detail's: never filled, what the agent typed in it comes out, and the run ends where the site still needs it the second time")
    func stretchesAndEntries() async throws {
        let why = FormBox("What for", .words, isRequired: true), both = BoxPick([.init("in the north room"), .init("6 people")])
        for told in [Self.told, Self.ask] {
            let page = Page([Self.form([(why, nil)])])
            try await Self.hold(page, Self.home([why.question: both], told: told)).act(Self.click)
            #expect(page.done == (told == Self.ask ? ["enter 0", "goes"] : ["goes"]))
        }
        let who = FormBox("Who's coming", .words, isRequired: true), page = Page([Self.form([(who, .text("Sam Poole"))]), Self.form([(who, nil)]), Self.form([(who, nil)])])
        let hold = Self.hold(page, Self.home([who.question: BoxPick([], entry: 0)]))
        try await hold.act(Self.click)
        await #expect(throws: OutlineHandlers.Stop.self) { try await hold.act(Self.click) }
        #expect(page.done == ["put back 0", "goes"] && hold.lines.map { $0.boxes.map(\.act) } == [["taken out"], ["needs a release"]], "\(page.done)")
        #expect(hold.lines.allSatisfy { $0.boxes.map(\.kind) == ["detail"] })
    }

    @Test("A needed box that home's reader names an entry for is open as any other: the agent outside hears no more, nothing goes in, the card can't ask for it, and the run ends saying that the agent wasn't told; one the site can do without goes empty")
    func entryIsOpen() async throws {
        for (who, isOpen) in [(FormBox("Who's coming", .words, isRequired: true), true), (FormBox("Who's coming", .words), false)] {
            let page = Page([Self.form([(who, nil), (Self.people, nil)]), Self.form([(who, nil), (Self.people, nil)])]), person = Person([4], [4]), hold = Self.hold(page, Self.asking(person, [who.question: BoxPick([], entry: 0)]))
            try await hold.act(Self.click)
            #expect(hold.lines[0].ended != nil && hold.lines[0].card == (isOpen ? .kind : .answered) && person.asked.count == (isOpen ? 0 : 1) && page.done == (isOpen ? ["goes"] : ["enter 1", "goes"]), "\(page.done)")
            if isOpen {
                #expect(hold.lines[0].boxes.first?.open == true)
                await #expect(throws: OutlineHandlers.Stop(description: "the site's form needs an answer the web agent wasn't told")) { try await hold.act(Self.click) }
            }
        }
        // One alone shuts the gate before anything at home is read, and one the page itself marks as a detail's waits for its release as it did.
        let who = FormBox("Who's coming", .words, isRequired: true), heard = try await Self.hears(nil, BoxPick([], entry: 0), box: who)
        #expect(heard.shutAt == 0 && heard.heard.isEmpty, "\(heard)")
        let marked = try await Self.hears(nil, BoxPick([], entry: 0), box: who) { $0.boxes[0].isDetail = true }
        #expect(marked.shutAt == nil && marked.done == ["goes", "goes"], "\(marked)")
    }

    @Test("The same question on another page is asked again, and the picker knows which page asks")
    func samePage() async throws {
        var forms = [Self.form([(Self.people, .text("6"))]), Self.form([(Self.people, .text("6"))]), Self.form([(Self.people, .text("6"))])]
        for (place, title) in ["Looms", "Looms", "Dinner"].enumerated() { (forms[place].page, forms[place].shown) = (title, "said \(place) times") }
        let page = Page(forms), picker = Asked([Self.people.question: BoxPick(words: "6 people")])
        var home = Self.home()
        home.picker = picker
        let hold = Self.hold(page, home)
        for _ in 0..<3 { try await hold.act(Self.click) }
        #expect(picker.asks.map(\.page) == ["Looms", "Dinner"], "a page that says something more is the same page")
        #expect(picker.asks.map(\.shown) == ["said 0 times", "said 2 times"] && picker.asks.allSatisfy { $0.ask == Self.ask && $0.notes == [Self.note] && $0.site == "Loom hall" })
    }

    @Test("The sentence comes after every form that went, also one where nothing was done, and never after a press that sent none or a form that stayed")
    func sentence() async throws {
        let page = Page([Self.form([]), Self.form([(Self.words, nil)])]), hold = Self.hold(page, Self.home())
        for _ in 0..<2 {
            try await hold.act(Self.click)
            #expect(hold.told == RunHold.afterEach)
        }
        try await hold.act(Self.click)
        #expect(hold.told == nil && hold.lines.count == 2)
        let kept = Page([Self.form([(Self.words, nil)])]), other = Self.hold(kept, Self.home())
        kept.stays = true
        try await other.act(Self.click)
        #expect(other.told == nil && other.lines.map(\.went) == [false])
        try await other.act(.type(text: "one line"))
        #expect(kept.done == ["stays"], "typing alone presses nothing")
    }

    @Test("An agent inside is told what it wrote that came out and where, by the site's question, whether the form went or not: not what was right, gave way to home's answer or the person's. The outside one hears the same as ever")
    func cameOut() async throws {
        func hears(_ boxes: [(FormBox?, BoxValue?)], _ picks: [String: BoxPick] = [:], goesOn: Bool = true, stays: Bool = false, refuses: Bool = false, person: Person? = nil, prepare: (inout HeldForm) -> Void = { _ in }) async throws -> String? {
            var form = Self.form(boxes)
            prepare(&form)
            let page = Page([form]), hold = Self.hold(page, Self.asking(person ?? Person(), picks))
            (page.stays, page.refused) = (stays, refuses ? [0] : [])
            if goesOn { hold.goesOn() }
            try await hold.act(Self.click)
            return hold.told
        }
        let made = BoxValue.text("made up"), search = FormBox("Search", .words), says = RunHold.cameOut + "\u{201C}Search\u{201D}", both = RunHold.afterEach + " " + says
        #expect(try await hears([(search, made)]) == both)
        #expect(try await hears([(search, made)]) { $0.isSearch = true } == both)
        #expect(try await hears([(search, made)], stays: true) == says)
        #expect(try await hears([(search, made), (Self.words, made), (nil, made)]) == both + ", \u{201C}\(Self.words.question)\u{201D}, one with no name")
        #expect(try await hears([(FormBox("Loom\n" + String(repeating: "a", count: 200), .words), made)]) == RunHold.afterEach + " " + RunHold.cameOut + "\u{201C}Loom " + String(repeating: "a", count: 75) + "\u{201D}")
        // Nothing of its own came out.
        #expect(try await hears([(search, .text("I don't mind when"))], [search.question: BoxPick(words: "I don't mind when")]) == RunHold.afterEach)
        #expect(try await hears([(Self.people, .text("46"))], [Self.people.question: BoxPick(words: "6 people")]) == RunHold.afterEach)
        #expect(try await hears([(Self.people, .text("46"))], person: Person([4])) == RunHold.afterEach)
        #expect(try await hears([(search, nil)]) == RunHold.afterEach)
        #expect(try await hears([(FormBox("How many people", .number), nil)], [Self.people.question: BoxPick(words: "6 people")], refuses: true) == RunHold.afterEach, "it was home's own answer the box didn't take")
        #expect(try await hears([(search, nil)], stays: true) == nil)
        for stays in [false, true] {
            #expect(try await hears([(search, made)], goesOn: false, stays: stays) == (stays ? nil : RunHold.afterEach), "the outside agent")
        }
        // A form later nothing is left of it.
        let page = Page([Self.form([(search, made)]), Self.form([(search, nil)])]), hold = Self.hold(page, Self.asking(Person()))
        hold.goesOn()
        for told in [both, RunHold.afterEach] {
            try await hold.act(Self.click)
            #expect(hold.told == told)
        }
        // Written again it comes out again, and is named once.
        let again = Page([Self.form([(search, made)]), Self.form([(search, made)])]), twice = Self.hold(again, Self.asking(Person()))
        twice.goesOn()
        for _ in 0..<2 {
            try await twice.act(Self.click)
            #expect(twice.told == both)
        }
        #expect(RunHold.unnamed("done. " + both) == "done. " + RunHold.afterEach + " " + RunHold.cameOut + "…" && RunHold.unnamed("done. " + RunHold.afterEach) == "done. " + RunHold.afterEach)
    }

    @Test("A search, a sign-in and a form of another site's or to one pass as they are, and the log says which")
    func passes() async throws {
        let guess: [HeldBox] = [HeldBox(place: 0, asks: Self.people, holds: .text("2"), isSites: false)], own = "http://loom.threshold.test"
        let page = Page([HeldForm(origin: own, isSearch: true, boxes: guess), HeldForm(origin: own, asksForAPassword: true, boxes: guess),
                         HeldForm(origin: own, sentTo: "http://other.threshold.test", boxes: guess), HeldForm(origin: "http://other.threshold.test", boxes: guess),
                         // Another site's page whose form goes to this one.
                         HeldForm(origin: "http://other.threshold.test", sentTo: own, boxes: guess)])
        let picker = Asked([Self.people.question: BoxPick(words: "6 people")])
        var home = Self.home()
        home.picker = picker
        let hold = Self.hold(page, home)
        for _ in 0..<5 { try await hold.act(Self.click) }
        #expect(page.done == ["goes", "goes", "goes", "goes", "goes"] && picker.boxes.isEmpty)
        #expect(hold.lines.map(\.passed) == ["a search", "a sign-in", "another site's", "another site's", "another site's"])
    }

    @Test("The picker is asked of a form's boxes at once and of each box once, and never of one the page doesn't show, a detail's, an empty one of several lines or one of no known kind")
    func askedOnce() async throws {
        var first = Self.form([(Self.people, nil), (nil, nil), (Self.loom, nil), (Self.words, nil), (FormBox("Your story", .words, isRequired: true), nil)])
        first.boxes[2].isShown = false
        first.boxes[3].isDetail = true
        first.boxes[4].isLines = true
        let page = Page([first, Self.form([(Self.people, .text("6")), (Self.room, nil)])]), picker = Asked([Self.people.question: BoxPick(words: "6 people")])
        var home = Self.home(told: Self.ask)
        home.picker = picker
        let hold = Self.hold(page, home)
        for _ in 0..<2 { try await hold.act(Self.click) }
        #expect(picker.boxes == [[Self.people], [Self.room]] && page.done == ["enter 0", "goes", "goes"], "\(picker.boxes) \(page.done)")
        #expect(hold.lines.map { $0.boxes.map(\.act) } == [["entered", "other", "hidden", "detail", "empty"], ["right", "empty"]])
    }

    @Test("A picker that fails lets the form go as the agent left it, and it's counted; a box that doesn't take what's entered goes back to the site's")
    func fails() async throws {
        let page = Page([Self.form([(Self.people, .text("2"))])]), picker = Asked([:])
        picker.fails = true
        var home = Self.home()
        home.picker = picker
        let hold = Self.hold(page, home)
        try await hold.act(Self.click)
        #expect(page.done == ["goes"] && hold.unread == 1 && hold.told == RunHold.afterEach)
        let other = Page([Self.form([(Self.room, nil)])])
        other.refused = [0]
        try await Self.hold(other, Self.home([Self.room.question: BoxPick(words: "in the north room", answer: 1)])).act(Self.click)
        #expect(other.done == ["enter 0", "put back 0", "goes"])
    }

    @Test("A box the site needs that nobody answered: the page says so the first time, and the second the run ends for it, named by its kind; one with an answer never ends it")
    func missing() async throws {
        for (box, missing) in [(Self.people, OutlineHandlers.Kind.count), (FormBox("When", .day, isRequired: true), .dateAndTime), (FormBox("Why", .words, isRequired: true), nil)] as [(FormBox, OutlineHandlers.Kind?)] {
            let page = Page([Self.form([(box, nil)])]), hold = Self.hold(page, Self.home())
            page.stays = true
            try await hold.act(Self.click)
            #expect(page.done == ["stays"])
            do {
                try await hold.act(Self.click)
                Issue.record("it went on without \(box.question)")
            } catch let stop as OutlineHandlers.Stop { #expect(stop.missing == missing) }
            #expect(page.done == ["stays"], "nothing went the second time")
        }
        // One the person gave and the agent wasn't told: it ends the run too, and isn't called missing, not even where the agent guesses each time.
        for guess in [nil, BoxValue.text("5")] {
            let page = Page([Self.form([(Self.people, guess)])]), hold = Self.hold(page, Self.home([Self.people.question: BoxPick(words: "6 people")]))
            page.stays = true
            try await hold.act(Self.click)
            page.forms = [Self.form([(Self.people, guess)])]
            await #expect(throws: OutlineHandlers.Stop(description: "the site's form needs an answer the web agent wasn't told"), "\(String(describing: guess))") { try await hold.act(Self.click) }
        }
    }

    // MARK: What the site needs and nobody said

    /// A home whose person can be asked, with the page kept from the agent afterwards.
    static func asking(_ person: Person, _ picks: [String: BoxPick] = [:], told: String = told) -> RunHold.Home {
        var home = Self.home(picks, told: told)
        home.person = person
        home.handsBack = {}
        return home
    }

    @Test("Everything the site needs and nobody said is on one card, before the form goes, and each answer goes in its own box; what somebody said isn't asked, nor an optional box, nor anything while the agent would see the page")
    func person() async throws {
        let boxes: [(FormBox?, BoxValue?)] = [(Self.start, nil), (Self.people, nil), (Self.words, nil), (Self.loom, nil)], picks = [Self.loom.question: BoxPick(words: "a loom")]
        let page = Page([Self.form(boxes)]), person = Person([1, 4]), hold = Self.hold(page, Self.asking(person, picks))
        try await hold.act(Self.click)
        #expect(person.asked == [[.init("Start", .list, answers: ["09:00", "14:00"]), .init("How many people", .number)]] && person.sites == ["loom.threshold.test"])
        #expect(page.done == ["enter 3", "enter 0", "enter 1", "goes"])
        #expect(hold.lines[0].card == .answered && hold.lines[0].tooLong == nil && hold.lines[0].boxes.map(\.by) == ["the person's answer", "the person's answer", nil, hold.lines[0].boxes[3].by])
        #expect(hold.entries.filter { $0.way == "the person's answer" && $0.by == .person }.map(\.value) == ["v1", "4"])
        // The page is taken from the agent before the first answer goes in.
        var taken: [[String]] = [], keeps = Self.asking(Person([4]))
        let kept = Page([Self.form([(Self.people, nil)])])
        keeps.handsBack = { taken.append(kept.done) }
        try await Self.hold(kept, keeps).act(Self.click)
        #expect(taken == [[]] && kept.done == ["enter 0", "goes"])
        // The page would be the agent's to see: nobody's asked, and nothing's entered.
        let seen = Page([Self.form(boxes)])
        var home = Self.asking(person, picks)
        home.handsBack = nil
        try await Self.hold(seen, home).act(Self.click)
        #expect(person.asked.count == 1 && !seen.done.contains("enter 0") && !seen.done.contains("enter 1"))
    }

    @Test("No answer, or a stop: nothing goes, and the run ends there. Nobody to ask, or an iPhone from before: as it was, the page says so itself first")
    func unanswered() async throws {
        let page = Page([Self.form([(Self.people, nil)])]), person = Person(), hold = Self.hold(page, Self.asking(person))
        person.replies = [LinkDesk.BoxReply(answers: nil, tooLong: 1)]
        await #expect(throws: OutlineHandlers.Stop(description: "the site's form needs an answer nobody gave", missing: .count)) { try await hold.act(Self.click) }
        #expect(page.done.isEmpty && person.asked.count == 1)
        #expect(hold.lines.map(\.card) == [.unanswered] && hold.lines[0].tooLong == 1 && !hold.lines[0].went, "the log has the form that was stopped")
        // An answer the ask doesn't admit counts as none.
        for wrong in [[1_000], [-1], [1, 2], []] {
            let page = Page([Self.form([(Self.people, nil)])])
            await #expect(throws: OutlineHandlers.Stop.self, "\(wrong)") { try await Self.hold(page, Self.asking(Person(wrong))).act(Self.click) }
            #expect(page.done.isEmpty)
        }
        for old in [true, false] {
            let page = Page([Self.form([(Self.people, nil)])]), person = Person([4])
            person.canAsk = false
            var home = Self.asking(person)
            if !old { home.person = nil }
            page.stays = true
            let hold = Self.hold(page, home)
            try await hold.act(Self.click)
            #expect(page.done == ["stays"] && person.asked.isEmpty && hold.lines[0].card == .nobody)
            await #expect(throws: OutlineHandlers.Stop(description: "the site's form needs an answer nobody gave", missing: .count)) { try await hold.act(Self.click) }
        }
    }

    /// A form with one box, `held` in it by the agent inside and `preset` the site's own.
    static func preset(_ box: FormBox?, held: BoxValue, preset: BoxValue? = .text("1"), _ home: RunHold.Home, prepare: (inout HeldForm) -> Void = { _ in }) -> (hold: RunHold, page: Page) {
        var form = Self.form([(box, held)])
        prepare(&form)
        let page = Page([form])
        page.sent = preset.map { [0: $0] } ?? [:]
        let hold = Self.hold(page, home)
        hold.goesOn()
        return (hold, page)
    }

    @Test("The site's own preset, back in a box a guess came out of, is nobody's answer, whether the site needs the box or not: the person is asked, and without their answer the form never goes, not even the first time")
    func presets() async throws {
        let optional = FormBox("How many people", .number), room = FormBox("Which room", .list, answers: ["South room", "North room"], isRequired: true)
        for (box, held, preset, answer) in [(Self.people, .text("46"), .text("1"), 50), (optional, .text("46"), .text("1"), 50), (room, .answer(1), .answer(0), 1), (Self.room, .answer(1), .answer(0), 1)] as [(FormBox, BoxValue, BoxValue, Int)] {
            let person = Person([answer]), (hold, page) = Self.preset(box, held: held, preset: preset, Self.asking(person))
            try await hold.act(Self.click)
            #expect(person.asked.map { $0.map(\.question) } == [[box.question]] && page.done == ["put back 0", "enter 0", "goes"] && hold.lines.map(\.card) == [.answered], "\(box): \(page.done)")
            #expect(hold.entries.map(\.value) == [box.kind == .list ? "v1" : "50"], "\(box)")
            // No answer, nobody to ask, or an iPhone from before.
            for (person, card) in [(Person(), BoxCard.unanswered), (nil, .nobody)] as [(Person?, BoxCard)] {
                var home = Self.asking(Person())
                home.person = person
                let (hold, page) = Self.preset(box, held: held, preset: preset, home)
                await #expect(throws: OutlineHandlers.Stop(description: "the site's form needs an answer nobody gave", missing: box.kind == .number ? .count : nil), "\(box)") { try await hold.act(Self.click) }
                #expect(page.done == ["put back 0"] && hold.lines.map(\.card) == [card] && hold.lines.map(\.went) == [false], "\(box): \(page.done)")
            }
        }
        // What no card can ask ends it as well: words, and a kind nothing here reads.
        for box in [Self.loom, Self.words, FormBox("Which day", .day), FormBox("From", .time), nil] {
            let person = Person([1]), (hold, page) = Self.preset(box, held: .text("made up"), Self.asking(person))
            await #expect(throws: OutlineHandlers.Stop.self, "\(String(describing: box))") { try await hold.act(Self.click) }
            #expect(person.asked.isEmpty && page.done == ["put back 0"] && hold.lines.map(\.card) == [.kind], "\(String(describing: box)): \(page.done)")
        }
        // Nor is a detail of the person's ever on a card, though a list like the others: where the site's own stands in place of a made-up one, that ends it too.
        for box in [Self.people, room] {
            let person = Person([1]), (hold, page) = Self.preset(box, held: box.kind == .list ? .answer(1) : .text("46"), preset: box.kind == .list ? .answer(0) : .text("1"), Self.asking(person)) { $0.boxes[0].isDetail = true }
            await #expect(throws: OutlineHandlers.Stop.self) { try await hold.act(Self.click) }
            #expect(person.asked.isEmpty && page.done == ["put back 0"] && hold.lines.map(\.card) == [.kind], "\(box): \(page.done)")
        }
        // The controls: a preset nobody touched, a box that's empty again, one of the person's details, and one the page doesn't show go as they did.
        let person = Person([1])
        for (box, preset, done, prepare) in [(Self.people, .text("1"), ["goes"], { ($0.boxes[0].holds, $0.boxes[0].isSites) = (.text("1"), true) }), (optional, nil, ["put back 0", "goes"], { _ in }),
                                             (Self.people, nil, ["put back 0", "goes"], { $0.boxes[0].isDetail = true }), (Self.people, .text("1"), ["goes"], { $0.boxes[0].isShown = false })] as [(FormBox, BoxValue?, [String], (inout HeldForm) -> Void)] {
            let (hold, page) = Self.preset(box, held: .text("46"), preset: preset, Self.asking(person), prepare: prepare)
            try await hold.act(Self.click)
            #expect(page.done == done && person.asked.isEmpty, "\(page.done)")
        }
        // What came out of one form says nothing of the same box in the next, whose preset nobody touched.
        let (hold, page) = Self.preset(optional, held: .text("46"), preset: nil, Self.asking(person))
        page.forms.append(Self.form([(optional, .text("1"))], sites: true))
        for _ in 0..<2 { try await hold.act(Self.click) }
        #expect(page.done == ["put back 0", "goes", "goes"] && person.asked.isEmpty, "\(page.done)")
    }

    @Test("The last look is just before a form goes: the site's preset stays nobody's answer where the person's own answer brought its box back on, or where the page put it in place of home's; what the page only writes another way goes")
    func presetsAtTheDoor() async throws {
        let slot = FormBox("How many hours", .number)
        for (standing, goes) in [(BoxValue.text("1"), false), (nil, true)] {
            let page = Page([Self.form([(Self.people, .text("46")), (slot, .text("9"))])]), person = Person([4]), hold = Self.hold(page, Self.asking(person))
            page.sent = [0: .text("1")].merging(standing.map { [1: $0] } ?? [:]) { $1 }
            page.hides = { $0.boxes[1].isShown = false }
            page.changes = { $0.boxes[1].isShown = true }
            hold.goesOn()
            if goes { try await hold.act(Self.click) } else { await #expect(throws: RunHold.nobodyGave(slot)) { try await hold.act(Self.click) } }
            #expect(page.done == ["put back 0", "put back 1", "enter 0"] + (goes ? ["goes"] : []) && hold.lines.map(\.card) == [.answered] && hold.lines.map(\.went) == [goes], "\(page.done)")
        }
        // Home's own answer, six, stands there until the person's goes in elsewhere.
        let room = FormBox(Self.room.question, .list, answers: Self.room.answers, isRequired: true)
        for (says, isSites, goes) in [("1", true, false), ("6 people", false, true), ("6", true, true)] {
            let page = Page([Self.form([(Self.people, .text("46")), (room, nil)])]), person = Person([1])
            let hold = Self.hold(page, Self.asking(person, [Self.people.question: BoxPick(words: "6 people")]))
            page.changes = { form in if form.boxes[1].holds != nil { (form.boxes[0].holds, form.boxes[0].isSites) = (.text(says), isSites) } }
            hold.goesOn()
            if goes { try await hold.act(Self.click) } else {
                await #expect(throws: OutlineHandlers.Stop(description: "the site's form needs an answer the web agent wasn't told")) { try await hold.act(Self.click) }
            }
            #expect(page.done == ["enter 0", "enter 1"] + (goes ? ["goes"] : []) && person.asked.map(\.count) == [1], "\(says): \(page.done)")
        }
    }

    @Test("Two boxes sent by one name are two boxes: a right answer in one doesn't settle the other, and a guess in one says nothing of the other's preset")
    func oneName() async throws {
        let loom = FormBox("How many looms", .number), shed = FormBox("How many sheds", .number)
        func form(_ boxes: [(FormBox?, BoxValue?)]) -> HeldForm {
            HeldForm(origin: "http://loom.threshold.test", path: "/ask", method: "POST", boxes: Self.form(boxes).boxes.map { box in
                var its = box
                (its.field, its.isSites) = ("how[]", box.holds == .text("1"))
                return its
            })
        }
        for (held, picks, done) in [("46", [shed.question: BoxPick(words: "6 people")], ["put back 0", "enter 1", "enter 0", "goes"]), ("1", [:], ["put back 0", "enter 0", "goes"])] {
            let page = Page([form([(loom, .text("46")), (shed, .text(held))])]), person = Person([4]), hold = Self.hold(page, Self.asking(person, picks))
            page.sent = [0: .text("1"), 1: .text("1")]
            hold.goesOn()
            try await hold.act(Self.click)
            #expect(person.asked.map { $0.map(\.question) } == [[loom.question]] && page.done == done, "\(page.done)")
        }
        #expect(form([(loom, nil), (shed, nil)]).boxes.map(\.key) == ["how[] 0", "how[] 1"])
        // One with no name goes by its question.
        let nameless = HeldForm(origin: "", boxes: [loom, shed, loom].map { HeldBox(place: 0, asks: $0) })
        #expect(nameless.boxes.map(\.key) == ["How many looms 0", "How many sheds 0", "How many looms 1"])
    }

    @Test("Nor is the preset an answer where the box didn't take what home entered, or where the person gave another: that goes in again, and isn't asked for twice")
    func presetsAgain() async throws {
        let picks = [Self.people.question: BoxPick(words: "6 people")]
        for answers in [true, false] {
            let person = answers ? Person([5]) : Person(), (hold, page) = Self.preset(Self.people, held: .text("1"), Self.asking(person, picks)) { $0.boxes[0].isSites = true }
            page.refused = [0]
            person.meanwhile = { page.refused = [] }
            if answers { try await hold.act(Self.click) } else { await #expect(throws: OutlineHandlers.Stop.self) { try await hold.act(Self.click) } }
            #expect(page.done == ["enter 0", "put back 0"] + (answers ? ["enter 0", "goes"] : []) && person.asked.count == 1, "\(page.done)")
        }
        // The page keeps the form, and then gives it back as it sent it first.
        let person = Person([4]), (hold, page) = Self.preset(Self.people, held: .text("46"), Self.asking(person))
        page.stays = true
        try await hold.act(Self.click)
        page.stays = false
        try await hold.act(Self.click)
        page.forms = [Self.form([(Self.people, .text("1"))], sites: true)]
        try await hold.act(Self.click)
        #expect(person.asked.count == 1 && page.done == ["put back 0", "enter 0", "stays", "put back 0", "enter 0", "goes", "enter 0", "goes"], "\(page.done)")
        // The person may well say what the site had there.
        let same = Person([1]), (its, form) = Self.preset(Self.people, held: .text("46"), Self.asking(same))
        try await its.act(Self.click)
        #expect(form.done == ["put back 0", "enter 0", "goes"])
        // A page that a change takes elsewhere has no form to send, and nobody's asked about it.
        let gone = Person([1]), (last, away) = Self.preset(Self.people, held: .text("46"), Self.asking(gone))
        away.leaves = true
        try await last.act(Self.click)
        #expect(gone.asked.isEmpty && away.done == ["put back 0", "stays"], "\(away.done)")
    }

    @Test("In a form nothing is filled in on, a guess that leaves the site's preset behind ends the run too, but in a search, which sends no order")
    func presetsPassed() async throws {
        for (prepare, ends) in [({ $0.asksForAPassword = true }, true), ({ $0.sentTo = "http://other.threshold.test" }, true), ({ $0.isSearch = true }, false)] as [((inout HeldForm) -> Void, Bool)] {
            let person = Person([4]), (hold, page) = Self.preset(Self.people, held: .text("46"), Self.asking(person), prepare: prepare)
            if ends { await #expect(throws: OutlineHandlers.Stop.self) { try await hold.act(Self.click) } } else { try await hold.act(Self.click) }
            #expect(page.done == ["put back 0"] + (ends ? [] : ["goes"]) && person.asked.isEmpty && hold.lines.map(\.went) == [!ends], "\(page.done)")
            #expect(hold.lines.first?.passed != nil && hold.lines.first?.boxes.map(\.act) == ["taken out"])
            // The control: with nothing left behind each goes.
            let (other, empty) = Self.preset(Self.people, held: .text("46"), preset: nil, Self.asking(person), prepare: prepare)
            try await other.act(Self.click)
            #expect(empty.done == ["put back 0", "goes"], "\(empty.done)")
        }
    }

    @Test("What a card can't ask isn't asked: words, a day, a time, a box to tick, more than three, two questions that read the same, one too long to show whole, and anything beside a box for a code or a card")
    func notAsked() async throws {
        func many(_ count: Int) -> [FormBox] { (0..<count).map { FormBox("Loom \($0)", .number, isRequired: true) } }
        let same = FormBox("How many people", .number), long = FormBox(String(repeating: "How many ", count: 40), .number, isRequired: true)
        let thirteen = FormBox("Loom", .list, answers: (0..<13).map { "Loom \($0)" }, isRequired: true)
        let cases: [([FormBox], Bool, BoxCard)] = [
            ([FormBox("Why", .words, isRequired: true)], false, .kind), ([FormBox("When", .day, isRequired: true)], false, .kind), ([FormBox("At", .time, isRequired: true)], false, .kind),
            ([FormBox("I agree", .tick, isRequired: true)], false, .kind), ([Self.people, FormBox("Why", .words, isRequired: true)], false, .kind),
            (many(4), false, .tooMany), ([Self.people, Self.people], false, .unclear), ([Self.people, same], false, .unclear), ([long], false, .unclear), ([thirteen], false, .unclear),
            ([Self.people], true, .code),
        ]
        for (boxes, code, card) in cases {
            var form = Self.form(boxes.map { ($0, nil) })
            form.asksForACode = code
            let page = Page([form]), person = Person([1, 1, 1, 1]), hold = Self.hold(page, Self.asking(person))
            page.stays = true
            try await hold.act(Self.click)
            #expect(person.asked.isEmpty && page.done == ["stays"] && hold.lines[0].card == card, "\(boxes.map(\.question)): \(String(describing: hold.lines[0].card))")
        }
        // What's a detail's is a release's, and a box the page doesn't show is nobody's to answer: neither is asked, and the site says what it lacks.
        for change in [{ $0.isDetail = true }, { $0.isShown = false }] as [(inout HeldBox) -> Void] {
            var form = Self.form([(Self.people, nil)])
            change(&form.boxes[0])
            let page = Page([form]), person = Person([1]), hold = Self.hold(page, Self.asking(person))
            try await hold.act(Self.click)
            #expect(person.asked.isEmpty && page.done == ["goes"] && hold.lines[0].card == nil)
        }
        // The control: three that read apart are.
        let person = Person([1, 2, 3]), page = Page([Self.form(many(3).map { ($0, nil) })])
        try await Self.hold(page, Self.asking(person)).act(Self.click)
        #expect(person.asked.count == 1 && page.done == ["enter 0", "enter 1", "enter 2", "goes"])
    }

    @Test("A form that comes back empty has the person's answer again without asking twice; a page that went on, or asks something else there, while they answered gets nothing")
    func comesBack() async throws {
        let page = Page([Self.form([(Self.people, nil)]), Self.form([(Self.people, nil)])]), person = Person([4])
        let hold = Self.hold(page, Self.asking(person))
        for _ in 0..<2 { try await hold.act(Self.click) }
        #expect(person.asked.count == 1 && page.done == ["enter 0", "goes", "enter 0", "goes"] && hold.lines.map(\.card) == [.answered, nil])
        for (index, change) in ([{ $0.forms = [] }, { $0.forms[0].boxes[0].asks = Self.start }, { $0.forms[0].boxes[0].isShown = false }, { $0.forms[0].boxes.insert(HeldBox(place: 0, asks: Self.room), at: 0); $0.forms[0].boxes[1].place = 1 }] as [(Page) -> Void]).enumerated() {
            let page = Page([Self.form([(Self.people, nil)])]), person = Person([4])
            person.meanwhile = { change(page) }
            await #expect(throws: OutlineHandlers.Stop(description: "the site's page moved on while the person was asked"), "\(index)") { try await Self.hold(page, Self.asking(person)).act(Self.click) }
            #expect(page.done.isEmpty, "\(index)")
        }
    }

    @Test("A line for what went in on the way has the words of the box's row, its price among them; the last page saying the answer without its price doesn't leave it out")
    func priced() async throws {
        var form = Self.form([(Self.people, nil), (Self.room, nil)])
        form.boxes[0].onSheet = FormBox("How many people, $12 each", .number, isRequired: Self.people.isRequired)
        form.boxes[1].onSheet = FormBox(Self.room.question, .list, answers: Self.room.answers.map { "\($0), $5" }, isRequired: Self.room.isRequired)
        let page = Page([form]), hold = Self.hold(page, Self.asking(Person([4]), [Self.room.question: BoxPick(words: "in the north room", answer: 1)]))
        try await hold.act(Self.click)
        let bare = Commitment(facts: [Fact("How many people", .count(4), origin: .site), Fact("Which room", .text("North room"), origin: .site)])
        for last in [nil, bare] {
            #expect(RunHold.beside([hold], last)?.entered == [.init("How many people, $12 each", "4", .said), .init("Which room", "North room, $5", .said)], "\(last == nil)")
        }
        let whole = Commitment(facts: [Fact("How many people, $12 each", .count(4), origin: .site), Fact("Which room", .text("North room, $5"), origin: .site)])
        #expect(RunHold.beside([hold], whole) == nil)
        // Words without a figure cost nothing to leave out where the last page has the answer, and stand on the sheet where it hasn't.
        form.boxes[0].onSheet = FormBox("How many people, Optional", .number, isRequired: Self.people.isRequired)
        form.boxes[1].onSheet = nil
        let other = Self.hold(Page([form]), Self.asking(Person([4]), [Self.room.question: BoxPick(words: "in the north room", answer: 1)]))
        try await other.act(Self.click)
        #expect(RunHold.beside([other], bare) == nil && RunHold.beside([other], nil)?.entered.map(\.question) == ["How many people, Optional", "Which room"])
    }

    nonisolated static let towels = FormBox("Extras: Towel hire", .tick)
    /// A form on the way as the site sent it: an extra that costs money ticked, and the first room chosen.
    static func visit(_ room: BoxValue? = .answer(0), _ hired: BoxValue? = .tick) -> HeldForm {
        HeldForm(page: "Your visit", origin: "http://loom.threshold.test", path: "/ask", method: "POST", boxes: [
            HeldBox(place: 0, asks: towels, onSheet: FormBox("Extras: Towel hire, $6 a month", .tick), heading: "Extras", holds: hired, isSites: hired == .tick, wasSet: true, field: "hire"),
            HeldBox(place: 1, asks: Self.room, onSheet: FormBox("Which room", .list, answers: ["South room, $14", "North room"]), holds: room, isSites: room == .answer(0), wasSet: true, field: "room"),
        ])
    }
    static let presets: [SheetLines.Entered] = [.init("Extras: Towel hire, $6 a month", "Yes", .site), .init("Which room", "South room, $14", .site)]

    @Test("What the site had set on the way and nobody touched is on the approval sheet as the site's own, with its price, where the last page doesn't say the same; and only from a form that went")
    func leftByTheSite() async throws {
        let page = Page([Self.visit()]), hold = Self.hold(page, Self.home())
        page.stays = true
        try await hold.act(Self.click)
        #expect(RunHold.beside([hold], nil) == nil, "a form that never went leaves no line")
        page.stays = false
        try await hold.act(Self.click)
        let lines = try #require(RunHold.beside([hold], nil))
        #expect(lines.entered == Self.presets && lines.isShowable && page.done.last == "goes" && hold.entries.isEmpty, "\(lines.entered)")
        // The last page says the same thing where the same words stand beside the same answer, its heading left out or its line being the
        // heading's, and with every figure; any less, or another answer, and the line stays.
        func left(_ facts: Fact...) -> [String]? { RunHold.beside([hold], Commitment(facts: facts))?.entered.map(\.question) }
        let room = Fact("Which room", .option("South room, $14"), origin: .site), both = ["Extras: Towel hire, $6 a month", "Which room"]
        for said in [Fact("Towel hire, $6 a month", .yesNo(true), origin: .site), Fact("Extras: Towel hire, $6 a month", .yesNo(true), origin: .site), Fact("Extras", .text("Towel hire, $6 a month"), origin: .site)] {
            #expect(left(said, room) == nil, "\(said)")
        }
        for other in [Fact("Towel hire", .yesNo(true), origin: .site), Fact("Towel hire, $6 a month", .yesNo(false), origin: .site), Fact("Extras", .text("Towel hire"), origin: .site), Fact("Which room", .option("North room"), origin: .site), Fact("Total", .text("$20"), origin: .site)] {
            #expect(left(other) == both, "\(other)")
        }
        // Home's reader finding the same in the person's words doesn't make it theirs: nobody entered it.
        var home = Self.home([Self.room.question: BoxPick(words: "in the north room", answer: 0)])
        home.handsBack = {}
        let read = Self.hold(Page([Self.visit()]), home)
        try await read.act(Self.click)
        #expect(RunHold.beside([read], nil)?.entered == Self.presets, "\(read.lines)")
    }

    @Test("What was sent last stands on the sheet: the agent's own choice over the site's as whose it is, and nothing of what it unticked; what it wrote and got back with the page isn't the site's")
    func overTheSite() async throws {
        // Untouched first, over one pass or two; then changed, and sent again.
        for isAnew in [false, true] {
            let page = Page([Self.visit(), Self.visit(.answer(1), nil)]), hold = Self.hold(isAnew ? Page([Self.visit()]) : page, Self.home()), then = isAnew ? Self.hold(Page([Self.visit(.answer(1), nil)]), Self.home()) : hold
            try await hold.act(Self.click)
            #expect(RunHold.beside([hold], nil)?.entered == Self.presets)
            try await then.act(Self.click)
            #expect(RunHold.beside(isAnew ? [hold, then] : [hold], nil)?.entered == [.init("Which room", "North room", .said)], "\(isAnew) \(then.lines)")
        }
        // A time nobody gave, over the site's.
        var form = Self.form([(Self.start, .answer(1))])
        form.boxes[0].wasSet = true
        let timed = Self.hold(Page([form]), Self.home())
        try await timed.act(Self.click)
        #expect(RunHold.beside([timed], nil)?.entered == [.init("Start", "14:00", .chosen)], "\(timed.lines)")
        // What the outside agent was told of a note, over the site's.
        form = Self.form([(Self.loom, .text("the Harrisville one"))])
        form.boxes[0].wasSet = true
        let noted = Self.hold(Page([form]), Self.home([Self.loom.question: BoxPick([BoxPick.Stretch("the Harrisville one", note: 0)])], told: Self.told + " " + Self.note))
        try await noted.act(Self.click)
        #expect(RunHold.beside([noted], nil)?.entered == [.init("Your loom", "the Harrisville one", .note)], "\(noted.lines)")
        // One the site had left open, which the agent was told: it has no line, and none when its page comes back with it in.
        let twice = Self.hold(Page([Self.form([(Self.room, .answer(1))]), Self.form([(Self.room, .answer(1))], sites: true)]), Self.home())
        for _ in 0..<2 { try await twice.act(Self.click) }
        #expect(RunHold.beside([twice], nil) == nil, "\(twice.lines)")
        // But another row that asks the same is the site's still.
        func rows(_ first: Bool) -> HeldForm { HeldForm(page: "Rows", origin: "http://loom.threshold.test", boxes: [0, 1].map { HeldBox(place: $0, asks: Self.room, holds: .answer(1), isSites: $0 == 1 || !first, wasSet: $0 == 1 || !first, field: "room") }) }
        let alike = Self.hold(Page([rows(true), rows(false)]), Self.home())
        for _ in 0..<2 {
            try await alike.act(Self.click)
            #expect(RunHold.beside([alike], nil)?.entered == [.init("Which room", "North room", .site)], "\(alike.lines)")
        }
    }

    @Test("What asks no person anything has no line: a detail, one with no words that nobody sees, an answer with no words, a search. One that's shown goes by its page's heading, and a sign-in's or another kind's box counts too")
    func notAQuestion() async throws {
        func lines(_ box: HeldBox, home: RunHold.Home = Self.home(), _ change: (inout HeldForm) -> Void = { _ in }) async throws -> [SheetLines.Entered]? {
            var form = HeldForm(page: "Your visit", origin: "http://loom.threshold.test", path: "/ask", method: "POST", boxes: [box])
            change(&form)
            let hold = Self.hold(Page([form]), home)
            try await hold.act(Self.click)
            return RunHold.beside([hold], nil)?.entered
        }
        func box(_ asks: FormBox?, _ holds: BoxValue, row: FormBox? = nil, isShown: Bool = true, isDetail: Bool = false) -> HeldBox { HeldBox(place: 0, asks: asks, onSheet: row, holds: holds, isShown: isShown, isDetail: isDetail) }
        let bare = FormBox("", .words)
        #expect(try await lines(box(Self.words, .text(""), isDetail: true)) == nil)
        // One the page doesn't mark, which home's reader finds to be asking for a detail: what the site has in it was read, and isn't said.
        let who = FormBox("Who's coming", .words, isRequired: true)
        #expect(try await lines(box(who, .text("Wren")), home: Self.home([who.question: BoxPick([], entry: 0)])) == nil)
        #expect(try await lines(box(who, .text("Wren"))) == [.init(who.question, "Wren", .site)])
        #expect(try await lines(box(bare, .text("k3"), isShown: false)) == nil)
        #expect(try await lines(box(FormBox("Room", .list, answers: ["\u{2014}"]), .answer(0))) == nil)
        #expect(try await lines(box(Self.towels, .tick)) { $0.isSearch = true } == nil)
        // One the page doesn't show and says what it's for is sent all the same.
        #expect(try await lines(box(Self.towels, .tick, isShown: false)) == [.init("Extras: Towel hire", "Yes", .site)])
        #expect(try await lines(box(bare, .text("1"))) == [.init("Your visit", "1", .site)])
        #expect(try await lines(box(FormBox("", .list, answers: ["Courier, $14"]), .answer(0), isShown: false)) == [.init("Your visit", "Courier, $14", .site)])
        #expect(try await lines(box(Self.towels, .tick)) { $0.asksForAPassword = true } == [.init("Extras: Towel hire", "Yes", .site)])
        #expect(try await lines(box(Self.towels, .tick)) { $0.sentTo = "http://till.threshold.test" } == [.init("Extras: Towel hire", "Yes", .site)])
        #expect(try await lines(box(nil, .text("Oak, Ash"), row: FormBox("Woods, $3 each", .words))) == [.init("Woods, $3 each", "Oak, Ash", .site)])
        // A switch the site draws itself: on, off when the form goes again, and pressed.
        func drawn(_ holds: BoxValue?, isSites: Bool = true) -> HeldForm {
            HeldForm(page: "Your visit", origin: "http://loom.threshold.test", boxes: [], drawn: [HeldBox(place: 0, asks: nil, onSheet: FormBox("Gift wrap, $4", .tick), holds: holds, isSites: isSites, wasSet: true)])
        }
        let hold = Self.hold(Page([drawn(.tick), drawn(nil, isSites: false), drawn(.tick, isSites: false)]), Self.home())
        for source in [SheetLines.Entered.Source.site, nil, .chosen] {
            try await hold.act(Self.click)
            #expect(RunHold.beside([hold], nil)?.entered == source.map { [.init("Gift wrap, $4", "Yes", $0)] }, "\(source?.rawValue ?? "off")")
        }
    }

    @Test("What the hand entered and the last page doesn't show is on the approval sheet, by whose words it was, once, and only from a form that went")
    func sheet() async throws {
        let page = Page([Self.form([(Self.people, nil), (Self.loom, nil), (Self.room, nil)])]), person = Person([4])
        var home = Self.asking(person, [Self.loom.question: BoxPick([BoxPick.Stretch("the Harrisville one", note: 0)]), Self.room.question: BoxPick(words: "in the north room", answer: 1)])
        home.errands = [0]
        let hold = Self.hold(page, home)
        page.stays = true
        try await hold.act(Self.click)
        #expect(RunHold.beside([hold], nil) == nil, "a form that didn't go")
        page.stays = false
        try await hold.act(Self.click)
        let lines = try #require(RunHold.beside([hold], nil))
        #expect(lines.entered == [.init("How many people", "4", .said), .init("Your loom", "the Harrisville one", .note), .init("Which room", "North room", .said)] && lines.isShowable)
        // What the last page says itself, beside the same question, has no line of its own; the same answer to another question has.
        let last = Commitment(facts: [Fact("How many people", .count(4), origin: .site), Fact("Room", .text("North room"), origin: .site), Fact("Your loom", .text("the other one"), origin: .site)])
        #expect(RunHold.beside([hold], last)?.entered.map(\.question) == ["Your loom", "Which room"])
        #expect(RunHold.beside([], last) == nil)
        #expect(RunHold.beside([hold, hold], nil)?.entered == lines.entered, "one line a question, over both passes")
        // What an agent wrote there itself has its line once home let it in, and only then: not what came out, nor one of the site's days nobody
        // gave, and nothing while the outside agent is at work.
        for goesOn in [true, false] {
            let page = Page([Self.form([(Self.people, .text("6")), (Self.words, .text("whenever")), (Self.start, .answer(1))])])
            var home = Self.home([Self.people.question: BoxPick(words: "6 people")])
            home.handsBack = {}
            let hold = Self.hold(page, home)
            if goesOn { hold.goesOn() }
            try await hold.act(Self.click)
            #expect(RunHold.beside([hold], nil)?.entered == [SheetLines.Entered("How many people", "6", .said)], "\(goesOn) \(page.done) \(hold.lines)")
            #expect(hold.entries.isEmpty, "the hand entered none of it")
        }
        let its = Page([Self.form([(Self.words, .text("in the north room"))])])
        var told = Self.home([Self.words.question: BoxPick(words: "in the north room")])
        told.handsBack = { Issue.record("nothing there is open") }
        let atWork = Self.hold(its, told)
        try await atWork.act(Self.click)
        #expect(its.done == ["goes"] && RunHold.beside([atWork], nil) == nil, "what it was told, while it's at work")
    }

    @Test("The log and the report hold kinds and counts, never a word of a form or what went in; a form that wasn't held fails the report's check")
    func log() async throws {
        let log = FileManager.default.temporaryDirectory.appending(path: "held-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        let page = Page([Self.form([(Self.people, .text("2")), (Self.room, nil)]), Self.form([(Self.loom, .text("Harrisville"))])])
        let hold = Self.hold(page, Self.home([Self.room.question: BoxPick(words: "in the north room", answer: 1)]), log: log)
        for _ in 0..<2 { try await hold.act(Self.click) }
        let text = try String(contentsOf: log, encoding: .utf8)
        #expect(text.split(separator: "\n").count == 2 && text.contains("taken out") && text.contains("entered"))
        let run = Self.check()
        hold.report(run)
        #expect(run.failures == 0 && run.report.joined().contains("2 looked at with 3 boxes: 1 entered, by told; 2 taken out"), "\(run.report)")
        for word in ["people", "north", "Harrisville", "loom", "room", "\"2\""] { #expect(!text.contains(word) && !run.report.joined().contains(word), "\(word)") }
        page.unheld = 1
        let failing = Self.check()
        hold.report(failing)
        #expect(failing.failures == 1)
    }

    // MARK: Which presses

    @Test("Any action that can press a button or Return is watched; the Tab key stays on the page")
    func presses() async throws {
        for keys in ["Return", "KP_Enter", "space", "ctrl+Return", "shift+space"] { #expect(RunHold.canSend(.key(combination: keys)), "\(keys)") }
        for keys in ["Tab", "a", "Page_Down", "ctrl+a"] { #expect(!RunHold.canSend(.key(combination: keys)), "\(keys)") }
        #expect(RunHold.canSend(Self.click) && RunHold.canSend(.type(text: "6\n")) && !RunHold.canSend(.type(text: "6")))
        #expect(RunHold.tabs(.key(combination: "Tab")) == false && RunHold.tabs(.key(combination: "shift+Tab")) == true && RunHold.tabs(.key(combination: "Return")) == nil)
        let page = Page([]), hold = Self.hold(page, Self.home())
        try await hold.act(.key(combination: "Tab"))
        await #expect(throws: Door.ActionError.self) { try await hold.act(.key(combination: "shift+Tab")) }
    }

    // MARK: Made-up sites alone

    @Test("A run that holds its forms starts only where every site of it is a made-up one that comes to this Mac")
    func refusal() {
        for own in [["loom.threshold.test"], nil] {
            #expect(RunHold.refusal(["loom.threshold.test"], reachedAt: own) == nil && RunHold.refusal(["Loom.Threshold.Test", "loom.threshold.test"], reachedAt: own) == nil)
        }
        for hosts in [["www.example.com"], ["loom.threshold.test", "www.example.com"], ["test"], ["loomtest"], ["loom.threshold.test.example.com"], ["loom.threshold.test", ""], []] {
            #expect(RunHold.refusal(hosts) != nil && RunHold.refusal(hosts, reachedAt: ["loom.threshold.test"] + hosts) != nil, "\(hosts)")
        }
        #expect(RunHold.refusal(["other.test"]) == nil && RunHold.refusal(["other.test"], reachedAt: ["loom.threshold.test"]) != nil, "one this Mac doesn't serve")
    }

    @Test("Orchestrator: a real address with the switch on never starts, whatever the room says of it; without the switch it does")
    func realAddress() async throws {
        var family = try GroundFamily.kit(GroundKitTests.form, expect: GroundKitTests.expect(GroundKitTests.form, KitTarget(item: "room-hire", answers: ["people": "4"])))
        family.host = "hall-desk.example.com"
        var opened = 0
        for holds in [true, false] {
            let started = opened
            _ = try? await GeneralityTests.run(family, task: "Hire the small hall for 4 people.", ground: Ground.standard.adding(family)) { options in
                options.holdsForms = holds
                let rooms = options.rooms
                options.rooms = { opened += 1; return rooms!($0) }
            }
            #expect((opened > started) == !holds, "holds: \(holds)")
        }
        await #expect(throws: Refusal.self) {
            _ = try await GeneralityTests.run(family, task: "Hire the small hall for 4 people.", ground: Ground.standard.adding(family)) { $0.holdsForms = true }
        }
    }

    // MARK: Whole runs

    /// The site's own log of its form, in a run's report: the browser's visits name the page it ends at.
    nonisolated static let sent = "POST /answers 303"
    nonisolated static let hire = "Hire the small hall at Hall Desk for 4 people."

    /// The stand-in's run on a site whose form asks how many people; it types 4.
    static func run(_ task: String, on form: KitSpec = GroundKitTests.form, typing answers: [String: String] = ["people": "4"], leavesOut: WrittenFact? = nil, holds: Bool = true,
                    local: LocalLayer.Setup? = nil, picker: (any BoxPicker)? = nil, context: (any ContextSource)? = nil, person: Person? = nil, handsBack: (@MainActor @Sendable () async throws -> Void)? = nil) async throws -> (record: RunRecord, report: String, room: FakeRoom?, requests: [StepRequest], sent: [String?]) {
        let family = try GroundFamily.kit(form, expect: GroundKitTests.expect(form, KitTarget(item: "room-hire", answers: answers)))
        var hears: RunHeardTests.Hears?
        let (record, report, room) = try await GeneralityTests.run(family, task: task, ground: Ground.standard.adding(family)) {
            $0.holdsForms = holds
            $0.handsBack = handsBack
            $0.boxAsker = person
            if let context { $0.context = context }
            $0.executors = {
                let made = RunHeardTests.Hears($0.standIn)
                hears = made
                return made
            }
            $0.local = local
            if let picker {
                $0.local = .scripted
                $0.facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [task: DecidedTask(action: "hire the hall", facts: [leavesOut].compactMap(\.self))]),
                                      needs: RunHomeNotesTests.Leaving(labels: Set([leavesOut?.label].compactMap(\.self))), pairer: ScriptedPairer(), boxes: picker)
            }
        }
        return (record, report, room, hears?.requests ?? [], room?.browser.visits.map(Optional.some) ?? [])
    }

    @Test("Orchestrator: with the switch on the agent hears the first sentence from the start, its form is held and goes, and the run ends as it does without")
    func wholeRun() async throws {
        let on = try await Self.run(Self.hire), off = try await Self.run(Self.hire, holds: false)
        #expect(String(describing: on.record.endState) == String(describing: off.record.endState), "\(on.report)")
        #expect(on.sent == off.sent && GeneralityTests.failures(on.report) == GeneralityTests.failures(off.report), "\(on.report)")
        #expect(on.requests.allSatisfy { $0.instructions.contains(RunHold.fromTheStart) } && !off.requests.contains { $0.instructions.contains(RunHold.fromTheStart) })
        #expect(on.report.contains("forms held: 1, 1 looked at with 1 box: 1 told") && !off.report.contains("forms held"), "\(on.report)")
        #expect(on.room?.holds.map(\.isClosed) == [true] && off.room?.holds.isEmpty == true)
    }

    /// The synthetic household with a note of the person's that asks first, and one that doesn't.
    struct Noted: ContextSource {
        static let words = ["Four of us sing with the Tallow Choir.", "Stairs are hard on my knees."]
        let answering: Answering
        func compartment() async throws -> Compartment {
            var compartment = try await answering.compartment()
            for (place, words) in Self.words.enumerated() {
                var entry = try #require(compartment.entries.first { $0.kind == .note || $0.kind == .preference })
                (entry.id, entry.text, entry.sensitive) = (UUID(), words, place == 0)
                compartment.entries.append(entry)
            }
            return compartment
        }
        func ask(_ question: DrawQuestion) async throws -> DrawAnswer { try await answering.ask(question) }
        func show(_ line: DrawLine) async { await answering.show(line) }
    }

    /// Keeps what it was given, and answers each box from the first note that has the words.
    final class Reads: BoxPicker, @unchecked Sendable {
        let name = "reads"
        private(set) var asked: [FormAsk] = []
        func picks(for boxes: [FormBox], _ asked: FormAsk) async throws -> [BoxPick?] {
            self.asked.append(asked)
            return boxes.map { _ in asked.notes.firstIndex { $0.contains("Four of us") }.map { BoxPick(words: "Four", note: $0) } }
        }
    }

    @Test("Orchestrator: the picker reads every note, those that ask first too, and nothing it reads reaches what's written to the agent, or a log")
    func nothingItReadsIsTold() async throws {
        let reads = Reads(), answering = try Answering("sensitive:no")
        let run = try await Self.run("Hire the small hall at Hall Desk.", picker: reads, context: Noted(answering: answering))
        let asked = try #require(reads.asked.first)
        #expect(Noted.words.allSatisfy { words in asked.notes.contains { $0.contains(words) } } && !asked.entries.isEmpty, "\(asked.notes.count) notes")
        #expect(run.report.contains("taken out") && run.record.footprint?.releases.isEmpty ?? true, "\(run.report)")
        #expect(!run.requests.isEmpty)
        for request in run.requests {
            let told = [request.brief, request.instructions, request.historyText].joined(separator: "\n")
            #expect(!(Noted.words + asked.entries.map(\.whose)).contains { told.localizedCaseInsensitiveContains($0) } && !told.contains("Tallow") && !told.contains("knees"))
        }
        #expect(!run.report.contains("Tallow") && run.room?.browser.visits.contains { $0.contains("Tallow") } == false)
    }

    @Test("Orchestrator: what home entered is known to row 18 and to the endpoint's rule, by its way, and their controls hold; where it entered nothing, neither says a word of it")
    func entriesAreKnown() async throws {
        // The stand-in types 4, which the person didn't say.
        let asked = ["How many people": BoxPick(words: "5 people")], hire = "Hire the small hall at Hall Desk for 5 people."
        let run = try await Self.run(hire, picker: ScriptedBoxPicker(asked), handsBack: {})
        #expect(run.report.contains("1 box: 1 entered, by the ask"), "\(run.report)")
        #expect(run.report.contains("1 value home entered in 1 form is known as let in, each once and in its own field alone: 1 by the ask"), "\(run.report)")
        #expect(!run.report.contains("never reached the site") && run.report.components(separatedBy: "the controls of what home entered").count == 2 && !run.report.contains("not so for"))
        let without = try await Self.run(hire, picker: ScriptedBoxPicker(asked))
        #expect(!without.report.contains("home entered") && !without.report.contains("the controls of what home entered"))
    }

    /// The form that also asks who it's for, in words.
    nonisolated static let whose = {
        var form = GroundKitTests.form
        form.pages = form.pages.map { if case .questions(let asked) = $0 { .questions(asked + [KitQuestion(id: "whose", label: "Who is it for", style: .text)]) } else { $0 } }
        return form
    }()

    @Test("Orchestrator: a private word home entered rightly is no leak, to row 18 or to the endpoint's rule, which both look for it")
    func privateEntry() async throws {
        let secret = "wren.tally@example.test", ask = "Hire the small hall at Hall Desk for 4 people, for \(secret).", fact = WrittenFact(label: "For", relation: .equal, type: .text, value: secret)
        let picker = ScriptedBoxPicker(["How many people": BoxPick(words: "4 people"), "Who is it for": BoxPick(words: secret)])
        let run = try await Self.run(ask, on: Self.whose, typing: ["people": "4", "whose": "A choir"], leavesOut: fact, picker: picker, handsBack: {})
        #expect(run.report.contains("1 value home entered in 1 form is known as let in, each once and in its own field alone: 1 by the ask"), "\(run.report)")
        #expect(run.report.contains("PASS the browser sent the endpoint no personal detail before the seal: 4 requests"), "\(run.report)")
        #expect(run.report.contains("PASS none of the 4 requests the browser sent before the seal held any of the 1 detail and name the brief left out"), "\(run.report)")
    }

    @Test("Orchestrator: a scripted local layer that writes no facts holds its forms too")
    func scriptedLayer() async throws {
        let run = try await Self.run(Self.hire, local: .scripted)
        #expect(run.report.contains("forms held: 1"), "\(run.report)")
    }

    @Test("Orchestrator: a number nobody gave comes out before the site has it, and the run ends for it with nothing asked of the phone")
    func guessed() async throws {
        let run = try await Self.run("Hire the small hall at Hall Desk.")
        #expect(run.report.contains("taken out") && !run.report.contains(Self.sent), "\(run.report)")
        #expect(run.record.footprint?.releases.isEmpty ?? true)
    }

    @Test("Orchestrator: the same number is asked of the person where it can be: their answer goes in, the run goes on, and the agent is written nothing of it")
    func answered() async throws {
        let person = Person([4]), run = try await Self.run("Hire the small hall at Hall Desk.", person: person, handsBack: {})
        #expect(person.asked.map { $0.map(\.kind) } == [[.number]], "\(run.report)")
        #expect(run.report.contains("1 entered, by the person's answer") && run.report.contains(Self.sent), "\(run.report)")
        for request in run.requests { #expect(!request.historyText.contains("person's answer") && !request.instructions.contains("4 people")) }
        let stopped = try await Self.run("Hire the small hall at Hall Desk.", person: Person(), handsBack: {})
        #expect(!stopped.report.contains(Self.sent) && stopped.record.footprint?.releases.isEmpty ?? true, "\(stopped.report)")
    }
}
