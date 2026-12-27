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
        }, value: { _, _, _ in nil }))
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
        func back(_ page: [PageElement], posts: Bool = true, path: String = "/item") async throws -> [String] {
            let (handlers, site, _) = try await Self.chose(["Sabran", "Merrin"], on: Self.form(posts: posts))
            site.open([PageElement(kind: .heading(level: 1), text: "Check it")], path: "/check")
            _ = try await handlers.run(on: site.page, site: site, sent: .init(path: "/item", form: 0))
            handlers.goBack(putting: .init(try #require(handlers.shown.first), place: 2))
            site.open(page, path: path)
            site.calls = []
            _ = try await handlers.run(on: site.page, site: site)
            return site.calls
        }
        await #expect(throws: Handlers.Stop(description: Handlers.notSaid)) { try await back(Self.form()) }
        var filled = Self.form()
        for index in filled.indices where ["Sabran", "Merrin"].contains(filled[index].text) { filled[index].value = .selected(true) }
        #expect(try await back(filled) == ["click Ilvane", "click Merrin"])
        // The same questions on a page of another address are of another form, which never went; what was put right was the first one's.
        #expect(try await back(Self.form(), path: "/another") == ["click Sabran", "click Merrin"])
        #expect(try await back(Self.form(posts: false), posts: false) == ["click Ilvane", "click Merrin"])
    }

    /// A form whose boxes have names, a third one that nobody filled, and the button that sends it.
    static func named(_ first: [String] = ["Ferrowyn", "Sabran", "Ilvane"], action: String? = "/item") -> [PageElement] {
        (form(first) + [PageElement(kind: .field(.number), text: "Aldine", value: .text(""), structure: PageStructure(control: "number")), PageElement(kind: .button, text: "Next")]).map { element in
            var element = element
            (element.structure.form, element.structure.posts) = (0, true)
            if element.kind != .button { (element.structure.name, element.structure.sends, element.structure.action) = (element.structure.legend ?? element.text, element.text, action) }
            return element
        }
    }

    @Test("Where the last page says all that was sent, a form that came back empty goes once more with that and the one put right, and nobody can add to it; what isn't as it was ends the run before it goes, and it never goes a third time")
    func onceMore() async throws {
        /// Its handlers with the form back on the page: `record` of what they entered, and the page that comes back.
        func back(_ record: ([Handlers.Entry]) -> [Handlers.Entry]?, _ page: [PageElement]) async throws -> (handlers: Handlers, site: Reopened.Site, asked: Reopened.Asked, after: PageRead) {
            let (handlers, site, asked) = try await Self.chose(["Sabran", "Merrin"], on: Self.named())
            #expect(handlers.entered.map(\.value) == ["Sabran", "Merrin"])
            site.open([PageElement(kind: .heading(level: 1), text: "Check it")], path: "/check")
            _ = try await handlers.run(on: site.page, site: site, sent: .init(path: "/item", form: 0))
            handlers.goBack(putting: .init(try #require(handlers.shown.first), place: 2, record: record(handlers.entered)))
            (site.calls, asked.choices) = ([], [])
            site.open(page)
            return (handlers, site, asked, try await handlers.run(on: site.page, site: site))
        }
        let (handlers, site, asked, after) = try await back({ $0 }, Self.named()), button = try #require(after.elements.last)
        #expect(site.calls == ["click Ilvane", "click Merrin"] && asked.choices.isEmpty)
        // The question nobody answered is nobody's to answer now, and the button is the agent's.
        #expect(after.elements.first { $0.text == "Aldine" }?.handled == .handledElsewhere && button.handled == nil)
        try handlers.goesAgain(by: button, on: after)
        // Once it went again and comes back empty, nothing is put there and it isn't sent.
        site.open([PageElement(kind: .heading(level: 1), text: "Check it")], path: "/check")
        _ = try await handlers.run(on: site.page, site: site, sent: .init(path: "/item", form: 0))
        site.calls = []
        site.open(Self.named())
        let third = try await handlers.run(on: site.page, site: site)
        #expect(site.calls.isEmpty && third.elements.last?.handled == .sentAlready)

        // More on record than can be put there again, less than was put there, an answer that's gone, and a form that doesn't say where it goes.
        let more = Handlers.Entry(place: .field(form: "/item", name: "Note"), value: "Tolvane", by: .code, at: Date())
        for (record, page) in [({ $0 + [more] }, Self.named()), ({ Array($0.prefix(1)) }, Self.named()), ({ $0 }, Self.named().filter { $0.text != "Merrin" }), ({ $0 }, Self.named(action: nil))] as [(([Handlers.Entry]) -> [Handlers.Entry]?, [PageElement])] {
            let (handlers, _, _, after) = try await back(record, page), button = try #require(after.elements.last)
            #expect(throws: Handlers.Stop(description: Handlers.notAsItWas)) { try handlers.goesAgain(by: button, on: after) }
        }
        await #expect(throws: Handlers.Stop(description: Handlers.notSaid)) { _ = try await back({ _ in nil }, Self.named()) }
        // A question it didn't ask before is put to nobody, and it doesn't go with it; nor without one it had, though nobody had answered that.
        var asks = Self.named()
        asks.insert(contentsOf: Reopened.options(["Wick", "Thorne"], group: 2, legend: "Osmund").map { element in
            var element = element
            (element.structure.posts, element.structure.name, element.structure.sends, element.structure.action) = (true, "Osmund", element.text, "/item")
            return element
        }, at: asks.count - 1)
        for page in [asks, Self.named().filter { $0.text != "Aldine" }] {
            let (handlers, _, asked, after) = try await back({ $0 }, page), button = try #require(after.elements.last)
            #expect(asked.choices.isEmpty && after.elements.filter { ["Wick", "Thorne"].contains($0.text) }.allSatisfy { $0.handled == .handledElsewhere })
            #expect(throws: Handlers.Stop(description: Handlers.notAsItWas)) { try handlers.goesAgain(by: button, on: after) }
        }
    }

    @Test("The screen lets nobody press the button of a form that isn't as it was, by a click or by a key")
    func atTheScreen() async throws {
        for isKey in [false, true] {
            let (handlers, site, _) = try await Self.chose(["Sabran", "Merrin"], on: Self.named())
            site.open([PageElement(kind: .heading(level: 1), text: "Check it")], path: "/check")
            _ = try await handlers.run(on: site.page, site: site, sent: .init(path: "/item", form: 0))
            handlers.goBack(putting: .init(try #require(handlers.shown.first), place: 2, record: Array(handlers.entered.prefix(1))))
            site.open(Self.named())
            let screen = OutlineScreen(site: site, list: WordList.interface, origin: site.page.origin), last = site.page.elements.count - 1
            screen.handlers = handlers
            if isKey { site.page.elements[last].focused = true }
            _ = try await screen.screenshot()
            let at = try OutlineScreenTests.point(screen, last)
            site.calls = []
            await #expect(throws: Handlers.Stop.self) { _ = isKey ? try await screen.act(.key(combination: "Return")) : try await screen.act(.click(x: at.x, y: at.y, button: .left, count: 1)) }
            #expect(site.calls.isEmpty)
        }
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

        // The one that was taken first stands before it in the list, and is as any other now.
        let again = Reopened.Site(list(["Ferrowyn", "Sabran", "Ilvane"]), path: "/")
        let taking = try OutlineHandlersTests.handlers(deciders: .init(pick: { _ in nil }, offered: { $0.options == ["Ferrowyn"] ? .one(0) : .unchecked }))
        #expect(try await taking.run(on: again.page, site: again).elements.filter { OutlineScreen.isChosen($0.handled) }.map(\.text) == ["Ferrowyn"])
        taking.goBack(putting: .init(try #require(taking.shown.first), place: 1))
        #expect(try await taking.run(on: again.page, site: again).elements.filter { OutlineScreen.isChosen($0.handled) }.map(\.text) == ["Sabran"])
    }

    @Test("An answer put right on one form makes no later one another item's: one that went from there and comes back empty still ends the run")
    func laterForm() async throws {
        let (handlers, site, _) = try await Self.chose(["Sabran", "Merrin", "Corvanne"], on: Self.form())
        let later = Reopened.options(["Tallow", "Corvanne"], legend: "Orrel").map { element in
            var element = element
            element.structure.posts = true
            return element
        }
        site.open(later, path: "/step/2")
        _ = try await handlers.run(on: site.page, site: site)
        site.open([PageElement(kind: .heading(level: 1), text: "Check it")], path: "/check")
        _ = try await handlers.run(on: site.page, site: site, sent: .init(path: "/step/2", form: 0))
        handlers.goBack(putting: .init(try #require(handlers.shown.first), place: 2))
        site.open(Self.form())
        _ = try await handlers.run(on: site.page, site: site)
        site.open(later, path: "/step/2")
        site.calls = []
        await #expect(throws: Handlers.Stop.self) { _ = try await handlers.run(on: site.page, site: site) }
        #expect(site.calls.isEmpty)
    }

    @Test("Another item's form is empty because it never went, though its page has the address the first one's had; without the item picked anew it ends the run")
    func anotherItem() async throws {
        // As links of their own, and as one group of them.
        for (group, goesThere) in [(nil, true), (nil, false), (4, true), (4, false)] as [(Int?, Bool)] {
            func list() -> [PageElement] {
                ["Tarrant", "Ilvane"].map { PageElement(kind: .link, text: $0, structure: PageStructure(group: group, target: "/to/\($0)", beside: group == nil ? "$3" : nil)) }
            }
            let asked = Reopened.Asked(), site = Reopened.Site(list(), path: "/")
            let handlers = try OutlineHandlersTests.handlers(deciders: .init(pick: { choice in
                asked.choices.append(choice)
                return choice.options.firstIndex(where: ["Tarrant", "Sabran", "Merrin"].contains).map { Handlers.Pick(index: $0, by: .localLayer) }
            }, offered: { _ in .unchecked }))
            _ = try await handlers.run(on: site.page, site: site)
            site.open(Self.form(), path: "/step/2")
            _ = try await handlers.run(on: site.page, site: site)
            site.open([PageElement(kind: .heading(level: 1), text: "Check it")], path: "/check")
            _ = try await handlers.run(on: site.page, site: site, sent: .init(path: "/step/2", form: 0))
            handlers.goBack(putting: .init(try #require(handlers.shown.first), place: 1))
            if goesThere {
                site.open(list(), path: "/")
                _ = try await handlers.run(on: site.page, site: site)
            }
            site.open(Self.form(), path: "/step/2")
            site.calls = []
            if goesThere {
                _ = try await handlers.run(on: site.page, site: site)
                #expect(site.calls == ["click Sabran", "click Merrin"])
            } else {
                await #expect(throws: Handlers.Stop.self) { _ = try await handlers.run(on: site.page, site: site) }
                #expect(site.calls.isEmpty)
            }
        }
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
