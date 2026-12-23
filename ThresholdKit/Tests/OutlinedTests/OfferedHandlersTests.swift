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
        await #expect(throws: OutlineHandlers.Stop(description: "no option the page offers holds what the person decided: When ≥")) {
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
        await #expect(throws: OutlineHandlers.Stop(description: "nothing decided a count the agent can't fill")) {
            try await none.run(on: T.page(form), site: T.Site(T.page(form)))
        }
        let unpicked = try T.handlers(deciders: .init(pick: { _ in nil }, value: { _, _, _ in .choose(["1", "2"]) }))
        await #expect(throws: OutlineHandlers.Stop(description: "nothing picked a count the agent can't fill")) {
            try await unpicked.run(on: T.page(form), site: T.Site(T.page(form)))
        }
    }

    /// A number box labelled `label`, taking what its attributes say.
    static func box(_ label: String, value: String = "", takes: NumbersTaken? = nil) -> [PageElement] {
        [PageElement(kind: .field(.number), text: label, value: .text(value), structure: PageStructure(control: "number", required: true, form: 0, takes: takes))]
    }

    static func most(_ number: Decimal, digits: Int = 0) -> OutlineHandlers.Limit { .init(number: number, atMost: true, digits: digits, named: "Tickets ≤") }

    @Test("A limit fills its own number, whether or not the agent can read the field; where the page's field doesn't take it, the person picks among those it does, and nobody else does (milestone 9, B3)")
    func limits() async throws {
        final class Told {
            var choices: [OutlineHandlers.Choice] = []
            var filled: [String] = []
        }
        let told = Told()
        func run(_ form: [PageElement], _ limit: OutlineHandlers.Limit?, picks: OutlineHandlers.Pick? = nil) async throws -> (value: PageElement.Value, handled: PageElement.Handling?, by: [OutlineHandlers.Decider]) {
            var deciders = OutlineHandlers.Deciders(pick: { choice in
                told.choices.append(choice)
                return picks
            }, value: { _, _, _ in limit.map(OutlineHandlers.FreeValue.limit) })
            deciders.limit = { _, _, _ in limit }
            deciders.limited = { _, words in told.filled.append(words) }
            let handlers = try T.handlers(deciders: deciders)
            let site = T.Site(T.page(form))
            let marked = try await handlers.run(on: site.page, site: site)
            return (site.page.elements[0].value, marked.elements[0].handled, handlers.fired.map(\.decidedBy))
        }
        // "Quillon" the agent can't read, "Tickets" it can; the site's own 1 is filled over.
        for label in ["Quillon", "Tickets"] {
            let made = try await run(Self.box(label, value: "1", takes: .init(least: 1, most: 9)), Self.most(4))
            #expect(made.value == .text("4") && made.handled == .filledByThreshold && made.by == [.localLayer])
        }
        #expect(try await run(Self.box("Tickets"), Self.most(60, digits: 2)).value == .text("60.00"))
        #expect(told.choices.isEmpty, "the limit's own number asks no one")
        #expect(told.filled == ["4", "4", "60.00"])

        // The field takes up to 3, or whole fives: the person's among those within the limit.
        let person = OutlineHandlers.Pick(index: 1, by: .person)
        let fewer = try await run(Self.box("Tickets", takes: .init(least: 1, most: 3)), Self.most(4), picks: person)
        #expect(fewer.value == .text("2") && fewer.by == [.person])
        #expect(told.choices.last?.options == ["1", "2", "3"] && told.choices.last?.forPerson == true && told.choices.last?.heading == "Tickets")
        let fives = try await run(Self.box("Tickets", takes: .init(least: 50, step: 5)), Self.most(62, digits: 2), picks: person)
        #expect(fives.value == .text("55.00") && told.choices.last?.options == ["50.00", "55.00", "60.00"])
        #expect(told.filled.count == 3, "the person's pick is the pick's to tell")

        // Mutations: a pick of the local layer's or none, and nothing within the limit to offer.
        for picks in [OutlineHandlers.Pick(index: 1, by: .localLayer), nil] {
            await #expect(throws: OutlineHandlers.Stop(description: "the site doesn't take the number of the decided Tickets ≤, and the person picked no other")) {
                _ = try await run(Self.box("Tickets", takes: .init(least: 1, most: 3)), Self.most(4), picks: picks)
            }
        }
        await #expect(throws: OutlineHandlers.Stop(description: "the site doesn't take the number of the decided Tickets ≤, nor any within it")) {
            _ = try await run(Self.box("Tickets", takes: .init(least: 6)), Self.most(4), picks: person)
        }
        // A field the agent can read that no limit is for stays the agent's, untouched.
        let left = try await run(Self.box("Tickets", value: "1"), nil)
        #expect(left.value == .text("1") && left.handled == nil && left.by.isEmpty)
    }

    @Test("A group of counts under a limit: its own number is chosen; one the page doesn't have is the person's pick of those within it; where they keep the pick they're asked about the whole group (milestone 9, B3)")
    func limitedGroups() async throws {
        final class Told { var choices: [OutlineHandlers.Choice] = [] }
        let told = Told()
        let counts = (1...6).map { T.option("\($0)", group: 2, required: true) }
        func run(_ limit: OutlineHandlers.Limit?, among group: [PageElement]? = nil, keeps: Bool = false, pick: OutlineHandlers.Pick) async throws -> [Int] {
            var deciders = OutlineHandlers.Deciders(pick: { choice in
                told.choices.append(choice)
                return pick
            })
            if keeps { deciders.listing = { _ in nil } }
            deciders.limit = { _, _, _ in limit }
            let handlers = try T.handlers(deciders: deciders)
            let site = T.Site(T.page(group ?? counts))
            _ = try await handlers.run(on: site.page, site: site)
            return site.page.elements.indices.filter { site.page.elements[$0].value == .selected(true) }
        }
        #expect(try await run(Self.most(4), pick: .init(index: 0, by: .localLayer)) == [3] && told.choices.isEmpty)
        #expect(try await run(Self.most(8), pick: .init(index: 1, by: .person)) == [1])
        #expect(told.choices.last?.options == ["1", "2", "3", "4", "5", "6"] && told.choices.last?.forPerson == true)
        // A page that skips the limit's own number: only those within it are offered, at most or at least.
        let skipped = [1, 2, 3, 5, 6].map { T.option("\($0)", group: 2, required: true) }
        #expect(try await run(Self.most(4), among: skipped, pick: .init(index: 2, by: .person)) == [2] && told.choices.last?.options == ["1", "2", "3"])
        let least = OutlineHandlers.Limit(number: 4, atMost: false, named: "Tickets ≥")
        #expect(try await run(least, among: skipped, pick: .init(index: 0, by: .person)) == [3] && told.choices.last?.options == ["5", "6"])
        // Theirs to keep: the whole group, as before; and with no limit, the local layer's pick.
        #expect(try await run(Self.most(4), keeps: true, pick: .init(index: 1, by: .person)) == [1] && told.choices.last?.forPerson == false)
        #expect(try await run(nil, pick: .init(index: 2, by: .localLayer)) == [2])
        // Mutation: the local layer's pick where only the person may.
        await #expect(throws: OutlineHandlers.Stop.self) { _ = try await run(Self.most(8), pick: .init(index: 1, by: .localLayer)) }
    }
}
