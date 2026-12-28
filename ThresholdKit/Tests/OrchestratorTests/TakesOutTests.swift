import Facts
import Fields
import Foundation
@testable import Handoff
import Local
import MockKit
@testable import Orchestrator
import Synchronization
import Testing

/// What a site had set by itself and nobody asked for (milestone 9, `takes-out`; the planner, 2026-12-27): what stays, what home's hand takes
/// out and how, what stands at the top of the sheet, and that the outside agent learns nothing by it.
@Suite("Taking out what a site had set")
@MainActor
struct TakesOutTests {
    typealias Hold = RunHoldTests
    typealias Hand = HandOverTests
    typealias Line = SheetLines.Entered

    /// Says what it's told of each box by its words, and nothing of any other.
    final class Says: SetReader {
        let name = "what it's told", requests = 0
        private let answers: [String: SetReading], made = Mutex<[SetQuestion]>([])
        init(_ answers: [String: SetReading]) { self.answers = answers }
        var asked: [SetQuestion] { made.withLock { $0 } }
        func read(_ question: SetQuestion) async throws -> SetReading {
            made.withLock { $0.append(question) }
            guard let reading = answers[question.box.question] else { throw PageReaderFailure.unreadable }
            return reading
        }
    }

    static let cover = FormBox("Cover", .tick), priced = FormBox("Cover, $9", .tick)
    static let card = FormBox("Your card", .list, answers: ["Courier", "Post"], isRequired: true), cardPriced = FormBox("Your card", .list, answers: ["Courier, $14", "Post, free"], isRequired: true)

    static func box(_ asks: FormBox?, _ holds: BoxValue? = .tick, row: FormBox? = nil, isSites: Bool = true, isShown: Bool = true, isDetail: Bool = false, field: String = "n") -> HeldBox {
        HeldBox(place: 0, asks: asks, onSheet: row, holds: holds, isSites: isSites, isShown: isShown, isDetail: isDetail, field: field)
    }
    static func form(_ boxes: [HeldBox], drawn: [HeldBox] = [], isSearch: Bool = false, asksForAPassword: Bool = false) -> HeldForm {
        var its = HeldForm(page: "Your visit", origin: "http://loom.threshold.test", path: "/visit", method: "POST", isSearch: isSearch, boxes: boxes, drawn: drawn)
        its.asksForAPassword = asksForAPassword
        for place in its.boxes.indices { its.boxes[place].place = place }
        for place in its.drawn.indices { its.drawn[place].place = boxes.count + place }
        return its
    }

    struct Ran {
        var done: [String], lines: [Line]?, asked: [SetQuestion], log: [RunHold.Line]
        /// What had been done on the page, and how often anything had been read, when the outside agent's gate shut.
        var shut: [(done: Int, asked: Int)]
    }
    /// What becomes of `forms`, each sent once, where the reader says `says`. `gate`: an outside agent is at work, with one inside to go on.
    static func ran(_ forms: [HeldForm], _ says: [String: SetReading] = [:], gate: Bool = false, inside: Bool = false, picks: [String: BoxPick] = [:], last: Commitment? = nil, isOn: Bool = true,
                    prepare: (Hold.Page) -> Void = { _ in }) async throws -> Ran {
        let page = Hold.Page(forms), reader = Says(says)
        var home = Hold.home(picks), shut: [(Int, Int)] = []
        if isOn { home.sets = TakesOut(reader) }
        if gate { home.handsBack = { shut.append((page.done.count, reader.asked.count)) } }
        prepare(page)
        let hold = Hold.hold(page, home)
        if inside { hold.goesOn() }
        for _ in forms { _ = try await hold.act(Hold.click) }
        return Ran(done: page.done, lines: RunHold.beside([hold], last)?.entered, asked: reader.asked, log: hold.lines, shut: shut)
    }

    @Test("Where the words of its line may be another box's too, a box is read by its own label alone, and what's written on the sheet has them all")
    func readAlone() async throws {
        let line = FormBox("Cover (Cover $9 Robe)", .tick)
        var shared = Self.box(Self.cover, row: line)
        shared.alone = Self.cover
        for (one, read) in [(shared, Self.cover), (Self.box(Self.cover, row: Self.priced), Self.priced)] {
            let ran = try await Self.ran([Self.form([one])], [read.question: .unasked(instead: nil)])
            #expect(ran.asked.map(\.box) == [read] && ran.lines?.map(\.question) == [one.onSheet!.question], "\(ran.asked) \(ran.lines ?? [])")
        }
        shared.asks = nil
        #expect(try await Self.ran([Self.form([], drawn: [shared])]).asked.map(\.box) == [Self.cover])
    }

    @Test("What nobody asked for comes out before the form goes, a tick or an answer, and stands on the sheet as one line with what the site had; what was asked for or makes no difference stays, as the site's own")
    func comesOut() async throws {
        let out = try await Self.ran([Self.form([Self.box(Self.cover, row: Self.priced)])], ["Cover, $9": .unasked(instead: nil)])
        #expect(out.done == ["take out 0", "goes"] && out.lines == [Line("Cover, $9", "No", .takenOut, was: "Yes")] && out.log.map(\.set) == [["taken out"]], "\(out)")
        let other = try await Self.ran([Self.form([Self.box(Self.card, .answer(0), row: Self.cardPriced)])], ["Your card": .unasked(instead: 1)])
        #expect(other.done == ["take out 0 for 1", "goes"] && other.lines == [Line("Your card", "Post, free", .takenOut, was: "Courier, $14")], "\(other)")
        #expect(other.asked.map(\.box) == [Self.cardPriced] && other.asked.first?.asked.ask == Hold.told, "all the words beside its answers are read")
        for reading in [SetReading.asked, .harmless] {
            let stays = try await Self.ran([Self.form([Self.box(Self.cover, row: Self.priced)])], ["Cover, $9": reading])
            #expect(stays.done == ["goes"] && stays.lines == [Line("Cover, $9", "Yes", .site)] && stays.log.map(\.set) == [["stays"]], "\(stays)")
        }
        let off = try await Self.ran([Self.form([Self.box(Self.cover, row: Self.priced)])], ["Cover, $9": .unasked(instead: nil)], isOn: false)
        #expect(off.done == ["goes"] && off.lines == [Line("Cover, $9", "Yes", .site)] && off.asked.isEmpty && off.log.map(\.set) == [nil], "\(off)")
    }

    @Test("What the site can't do without is never changed, nor what the page doesn't show, draws itself, wants typed or has no other answer for, nor anything no answer came to: each stands at the top of the sheet, before the person's own")
    func toTheTop() async throws {
        let gift = FormBox("Gift, $", .number), one = FormBox("Your card", .list, answers: ["Courier, $14"], isRequired: true), needed = FormBox("Cover", .tick, isRequired: true)
        let unasked = SetReading.unasked(instead: nil)
        let cases: [(HeldForm, [String: SetReading], Line)] = [
            (Self.form([Self.box(needed)]), ["Cover": unasked], Line("Cover", "Yes", .unasked)),
            (Self.form([Self.box(Self.cover, isShown: false)]), ["Cover": unasked], Line("Cover", "Yes", .unasked)),
            (Self.form([], drawn: [Self.box(nil, row: Self.priced)]), ["Cover, $9": unasked], Line("Cover, $9", "Yes", .unasked)),
            (Self.form([Self.box(gift, .text("5"))]), ["Gift, $": unasked], Line("Gift, $", "5", .unasked)),
            (Self.form([Self.box(one, .answer(0))]), ["Your card": .unasked(instead: 0)], Line("Your card", "Courier, $14", .unasked)),
            (Self.form([Self.box(Self.card, .answer(0))]), ["Your card": unasked], Line("Your card", "Courier", .unasked)),
            (Self.form([Self.box(Self.cover)]), ["Cover": .unsure], Line("Cover", "Yes", .unasked)),
            (Self.form([Self.box(Self.cover)]), [:], Line("Cover", "Yes", .unasked)),
        ]
        for (form, says, line) in cases {
            let ran = try await Self.ran([form], says)
            #expect(ran.done == ["goes"] && ran.lines == [line] && ran.asked.count == 1 && ran.log.map(\.set) == [["top"]], "\(ran)")
        }
        // Whatever comes before it on the form, and whether or not the last page says it as well.
        let last = Commitment(facts: [Fact("Cover", .yesNo(true), origin: .site)])
        let both = try await Self.ran([Self.form([Self.box(Hold.room, .answer(0)), Self.box(Self.cover, field: "c")])], ["Which room": .harmless, "Cover": .unsure], last: last)
        #expect(both.lines == [Line("Cover", "Yes", .unasked), Line("Which room", "South room", .site)], "\(both)")
        let gone = try await Self.ran([Self.form([Self.box(Self.cover)])], ["Cover": unasked], last: last)
        #expect(gone.lines == [Line("Cover", "No", .takenOut, was: "Yes")], "\(gone)")
    }

    @Test("Nobody is asked about what somebody touched, a detail, a search's, or what the person's own words settle to the same")
    func notAsked() async throws {
        for form in [Self.form([Self.box(Hold.room, .answer(0), isSites: false)]), Self.form([Self.box(Self.cover, isDetail: true)]), Self.form([Self.box(Self.cover)], isSearch: true), Self.form([Self.box(Self.cover, nil)])] {
            let ran = try await Self.ran([form])
            #expect(ran.asked.isEmpty && !ran.done.contains { $0.hasPrefix("take") }, "\(ran)")
        }
        let theirs = try await Self.ran([Self.form([Self.box(Hold.room, .answer(1))])], picks: ["Which room": BoxPick(words: "in the north room", answer: 1)])
        #expect(theirs.asked.isEmpty && theirs.done == ["goes"] && theirs.log.map(\.set) == [["stays"]], "\(theirs)")
    }

    @Test("The outside agent learns nothing: its gate is shut before anything comes out. What it could have answered for ends its part anyway; what the site draws itself is read beside what it was told alone, and only where that settles it does it go on")
    func outside() async throws {
        let shown = try await Self.ran([Self.form([Self.box(Self.cover)])], ["Cover": .unasked(instead: nil)], gate: true)
        #expect(shown.shut.map(\.done) == [0] && shown.shut.map(\.asked) == [0] && shown.asked.map(\.asked.notes) == [[Hold.note]] && shown.done == ["take out 0", "goes"], "\(shown)")
        let drawn = Self.form([], drawn: [Self.box(nil, row: Self.priced)])
        let stays = try await Self.ran([drawn], ["Cover, $9": .harmless], gate: true)
        #expect(stays.shut.isEmpty && stays.done == ["goes"] && stays.asked.map(\.asked.notes) == [[]] && stays.asked.map(\.asked.ask) == [Hold.told], "\(stays)")
        for says in [["Cover, $9": SetReading.unasked(instead: nil)], ["Cover, $9": .unsure], [:]] {
            let ran = try await Self.ran([drawn], says, gate: true)
            #expect(ran.shut.map(\.done) == [0] && ran.shut.map(\.asked) == [1] && ran.asked.map(\.asked.notes) == [[], [Hold.note]] && ran.log.map(\.ended) == [.set], "\(ran)")
            #expect(ran.done == ["goes"] && ran.lines == [Line("Cover, $9", "Yes", .unasked)], "\(ran)")
        }
        // One inside knows it all from the start.
        let inside = try await Self.ran([Self.form([Self.box(Self.cover)])], ["Cover": .harmless], gate: true, inside: true)
        #expect(inside.asked.map(\.asked.notes) == [[Hold.note]] && inside.shut.isEmpty, "\(inside)")
    }

    @Test("A sign-in's form, which may make an account, is looked at too; what home put there is no guess of the agent's, and stays")
    func passed() async throws {
        for asksForAPassword in [true, false] {
            let ran = try await Self.ran([Self.form([Self.box(Self.card, .answer(0)), Self.box(Self.cover, field: "c")], asksForAPassword: asksForAPassword)], ["Your card": .unasked(instead: 1), "Cover": .unasked(instead: nil)], inside: true)
            #expect(ran.done == ["take out 0 for 1", "take out 1", "goes"], "\(ran)")
            #expect(ran.lines == [Line("Your card", "Post", .takenOut, was: "Courier"), Line("Cover", "No", .takenOut, was: "Yes")], "\(ran)")
        }
    }

    @Test("After anything comes out the form is read again whole before it goes: what it brings on is looked at like the rest, and what it takes back or puts elsewhere is not said to be out")
    func again() async throws {
        let wash = Self.box(FormBox("Wash, $30", .tick), field: "w")
        let brings = try await Self.ran([Self.form([Self.box(Self.cover)])], ["Cover": .unasked(instead: nil), "Wash, $30": .unasked(instead: nil)]) { page in
            page.changes = { form in if form.boxes.count == 1 { form.boxes = Self.form([form.boxes[0], wash]).boxes } }
        }
        #expect(brings.done == ["take out 0", "take out 1", "goes"] && brings.lines == [Line("Cover", "No", .takenOut, was: "Yes"), Line("Wash, $30", "No", .takenOut, was: "Yes")], "\(brings)")
        // A box the site then needs is filled in from what was said.
        let room = FormBox("Which room", .list, answers: Hold.room.answers, isRequired: true)
        let needs = try await Self.ran([Self.form([Self.box(Self.cover)])], ["Cover": .unasked(instead: nil)], picks: ["Which room": BoxPick(words: "in the north room", answer: 1)]) { page in
            page.changes = { form in if form.boxes.count == 1 { form.boxes = Self.form([form.boxes[0], Self.box(room, nil, field: "r")]).boxes } }
        }
        #expect(needs.done == ["take out 0", "enter 1", "goes"], "\(needs)")
        // The page ticks it again by itself: once is enough, and it's said.
        let back = try await Self.ran([Self.form([Self.box(Self.cover)])], ["Cover": .unasked(instead: nil)]) { page in page.changes = { $0.boxes[0].holds = .tick; $0.boxes[0].isSites = true } }
        #expect(back.done == ["take out 0", "put back 0", "goes"] && back.lines == [Line("Cover", "Yes", .unasked)], "\(back)")
        let refused = try await Self.ran([Self.form([Self.box(Self.card, .answer(0))])], ["Your card": .unasked(instead: 1)]) { $0.refused = [0] }
        #expect(refused.done == ["take out 0 for 1", "put back 0", "goes"] && refused.lines == [Line("Your card", "Courier", .unasked)], "\(refused)")
        // Nor does the hand go on at a page that puts something new there each time.
        let three = FormBox("Your card", .list, answers: ["Courier", "Post", "By hand"], isRequired: true)
        let restless = try await Self.ran([Self.form([Self.box(three, .answer(0))])], ["Your card": .unasked(instead: 1)]) { page in
            (page.changes, page.hides) = ({ $0.boxes[0].holds = .answer(2) }, { $0.boxes[0].holds = .answer(2) })
        }
        #expect(restless.done == ["take out 0 for 1", "put back 0", "goes"] && restless.lines == [Line("Your card", "By hand", .unasked)], "\(restless)")
    }

    @Test("A form that comes back is looked at as it then is: set again, it comes out again; left out, its line stays; with something else set, that's looked at anew")
    func comesBack() async throws {
        let set = Self.form([Self.box(Self.cover)]), unasked = ["Cover": SetReading.unasked(instead: nil)], line = [Line("Cover", "No", .takenOut, was: "Yes")]
        let twice = try await Self.ran([set, set], unasked)
        #expect(twice.done == ["take out 0", "goes", "take out 0", "goes"] && twice.lines == line && twice.asked.count == 1, "\(twice)")
        let left = try await Self.ran([set, Self.form([Self.box(Self.cover, nil)])], unasked)
        #expect(left.done == ["take out 0", "goes", "goes"] && left.lines == line, "\(left)")
        let reworded = try await Self.ran([set, Self.form([Self.box(Self.cover, nil, row: FormBox("Cover, $9 if you like", .tick))])], unasked)
        #expect(reworded.done == ["take out 0", "goes", "goes"] && reworded.lines == line, "the site has other words beside it since: \(reworded)")
        let first = Self.form([Self.box(Hold.room, .answer(0))]), other = Self.form([Self.box(Hold.room, .answer(1))]), reader = try await Self.ran([first, other], ["Which room": .harmless])
        #expect(reader.asked.map(\.holds) == [.answer(0), .answer(1)], "\(reader)")
    }

    // MARK: The last page, read again

    /// A last page: its form, what it says, and the site's own record of it.
    final class LastPage: FillerPage {
        static let its = PageForm(handle: "f", method: .post, address: "", buttons: [], controls: [])
        var form: HeldForm?, says: [String]?, isWaiting = false, record: Commitment?, done: [String] = []
        /// What it does of itself once something came out, and then at each look at it.
        var follows: (LastPage) -> Void, later: [(LastPage) -> Void] = [], always: (LastPage) -> Void = { _ in }
        init(_ form: HeldForm, _ says: [String]?, _ record: Commitment, follows: @escaping (LastPage) -> Void) { (self.form, self.says, self.record, self.follows) = (form, says, record, follows) }

        func asHeld(_ form: PageForm) async throws -> HeldForm? {
            if !done.isEmpty { if later.isEmpty { always(self) } else { later.removeFirst()(self) } }
            return self.form
        }
        func takeOut(_ box: HeldBox, for answer: Int?, of _: PageForm) async throws -> Bool {
            done.append("take out \(box.place)")
            form?.boxes[box.place].holds = answer.map(BoxValue.answer)
            form?.boxes[box.place].isSites = false
            follows(self)
            return true
        }
        func words() async throws -> [String]? { says }
        func listens() async throws { done.append("listens") }
        func origin() async throws -> String { "" }
        func forms() async throws -> [PageForm] { [] }
        func fill(_ fill: Fill) async throws {}
        func readBack(_ control: FormControl) async throws -> ReadBack { throw CancellationError() }
        func isValid(_ form: PageForm) async throws -> Bool { false }
        func again(_ form: PageForm) async throws -> PageForm { form }
        func submit(_ form: PageForm, timeout: Duration) async throws -> EndpointAnswer { throw CancellationError() }
        func close() async {}
    }

    static func costs(_ minor: Int, _ more: Fact...) -> Commitment { Commitment(facts: [Fact("Total", .money(Money(minorUnits: minor, currency: "USD")), origin: .site)] + more) }
    static let says = ["Your visit", "Table for 4", "Cover, $9", "Total $49.00"]
    /// A clock that stands still but where somebody waits by it, and then it's that late at once: how long anything takes on this Mac is nothing to it.
    final class Moved: Clock {
        struct Instant: InstantProtocol {
            var since: Duration
            func advanced(by duration: Duration) -> Instant { Instant(since: since + duration) }
            func duration(to other: Instant) -> Duration { other.since - since }
            static func < (one: Instant, other: Instant) -> Bool { one.since < other.since }
        }
        private let at = Mutex(Instant(since: .zero))
        var now: Instant { at.withLock { $0 } }
        let minimumResolution = Duration.zero
        func sleep(until deadline: Instant, tolerance: Duration?) async throws {
            try Task.checkCancellation()
            at.withLock { $0 = max($0, deadline) }
        }
    }

    /// What stands on the sheet of a last page with a cover ticked for $9, what of it goes on to the rule, and why the run ends, if it does.
    static func last(_ box: HeldBox = box(cover, row: priced), words: [String]? = says, _ record: Commitment = costs(4900), clock: Moved = Moved(), prepare: (LastPage) -> Void = { _ in },
                     follows: @escaping (LastPage) -> Void = { _ in }) async -> (lines: [Line], reread: Commitment?, stop: String?, done: [String], said: String) {
        let page = LastPage(form([box, Self.box(Hold.people, .text("4"), isSites: false, field: "p")]), words, record, follows: follows)
        prepare(page)
        let sets = TakesOut(Says(["Cover, $9": .unasked(instead: nil), "Cover": .unasked(instead: nil), "Your card": .unasked(instead: 1)]), clock: clock)
        try? await sets.clear(page, LastPage.its, Hold.home([:]).asked, signalled: record) { page.record }
        var stop: String?
        do { try sets.hasReadTheLast() } catch { stop = "\(error)" }
        return (sets.ofTheLast, sets.reread, stop, page.done, sets.said)
    }

    @Test("Once something came out on the last page it's read again when it has come to rest, and only that goes on: a total that fell with it, whenever that comes, and one that didn't, which the top of the sheet says")
    func readAgain() async throws {
        let out = Line("Cover, $9", "No", .takenOut, was: "Yes"), same = Line("Cover, $9", "No", .takenOutSameTotal, was: "Yes")
        func falls(_ page: LastPage) { (page.says, page.record) = (["Your visit", "Table for 4", "Cover, $9", "Total $40.00"], Self.costs(4000)) }
        let fell = await Self.last(follows: falls)
        #expect(fell.lines == [out] && fell.reread == Self.costs(4000) && fell.stop == nil && fell.done == ["listens", "take out 0"] && fell.said.hasSuffix("; the last page read again after a change"), "\(fell)")
        // It's still asking its site when it's first looked at, and says the new total only then.
        let late = await Self.last(prepare: { $0.later = [{ _ in }, { _ in }, { _ in }, { _ in }, { _ in }, { falls($0); $0.isWaiting = false }] }, follows: { $0.isWaiting = true })
        #expect(late.lines == [out] && late.reread == Self.costs(4000) && late.stop == nil, "\(late)")
        let stays = await Self.last()
        #expect(stays.lines == [same] && stays.reread == Self.costs(4900) && stays.stop == nil && stays.said.hasSuffix(", its amounts as they were"), "\(stays)")
        let more = await Self.last(follows: { $0.says?.append("Taken off") })
        #expect(more.lines == [same] && more.stop == nil, "\(more)")
        let card = await Self.last(Self.box(Self.card, .answer(0), row: Self.cardPriced))
        #expect(card.lines == [Line("Your card", "Post, free", .takenOutSameTotal, was: "Courier, $14")] && card.stop == nil, "\(card)")
        // Nothing with a price came out, or the page names no amount: there's nothing to say of a total.
        let free = await Self.last(Self.box(Self.cover)), none = await Self.last(words: ["Your visit"], Commitment(facts: [Fact("Table for", .count(4), origin: .site)]))
        #expect(free.lines == [Line("Cover", "No", .takenOut, was: "Yes")] && free.stop == nil && none.lines == [out] && none.stop == nil, "\(free) \(none)")
        // It ticks the box again once nobody looks: that's said, not that it's out.
        let back = await Self.last(prepare: { $0.later = [{ _ in }, { _ in }, { $0.form?.boxes[0].holds = .tick; $0.form?.boxes[0].isSites = true }] })
        #expect(back.lines == [Line("Cover, $9", "Yes", .unasked)] && back.stop == nil, "\(back)")
        // Or it puts another answer there than either was.
        var three = Self.card, dearer = Self.cardPriced
        (three.answers, dearer.answers) = (three.answers + ["By hand"], dearer.answers + ["By hand, $22"])
        let other = await Self.last(Self.box(three, .answer(0), row: dearer), prepare: { $0.later = [{ _ in }, { _ in }, { $0.form?.boxes[0].holds = .answer(2) }] })
        #expect(other.lines == [Line("Your card", "By hand, $22", .unasked)] && other.stop == nil, "\(other)")
        // Nothing came out: nothing's read again.
        let asks = await Self.last(Self.box(FormBox("Cover", .tick, isRequired: true), row: FormBox("Cover, $9", .tick, isRequired: true)))
        #expect(asks.lines == [Line("Cover, $9", "Yes", .unasked)] && asks.reread == nil && asks.done.isEmpty && asks.stop == nil, "\(asks)")
    }

    @Test("The run ends where the last page can't be read again, never comes to rest, has more changed in its form than what came out, or doesn't say what the site's own record says")
    func cannotReadAgain() async throws {
        let unread = "couldn't be read box by box", other = "more of the last page's form changed", apart = "don't say the same", rest = "didn't come to rest"
        let cases: [(String, String, (LastPage) -> Void)] = [
            ("the page names another total and the record doesn't", apart, { $0.says?[3] = "Total $40.00" }),
            ("the page names one more amount", apart, { $0.says?.append("Fee $2.00") }),
            ("the page says less", apart, { $0.says?.remove(at: 1) }),
            ("the record has another total and the page doesn't", apart, { $0.record = Self.costs(4000) }),
            ("the two have other totals", apart, { $0.says?[3] = "Total $41.00"; $0.record = Self.costs(4000) }),
            ("the site has no record any more", apart, { $0.record = nil }),
            ("another box holds something else", other, { $0.form?.boxes[1].holds = .text("5") }),
            ("another box came", other, { $0.form?.boxes.append(Self.box(Hold.room, nil, field: "r")) }),
            ("it goes elsewhere", other, { $0.form?.path = "/elsewhere" }),
            ("its form is gone", unread, { $0.form = nil }),
            ("its words are gone", rest, { $0.says = nil }),
        ]
        for (name, why, follows) in cases {
            let ran = await Self.last(follows: follows)
            #expect(ran.stop?.contains(name == "its form is gone" ? other : why) == true, "\(name): \(ran)")
        }
        let late = await Self.last(prepare: { $0.later = [{ _ in }, { _ in }, { $0.form?.boxes[1].holds = .text("5") }] })
        #expect(late.stop?.contains(other) == true, "\(late)")
        var turn = 0
        let clocks = [Moved(), Moved(), Moved()]
        let restless = await Self.last(clock: clocks[0], prepare: { $0.always = { turn += 1; $0.says?[0] = "\(turn)" } }), waits = await Self.last(clock: clocks[1], follows: { $0.isWaiting = true })
        #expect(restless.stop?.contains(rest) == true && waits.stop?.contains(rest) == true, "\(restless) \(waits)")
        // Neither is given up a moment before its time, nor waited for any longer; one that's at rest is looked at three times.
        let still = await Self.last(clock: clocks[2])
        #expect(still.stop == nil && clocks.map(\.now.since) == [TakesOut.rest.patience, TakesOut.rest.patience, TakesOut.rest.pause * 2] && TakesOut.rest.patience == .seconds(30), "\(clocks.map(\.now.since))")
        let wordless = await Self.last(words: nil)
        #expect(wordless.stop?.contains(unread) == true && wordless.done.isEmpty, "nothing is changed on a page that can't be read: \(wordless)")
    }

    @Test("An amount of the site's record stands on the page however its number is written, and no other does", arguments: [
        ("Total $1,234.50", 123_450, "USD", true), ("Total 1.234,50 €", 123_450, "EUR", true), ("Total 1 234,50 EUR", 123_450, "EUR", false), ("To pay: $40", 4_000, "USD", true), ("To pay: £40.00.", 4_000, "GBP", true),
        ("Total ¥1,200", 1_200, "JPY", true), ("Total $0.40", 40, "USD", true), ("Total $40", 40, "USD", false), ("Total $14.00", 4_000, "USD", false), ("Total $400.00", 4_000, "USD", false), ("4000 people", 4_000, "USD", false),
    ])
    func stands(_ line: String, _ minor: Int, _ currency: String, _ isThere: Bool) async throws {
        let ran = await Self.last(follows: { $0.says?[3] = line; $0.record = Commitment(facts: [Fact("Total", .money(Money(minorUnits: minor, currency: currency)), origin: .site)]) })
        #expect((ran.stop == nil) == isThere, "\(ran)")
    }

    @Test("Orchestrator: what the last page and its site say after something came out is what the rule, the page's reader and the sheet get, though nothing is left set on it")
    func goesOn() async throws {
        typealias Joined = JoinedRunTests
        let first = try Joined.moves(by: "Hour"), then = Array(try Joined.moves(by: "Day").suffix(Joined.onTheSecond))
        func ran(_ due: String, _ note: String) async throws -> (Joined.Ran, [PageQuestion]) {
            let pages = PageReadingRunTests.Reader(.init(answer: .asked), .init(answer: .asked), .init(answer: .asked), .init(answer: .asked), requests: 0)
            let its = try await FakeFillerPage.$follows.withValue({ browser in
                // Its site is told another answer of the second page's, and the page says so.
                let site = try #require(browser.url)
                try await browser.beside().load(try #require(URL(string: Joined.remarks.answersPath(1), relativeTo: site)?.absoluteURL), method: "POST", body: "many=3&due=\(due)&note=\(note)")
                try #require(browser.document.descendants.first { $0.name == "#text" && $0.text == "14 days" }).text = "Changed"
            }) { try await Joined.run(keeps: ["Charged by the"], record: [:], on: Joined.remarks, set: [KitSet(Self.sent)], pages: pages, sets: Says([Self.sent: .unasked(instead: nil)]), first: first, then: then) }
            return (its, pages.pages)
        }
        let (other, _) = try await ran("30", "")
        #expect(other.approved == 0 && other.submitted == 0 && other.report.contains("the rule once more"), "the ask gives them 14 days: \(other.report)")
        let (goes, pages) = try await ran("14", "Paper")
        #expect(goes.approved == 1 && goes.signed.contains { $0.label == "Note" && $0.value.shown == "Paper" } && goes.committed?.contains("Note: Paper") == true && goes.alsoSent.isEmpty, "\(goes.signed) \(goes.report)")
        #expect(pages.first.map { "\($0)".contains("Paper") } == false && pages.last.map { "\($0)".contains("Paper") } == true, "\(pages.count)")
    }

    static let sent = "Reminder letter"
    @Test("Orchestrator: on the last page's own form what nobody asked for comes out before anybody's asked to approve, on a site's own pages and on an outline; what a form on an outline had set and went with stands at the top of the sheet", arguments: [false, true], [false, true])
    func onTheLastPage(_ outlined: Bool, _ isOn: Bool) async throws {
        typealias Joined = JoinedRunTests
        let first = try Joined.moves(by: "Hour"), then = Array(try Joined.moves(by: "Day").suffix(Joined.onTheSecond)), reader = Says([Self.sent + ", $6": .unasked(instead: nil), "Colour": .harmless])
        let ran = try await FakeFormHold.$more.withValue({ form in
            form.boxes.contains { $0.asks?.question == "What is it for" } ? [HeldBox(place: form.boxes.count, asks: FormBox("Colour", .words), holds: .text("red"), field: "colour", sends: "red"),
                                                                            HeldBox(place: form.boxes.count + 1, asks: FormBox("Seal", .tick), holds: .tick, field: "seal", sends: "on")] : []
        }) { try await FakeFillerPage.$beside.withValue([Self.sent: "$6"]) {
            outlined ? try await Joined.run(Hand.invoice, Hand.invoiced, keeps: [], record: [:], on: Joined.listed, set: [KitSet(Self.sent)], inside: MaskedRunTests.Going(), sets: isOn ? reader : nil)
                : try await Joined.run(keeps: ["Charged by the"], record: [:], on: Joined.site, set: [KitSet(Self.sent)], sets: isOn ? reader : nil, first: first, then: then)
        } }
        let out = Line(Self.sent + ", $6", "No", .takenOut, was: "Yes"), seal = Line("Seal", "Yes", .unasked), colour = Line("Colour", "red", .site)
        #expect(ran.approved == 1 && ran.beside.last?.map(\.entered) == (isOn ? [seal, colour, out] : [colour, Line("Seal", "Yes", .site)]), "\(ran.beside)\n\(ran.report)")
        #expect(ran.signed.contains { $0.label.hasPrefix(Self.sent) } == !isOn && ran.alsoSent == (isOn ? [] : [Self.sent]), "\(ran.signed) \(ran.alsoSent)\n\(ran.report)")
        #expect(ran.report.contains("what the site had set by itself: 3 looked at; 1 stay, 1 taken out, 1 at the top of the sheet") == isOn && AgentRunTests.unexpected(ran.report).isEmpty, "\(ran.report)")
        #expect(!ran.report.contains("Seal") && !(ran.outside + ran.home).contains { $0.contains("Seal") || $0.contains("$6") }, "no report has the site's words, and no agent hears of them")
    }

    @Test("Orchestrator: where the last page's form can't be read box by box the run ends before anybody's asked to approve it")
    func unread() async throws {
        typealias Joined = JoinedRunTests
        let first = try Joined.moves(by: "Hour"), then = Array(try Joined.moves(by: "Day").suffix(Joined.onTheSecond)), reader = Says([Self.sent + ", $6": .unasked(instead: nil)])
        let ran = try await FakeFillerPage.$readsAsHeld.withValue(false) { try await Joined.run(keeps: ["Charged by the"], record: [:], on: Joined.site, set: [KitSet(Self.sent)], sets: reader, first: first, then: then) }
        #expect(ran.approved == 0 && ran.beside.isEmpty && ran.submitted == 0 && ran.report.contains("FAIL stopped early: the last page's form couldn't be read box by box"), "\(ran.beside)\n\(ran.report)")
    }

    @Test("Orchestrator: a run that's to take out what a site had set refuses to start where its forms aren't held")
    func refuses() async throws {
        let family = try GroundFamily.kit(GroundKitTests.form)
        await #expect(throws: Refusal.self) {
            _ = try await GeneralityTests.run(family, task: "Hire the small hall for 4 people.", ground: Ground.standard.adding(family)) { $0.takesOut = true }
        }
    }
}
