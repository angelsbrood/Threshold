import Fields
import Foundation
import Handoff
import Local
@testable import Orchestrator
import Outline
import Outlined
import Testing

/// What the approval sheet has of the forms an outline's pages sent (milestone 9; the planner, 2026-12-26): what the site had set in them, and
/// the words it writes beside a box, by the rule of a held form's lines.
@Suite("What a site had set on an outline")
@MainActor
struct OutlineSetTests {
    typealias Hold = RunHoldTests
    typealias Line = SheetLines.Entered
    static let cover = FormBox("Cover", .tick), priced = FormBox("Cover, $9", .tick), tickets = FormBox("Tickets", .number)

    static func form(_ boxes: [HeldBox], drawn: [HeldBox] = [], isSearch: Bool = false, path: String = "/visit") -> HeldForm {
        HeldForm(page: "Your visit", origin: "http://loom.threshold.test", path: path, method: "POST", isSearch: isSearch, boxes: boxes, drawn: drawn)
    }
    static func box(_ asks: FormBox?, _ holds: BoxValue?, row: FormBox? = nil, isSites: Bool = true, wasSet: Bool = true, isDetail: Bool = false, field: String = "n", sends: String? = nil) -> HeldBox {
        HeldBox(place: 0, asks: asks, onSheet: row, holds: holds, isSites: isSites, wasSet: wasSet, isDetail: isDetail, field: field, sends: sends)
    }
    /// The page an agent typed on, with one box that's sent as `name` to `path`.
    static func page(_ name: String? = "n", path: String = "/visit") -> PageRead {
        PageRead(origin: "http://loom.threshold.test", path: "/start", elements: [
            PageElement(kind: .heading(level: 1), text: "Your visit"),
            PageElement(kind: .field(.number), text: "Tickets", value: .none, structure: PageStructure(control: "number", form: 0, name: name, action: path)),
        ])
    }
    /// What Threshold's own hand put in the box that's sent as `name` to `path`.
    static func put(_ value: String, by: OutlineHandlers.Decider, name: String = "n", path: String = "/visit") -> OutlineHandlers.Entry {
        OutlineHandlers.Entry(place: .field(form: path, name: name), value: value, by: by, at: .distantPast)
    }
    /// What the sheet has once `forms` went, and the agent inside typed `typed` where home's reader gives `picked`.
    static func lines(_ forms: [HeldForm], typed: String? = nil, picked: String = "6 people", on page: PageRead = page(), last: Commitment? = nil,
                      entered: [OutlineHandlers.Entry] = [], signedIn: [OutlineHandlers.Entry.Place] = []) async throws -> [Line]? {
        let watch = FormWatch(), typing = TypedAtHome(Hold.home(["Tickets": BoxPick(words: picked)]), forms: watch) { true }
        if let typed { _ = try await typing.reads(typed, page.elements[1], on: page) }
        forms.forEach(watch.heard)
        return typing.beside(last, entered: entered, signedIn: signedIn)?.entered
    }

    @Test("What the site had set and nobody touched is a line of the site's, with the words of its row; what somebody changed is theirs, by whether the ask says it; a search's, a detail's and what goes empty have none")
    func whose() async throws {
        #expect(try await Self.lines([Self.form([Self.box(Self.cover, .tick, row: Self.priced)])]) == [Line("Cover, $9", "Yes", .site)])
        #expect(try await Self.lines([Self.form([], drawn: [Self.box(nil, .tick, row: Self.priced)])]) == [Line("Cover, $9", "Yes", .site)])
        let room = Hold.room
        #expect(try await Self.lines([Self.form([Self.box(room, .answer(1), isSites: false)])]) == [Line("Which room", "North room", .said)])
        #expect(try await Self.lines([Self.form([Self.box(room, .answer(0), isSites: false)])]) == [Line("Which room", "South room", .chosen)])
        for form in [Self.form([Self.box(Self.cover, .tick, row: Self.priced)], isSearch: true), Self.form([Self.box(Self.cover, nil, isSites: false)]),
                     Self.form([Self.box(Self.tickets, .text(""), isDetail: true)]), Self.form([Self.box(Self.tickets, .text(""), isSites: false, wasSet: false, isDetail: true)]),
                     // A list that asks for one, such as a country, says which is chosen, as no box of words does.
                     Self.form([Self.box(room, .answer(0), isDetail: true)]), Self.form([Self.box(room, .answer(0), isSites: false, wasSet: false, isDetail: true)]),
                     Self.form([Self.box(Self.tickets, .text("4"), isSites: false, wasSet: false)], isSearch: true), Self.form([Self.box(Self.tickets, nil, wasSet: false)])] {
            #expect(try await Self.lines([form]) == nil, "\(form)")
        }
        #expect(try await Self.lines([]) == nil)
    }

    @Test("What the agent inside typed has one line, in the words of the box's row once its form went, as whose it was; typed as the site had it, it's the site's")
    func typed() async throws {
        let row = FormBox("Tickets, $12 each", .number)
        #expect(try await Self.lines([], typed: "6") == [Line("Tickets", "6", .said)])
        #expect(try await Self.lines([Self.form([Self.box(Self.tickets, .text("6"), row: row, isSites: false)])], typed: "6") == [Line("Tickets, $12 each", "6", .said)])
        #expect(try await Self.lines([Self.form([Self.box(Self.tickets, .text("6"), row: row, isSites: false, wasSet: false)])], typed: "6") == [Line("Tickets, $12 each", "6", .said)])
        #expect(try await Self.lines([Self.form([Self.box(Self.tickets, .text("6"), row: row)])], typed: "6") == [Line("Tickets, $12 each", "6", .site)])
    }

    @Test("An option home picked where the site had set nothing has a line, as whose it was: the person's where they gave it or the ask says it, a note's where home took it from one, and else chosen for them; what somebody put there after home isn't home's. Where the last page says it, none")
    func picked() async throws {
        func line(_ answer: Int, of box: FormBox = Hold.room, _ entered: [OutlineHandlers.Entry], last: Commitment? = nil) async throws -> [Line]? {
            try await Self.lines([Self.form([Self.box(box, .answer(answer), isSites: false, wasSet: false, sends: "v\(answer)")])], last: last, entered: entered)
        }
        let loom = FormBox("Your loom", .list, answers: ["Harrisville", "Ashford"]), south = { Line("Which room", "South room", $0) }, by = { Self.put("v0", by: $0) }
        #expect(try await line(0, [by(.person)]) == [south(.said)])
        #expect(try await line(1, [Self.put("v1", by: .localLayer)]) == [Line("Which room", "North room", .said)])
        for hand in [OutlineHandlers.Decider.localLayer, .code] { #expect(try await line(0, of: loom, [by(hand)]) == [Line("Your loom", "Harrisville", .note)]) }
        #expect(try await line(0, of: loom, []) == [Line("Your loom", "Harrisville", .chosen)], "an agent's own, which no note was read for")
        for entered in [[by(.code)], [by(.localLayer)], [], [Self.put("v1", by: .person)], [by(.person), Self.put("v1", by: .person)], [Self.put("v0", by: .person, name: "m")], [Self.put("v0", by: .person, path: "/other")]] {
            #expect(try await line(0, entered) == [south(.chosen)], "\(entered)")
        }
        #expect(try await line(0, [by(.person)], last: Commitment(facts: [Fact("Which room", .text("South room"), origin: .entered)])) == nil)
        // The ask says it, though the outside agent wasn't told.
        #expect(try await Self.lines([Self.form([Self.box(Self.tickets, .text("6"), isSites: false, wasSet: false)])]) == [Line("Tickets", "6", .said)])
    }

    @Test("Words the outside agent typed where the site had set nothing have a line, with the box's label and the words of its row, as the person's where the ask says them and else as chosen for them. Where the last page says them, none")
    func typedOutside() async throws {
        let note = FormBox("Note", .words), form = { Self.form([Self.box(note, .text($0), isSites: false, wasSet: false)]) }
        #expect(try await Self.lines([form("Ring the bell")]) == [Line("Note", "Ring the bell", .chosen)])
        #expect(try await Self.lines([form("the north room")]) == [Line("Note", "the north room", .said)])
        #expect(try await Self.lines([Self.form([Self.box(note, .text("Ring the bell"), row: FormBox("Note, $2", .words), isSites: false, wasSet: false)])]) == [Line("Note, $2", "Ring the bell", .chosen)])
        #expect(try await Self.lines([form("Ring the bell")], last: Commitment(facts: [Fact("Note", .text("Ring the bell"), origin: .entered)])) == nil)
        // A page that comes back with it, and goes again as it is.
        #expect(try await Self.lines([form("Ring the bell"), Self.form([Self.box(note, .text("Ring the bell"))])]) == [Line("Note", "Ring the bell", .chosen)])
    }

    @Test("The name Threshold signed in with has no line, whatever the site calls its box or where it gives it no name, once for each time it went in; any other box has its own")
    func signIn() async throws {
        let member = FormBox("Member", .words)
        func form(_ field: String = "id", path: String = "/enter") -> HeldForm { Self.form([Self.box(member, .text("loomhand"), isSites: false, wasSet: false, field: field)], path: path) }
        let its = [Line("Member", "loomhand", .chosen)], place = OutlineHandlers.Entry.Place.field(form: "/enter", name: "id")
        #expect(try await Self.lines([form()], signedIn: [place]) == nil)
        #expect(try await Self.lines([form("")], signedIn: [.field(form: "/enter", name: "")]) == nil)
        for other in [form("n"), form(path: "/visit")] { #expect(try await Self.lines([other], signedIn: [place]) == its) }
        #expect(try await Self.lines([form(), form("n")], signedIn: [place]) == its)
        #expect(try await Self.lines([form(), Self.form([], path: "/then"), form()], signedIn: [place]) == its)
    }

    @Test("Another box is never taken for the one typed in: one of another form, of another name, with none, or with something else in it. Then each has its own line: one too many, never one too few")
    func another() async throws {
        let mine = Line("Tickets", "6", .said), theirs = Line("Tickets", "6", .site)
        #expect(try await Self.lines([Self.form([Self.box(Self.tickets, .text("6"))], path: "/other")], typed: "6") == [mine, theirs])
        #expect(try await Self.lines([Self.form([Self.box(Self.tickets, .text("6"), field: "m")])], typed: "6") == [mine, theirs])
        #expect(try await Self.lines([Self.form([Self.box(Self.tickets, .text("6"), field: "")])], typed: "6", on: Self.page("")) == [mine, theirs])
        #expect(try await Self.lines([Self.form([Self.box(Self.tickets, .text("6"))])], typed: "6", on: Self.page(nil)) == [mine, theirs])
        #expect(try await Self.lines([Self.form([Self.box(Self.tickets, .text("2"))])], typed: "6") == [mine, Line("Tickets", "2", .site)])
    }

    @Test("Of a form that goes again only what went last stands, and what somebody wrote and the page gives back isn't the site's")
    func again() async throws {
        let first = Self.form([Self.box(Self.cover, .tick, row: Self.priced)])
        #expect(try await Self.lines([first, Self.form([Self.box(Self.cover, nil, isSites: false)])]) == nil)
        #expect(try await Self.lines([first, first]) == [Line("Cover, $9", "Yes", .site)])
        let back = [Self.form([Self.box(Hold.room, .answer(0), isSites: false)]), Self.form([Self.box(Hold.room, .answer(0))])]
        #expect(try await Self.lines(back) == [Line("Which room", "South room", .chosen)])
    }

    @Test("What the last page says itself has no line, unless it leaves the price of its row out")
    func saidThere() async throws {
        let form = Self.form([Self.box(Self.cover, .tick, row: Self.priced)])
        #expect(try await Self.lines([form], last: Commitment(facts: [Fact("Cover, $9", .yesNo(true), origin: .site)])) == nil)
        #expect(try await Self.lines([form], last: Commitment(facts: [Fact("Cover", .yesNo(true), origin: .site)])) == [Line("Cover, $9", "Yes", .site)])
    }

    @Test("The answer to what a form needed and nobody had said has the words of its box's row too, where the page has one such box; where it has two, its own line stays beside the form's: one too many, never one too few")
    func answered() async throws {
        let row = FormBox("Tickets, $12 each", .number), sent = Self.form([Self.box(Self.tickets, .text("4"), row: row, isSites: false, wasSet: false, sends: "4")])
        for boxes in [1, 2] {
            var page = Self.page()
            if boxes == 2 { page.elements.append(PageElement(kind: .field(.number), text: "Tickets", value: .none, structure: PageStructure(control: "number", form: 1, name: "m", action: "/other"))) }
            var home = Hold.home()
            home.person = Hold.Person([4])
            let watch = FormWatch(), typing = TypedAtHome(home, forms: watch) { true }
            _ = try await typing.answers(to: OutlineHandlers.OpenBoxes([.init("Tickets")], of: 0, on: page), on: page)
            watch.heard(sent)
            #expect(typing.beside(nil, entered: [Self.put("4", by: .person)])?.entered == (boxes == 1 ? [] : [Line("Tickets", "4", .said)]) + [Line("Tickets, $12 each", "4", .said)])
        }
    }

    @Test("Where a form went whose boxes couldn't be read the run ends before anybody's asked")
    func unread() throws {
        let watch = FormWatch(), typing = TypedAtHome(Hold.home(), forms: watch) { true }
        try typing.hasReadAll()
        try TypedAtHome(Hold.home()) { true }.hasReadAll()
        watch.heard(nil)
        #expect(throws: OutlineHandlers.Stop.self) { try typing.hasReadAll() }
    }
}
