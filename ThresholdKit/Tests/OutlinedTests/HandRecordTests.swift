import Foundation
import Outline
@testable import Outlined
import Testing

/// Milestone 9, the mask (the planner, 2026-12-25): the hand's own record of what it enters, which row 18 reads.
@MainActor @Suite("What the hand records as it enters it")
struct HandRecordTests {
    typealias Kit = OutlineHandlersTests

    /// A page that writes an amount its own way once it's typed, and can lose what was chosen.
    final class Page: OutlineSite {
        var page: PageRead
        var record: [OutlineHandlers.Entry]?
        var handlers: OutlineHandlers?
        private var focused: Int?
        init(_ elements: [PageElement]) { page = PageRead(origin: Kit.origin, path: "/form", elements: elements) }
        func read() async throws -> PageRead { page }
        func click(_ element: Int) async throws {
            record = handlers?.entered
            page.elements[element].value = .selected(true)
        }
        func focus(_ element: Int) async throws { focused = element }
        func insert(_ text: String) async throws { if let focused { page.elements[focused].value = .text(text == "1200" ? "1,200" : text) } }
        func set(_ value: String, in element: Int) async throws -> Bool { page.elements[element].value = .text(value); return true }
        func press(_ key: OutlineKey) async throws {}
        func settle() async throws -> Bool { false }
    }

    static func option(_ text: String, _ name: String?) -> PageElement {
        PageElement(kind: .option, text: text, value: .selected(false), structure: PageStructure(control: "radio", form: 0, group: 0, legend: "Ferrowyn", name: name, sends: "v-" + text, action: "/answers"))
    }

    @Test("An option is on record before it's clicked, by its form, its field, what it sends and who decided; put back on a page that lost it, it's entered again")
    func anOption() async throws {
        let site = Page([Self.option("Quillon", "work"), Self.option("Merrow", "work")])
        let handlers = try Kit.handlers(deciders: .init(pick: { _ in OutlineHandlers.Pick(index: 1, by: .localLayer) }))
        site.handlers = handlers
        _ = try await handlers.run(on: site.page, site: site)
        let entry = try #require(handlers.entered.first)
        #expect(handlers.entered.count == 1 && site.record == handlers.entered && entry.place == .field(form: "/answers", name: "work") && entry.value == "v-Merrow" && entry.shown == "Merrow" && entry.by == .localLayer && entry.at <= Date())
        site.page.elements[1].value = .selected(false)
        _ = try await handlers.run(on: site.page, site: site)
        #expect(handlers.entered.map(\.value) == ["v-Merrow", "v-Merrow"])
        _ = try await handlers.run(on: site.page, site: site)
        #expect(handlers.entered.count == 2, "looked at again, nothing is entered")
    }

    @Test("What a page calls each option whose form sends a code is on record, by its field, on every page read and whether or not one is picked; an option that sends its own words, or nothing, has none")
    func codes() async throws {
        let site = Page([Self.option("Quillon", "work"), Self.option("Merrow", "work"), Self.option("Loose", nil)]), handlers = try Kit.handlers(deciders: .init())
        site.page.elements.append(PageElement(kind: .option, text: "Page", value: .selected(false), structure: PageStructure(control: "radio", form: 0, group: 1, legend: "Billed by", name: "by", sends: "Page", action: "/answers")))
        _ = try? await handlers.run(on: site.page, site: site)
        let first: Set = [OutlineHandlers.Code(field: "work", value: "v-Quillon", words: "Quillon"), OutlineHandlers.Code(field: "work", value: "v-Merrow", words: "Merrow")]
        #expect(handlers.codes == first && handlers.entered.isEmpty)
        site.page.elements = [Self.option("Sable", "by")]
        _ = try? await handlers.run(on: site.page, site: site)
        #expect(handlers.codes == first.union([OutlineHandlers.Code(field: "by", value: "v-Sable", words: "Sable")]))
    }

    @Test("What's typed in a box is on record as the page then writes it, a day's box too; one the page gives no name isn't, nor what the site had set")
    func aBox() async throws {
        func field(_ kind: OutlineFieldKind, _ name: String?, _ value: String = "") -> PageElement {
            PageElement(kind: .field(kind), text: "Quillon", value: .text(value), structure: PageStructure(control: kind == .date ? "date" : "text", form: 0, name: name, action: "/answers"))
        }
        func entered(_ element: PageElement, _ words: String?) async throws -> [OutlineHandlers.Entry] {
            let site = Page([element]), handlers = try Kit.handlers(deciders: .init(value: { _, _, _ in words.map { .fill($0) } }))
            _ = try await handlers.run(on: site.page, site: site)
            return handlers.entered
        }
        let amount = try await entered(field(.number, "amount"), "1200"), day = try await entered(field(.date, "day"), "2026-12-21")
        #expect(amount.map(\.value) == ["1,200"] && amount.map(\.place) == [.field(form: "/answers", name: "amount")] && day.map(\.value) == ["2026-12-21"])
        #expect(try await entered(field(.number, nil), "1200").isEmpty)
        #expect(try await entered(field(.number, "amount", "7"), nil).isEmpty)
    }

    @Test("Home's own words that go in a box in place of what an agent inside typed there are on record as the hand's; what it typed as home has it is its own")
    func typedAtHome() async throws {
        let list = WordList.interface, site = Page([PageElement(kind: .field(.text), text: "Note", value: .text(""), structure: PageStructure(control: "text", form: 0, name: "note", action: "/answers"))])
        let screen = OutlineScreen(site: site, list: list, origin: Kit.origin), handlers = OutlineHandlers(list: list, signInOrigin: nil, deciders: .init())
        screen.handlers = handlers
        _ = try await screen.screenshot()
        let at = try OutlineScreenTests.point(screen, 0)
        try await screen.act(.click(x: at.x, y: at.y, button: .left, count: 1))
        screen.reads = { typed, _, _ in typed == "Tolvane" ? (typed, .person) : (typed == "Quillon" ? "Merrow" : typed, .localLayer) }
        for words in ["Merrow", "Quillon"] {
            site.page.elements[0].focused = true
            _ = try await screen.act(.wait(milliseconds: 0))
            try await screen.act(.type(text: words))
            #expect(site.page.elements[0].value == .text("Merrow"))
        }
        #expect(handlers.entered.map(\.value) == ["Merrow"] && handlers.entered.map(\.place) == [.field(form: "/answers", name: "note")] && handlers.entered.map(\.by) == [.localLayer])
        // An answer of the person's is theirs, also where the agent typed the same.
        site.page.elements[0].focused = true
        _ = try await screen.act(.wait(milliseconds: 0))
        try await screen.act(.type(text: "Tolvane"))
        #expect(handlers.entered.map(\.value) == ["Merrow", "Tolvane"] && handlers.entered.last?.by == .person)
    }

    @Test("A link or a button marked for the agent is on record as it's marked, the link by its address on the site; another site's link isn't")
    func aLink() async throws {
        func entered(_ structures: [PageStructure], _ kind: OutlineKind) async throws -> [OutlineHandlers.Entry] {
            let site = Page(structures.enumerated().map { PageElement(kind: kind, text: "Ferrowyn \($0.offset)", structure: $0.element) })
            let handlers = try Kit.handlers(deciders: .init(pick: { _ in OutlineHandlers.Pick(index: 1, by: .code) }))
            let read = try await handlers.run(on: site.page, site: site)
            #expect(read.elements[1].handled == .chosenByThreshold && site.record == nil, "the agent presses it")
            return handlers.entered
        }
        let links = try await entered(["a", "b c?day=2"].map { PageStructure(group: 0, target: "times/" + $0.replacingOccurrences(of: " ", with: "%20")) }, .link)
        #expect(links.map(\.value) == ["/times/b%20c?day=2"] && links.map(\.place) == [.link] && links.map(\.by) == [.code])
        #expect(try await entered(["a", "b"].map { PageStructure(group: 0, target: "http://look.alike.test/" + $0) }, .link).isEmpty)
        let buttons = try await entered(["a", "b"].map { PageStructure(form: 0, group: 0, name: "start", sends: $0, action: "/choose") }, .button)
        #expect(buttons.map(\.value) == ["b"] && buttons.map(\.place) == [.field(form: "/choose", name: "start")])
    }
}
