import Foundation
import Outline
@testable import Outlined
import Testing

/// Milestone 9, the mask's part 4 (the planner, 2026-12-25): while an agent outside is shown the pages, they're decided by what its
/// brief says and nothing else, and the first question that doesn't settle goes to deciders that know more, for good.
@MainActor @Suite("The first question of a page's that an agent's brief doesn't settle")
struct BeyondTests {
    typealias Page = HandRecordTests.Page
    typealias Handlers = OutlineHandlers

    /// What went beyond, and whether the deciders that know more were asked anything.
    final class Asked {
        var questions: [Handlers.Unsettled] = [], further = 0
    }

    /// The marks of `elements` once `its` have decided what they settle, and those that know more, who take the last of anything, the rest.
    static func run(_ elements: [PageElement], _ its: Handlers.Deciders, _ asked: Asked, again: [PageElement]? = nil) async throws -> [PageElement.Handling?] {
        var its = its
        its.beyond = { question in
            asked.questions.append(question)
            var full = Handlers.Deciders(pick: { choice in
                asked.further += 1
                return Handlers.Pick(index: choice.options.count - 1, by: .person)
            }, value: { _, _, _ in
                asked.further += 1
                return .fill("4")
            })
            full.offered = { _ in .unchecked }
            return full
        }
        let site = Page(elements), handlers = try OutlineHandlersTests.handlers(deciders: its)
        var marks = try await handlers.run(on: site.page, site: site).elements.map(\.handled)
        if let again {
            site.page = PageRead(origin: site.page.origin, path: "/next", elements: again)
            marks = try await handlers.run(on: site.page, site: site).elements.map(\.handled)
        }
        return marks
    }

    static func deciders(_ offered: Handlers.Offered = .unchecked, pick: Int? = nil, value: Handlers.FreeValue? = nil) -> Handlers.Deciders {
        Handlers.Deciders(pick: { _ in pick.map { Handlers.Pick(index: $0, by: .localLayer) } }, value: { _, _, _ in value }, offered: { _ in offered })
    }

    static func options(_ words: [String] = ["Quillon", "Merrow"], required: Bool = true, set: Int? = nil) -> [PageElement] {
        words.enumerated().map { place, word in
            PageElement(kind: .option, text: word, value: .selected(place == set), structure: PageStructure(control: "radio", required: required, form: 0, group: 0, legend: "Ferrowyn", name: "f"))
        }
    }
    static func box(_ value: String = "", required: Bool = true) -> [PageElement] {
        [PageElement(kind: .field(.number), text: "Quillon", value: .text(value), structure: PageStructure(control: "number", required: required, form: 0, name: "n"))]
    }
    static func links(_ words: [String], when: Bool = false) -> [PageElement] {
        words.enumerated().map { PageElement(kind: .link, text: $0.element, structure: PageStructure(group: 0, when: when ? "2027-01-0\($0.offset + 4)T10:00" : nil, target: "/to/\($0.offset)")) }
    }

    @Test("What the brief settles stays: an option it proves, one the local layer picks by it, a box it fills. Nothing is asked of those that know more")
    func settles() async throws {
        let asked = Asked()
        #expect(try await Self.run(Self.options(), Self.deciders(.one(0)), asked) == [.chosenByThreshold, .handledElsewhere])
        #expect(try await Self.run(Self.options(), Self.deciders(.several([0, 1]), pick: 1), asked) == [.handledElsewhere, .chosenByThreshold])
        #expect(try await Self.run(Self.box(), Self.deciders(value: .fill("2")), asked) == [.filledByThreshold])
        #expect(try await Self.run(Self.box(), Self.deciders(pick: 1, value: .choose(["1", "2"])), asked) == [.filledByThreshold])
        #expect(asked.questions.isEmpty && asked.further == 0)
    }

    @Test("What it doesn't goes beyond, once, and is decided there: a choice nothing is said of, several left, none that fits; a box; what the site had set or doesn't need, too")
    func goesBeyond() async throws {
        for offered in [Handlers.Offered.unchecked, .several([0, 1]), .narrowed([0, 1]), .none("Day =")] {
            let asked = Asked()
            #expect(try await Self.run(Self.options(), Self.deciders(offered), asked) == [.handledElsewhere, .chosenByYou], "\(offered)")
            #expect(asked.questions == [Handlers.Unsettled(kind: .choice, required: true, preset: false, readable: false)] && asked.further == 1)
        }
        for (page, question) in [(Self.options(required: false), Handlers.Unsettled(kind: .choice, required: false, preset: false, readable: false)),
                                 (Self.options(set: 0), Handlers.Unsettled(kind: .choice, required: true, preset: true, readable: false)),
                                 (Self.box(), Handlers.Unsettled(kind: .count, required: true, preset: false, readable: false)),
                                 (Self.box("1", required: false), Handlers.Unsettled(kind: .count, required: false, preset: true, readable: false))] {
            let asked = Asked()
            _ = try await Self.run(page, Self.deciders(), asked)
            #expect(asked.questions == [question] && asked.further == 1)
        }
        let count = Asked()
        _ = try await Self.run(Self.box(), Self.deciders(value: .choose(["1", "2"])), count)
        #expect(count.questions.map(\.kind) == [.count] && count.further == 1)
        #expect(Handlers.Unsettled(kind: .choice, required: true, preset: true, readable: false).said == "choice, required, preset")
    }

    @Test("Options the agent can read are its own to pick only where its brief answers them")
    func readable() async throws {
        let words = ["Sign in", "Email"], answered = Asked(), not = Asked()
        #expect(try await Self.run(Self.options(words), Self.deciders(pick: 1), answered) == [nil, nil] && answered.questions.isEmpty)
        // Left to the agent by the deciders that know more, as in any run.
        #expect(try await Self.run(Self.options(words), Self.deciders(), not) == [nil, nil])
        #expect(not.questions == [Handlers.Unsettled(kind: .choice, required: true, preset: false, readable: true)] && not.further == 0)
    }

    @Test("What only the person or their calendar answers goes beyond even where the brief would do; a menu, a link alone and times the brief rules out don't")
    func theirs() async throws {
        let items = Asked(), times = Asked(), none = Asked()
        var its = Self.deciders(.one(0))
        its.listing = { _ in .items }
        its.asksTheRest = false
        _ = try await Self.run(Self.links(["Quillon", "Merrow"]), its, items)
        #expect(items.questions == [Handlers.Unsettled(kind: .choice, required: false, preset: false, readable: false, items: true)])
        its = Self.deciders(.one(0))
        its.free = { _, _ in .first(0) }
        _ = try await Self.run(Self.links(["Quillon", "Merrow"], when: true), its, times)
        #expect(times.questions.map(\.kind) == [.dateAndTime])
        its = Self.deciders()
        its.names = { _ in false }
        #expect(try await Self.run(Self.links(["Quillon", "Merrow"]), its, none) == [nil, nil])
        #expect(try await Self.run(Self.links(["Quillon"]), Self.deciders(), none) == [nil])
        let ruled = try await Self.run(Self.links(["Quillon", "Merrow"], when: true) + [PageElement(kind: .link, text: "Next", structure: PageStructure(target: "/later"))], Self.deciders(.none("Day =")), none)
        #expect(ruled == [.ruledOut, .ruledOut, nil] && none.questions.isEmpty && none.further == 0)
    }

    @Test("From that question on every other one is theirs, on that page and the next, and it's told of once: what the brief had settled there is decided again (the planner, 2026-12-26)")
    func forGood() async throws {
        let asked = Asked()
        let first = Asked(), page = Self.box() + Self.options()
        #expect(try await Self.run(page, Self.deciders(.one(0)), first) == [.filledByThreshold, .handledElsewhere, .chosenByYou])
        #expect(first.further == 2, "\(first.further)")
        let marks = try await Self.run(page, Self.deciders(.one(0)), asked, again: Self.options(["Sable", "Tarn"]))
        #expect(marks == [.handledElsewhere, .chosenByYou] && asked.questions.map(\.kind) == [.count] && asked.further == 3, "\(asked.further)")
    }
}
