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

    @Test("The outside agent learns nothing: what's set is read beside what it was told alone, and stays with it at work; where that doesn't settle it, its gate is shut before anything at home is read or comes out")
    func outside() async throws {
        let stays = try await Self.ran([Self.form([Self.box(Self.cover)])], ["Cover": .harmless], gate: true)
        #expect(stays.shut.isEmpty && stays.done == ["goes"] && stays.asked.map(\.asked.notes) == [[]] && stays.asked.map(\.asked.ask) == [Hold.told], "\(stays)")
        for says in [["Cover": SetReading.unasked(instead: nil)], ["Cover": .unsure], [:]] {
            let ran = try await Self.ran([Self.form([Self.box(Self.cover)])], says, gate: true)
            #expect(ran.shut.map(\.done) == [0] && ran.shut.map(\.asked) == [1] && ran.asked.map(\.asked.notes) == [[], [Hold.note]] && ran.log.map(\.ended) == [.set], "\(ran)")
            #expect(ran.done == (says["Cover"] == .unasked(instead: nil) ? ["take out 0", "goes"] : ["goes"]))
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
        // A box the site now needs is filled in from what was said, or the run ends for it.
        let needs = try await Self.ran([Self.form([Self.box(Self.cover)])], ["Cover": .unasked(instead: nil)], picks: ["How many people": BoxPick(words: "6 people")]) { page in
            page.changes = { form in if form.boxes.count == 1 { form.boxes = Self.form([form.boxes[0], Self.box(Hold.people, nil, field: "p")]).boxes } }
        }
        #expect(needs.done == ["take out 0", "enter 1", "goes"], "\(needs)")
        // The page ticks it again by itself: once is enough, and it's said.
        let back = try await Self.ran([Self.form([Self.box(Self.cover)])], ["Cover": .unasked(instead: nil)]) { page in page.changes = { $0.boxes[0].holds = .tick; $0.boxes[0].isSites = true } }
        #expect(back.done == ["take out 0", "put back 0", "goes"] && back.lines == [Line("Cover", "Yes", .unasked)], "\(back)")
        let refused = try await Self.ran([Self.form([Self.box(Self.card, .answer(0))])], ["Your card": .unasked(instead: 1)]) { $0.refused = [0] }
        #expect(refused.done == ["take out 0 for 1", "put back 0", "goes"] && refused.lines == [Line("Your card", "Courier", .unasked)], "\(refused)")
    }

    @Test("A form that comes back is looked at as it then is: set again, it comes out again; left out, its line stays; with something else set, that's looked at anew")
    func comesBack() async throws {
        let set = Self.form([Self.box(Self.cover)]), unasked = ["Cover": SetReading.unasked(instead: nil)], line = [Line("Cover", "No", .takenOut, was: "Yes")]
        let twice = try await Self.ran([set, set], unasked)
        #expect(twice.done == ["take out 0", "goes", "take out 0", "goes"] && twice.lines == line && twice.asked.count == 1, "\(twice)")
        let left = try await Self.ran([set, Self.form([Self.box(Self.cover, nil)])], unasked)
        #expect(left.done == ["take out 0", "goes", "goes"] && left.lines == line, "\(left)")
        let first = Self.form([Self.box(Hold.room, .answer(0))]), other = Self.form([Self.box(Hold.room, .answer(1))]), reader = try await Self.ran([first, other], ["Which room": .harmless])
        #expect(reader.asked.map(\.holds) == [.answer(0), .answer(1)], "\(reader)")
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
