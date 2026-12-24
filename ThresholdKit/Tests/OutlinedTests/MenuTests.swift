import Foundation
import Outline
@testable import Outlined
import Testing

/// Milestone 9 (review 5, finding 3): a site's menu or footer with a word the agent can't read was a
/// choice Threshold had to settle, so the person was asked which link they meant on every page, or
/// the run stopped. Links no record of the site's names, which nothing decided is about, are the
/// agent's.
@MainActor
struct MenuTests {
    typealias Reopened = ReopenedPageTests
    typealias Handlers = OutlineHandlers

    /// Every offered group the check was asked about.
    final class Checked { var choices: [Handlers.Choice] = [] }

    static func menu(_ words: [String] = ["Book", "Ferrowyn", "Sabran"], kind: OutlineKind = .link, landmark: Bool = false) -> [PageElement] {
        Reopened.options(words, kind: kind).map { link in
            var link = link
            link.structure.landmark = landmark
            return link
        }
    }

    /// The site's records name `named`; the check, when there is one, says `says` of every group.
    static func handlers(_ asked: Reopened.Asked, checked: Checked = Checked(), named: Set<String> = [], says: Handlers.Offered? = .unchecked, keeps: Bool? = nil,
                         knows: Bool = true) throws -> Handlers {
        let handlers = try Reopened.handlers(asked, picking: "Sabran")
        if knows { handlers.deciders.names = { named.contains($0) } }
        if let says {
            handlers.deciders.offered = { choice in
                checked.choices.append(choice)
                return says
            }
        }
        if let keeps {
            handlers.deciders.listing = { _ in nil }
            handlers.deciders.asksTheRest = keeps
        }
        return handlers
    }

    @Test("Links no record names, which nothing decided is about, are left to the agent, unmarked, page after page, and counted with only their listed words")
    func left() async throws {
        let asked = Reopened.Asked(), handlers = try Self.handlers(asked)
        let site = Reopened.Site(Self.menu(), path: "/")
        for path in ["/", "/item", "/"] {
            site.open(Self.menu(), path: path)
            #expect(try await handlers.run(on: site.page, site: site).elements.allSatisfy { $0.handled == nil })
        }
        #expect(asked.choices.isEmpty && site.calls.isEmpty)
        #expect(handlers.menusLeft == [["Book", "▢", "▢"], ["Book", "▢", "▢"]], "once a page")
    }

    @Test("The page's own navigation or footer is never a choice: not checked against what was decided, and not asked about where the person keeps the pick")
    func landmark() async throws {
        for keeps in [nil, true, false] as [Bool?] {
            for says in [Handlers.Offered.unchecked, Handlers.Offered.none("Day ="), nil] as [Handlers.Offered?] {
                let asked = Reopened.Asked(), checked = Checked()
                let handlers = try Self.handlers(asked, checked: checked, says: says, keeps: keeps)
                let site = Reopened.Site(Self.menu(landmark: true))
                #expect(try await handlers.run(on: site.page, site: site).elements.allSatisfy { $0.handled == nil })
                #expect(asked.choices.isEmpty && checked.choices.isEmpty && handlers.menusLeft.count == 1)
            }
        }
    }

    /// Whether `handlers` had the group of `elements` picked, as before.
    func picks(_ elements: [PageElement], _ handlers: Handlers, _ asked: Reopened.Asked) async throws -> Bool {
        let site = Reopened.Site(elements)
        let after = try await handlers.run(on: site.page, site: site)
        return asked.choices.count == 1 && Reopened.chosen(after) == ["Sabran"] && handlers.menusLeft.isEmpty
    }

    @Test("Controls: one a record names, one what was decided is about, a list the person keeps the pick of, one with no check or no records known, and buttons all still need a pick")
    func stillChoices() async throws {
        var asked = Reopened.Asked()
        #expect(try await picks(Self.menu(), Self.handlers(asked, named: ["/to/Sabran"]), asked))
        asked = Reopened.Asked()
        #expect(try await picks(Self.menu(landmark: true), Self.handlers(asked, named: ["/to/Sabran"]), asked), "in a landmark too")
        asked = Reopened.Asked()
        #expect(try await picks(Self.menu(), Self.handlers(asked, says: .several([0, 2])), asked))
        asked = Reopened.Asked()
        #expect(try await picks(Self.menu(), Self.handlers(asked, keeps: true), asked), "the person keeps the pick")
        asked = Reopened.Asked()
        #expect(try await picks(Self.menu(), Self.handlers(asked, says: nil), asked), "no check: nothing says it isn't about what was decided")
        asked = Reopened.Asked()
        #expect(try await picks(Self.menu(), Self.handlers(asked, knows: false), asked), "no records known")
        asked = Reopened.Asked()
        #expect(try await picks(Self.menu(kind: .button), Self.handlers(asked), asked), "a button acts")
        // A list of times is a time to pick, whoever names it.
        asked = Reopened.Asked()
        let times = zip(Self.menu(landmark: true), ["2026-12-28T09:00", "2026-12-28T09:30", "2026-12-28T10:00"]).map { link, when in
            var link = link
            link.structure.when = when
            return link
        }
        #expect(try await picks(times, Self.handlers(asked), asked))
        // Half in a landmark is no landmark.
        asked = Reopened.Asked()
        var half = Self.menu(landmark: true)
        half[0].structure.landmark = false
        #expect(try await picks(half, Self.handlers(asked, keeps: true), asked))
        // One that holds nothing decided still stops, where the page doesn't say it's a menu.
        let refused = Reopened.Site(Self.menu())
        await #expect(throws: Handlers.Stop(description: "no option the page offers holds what the person decided: Day =", nothingFits: true)) {
            try await Self.handlers(Reopened.Asked(), says: Handlers.Offered.none("Day =")).run(on: refused.page, site: refused)
        }
    }

    @Test("Only the items are the person's: any other group no record names is a menu, as in every run")
    func onlyItemsKept() async throws {
        let asked = Reopened.Asked(), handlers = try Self.handlers(asked, keeps: false), site = Reopened.Site(Self.menu())
        #expect(try await handlers.run(on: site.page, site: site).elements.allSatisfy { $0.handled == nil } && asked.choices.isEmpty)
    }
}
