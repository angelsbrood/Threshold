import Foundation
import Outline
@testable import Outlined
import Testing

/// Milestone 9, C3 (the planner's (i), 2026-12-17): a lone link the offered options' check proves
/// by code is marked chosen, a group of one; anything else leaves it the agent's, as before. Each
/// with its mutation caught.
@MainActor
struct LoneLinkTests {
    typealias T = OutlineHandlersTests

    static func link(_ text: String, _ target: String) -> PageElement {
        PageElement(kind: .link, text: text, structure: PageStructure(target: target))
    }

    /// A home page as the kit writes one with cards: its heading, its own link home, the one
    /// item's link (in a card, in no list) and the item's line.
    static var home: [PageElement] {
        [PageElement(kind: .heading(level: 1), text: "Brightwell"), link("Home", "/"), link("Brightwell Garage", "/item/brightwell"),
         PageElement(kind: .text, text: "Servicing and repairs")]
    }

    final class Asked {
        var targets: [[String?]] = []
        /// Whether any was asked as a choice the run stops on.
        var stops = false
        var picks = 0
    }

    static func handlers(_ asked: Asked, _ verdict: @escaping @MainActor (OutlineHandlers.Choice) -> OutlineHandlers.Offered) throws -> OutlineHandlers {
        try T.handlers(deciders: .init(pick: { _ in
            asked.picks += 1
            return nil
        }, offered: { choice in
            asked.targets.append(choice.targets)
            asked.stops = asked.stops || choice.stopsOnNone
            return verdict(choice)
        }))
    }

    @Test("A lone link code proves is marked chosen by Threshold, by code, with no pick asked and no other link marked; a page read again isn't asked again; with no check it isn't found")
    func proven() async throws {
        let asked = Asked()
        let handlers = try Self.handlers(asked) { _ in .one(0) }
        let marked = try await handlers.run(on: T.page(Self.home), site: T.Site(T.page(Self.home)))
        #expect(marked.elements.map(\.handled) == [nil, nil, .chosenByThreshold, nil])
        // The link home leads to the page it's on: never asked.
        #expect(asked.targets == [["/item/brightwell"]])
        #expect(handlers.fired.map(\.source) == ["code: the one that holds"] && asked.picks == 0)
        let again = try await handlers.run(on: T.page(Self.home), site: T.Site(T.page(Self.home)))
        #expect(again.elements[2].handled == .chosenByThreshold && asked.targets.count == 1 && handlers.fired.count == 1)
        // With no check, a lone link isn't found, as before.
        #expect(try T.handlers().find(T.page(Self.home)).isEmpty)
        #expect(try handlers.find(T.page(Self.home)).map(\.lone) == [true, true])
    }

    @Test("A lone link code doesn't prove is left as it was: ruled out, narrowed or unchecked, it's never a stop, never the chooser's, and never asked again")
    func notProven() async throws {
        for verdict in [OutlineHandlers.Offered.none("Where ="), .narrowed([0]), .unchecked] {
            let asked = Asked()
            let handlers = try Self.handlers(asked) { _ in verdict }
            let page = try await handlers.run(on: T.page(Self.home), site: T.Site(T.page(Self.home)))
            #expect(page.elements.allSatisfy { $0.handled == nil } && handlers.fired.isEmpty && asked.picks == 0)
            _ = try await handlers.run(on: T.page(Self.home), site: T.Site(T.page(Self.home)))
            #expect(asked.targets.count == 1 && !asked.stops)
        }
    }

    @Test("Two lone links code proves: neither is marked, the agent's to choose; one proven of the two is marked alone")
    func twoProven() async throws {
        let cards = Self.home + [Self.link("Brightlane Optics", "/item/brightlane")]
        let both = try Self.handlers(Asked()) { _ in .one(0) }
        let page = try await both.run(on: T.page(cards), site: T.Site(T.page(cards)))
        #expect(page.elements.allSatisfy { $0.handled == nil } && both.fired.isEmpty)
        // Mutation: one of the two proven, the other ruled out by code.
        let one = try Self.handlers(Asked()) { $0.targets == ["/item/brightlane"] ? .one(0) : .none("Where =") }
        let marked = try await one.run(on: T.page(cards), site: T.Site(T.page(cards)))
        #expect(marked.elements.map(\.handled) == [nil, nil, nil, nil, .chosenByThreshold])
    }

    @Test("A lone link back to a page the run has been on is never asked or marked: a list's link back to its item, a time's link to other times")
    func neverBack() async throws {
        let item = T.page([PageElement(kind: .heading(level: 1), text: "Brightwell Garage")], path: "/item/brightwell")
        let times = T.page([PageElement(kind: .heading(level: 1), text: "Full service"), Self.link("Brightwell Garage", "http://portal.test/item/brightwell")],
                           path: "/times/brightwell/service")
        let asked = Asked()
        let handlers = try Self.handlers(asked) { _ in .one(0) }
        _ = try await handlers.run(on: item, site: T.Site(item))
        let back = try await handlers.run(on: times, site: T.Site(times))
        #expect(asked.targets.isEmpty && back.elements.allSatisfy { $0.handled == nil })
        // Mutation: a run that hasn't been on the item's page asks, and marks it.
        let fresh = try Self.handlers(Asked()) { _ in .one(0) }
        let marked = try await fresh.run(on: times, site: T.Site(times))
        #expect(marked.elements[1].handled == .chosenByThreshold)
        #expect(OutlineHandlers.path("/item/brightwell", on: times) == "/item/brightwell" && OutlineHandlers.path("other", on: item) == "/item/other")
    }

    @Test("A page with a link chosen to go on already: its lone links aren't asked")
    func alreadyGoingOn() async throws {
        let page = OfferedHandlersTests.slots + [Self.link("Brightwell Garage", "/item/brightwell")]
        let asked = Asked()
        let handlers = try Self.handlers(asked) { _ in .one(1) }
        let marked = try await handlers.run(on: T.page(page), site: T.Site(T.page(page)))
        #expect(marked.elements.map(\.handled) == [.handledElsewhere, .chosenByThreshold, .handledElsewhere, nil])
        #expect(asked.targets.count == 1, "the slots alone")
    }
}
