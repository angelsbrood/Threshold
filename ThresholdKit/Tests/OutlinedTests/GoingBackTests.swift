import Foundation
import Outline
@testable import Outlined
import Testing

/// Milestone 9 (the planner, 2026-12-27): home goes back once from the last page, with one of the site's questions to answer another way. What
/// was decided before is decided the same again without anybody being asked, by the page's own words, and that one as it was put right.
@MainActor
struct GoingBackTests {
    typealias Handlers = OutlineHandlers
    typealias Reopened = ReopenedPageTests

    /// Two questions of one form, which holds what's chosen on it.
    static func form(_ first: [String] = ["Ferrowyn", "Sabran", "Ilvane"], _ second: [String] = ["Tallow", "Merrin"], posts: Bool = true) -> [PageElement] {
        (Reopened.options(first) + Reopened.options(second, group: 1, legend: "Orrel")).map { element in
            var element = element
            element.structure.posts = posts
            return element
        }
    }

    /// Handlers that chose `words` on `page`, and what they were asked.
    static func chose(_ words: Set<String>, on page: [PageElement], path: String = "/item", by: Handlers.Decider = .localLayer) async throws -> (handlers: Handlers, site: Reopened.Site, asked: Reopened.Asked) {
        let asked = Reopened.Asked(), site = Reopened.Site(page, path: path)
        let handlers = try OutlineHandlersTests.handlers(deciders: .init(pick: { choice in
            asked.choices.append(choice)
            return choice.options.firstIndex(where: words.contains).map { Handlers.Pick(index: $0, by: by) }
        }))
        _ = try await handlers.run(on: site.page, site: site)
        return (handlers, site, asked)
    }

    @Test("One question is answered another way, and the other as it was, whoever picked it; nobody is asked anything again, and both are on the page before it's marked")
    func oneAnotherWay() async throws {
        let (handlers, site, asked) = try await Self.chose(["Sabran", "Merrin"], on: Self.form(), by: .person)
        let shown = try #require(handlers.shown.first { $0.asked.heading == "Quillon" })
        #expect(handlers.shown.map(\.address) == ["/item", "/item"] && handlers.shown.map(\.asked.options) == [["Ferrowyn", "Sabran", "Ilvane"], ["Tallow", "Merrin"]])
        #expect(asked.choices.count == 2 && site.calls == ["click Sabran", "click Merrin"])
        handlers.goBack(putting: .init(shown, place: 2))
        site.open(Self.form())
        let after = try await handlers.run(on: site.page, site: site)
        #expect(asked.choices.count == 2 && site.calls.dropFirst(2) == ["click Ilvane", "click Merrin"])
        // The one put right is nobody's of theirs any more; the other still is.
        #expect(after.elements.filter { OutlineScreen.isChosen($0.handled) }.map(\.text) == ["Ilvane", "Merrin"] && after.elements.compactMap(\.handled).filter(OutlineScreen.isChosen) == [.chosenByThreshold, .chosenByYou])
        // Nothing of the run so far is off the record.
        #expect(handlers.fired.count == 4)
    }

    @Test("What was there before isn't guessed: an option that's gone, or a question asked in other words, is decided as on any page")
    func anotherPage() async throws {
        let (handlers, site, asked) = try await Self.chose(["Sabran", "Merrin", "Corvanne"], on: Self.form())
        handlers.goBack(putting: .init(try #require(handlers.shown.first), place: 2))
        site.open(Self.form(["Ferrowyn", "Sabran", "Ilvane"], ["Tallow", "Corvanne"]))
        _ = try await handlers.run(on: site.page, site: site)
        #expect(asked.choices.map(\.heading) == ["Quillon", "Orrel", "Orrel"] && site.calls.last == "click Corvanne")
    }

    @Test("A form that went and comes back empty ends the run, since it may have gone for good; one that shows what went is gone over, and so is one that only looks something up")
    func sentAlready() async throws {
        func back(_ page: [PageElement], posts: Bool = true) async throws -> [String] {
            let (handlers, site, _) = try await Self.chose(["Sabran", "Merrin"], on: Self.form(posts: posts))
            site.open([PageElement(kind: .heading(level: 1), text: "Check it")], path: "/check")
            _ = try await handlers.run(on: site.page, site: site, sent: .init(path: "/item", form: 0))
            handlers.goBack(putting: .init(try #require(handlers.shown.first), place: 2))
            site.open(page)
            site.calls = []
            _ = try await handlers.run(on: site.page, site: site)
            return site.calls
        }
        await #expect(throws: Handlers.Stop(description: "a form that went already came back empty, and isn't sent again")) { try await back(Self.form()) }
        var filled = Self.form()
        for index in filled.indices where ["Sabran", "Merrin"].contains(filled[index].text) { filled[index].value = .selected(true) }
        let again = try await back(filled)
        #expect(again == ["click Ilvane"], "\(again)")
        #expect(try await back(Self.form(posts: false), posts: false) == ["click Ilvane", "click Merrin"])
    }

    @Test("Of a list whose things are links of their own, the one that's put right is marked, wherever it stands now, and no other; nobody is asked")
    func links() async throws {
        func list(_ words: [String]) -> [PageElement] {
            words.map { word in PageElement(kind: .link, text: word, structure: PageStructure(target: "/to/\(word)", beside: "$3")) }
        }
        let asked = Reopened.Asked(), site = Reopened.Site(list(["Ferrowyn", "Sabran", "Ilvane"]), path: "/")
        let handlers = try OutlineHandlersTests.handlers(deciders: .init(pick: { asked.choices.append($0); return nil }, offered: { _ in .unchecked }))
        _ = try await handlers.run(on: site.page, site: site)
        let shown = try #require(handlers.shown.first)
        #expect(handlers.shown.count == 1 && shown.asked.options == ["Ferrowyn", "Sabran", "Ilvane"] && shown.address == "/")
        let before = asked.choices.count
        handlers.goBack(putting: .init(shown, place: 1))
        site.open(list(["Sabran", "Ilvane", "Ferrowyn"]), path: "/")
        let after = try await handlers.run(on: site.page, site: site)
        #expect(after.elements.filter { OutlineScreen.isChosen($0.handled) }.map(\.text) == ["Sabran"] && asked.choices.count == before && site.calls.isEmpty)
    }

    @Test("Where an outside agent's brief alone decided the pages, home does from there on, though no page had asked anything else")
    func homeDecides() async throws {
        var asked: [String] = []
        func deciders(_ name: String) -> Handlers.Deciders { .init(pick: { choice in asked.append(name); return Handlers.Pick(index: choice.options.count - 1, by: .localLayer) }) }
        var outside = deciders("outside")
        outside.beyond = { _ in deciders("home") }
        let handlers = try OutlineHandlersTests.handlers(deciders: outside), site = Reopened.Site(Reopened.options(["Ferrowyn", "Sabran"]))
        _ = try await handlers.run(on: site.page, site: site)
        handlers.goBack(putting: .init(try #require(handlers.shown.first), place: 0))
        site.open(Reopened.options(["Ferrowyn", "Sabran"]) + Reopened.options(["Tallow", "Merrin"], group: 1, legend: "Orrel"))
        _ = try await handlers.run(on: site.page, site: site)
        #expect(asked == ["outside", "home"] && site.calls == ["click Sabran", "click Ferrowyn", "click Merrin"])
    }
}
