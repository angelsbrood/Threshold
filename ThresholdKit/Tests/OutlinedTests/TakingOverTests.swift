import Foundation
import Outline
@testable import Outlined
import Testing

/// Milestone 9, the mask's part 4 (the planner, 2026-12-26): an agent inside goes on from the page the outside one left. What was
/// chosen and filled in there stays as it is, and what was decided by the brief alone is decided again by those who know the whole
/// ask, where a page asks it again.
@MainActor
struct TakingOverTests {
    typealias Handlers = OutlineHandlers
    typealias Reopened = ReopenedPageTests

    /// Handlers whose first deciders pick `brief` of the options and no other, and fill `box`; those that take over pick `home`.
    static func handlers(_ brief: String, by: Handlers.Decider = .localLayer, box: String? = nil, home: [String], fills: String? = nil, offered: (@MainActor (Handlers.Choice) async throws -> Handlers.Offered)? = nil,
                         asked: Reopened.Asked, changes: @escaping @MainActor () -> Void = {}) throws -> Handlers {
        func picking(_ words: [String], _ by: Handlers.Decider) -> @MainActor (Handlers.Choice) async throws -> Handlers.Pick? {
            { choice in words.lazy.compactMap { choice.options.firstIndex(of: $0) }.first.map { Handlers.Pick(index: $0, by: by) } }
        }
        var full = Handlers.Deciders(pick: { choice in
            asked.choices.append(choice)
            return try await picking(home, .person)(choice)
        }, value: { _, _, _ in fills.map { .fill($0) } }, offered: offered)
        full.beyond = nil
        var its = Handlers.Deciders(pick: picking([brief], by), value: { _, _, _ in box.map { .fill($0) } })
        its.beyond = { [full] _ in
            changes()
            return full
        }
        return try OutlineHandlersTests.handlers(deciders: its)
    }

    static let page = Reopened.options(["Ferrowyn", "Sabran"], group: 0, legend: "Quillon") + Reopened.options(["Merrin", "Tolva"], group: 1, legend: "Corvanne")

    @Test("At the question that ends the outside agent's part, what was chosen before it is on the page still; the same choice by those who know more touches nothing, another takes its place, and with none from them it stays")
    func decidedAgain() async throws {
        for (home, calls, chosen) in [(["Sabran", "Tolva"], ["click Sabran", "click Tolva"], ["Sabran", "Tolva"]), (["Ferrowyn", "Tolva"], ["click Sabran", "click Ferrowyn", "click Tolva"], ["Ferrowyn", "Tolva"]), (["Tolva"], ["click Sabran", "click Tolva"], ["Sabran", "Tolva"])] {
            let asked = Reopened.Asked(), site = Reopened.Site(Self.page)
            var held: [PageElement.Value] = []
            let handlers = try Self.handlers("Sabran", home: home, asked: asked) { held = site.page.elements.map(\.value) }
            let after = try await handlers.run(on: site.page, site: site)
            #expect(held == [.selected(false), .selected(true), .selected(false), .selected(false)], "as the page was when it was taken over")
            #expect(site.calls == calls && Reopened.chosen(after) == chosen && asked.choices.map(\.heading) == ["Quillon", "Corvanne"], "\(home)")
            #expect(after.elements.filter { $0.value == .selected(true) }.map(\.text) == chosen)
            // Decided by those who know the whole ask, it's decided for good.
            _ = try await handlers.run(on: site.page, site: site)
            #expect(site.calls == calls && asked.choices.count == 2)
        }
    }

    @Test("A link chosen to go on by, on a page opened again: with none from those who know more it stays, where nothing on the page says what was chosen; another takes its place")
    func aLink() async throws {
        let list = Reopened.options(["Ferrowyn", "Sabran"], kind: .link)
        for (home, chosen) in [(["Tolva"], "Sabran"), (["Ferrowyn", "Tolva"], "Ferrowyn")] {
            let site = Reopened.Site(list, path: "/one"), handlers = try Self.handlers("Sabran", home: home, asked: Reopened.Asked())
            #expect(Reopened.chosen(try await handlers.run(on: site.page, site: site)) == ["Sabran"])
            site.open(Reopened.options(["Merrin", "Tolva"], group: 1, legend: "Corvanne"), path: "/two")
            _ = try await handlers.run(on: site.page, site: site)
            site.open(list, path: "/one")
            #expect(Reopened.chosen(try await handlers.run(on: site.page, site: site)) == [chosen] && site.calls == ["click Tolva"], "\(site.calls)")
        }
    }

    @Test("What the person decided before isn't asked again")
    func thePersons() async throws {
        let asked = Reopened.Asked(), site = Reopened.Site(Self.page), handlers = try Self.handlers("Sabran", by: .person, home: ["Ferrowyn", "Tolva"], asked: asked)
        #expect(Reopened.chosen(try await handlers.run(on: site.page, site: site)) == ["Sabran", "Tolva"])
        #expect(site.calls == ["click Sabran", "click Tolva"] && asked.choices.map(\.heading) == ["Corvanne"])
    }

    @Test("A box filled before keeps what's in it, unless those who know more fill it otherwise")
    func aBox() async throws {
        let box = OutlineHandlersTests.field("Merrows", "number", kind: .number)
        for (fills, calls, value) in [("3", ["insert 3"], "3"), ("4", ["insert 3", "insert 4"], "4"), (nil, ["insert 3"], "3")] {
            let site = Reopened.Site([box], path: "/one"), handlers = try Self.handlers("none", box: "3", home: ["Tolva"], fills: fills, asked: Reopened.Asked())
            _ = try await handlers.run(on: site.page, site: site)
            let left = site.page.elements
            site.open(Reopened.options(["Merrin", "Tolva"], group: 1, legend: "Corvanne"), path: "/two")
            _ = try await handlers.run(on: site.page, site: site)
            site.open(left, path: "/one")
            _ = try await handlers.run(on: site.page, site: site)
            #expect(site.calls.filter { $0 != "click Tolva" } == calls && site.page.elements[0].value == .text(value), "\(fills ?? "nothing"): \(site.calls)")
        }
    }

    @Test("A group left to the outside agent to pick from is looked at again: its own pick stays where nothing decided is about it, and gives way to the one that alone holds what the person decided")
    func itsOwnPick() async throws {
        // Options the agent can read, on a page before the one with the question.
        let first = Reopened.options(["note", "file"], group: 0, legend: "Quillon"), second = Reopened.options(["Merrin", "Tolva"], group: 1, legend: "Corvanne")
        for (verdict, chosen) in [(Handlers.Offered.unchecked, "file"), (.one(0), "note")] {
            let site = Reopened.Site(first, path: "/one"), asked = Reopened.Asked()
            let handlers = try Self.handlers("note", home: ["Tolva"], offered: { $0.options == ["note", "file"] ? verdict : .unchecked }, asked: asked)
            var its = handlers.deciders
            its.offered = { _ in .unchecked }
            handlers.deciders = its
            #expect(Reopened.chosen(try await handlers.run(on: site.page, site: site)) == [] && site.calls == [], "left to the agent")
            try await site.click(1)
            let left = site.page.elements
            site.open(second, path: "/two")
            _ = try await handlers.run(on: site.page, site: site)
            site.open(left, path: "/one")
            _ = try await handlers.run(on: site.page, site: site)
            #expect(site.page.elements.filter { $0.value == .selected(true) }.map(\.text) == [chosen] && site.calls == ["click file", "click Tolva"] + (chosen == "note" ? ["click note"] : []))
        }
    }

    @Test("What's on a form that has gone stays decided: the page opened again empty takes no second entry")
    func aFormThatHasGone() async throws {
        for hasGone in [true, false] {
            let first = Reopened.options(["Ferrowyn", "Sabran"], group: 0, legend: "Quillon"), site = Reopened.Site(first, path: "/one"), asked = Reopened.Asked()
            let handlers = try Self.handlers("Sabran", home: ["Ferrowyn", "Tolva"], asked: asked)
            _ = try await handlers.run(on: site.page, site: site)
            site.open(Reopened.options(["Merrin", "Tolva"], group: 1, legend: "Corvanne"), path: "/two")
            _ = try await handlers.run(on: site.page, site: site, sent: hasGone ? Handlers.Sent(path: "/one", form: 0) : nil)
            site.open(first, path: "/one")
            _ = try await handlers.run(on: site.page, site: site)
            #expect(site.calls == ["click Sabran", "click Tolva"] + (hasGone ? [] : ["click Ferrowyn"]) && asked.choices.map(\.heading) == ["Corvanne"] + (hasGone ? [] : ["Quillon"]))
        }
    }
}
