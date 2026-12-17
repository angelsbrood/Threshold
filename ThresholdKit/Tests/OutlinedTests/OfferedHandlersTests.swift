import Foundation
import Loop
import Outline
@testable import Outlined
import Testing

/// Milestone 9, C3 (the planner, 2026-12-17): the handlers act on Threshold's check of offered
/// options and on a free field's decided value; each with its mutation caught.
@MainActor
struct OfferedHandlersTests {
    typealias T = OutlineHandlersTests

    static var slots: [PageElement] {
        [T.option("9:30", group: 0, when: "2026-12-16T09:30", kind: .link), T.option("14:00", group: 0, when: "2026-12-16T14:00", kind: .link),
         T.option("17:00", group: 0, when: "2026-12-16T17:00", kind: .link)]
    }

    final class Asked {
        var options: [[String]] = []
        var checks = 0
    }

    @Test("One offered option that holds is marked chosen by Threshold with no pick asked; several go to the pick alone, its place mapped back; none stops naming the fact")
    func offered() async throws {
        let asked = Asked()
        let pick: @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick? = { choice in
            asked.options.append(choice.options)
            return OutlineHandlers.Pick(index: choice.options.count - 1, by: .code, rule: .earliest)
        }
        let one = try T.handlers(deciders: .init(pick: pick, offered: { _ in .one(1) }))
        let marked = try await one.run(on: T.page(Self.slots), site: T.Site(T.page(Self.slots)))
        #expect(asked.options.isEmpty)
        #expect(marked.elements.map(\.handled) == [.handledElsewhere, .chosenByThreshold, .handledElsewhere])
        #expect(one.fired.map(\.decidedBy) == [.code])
        #expect(one.fired.map(\.source) == ["code: the one that holds"])

        let several = try T.handlers(deciders: .init(pick: pick, offered: { _ in .several([0, 1]) }))
        let narrowed = try await several.run(on: T.page(Self.slots), site: T.Site(T.page(Self.slots)))
        #expect(asked.options == [["9:30", "14:00"]])
        #expect(narrowed.elements.map(\.handled) == [.handledElsewhere, .chosenByThreshold, .handledElsewhere])
        // The planner's source (2026-12-17): a choice Threshold made for the person, in the record.
        #expect(several.fired.map(\.source) == ["code: earliest that holds"])

        // Mutation: none holds, and the run stops naming the decided fact; no pick is asked.
        let none = try T.handlers(deciders: .init(pick: pick, offered: { _ in .none("When ≥") }))
        await #expect(throws: OutlineHandlers.Stop(description: "no option the page offers holds what the person decided: When ≥")) {
            try await none.run(on: T.page(Self.slots), site: T.Site(T.page(Self.slots)))
        }
        #expect(asked.options.count == 1)

        // Unchecked: the pick sees every option, as before.
        let unchecked = try T.handlers(deciders: .init(pick: pick, offered: { _ in .unchecked }))
        let before = try await unchecked.run(on: T.page(Self.slots), site: T.Site(T.page(Self.slots)))
        #expect(asked.options.last == ["9:30", "14:00", "17:00"])
        #expect(before.elements.map(\.handled) == [.handledElsewhere, .handledElsewhere, .chosenByThreshold])
        #expect(unchecked.fired.map(\.source) == ["code: earliest"])
        // Every option holds: still the earliest of those that hold.
        let all = try T.handlers(deciders: .init(pick: pick, offered: { _ in .several([0, 1, 2]) }))
        _ = try await all.run(on: T.page(Self.slots), site: T.Site(T.page(Self.slots)))
        #expect(all.fired.map(\.rule) == [.earliestHolding])
    }

    @Test("A group the agent can read is found only for the check; one that holds is marked chosen, else it stays the agent's, unmarked and not checked again")
    func readable() async throws {
        let links = [T.option("Next", group: 0, kind: .link), T.option("Book", group: 0, kind: .link)]
        #expect(try T.handlers().find(T.page(links)).isEmpty)
        let asked = Asked()
        let one = try T.handlers(deciders: .init(offered: { _ in
            asked.checks += 1
            return .one(1)
        }))
        #expect(try one.find(T.page(links)) == [OutlineHandlers.Found(kind: .choice, elements: [], options: [0, 1], readable: true)])
        let marked = try await one.run(on: T.page(links), site: T.Site(T.page(links)))
        #expect(marked.elements.map(\.handled) == [.handledElsewhere, .chosenByThreshold])

        // Mutation: several hold, so the agent decides: no marks, no pick, and a page read
        // again isn't checked again.
        let several = try T.handlers(deciders: .init(pick: { _ in
            Issue.record("a group the agent can read is never picked for it")
            return nil
        }, offered: { _ in
            asked.checks += 1
            return .several([0, 1])
        }))
        let site = T.Site(T.page(links))
        let left = try await several.run(on: site.page, site: site)
        #expect(left.elements.map(\.handled) == [nil, nil])
        let checks = asked.checks
        _ = try await several.run(on: site.page, site: site)
        #expect(asked.checks == checks)
    }

    @Test("A free field gets its label for its value; a bounded count goes down the choice path and the pick is filled; nothing decided stops")
    func freeFields() async throws {
        let form = [T.field("For how many months?", "number", required: true, kind: .number)]
        final class Told {
            var labels: [String] = []
            var choices: [OutlineHandlers.Choice] = []
        }
        let told = Told()
        let filled = try T.handlers(deciders: .init(value: { kind, field, label in
            #expect(kind == .count && field == .number)
            told.labels.append(label)
            return .fill("3")
        }))
        let site = T.Site(T.page(form))
        let marked = try await filled.run(on: site.page, site: site)
        #expect(told.labels == ["For how many months?"])
        #expect(site.page.elements[0].value == .text("3") && site.calls == ["focus 0", "insert"])
        #expect(marked.elements.map(\.handled) == [.filledByThreshold])
        #expect(filled.fired.map(\.decidedBy) == [.localLayer])

        let bounded = try T.handlers(deciders: .init(pick: { choice in
            told.choices.append(choice)
            return OutlineHandlers.Pick(index: 1, by: .person)
        }, value: { _, _, _ in .choose(["1", "2", "3"]) }))
        let boundedSite = T.Site(T.page(form))
        _ = try await bounded.run(on: boundedSite.page, site: boundedSite)
        #expect(told.choices.map(\.options) == [["1", "2", "3"]] && told.choices.first?.kind == .count && told.choices.first?.heading == "For how many months?")
        #expect(boundedSite.page.elements[0].value == .text("2"))
        #expect(bounded.fired.map(\.decidedBy) == [.person])

        // Mutations: nothing decided it; a bounded count nobody picks.
        let none = try T.handlers(deciders: .init(value: { _, _, _ in nil }))
        await #expect(throws: OutlineHandlers.Stop(description: "nothing decided a count the agent can't fill")) {
            try await none.run(on: T.page(form), site: T.Site(T.page(form)))
        }
        let unpicked = try T.handlers(deciders: .init(pick: { _ in nil }, value: { _, _, _ in .choose(["1", "2"]) }))
        await #expect(throws: OutlineHandlers.Stop(description: "nothing picked a count the agent can't fill")) {
            try await unpicked.run(on: T.page(form), site: T.Site(T.page(form)))
        }
    }
}
