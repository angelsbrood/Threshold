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
        var narrowed: [Bool] = []
        var checks = 0
    }

    @Test("One offered option that holds is marked chosen by Threshold with no pick asked; several go to the pick alone, its place mapped back; none stops naming the fact")
    func offered() async throws {
        let asked = Asked()
        let pick: @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick? = { choice in
            asked.options.append(choice.options)
            asked.narrowed.append(choice.narrowed)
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

        // Narrowed (C7's two window stops): code ruled out the rest; the pick goes among these,
        // unchecked: the earliest of them, never "that holds".
        let left = try T.handlers(deciders: .init(pick: pick, offered: { _ in .narrowed([0, 1]) }))
        let among = try await left.run(on: T.page(Self.slots), site: T.Site(T.page(Self.slots)))
        #expect(asked.options == [["9:30", "14:00"], ["9:30", "14:00"]])
        // The pick is told they're narrowed: the chooser's or the person's, never code's (the
        // run's deciders); several that hold aren't.
        #expect(asked.narrowed == [false, true])
        #expect(among.elements.map(\.handled) == [.handledElsewhere, .chosenByThreshold, .handledElsewhere])
        #expect(left.fired.map(\.source) == ["code: earliest"] && left.fired.map(\.rule) == [.earliest])

        // Mutation: none holds, and the run stops naming the decided fact; no pick is asked.
        let none = try T.handlers(deciders: .init(pick: pick, offered: { _ in .none("When ≥") }))
        await #expect(throws: OutlineHandlers.Stop(description: "no option the page offers holds what the person decided: When ≥", nothingFits: true)) {
            try await none.run(on: T.page(Self.slots), site: T.Site(T.page(Self.slots)))
        }
        #expect(asked.options.count == 2)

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

    /// A time's own page, as the kit writes it: its heading, the time restated (`<time
    /// datetime>`), another time, the button that books it, and the way back.
    static func timePage(_ restated: String?, other: String? = nil, text: String = "Tuesday, 14:00") -> [PageElement] {
        [PageElement(kind: .heading(level: 1), text: "Gentle sports at Fernhollow"), PageElement(kind: .text, text: "When"),
         PageElement(kind: .text, text: text, structure: PageStructure(when: restated)),
         PageElement(kind: .text, text: "Wednesday, 17:00", structure: PageStructure(when: other)),
         PageElement(kind: .button, text: "Choose this time"), PageElement(kind: .link, text: "Other times", structure: PageStructure(when: restated))]
    }

    @Test("A value Threshold chose and checked, restated on a later page, typed, gets the same chip, recorded with its shape and page; a different time, a control, a near match, an unchecked pick or nothing chosen gets none")
    func restatement() async throws {
        let pick: @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick? = { _ in OutlineHandlers.Pick(index: 0, by: .code, rule: .earliest) }
        let handlers = try T.handlers(deciders: .init(pick: pick, offered: { _ in .one(1) }))
        _ = try await handlers.run(on: T.page(Self.slots, path: "/slots"), site: T.Site(T.page(Self.slots, path: "/slots")))
        // The restated time, its text in another form ("…:00" seconds): typed, the same value.
        let page = T.page(Self.timePage("2026-12-16T14:00:00", other: "2026-12-16T17:00"), path: "/time/d0-1400")
        let marked = try await handlers.run(on: page, site: T.Site(page))
        // Mutation: the other time on the same page, the button and the link stating the same
        // time, and the heading are left as they were.
        #expect(marked.elements.map(\.handled) == [nil, nil, .chosenByThreshold, nil, nil, nil])
        #expect(handlers.restated == [OutlineHandlers.Restatement(value: .dateAndTime, page: 2)])
        // The page read again after a step is recorded once.
        _ = try await handlers.run(on: page, site: T.Site(page))
        #expect(handlers.restated.count == 1)
        // Mutation: a near match, the time of day alone in the visible text, is another value.
        let near = T.page(Self.timePage(nil, text: "14:00"), path: "/time/near")
        #expect(try await handlers.run(on: near, site: T.Site(near)).elements.allSatisfy { $0.handled == nil })

        // Mutation: the code's earliest, not checked against anything decided, is no source.
        let unchecked = try T.handlers(deciders: .init(pick: pick, offered: { _ in .unchecked }))
        _ = try await unchecked.run(on: T.page(Self.slots, path: "/slots"), site: T.Site(T.page(Self.slots, path: "/slots")))
        let earliest = T.page(Self.timePage("2026-12-16T09:30"), path: "/time/d0-0930")
        #expect(try await unchecked.run(on: earliest, site: T.Site(earliest)).elements.allSatisfy { $0.handled == nil } && unchecked.restated.isEmpty)
        // Mutation: nothing chosen in the run, and the page is untouched.
        let fresh = try T.handlers(deciders: .init(pick: pick, offered: { _ in .one(1) }))
        #expect(try await fresh.run(on: page, site: T.Site(page)) == page && fresh.restated.isEmpty)
    }

    @Test("A stated value is typed by the facts' parsers: a day, a time of day, both; seconds of zero are the same minute; anything else isn't one")
    func stated() {
        typealias S = OutlineHandlers.Stated
        #expect(S("2026-12-16T14:00") == S("2026-12-16T14:00:00") && S("2026-12-16T14:00")?.shape == .dateAndTime)
        #expect(S("2026-12-16")?.shape == .date && S(" 14:00 ")?.shape == .time)
        #expect(S("14:00") != S("2026-12-16T14:00") && S("2026-12-16") != S("2026-12-16T14:00"))
        // Mutation: a zone, seconds past the minute, a day name or words are no stated value.
        #expect([S("2026-12-16T14:00Z"), S("2026-12-16T14:00:30"), S("Tuesday, 14:00"), S("2pm"), S("2026-12-32")].allSatisfy { $0 == nil })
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
        await #expect(throws: OutlineHandlers.Stop(description: "nothing decided a count the agent can't fill", missing: .count)) {
            try await none.run(on: T.page(form), site: T.Site(T.page(form)))
        }
        let unpicked = try T.handlers(deciders: .init(pick: { _ in nil }, value: { _, _, _ in .choose(["1", "2"]) }))
        await #expect(throws: OutlineHandlers.Stop(description: "nothing picked a count the agent can't fill")) {
            try await unpicked.run(on: T.page(form), site: T.Site(T.page(form)))
        }
    }

    @Test("Where code left one option and nobody picks it, the person is asked among all the page has, only with `asksAll`; never where two are left, nor where the site needs none")
    func oneLeft() async throws {
        let page = T.page(["Ferrowyn early", "Ferrowyn late", "Ferrowyn night"].map { T.option($0, group: 0, kind: .link) })
        var asked: [[String]] = []
        func handled(_ offered: OutlineHandlers.Offered, asks: Bool = true, page: PageRead = page) async throws -> [PageElement.Handling?] {
            var deciders = OutlineHandlers.Deciders(pick: { _ in nil }, offered: { _ in offered })
            if asks { deciders.asksAll = { asked.append($0.options); return OutlineHandlers.Pick(index: 0, by: .person) } }
            return try await T.handlers(deciders: deciders).run(on: page, site: T.Site(page)).elements.map(\.handled)
        }
        #expect(try await handled(.narrowed([2])) == [.chosenByYou, .handledElsewhere, .handledElsewhere] && asked == [page.elements.map(\.text)])
        await #expect(throws: OutlineHandlers.Stop.self) { try await handled(.narrowed([2]), asks: false) }
        await #expect(throws: OutlineHandlers.Stop.self) { try await handled(.narrowed([1, 2])) }
        #expect(asked.count == 1)
    }
}
