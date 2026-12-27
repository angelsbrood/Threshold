import Foundation
import Outline
@testable import Outlined
import Testing

/// Milestone 9 (track C, 2026-12-25): the things a page lists as links of their own, in no list of its own, found together by where they stand.
/// Each with its mutation caught.
@MainActor
struct ListedLinksTests {
    typealias T = OutlineHandlersTests

    static func link(_ text: String, _ target: String, _ beside: String?, when: String? = nil) -> PageElement {
        PageElement(kind: .link, text: text, structure: PageStructure(when: when, target: target, beside: beside))
    }

    static func heading(_ text: String, _ level: UInt8 = 1) -> PageElement { PageElement(kind: .heading(level: level), text: text) }

    /// A page of three things, each a card, the last under a heading of its own, with the site's own link home.
    static var cards: [PageElement] {
        [link("Home", "/", nil), heading("Who does what"), link("Ode", "/item/ode", "Roofs only"), link("Fenn", "/item/fenn", "Gates and fences"), heading("Further away", 2), link("Marl", "/item/marl", "")]
    }

    /// The things of the page's list, each once, and every link to one; nil for no list.
    static func things(_ elements: [PageElement], path: String = "/", names: (@MainActor (String) -> Bool)? = nil) throws -> (things: [String], links: [String])? {
        let handlers = try T.handlers(deciders: .init(offered: { _ in .unchecked })), page = PageRead(origin: "http://site.test", path: path, elements: elements)
        handlers.deciders.names = names
        let lone = try handlers.find(page).filter(\.lone).enumerated().map { (key: "\($0)", item: $1) }
        func words(_ its: [(key: String, item: OutlineHandlers.Found)]) -> [String] { its.map { elements[$0.item.options[0]].text } }
        return handlers.things(lone, on: page).map { (words($0.things), words($0.links)) }
    }

    @Test("Links in a row of like parts are the things of one list, each once however often it's linked, and the page's other links aren't")
    func one() throws {
        let its = try #require(try Self.things(Self.cards + [Self.link("More", "/item/ode", "Roofs only")]))
        #expect(its.things == ["Ode", "Fenn", "Marl"] && its.links == ["Ode", "Fenn", "Marl", "More"])
        // The site's records name three of four: those are the list.
        #expect(try Self.things(Self.cards + [Self.link("News", "/news", "Spring")]) { $0.hasPrefix("/item/") }?.things == ["Ode", "Fenn", "Marl"])
    }

    @Test("No list: one thing alone, links in no row of like parts, times, addresses no record of the site's names, or things beside one of the site's own on its page")
    func noList() throws {
        let one = [Self.cards[1], Self.cards[2]], loose = [Self.link("Ode", "/item/ode", nil), Self.link("Fenn", "/item/fenn", nil)]
        let times = [Self.link("9:00", "/slot/1", "", when: "2026-12-28T09:00"), Self.link("10:00", "/slot/2", "", when: "2026-12-28T10:00")]
        for elements in [one, loose, times, [Self.cards[2], Self.link("Read more", "/item/ode", "Roofs only")]] { #expect(try Self.things(elements) == nil) }
        let items: @MainActor (String) -> Bool = { $0.hasPrefix("/item/") }
        #expect(try Self.things([Self.link("News", "/news", "Spring"), Self.link("About us", "/about", "Since 1990")], names: items) == nil)
        #expect(try Self.things(Self.cards, path: "/item/other", names: items) == nil && Self.things(Self.cards, path: "/other", names: items) != nil)
    }
}

extension PageReaderTests {
    @Test("A link in one of a row of like parts has the words shown beside it there, and no other link does: a menu's, a footer's, a table's or a list's own, or one alone")
    func beside() async throws {
        let read = try await Self.read("""
            <header><a href="/">Site</a></header><nav><div><a href="/a">A</a></div><div><a href="/b">B</a></div></nav>
            <h1>Who does what</h1>
            <section class="card"><h3><a href="/item/ode">Ode</a></h3><p class="muted">Roofs only · £40</p><button>Save</button><span style="display:none">hidden</span></section>
            <section class="card"><h3><a href="/item/fenn">Fenn</a></h3><p class="muted">Gates
               and <b>fences</b></p></section>
            <section class="note"><p>Call us. <a href="/help">Help</a></p></section>
            <ul><li><a href="/l1">One</a> first</li><li><a href="/l2">Two</a> second</li></ul>
            <footer><div><a href="/x">X</a> x</div><div><a href="/y">Y</a> y</div></footer>
            """)
        let links = Dictionary(uniqueKeysWithValues: read.filter { $0.kind == .link }.map { ($0.text, $0.structure.beside) })
        #expect(links["Ode"] == "Roofs only · £40" && links["Fenn"] == "Gates and fences")
        for name in ["Site", "A", "B", "Help", "One", "Two", "X", "Y"] { #expect(links[name] == .some(nil), "\(name)") }
        // The heading above a card's link is the list's: the card's own holds nothing but the link.
        let ode = try #require(read.firstIndex { $0.text == "Ode" && $0.kind == .link })
        #expect(OutlineHandlers.heading(above: ode, in: PageRead(origin: "", path: "/", elements: read)) == "Who does what")
    }
}
