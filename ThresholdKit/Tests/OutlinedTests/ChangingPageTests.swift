import Foundation
import Outline
@testable import Outlined
import Testing

/// Milestone 9 (review 3, finding 2): a page may change what it asks once it has an answer, or
/// while the person is deciding. Each choice is made on the page as it reads then, found by its own
/// words, and never by the place it had.
@MainActor
struct ChangingPageTests {
    typealias Handlers = OutlineHandlers
    typealias Reopened = ReopenedPageTests

    /// A page whose clicks choose an option, and which `changes` after each.
    final class Page: OutlineSite {
        var page: PageRead
        var clicked: [String] = []
        var changes: (inout [PageElement], String) -> Void

        init(_ elements: [PageElement], _ changes: @escaping (inout [PageElement], String) -> Void = { _, _ in }) {
            page = PageRead(origin: OutlineHandlersTests.origin, path: "/book", elements: elements)
            self.changes = changes
        }
        func read() async throws -> PageRead { page }
        func click(_ element: Int) async throws {
            let words = page.elements[element].text, group = page.elements[element].structure.group
            clicked.append(words)
            for index in page.elements.indices where page.elements[index].structure.group == group { page.elements[index].value = .selected(index == element) }
            changes(&page.elements, words)
        }
        func focus(_ element: Int) async throws {}
        func insert(_ text: String) async throws {}
        func press(_ key: OutlineKey) async throws {}
        func settle() async throws -> Bool { false }
    }

    static func group(_ words: [String], _ number: Int, _ question: String) -> [PageElement] { Reopened.options(words, group: number, legend: question) }

    /// Picks the first option of those in `wanted`, in its order, and keeps what it was asked.
    static func handlers(_ asked: Reopened.Asked, _ wanted: [String], during: @escaping (Handlers.Choice) -> Void = { _ in }) throws -> Handlers {
        try OutlineHandlersTests.handlers(deciders: .init(pick: { choice in
            asked.choices.append(choice)
            during(choice)
            return wanted.lazy.compactMap { choice.options.firstIndex(of: $0) }.first.map { Handlers.Pick(index: $0, by: .person) }
        }))
    }

    @Test("One choice that rewrites another's options in place: the second is asked with the words it has then, and what's clicked is what was picked")
    func rewritesAnother() async throws {
        let asked = Reopened.Asked(), handlers = try Self.handlers(asked, ["Sabran", "Tolva", "Ilvane"])
        let site = Page(Self.group(["Ferrowyn", "Sabran"], 0, "Quillon") + Self.group(["Merrin", "Ilvane"], 1, "Corvanne")) { elements, words in
            if words == "Sabran" { (elements[2].text, elements[3].text) = ("Tolva", "Osk") }
        }
        let after = try await handlers.run(on: site.page, site: site)
        #expect(asked.choices.map(\.options) == [["Ferrowyn", "Sabran"], ["Tolva", "Osk"]])
        #expect(site.clicked == ["Sabran", "Tolva"] && Reopened.chosen(after) == ["Sabran", "Tolva"])
        #expect(after.elements.map(\.value) == [.selected(false), .selected(true), .selected(true), .selected(false)])
    }

    @Test("A question that comes only once another is answered is asked too, wherever on the page it comes; one that goes is let go", arguments: [0, 2])
    func revealsAnother(at place: Int) async throws {
        let asked = Reopened.Asked(), handlers = try Self.handlers(asked, ["Sabran", "Tolva"])
        let site = Page(Self.group(["Ferrowyn", "Sabran"], 0, "Quillon")) { elements, words in
            if words == "Sabran" { elements.insert(contentsOf: Self.group(["Merrin", "Tolva"], 1, "Corvanne"), at: place) }
        }
        let after = try await handlers.run(on: site.page, site: site)
        #expect(site.clicked == ["Sabran", "Tolva"] && Set(Reopened.chosen(after)) == ["Sabran", "Tolva"] && asked.choices.count == 2)
        site.page.elements.removeSubrange(place..<place + 2)
        #expect(Reopened.chosen(try await handlers.run(on: site.page, site: site)) == ["Sabran"] && asked.choices.count == 2 && site.clicked.count == 2)
    }

    @Test("A page that changes while the person decides: the option they picked is found where it is now, and is asked about again when it's gone")
    func changesMeanwhile() async throws {
        for (then, clicked, times) in [(["Ilvane", "Ferrowyn", "Sabran"], "Sabran", 1), (["Ferrowyn", "Ilvane"], "Ilvane", 2)] {
            let asked = Reopened.Asked(), site = Page(Self.group(["Ferrowyn", "Sabran"], 0, "Quillon"))
            let handlers = try Self.handlers(asked, ["Sabran", "Ilvane"]) { _ in
                if asked.choices.count == 1 { site.page.elements = Self.group(then, 0, "Quillon") }
            }
            let after = try await handlers.run(on: site.page, site: site)
            #expect(site.clicked == [clicked] && Reopened.chosen(after) == [clicked] && asked.choices.count == times)
        }
    }

    @Test("A page that changes its options each time the person answers stops the run, with nothing clicked and no third ask")
    func neverSettles() async throws {
        let asked = Reopened.Asked(), site = Page(Self.group(["Ferrowyn", "Sabran 0"], 0, "Quillon"))
        let handlers = try OutlineHandlersTests.handlers(deciders: .init(pick: { choice in
            asked.choices.append(choice)
            site.page.elements = Self.group(["Ferrowyn", "Sabran \(asked.choices.count)"], 0, "Quillon")
            return Handlers.Pick(index: 1, by: .person)
        }))
        await #expect(throws: Handlers.Stop(description: "the page kept changing under the handlers")) { try await handlers.run(on: site.page, site: site) }
        #expect(site.clicked.isEmpty && asked.choices.count == 2)
    }

    @Test("A choice that empties another gets it back once; two that empty each other stop the run")
    func emptiesAnother() async throws {
        func emptied(_ elements: inout [PageElement], _ group: Int) {
            for index in elements.indices where elements[index].structure.group == group { elements[index].value = .selected(false) }
        }
        let page = Self.group(["Ferrowyn", "Sabran"], 0, "Quillon") + Self.group(["Merrin", "Tolva"], 1, "Corvanne")
        let once = Page(page) { elements, words in if words == "Tolva" { emptied(&elements, 0) } }
        let handlers = try Self.handlers(Reopened.Asked(), ["Sabran", "Tolva"])
        #expect(Reopened.chosen(try await handlers.run(on: once.page, site: once)) == ["Sabran", "Tolva"])
        #expect(once.clicked == ["Sabran", "Tolva", "Sabran"] && once.page.elements.map(\.value) == [.selected(false), .selected(true), .selected(false), .selected(true)])

        let both = Page(page) { elements, words in emptied(&elements, words == "Tolva" ? 0 : 1) }
        await #expect(throws: Handlers.Stop(description: "the page didn't take back a choice made on it earlier")) {
            try await Self.handlers(Reopened.Asked(), ["Sabran", "Tolva"]).run(on: both.page, site: both)
        }
    }

    @Test("A page that writes its question another way once it's answered isn't asked again, then or when it's opened again")
    func rewritesItsQuestion() async throws {
        let asked = Reopened.Asked(), handlers = try Self.handlers(asked, ["Sabran"])
        let first = Self.group(["Ferrowyn", "Sabran"], 0, "Quillon")
        let site = Page(first) { elements, words in for index in elements.indices { elements[index].structure.legend = "Quillon: \(words)" } }
        for _ in 0..<2 { #expect(Reopened.chosen(try await handlers.run(on: site.page, site: site)) == ["Sabran"]) }
        #expect(site.clicked == ["Sabran"] && asked.choices.count == 1)
        site.page.elements = first
        #expect(Reopened.chosen(try await handlers.run(on: site.page, site: site)) == ["Sabran"])
        #expect(site.clicked == ["Sabran", "Sabran"] && asked.choices.count == 1 && handlers.madeAgain == 1)
    }

    @Test("The item the person picked, listed again as a form's options, is chosen on the page and not only marked; with it gone nothing is")
    func pickedItem() async throws {
        for (words, clicked) in [(["Ferrowyn", "Sabran"], ["Sabran"]), (["Ferrowyn", "Ilvane"], [])] {
            let handlers = try OutlineHandlersTests.handlers(deciders: .init(listing: { .picked($0.options.firstIndex(of: "Sabran")) }))
            let site = Page(Self.group(words, 0, "Quillon"))
            for _ in 0..<2 { #expect(Reopened.chosen(try await handlers.run(on: site.page, site: site)) == clicked) }
            #expect(site.clicked == clicked)
        }
    }

    @Test("A page that goes to another address when a choice is made stops the run")
    func goesElsewhere() async throws {
        final class Moving: OutlineSite {
            var page: PageRead
            init(_ page: PageRead) { self.page = page }
            func read() async throws -> PageRead { page }
            func click(_ element: Int) async throws { page.path = "/other" }
            func focus(_ element: Int) async throws {}
            func insert(_ text: String) async throws {}
            func press(_ key: OutlineKey) async throws {}
            func settle() async throws -> Bool { true }
        }
        let moving = Moving(PageRead(origin: OutlineHandlersTests.origin, path: "/book", elements: Self.group(["Ferrowyn", "Sabran"], 0, "Quillon")))
        await #expect(throws: Handlers.Stop(description: "the page changed under a handler")) {
            try await Self.handlers(Reopened.Asked(), ["Sabran"]).run(on: moving.page, site: moving)
        }
    }
}
