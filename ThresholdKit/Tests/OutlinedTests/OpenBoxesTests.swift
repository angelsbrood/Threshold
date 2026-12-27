import Foundation
import Outline
@testable import Outlined
import Testing

/// What a form on the outline won't go without and nothing decided gives is answered as a held form's, in place of a stop (milestone 9, stepping
/// in; the planner, 2026-12-26). Here the person answers all of it.
@MainActor
struct OpenBoxesTests {
    typealias Handlers = OutlineHandlers
    typealias Reopened = ReopenedPageTests

    /// Somebody with their answers in turn; none left: they give none.
    final class Person {
        var replies: [[Int]?], open: [Handlers.OpenBoxes] = [], meanwhile: (() -> Void)?
        init(_ replies: [Int]?...) { self.replies = replies }
        func answers(_ asked: Handlers.OpenBoxes) -> [Int]? {
            open.append(asked)
            meanwhile?()
            return replies.isEmpty ? nil : replies.removeFirst()
        }
    }

    static func number(_ label: String, _ value: String = "", required: Bool = true, form: Int? = 0, kind: OutlineFieldKind = .number) -> PageElement {
        PageElement(kind: .field(kind), text: label, value: .text(value), structure: PageStructure(control: "\(kind)", required: required, form: form))
    }
    static func list(_ legend: String?, _ options: [String], group: Int = 0) -> [PageElement] { Reopened.options(options, group: group, legend: legend) }
    /// A menu that opens on a line which only asks for a choice, and one that's the page's own field for it.
    static func menu(_ label: String, _ options: [String], chosen: Int = 0, group: Int = 5) -> [PageElement] {
        let its = PageStructure(control: "select", required: true, form: 0, group: group, legend: label)
        return [PageElement(kind: .field(.choice), text: label, structure: its)] + (["Ilvane first"] + options).enumerated().map { place, words in
            var one = its
            (one.name, one.sends, one.action) = ("menu", place == 0 ? "" : words, "/ask")
            return PageElement(kind: .option, text: words, value: .selected(place == chosen), depth: 1, structure: one)
        }
    }

    static func handlers(_ person: Person?, value: [String: String] = [:], pick: @escaping @MainActor (Handlers.Choice) -> Int? = { _ in nil }) throws -> Handlers {
        let made = try OutlineHandlersTests.handlers(deciders: .init(pick: { asked in pick(asked).map { Handlers.Pick(index: $0, by: .localLayer) } }, value: { _, _, label in value[label].map { .fill($0) } }, offered: { _ in .unchecked }))
        if let person {
            made.answersOpen = { open, _ in person.answers(open).map { answers in zip(open.boxes + open.boxes, answers).map { ($0.options.isEmpty ? .words("\($1)") : .option($1), .person) } } }
        }
        return made
    }

    static let noCount = Handlers.Stop(description: "nothing decided a count the agent can't fill", missing: .count), noChoice = Handlers.Stop(description: "nothing picked a choice the agent can't read")

    @Test("All a form needs and nobody said is asked at once, by the page's own questions and answers, after its other questions are settled; each answer goes in its own place, once")
    func answered() async throws {
        let person = Person([4, 1, 12]), elements = [Self.number("Quillon")] + Self.list("Sabran", ["Ferrowyn", "Ilvane", "Merrow"]) + [Self.number("Tolvane"), Self.number("Bryndle")]
        let handlers = try Self.handlers(person, value: ["Bryndle": "7"]), site = Reopened.Site(elements)
        let after = try await handlers.run(on: site.page, site: site)
        #expect(person.open.map(\.boxes) == [[.init("Quillon"), .init("Sabran", options: ["Ferrowyn", "Ilvane", "Merrow"]), .init("Tolvane")]], "\(person.open)")
        #expect(person.open.first?.questions.sorted() == ["Bryndle", "Quillon", "Sabran", "Tolvane"] && person.open.first?.asksForACode == false)
        #expect(site.calls == ["insert 7", "click Ilvane", "insert 4", "insert 12"], "\(site.calls)")
        #expect(after.elements.map(\.handled) == [.filledByThreshold, .handledElsewhere, .chosenByYou, .handledElsewhere, .filledByThreshold, .filledByThreshold])
        #expect(handlers.fired.map(\.decidedBy) == [.localLayer, .person, .person, .person])
        // Read again, nobody's asked again; opened again empty, the answers go in again.
        _ = try await handlers.run(on: site.page, site: site)
        site.open([PageElement(kind: .heading(level: 1), text: "Book")], path: "/")
        _ = try await handlers.run(on: site.page, site: site)
        site.open(elements)
        _ = try await handlers.run(on: site.page, site: site)
        #expect(person.open.count == 1 && site.calls.count == 8 && Set(site.calls).count == 4, "\(site.calls)")
    }

    @Test("What the hand entered of the person's answers is kept for the checks as theirs, by the field it went in")
    func kept() async throws {
        var one = Self.number("Quillon")
        (one.structure.name, one.structure.action) = ("many", "/ask")
        let handlers = try Self.handlers(Person([4])), site = Reopened.Site([one])
        _ = try await handlers.run(on: site.page, site: site)
        #expect(handlers.entered.map(\.value) == ["4"] && handlers.entered.map(\.by) == [.person] && handlers.entered.map(\.place) == [.field(form: "/ask", name: "many")], "\(handlers.entered)")
    }

    @Test("Without their answer, or with nobody to ask, the run stops for what it stopped for before, and nothing is entered")
    func unanswered() async throws {
        for (elements, stop) in [([Self.number("Quillon")], Self.noCount), (Self.list("Sabran", ["Ferrowyn", "Ilvane"]), Self.noChoice)] {
            for person in [Person(), Person([1, 2]), nil] {
                let site = Reopened.Site(elements), handlers = try Self.handlers(person)
                await #expect(throws: stop) { try await handlers.run(on: site.page, site: site) }
                #expect(site.calls.isEmpty && person.map { $0.open.count == 1 } != false, "\(site.calls)")
            }
        }
        // An answer the list doesn't have is none.
        let site = Reopened.Site(Self.list("Sabran", ["Ferrowyn", "Ilvane"])), handlers = try Self.handlers(Person([2]))
        await #expect(throws: Self.noChoice) { try await handlers.run(on: site.page, site: site) }
        #expect(site.calls.isEmpty)
        // Nor is one of another kind.
        for (elements, answer) in [([Self.number("Quillon")], .option(0)), (Self.list("Sabran", ["Ferrowyn", "Ilvane"]), .words("Ilvane"))] as [([PageElement], Handlers.OpenBoxes.Answer)] {
            let site = Reopened.Site(elements), handlers = try Self.handlers(nil)
            handlers.answersOpen = { _, _ in [(answer, .person)] }
            await #expect(throws: Handlers.Stop.self) { try await handlers.run(on: site.page, site: site) }
            #expect(site.calls.isEmpty)
        }
    }

    @Test("What the page can do without, has set itself or is answered by somebody isn't asked, and nor is a day, a time or links to go on by")
    func notAsked() async throws {
        let person = Person([1], [1], [1])
        var optional = Self.list("Sabran", ["Ferrowyn", "Ilvane"])
        for index in optional.indices { optional[index].structure.required = false }
        for elements in [optional, [Self.number("Quillon", required: false)], [Self.number("Quillon", "1")], Self.menu("Sabran", ["Ferrowyn", "Ilvane"], chosen: 2)] {
            let site = Reopened.Site(elements)
            _ = try await Self.handlers(person).run(on: site.page, site: site)
            #expect(site.calls.isEmpty)
        }
        let decided = Reopened.Site([Self.number("Quillon")] + Self.list("Sabran", ["Ferrowyn", "Ilvane"]))
        _ = try await Self.handlers(person, value: ["Quillon": "6"], pick: { _ in 0 }).run(on: decided.page, site: decided)
        #expect(decided.calls == ["click Ferrowyn", "insert 6"])
        for kind in [OutlineFieldKind.date, .time] {
            let site = Reopened.Site([Self.number("Quillon", kind: kind)])
            await #expect(throws: Handlers.Stop(description: "nothing decided a date or time the agent can't fill", missing: .dateAndTime)) { try await Self.handlers(person).run(on: site.page, site: site) }
        }
        // A list with no answer in it is nobody's to answer.
        var empty = Self.list("Sabran", ["Ferrowyn", "Ilvane"])
        for index in empty.indices { empty[index].structure.sends = "" }
        let nothing = Reopened.Site(empty)
        await #expect(throws: Self.noChoice) { try await Self.handlers(person).run(on: nothing.page, site: nothing) }
        var ways = Reopened.options(["Ferrowyn", "Ilvane"], kind: .link)
        for index in ways.indices { ways[index].structure.required = true }
        let links = Reopened.Site(ways)
        await #expect(throws: Self.noChoice) { try await Self.handlers(person).run(on: links.page, site: links) }
        #expect(person.open.isEmpty)
    }

    @Test("A box whose count was to be picked from a few, with none picked, is asked about too, but one the site can do without; and nobody's asked twice for a pick that was theirs to make")
    func picks() async throws {
        func handlers(_ person: Person, _ deciders: Handlers.Deciders) throws -> Handlers {
            let made = try OutlineHandlersTests.handlers(deciders: deciders)
            made.answersOpen = { open, _ in person.answers(open).map { $0.map { (.words("\($0)"), .person) } } }
            return made
        }
        let few = Handlers.Deciders(pick: { _ in nil }, value: { _, _, _ in .choose(["2", "3"]) })
        for required in [true, false] {
            let person = Person([4]), site = Reopened.Site([Self.number("Quillon", required: required)]), its = try handlers(person, few)
            if required { _ = try await its.run(on: site.page, site: site) } else {
                await #expect(throws: Handlers.Stop(description: "nothing picked a count the agent can't fill")) { try await its.run(on: site.page, site: site) }
            }
            #expect(person.open.count == (required ? 1 : 0) && site.calls == (required ? ["insert 4"] : []), "\(site.calls)")
        }
        var theirs = Handlers.Deciders(pick: { _ in nil }, listing: { _ in nil })
        theirs.asksTheRest = true
        let person = Person([0]), site = Reopened.Site(Self.list("Sabran", ["Ferrowyn", "Ilvane"])), its = try handlers(person, theirs)
        await #expect(throws: Self.noChoice) { try await its.run(on: site.page, site: site) }
        // Where the run may leave a box empty, it still may, for what isn't asked; what can be asked is.
        its.deciders.leavesOpen = { true }
        _ = try await its.run(on: site.page, site: site)
        #expect(person.open.isEmpty && its.leftOpen == [.choice] && its.notSettled == Self.noChoice && site.calls.isEmpty)
        let both = Reopened.Site([Self.number("Quillon"), PageElement(kind: .field(.date), text: "Tessel", value: .text(""), structure: PageStructure(control: "date", required: true, form: 0))])
        var none = Handlers.Deciders(pick: { _ in nil }, value: { _, _, _ in nil })
        none.leavesOpen = { true }
        let last = Person([4]), made = try handlers(last, none)
        _ = try await made.run(on: both.page, site: both)
        #expect(last.open.map { $0.boxes.map(\.question) } == [["Quillon"]] && made.leftOpen == [.dateAndTime] && both.calls == ["insert 4"], "\(both.calls)")
    }

    @Test("A menu that opens on a line which only asks for a choice has no answer in it: the person is asked with its answers alone, and theirs is chosen. With nobody to ask it stays as it was")
    func aMenusFirstLine() async throws {
        let person = Person([1]), site = Reopened.Site(Self.menu("Sabran", ["Ferrowyn", "Merrow"]))
        _ = try await Self.handlers(person).run(on: site.page, site: site)
        #expect(person.open.map(\.boxes) == [[.init("Sabran", options: ["Ferrowyn", "Merrow"])]] && person.open.first?.questions == ["Sabran"], "\(person.open)")
        #expect(site.calls == ["click Merrow"])
        let alone = Reopened.Site(Self.menu("Sabran", ["Ferrowyn", "Merrow"]))
        _ = try await Self.handlers(nil).run(on: alone.page, site: alone)
        #expect(alone.calls.isEmpty)
    }

    @Test("Each form has a card of its own, and a question is told from another by what the page calls it: two that read the same are both on the list, and a group with no name of its own has none")
    func forms() async throws {
        let person = Person([4], [5]), site = Reopened.Site([Self.number("Quillon"), Self.number("Tolvane", form: 1)])
        _ = try await Self.handlers(person).run(on: site.page, site: site)
        #expect(person.open.map(\.boxes) == [[.init("Quillon")], [.init("Tolvane")]] && person.open.map(\.questions) == [["Quillon"], ["Tolvane"]] && site.calls == ["insert 4", "insert 5"], "\(person.open) \(site.calls)")
        let same = Person(), twice = Reopened.Site([PageElement(kind: .heading(level: 1), text: "Merrow")] + Self.list("Sabran", ["Ferrowyn", "Ilvane"]) + Self.list("Sabran", ["Ferrowyn", "Ilvane"], group: 1) + Self.list(nil, ["Ferrowyn", "Ilvane"], group: 2))
        await #expect(throws: Self.noChoice) { try await Self.handlers(same).run(on: twice.page, site: twice) }
        #expect(same.open.first?.questions == ["Sabran", "Sabran"] && same.open.first?.boxes.map(\.question) == ["Sabran", "Sabran", ""], "\(same.open)")
        var code = Self.number("Tolvane", required: false)
        for token in ["one-time-code", "cc-number", "name"] {
            code.structure.autocomplete = [token]
            let beside = Person(), site = Reopened.Site([Self.number("Quillon"), code])
            await #expect(throws: Self.noCount) { try await Self.handlers(beside).run(on: site.page, site: site) }
            #expect(beside.open.first?.asksForACode == (token != "name"), "\(token)")
        }
    }

    @Test("A page that asks something else once they've answered, or has an answer by then, gets nothing")
    func movedOn() async throws {
        for next in [[Self.number("Tolvane")], [Self.number("Quillon", "2")], []] as [[PageElement]] {
            let person = Person([4]), site = Reopened.Site([Self.number("Quillon")]), handlers = try Self.handlers(person)
            person.meanwhile = { site.open(next) }
            await #expect(throws: Handlers.Stop(description: "the site's page moved on while the person was asked")) { try await handlers.run(on: site.page, site: site) }
            #expect(site.calls.isEmpty)
        }
        let person = Person([1]), site = Reopened.Site(Self.list("Sabran", ["Ferrowyn", "Ilvane"])), handlers = try Self.handlers(person)
        person.meanwhile = { site.open(Self.list("Sabran", ["Ilvane", "Ferrowyn"])) }
        await #expect(throws: Handlers.Stop.self) { try await handlers.run(on: site.page, site: site) }
        #expect(site.calls.isEmpty, "the same place holds another answer")
    }
}
