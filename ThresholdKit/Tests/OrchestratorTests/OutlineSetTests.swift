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
    static func box(_ asks: FormBox?, _ holds: BoxValue?, row: FormBox? = nil, isSites: Bool = true, wasSet: Bool = true, isDetail: Bool = false, field: String = "n") -> HeldBox {
        HeldBox(place: 0, asks: asks, onSheet: row, holds: holds, isSites: isSites, wasSet: wasSet, isDetail: isDetail, field: field)
    }
    /// The page an agent typed on, with one box that's sent as `name` to `path`.
    static func page(_ name: String? = "n", path: String = "/visit") -> PageRead {
        PageRead(origin: "http://loom.threshold.test", path: "/start", elements: [
            PageElement(kind: .heading(level: 1), text: "Your visit"),
            PageElement(kind: .field(.number), text: "Tickets", value: .none, structure: PageStructure(control: "number", form: 0, name: name, action: path)),
        ])
    }
    /// What the sheet has once `forms` went, and the agent inside typed `typed` where home's reader gives `picked`.
    static func lines(_ forms: [HeldForm], typed: String? = nil, picked: String = "6 people", on page: PageRead = page(), last: Commitment? = nil) async throws -> [Line]? {
        let watch = FormWatch(), typing = TypedAtHome(Hold.home(["Tickets": BoxPick(words: picked)]), forms: watch) { true }
        if let typed { _ = try await typing.reads(typed, page.elements[1], on: page) }
        forms.forEach(watch.heard)
        return typing.beside(last)?.entered
    }

    @Test("What the site had set and nobody touched is a line of the site's, with the words of its row; what somebody changed is theirs, by whether the ask says it; a search's, a detail's and what goes empty have none")
    func whose() async throws {
        #expect(try await Self.lines([Self.form([Self.box(Self.cover, .tick, row: Self.priced)])]) == [Line("Cover, $9", "Yes", .site)])
        #expect(try await Self.lines([Self.form([], drawn: [Self.box(nil, .tick, row: Self.priced)])]) == [Line("Cover, $9", "Yes", .site)])
        let room = Hold.room
        #expect(try await Self.lines([Self.form([Self.box(room, .answer(1), isSites: false)])]) == [Line("Which room", "North room", .said)])
        #expect(try await Self.lines([Self.form([Self.box(room, .answer(0), isSites: false)])]) == [Line("Which room", "South room", .chosen)])
        for form in [Self.form([Self.box(Self.cover, .tick, row: Self.priced)], isSearch: true), Self.form([Self.box(Self.cover, nil, isSites: false)]),
                     Self.form([Self.box(Self.tickets, .text(""), isDetail: true)]), Self.form([Self.box(Self.tickets, .text("4"), isSites: false, wasSet: false)])] {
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

    @Test("The answer to what a form needed and nobody had said has the words of its box's row too, where the page has one such box; where it has two, its own line stays")
    func answered() async throws {
        let row = FormBox("Tickets, $12 each", .number), sent = Self.form([Self.box(Self.tickets, .text("4"), row: row, isSites: false, wasSet: false)])
        for boxes in [1, 2] {
            var page = Self.page()
            if boxes == 2 { page.elements.append(PageElement(kind: .field(.number), text: "Tickets", value: .none, structure: PageStructure(control: "number", form: 1, name: "m", action: "/other"))) }
            var home = Hold.home()
            home.person = Hold.Person([4])
            let watch = FormWatch(), typing = TypedAtHome(home, forms: watch) { true }
            _ = try await typing.answers(to: OutlineHandlers.OpenBoxes([.init("Tickets")], of: 0, on: page), on: page)
            watch.heard(sent)
            #expect(typing.beside(nil)?.entered == [boxes == 1 ? Line("Tickets, $12 each", "4", .said) : Line("Tickets", "4", .said)])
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
