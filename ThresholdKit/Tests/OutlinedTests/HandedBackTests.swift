import Foundation
import Outline
@testable import Outlined
import Testing

/// Milestone 9, handing back (the planner, 2026-12-26): a question an outside agent's brief didn't settle is home's alone, and the agent's own
/// deciders may go on once it's answered. Until then nothing of the answer is on the page, and nothing else is decided by anybody who knows more.
@MainActor
struct HandedBackTests {
    typealias Handlers = OutlineHandlers
    typealias Reopened = ReopenedPageTests

    /// What came of it: each question home was asked, each answer that was read, and what the page had and home had been asked by then.
    @MainActor final class Seen {
        var beyond: [Handlers.Unsettled] = []
        var asked: [String] = []
        var answered: [Handlers.Answered?] = []
        var calls: [[String]] = []
        /// How many questions home had been asked by then.
        var askedBy: [Int] = []
    }

    /// Handlers whose own deciders pick `brief`, and home `home`; `back`: whether an answer goes back.
    static func handlers(_ brief: [String], home: [String], by: Handlers.Decider = .person, back: @escaping @MainActor (Handlers.Answered) -> Bool = { _ in true }, seen: Seen, site: Reopened.Site,
                         full with: @MainActor (inout Handlers.Deciders) -> Void = { _ in }, while thinking: @escaping @MainActor () -> Void = {}) throws -> Handlers {
        func picking(_ words: [String], _ by: Handlers.Decider) -> @MainActor (Handlers.Choice) async throws -> Handlers.Pick? {
            { choice in words.lazy.compactMap { choice.options.firstIndex(of: $0) }.first.map { Handlers.Pick(index: $0, by: by) } }
        }
        var full = Handlers.Deciders(pick: { choice in
            seen.asked.append(choice.heading)
            thinking()
            return try await picking(home, by)(choice)
        })
        with(&full)
        var its = Handlers.Deciders(pick: picking(brief, .localLayer)), again: Handlers.Deciders?
        its.beyond = { [full] question in
            seen.beyond.append(question)
            var alone = full
            alone.settles = { answer in
                seen.answered.append(answer)
                seen.calls.append(site.calls)
                seen.askedBy.append(seen.asked.count)
                return answer.map(back) == true ? again : nil
            }
            return alone
        }
        again = its
        return try OutlineHandlersTests.handlers(deciders: its)
    }

    static let three = Reopened.options(["Ferrowyn", "Sabran"], group: 0, legend: "Quillon") + Reopened.options(["Merrin", "Tolva"], group: 1, legend: "Corvanne") + Reopened.options(["Ilvane", "Oster"], group: 2, legend: "Brask")

    @Test("The answer goes back before any of it is on the page, and the agent's own deciders go on: home is asked that one question and no other, and each later one goes to it the same way")
    func goesBack() async throws {
        let seen = Seen(), site = Reopened.Site(Self.three)
        // The brief decides the first and the last; home knows better about both, and is asked about neither.
        let handlers = try Self.handlers(["Sabran", "Oster"], home: ["Ferrowyn", "Tolva", "Ilvane"], seen: seen, site: site)
        let after = try await handlers.run(on: site.page, site: site)
        #expect(seen.asked == ["Corvanne"] && seen.beyond.count == 1 && seen.answered.map { $0?.pick } == [Handlers.Pick(index: 1, by: .person)])
        #expect(seen.answered.first??.choice.options == ["Merrin", "Tolva"] && seen.answered.first??.isInAForm == true)
        #expect(seen.calls == [["click Sabran"]], "before it's on the page")
        #expect(site.calls == ["click Sabran", "click Tolva", "click Oster"] && Reopened.chosen(after) == ["Sabran", "Tolva", "Oster"])
        #expect(after.elements.first { $0.text == "Tolva" }?.handled == .chosenByYou && after.elements.first { $0.text == "Oster" }?.handled == .chosenByThreshold)
        // It's decided for good, and handed on no more.
        _ = try await handlers.run(on: site.page, site: site)
        #expect(site.calls.count == 3 && seen.asked.count == 1)

        let two = Seen(), other = Reopened.Site(Self.three), both = try Self.handlers(["Sabran"], home: ["Ferrowyn", "Tolva", "Ilvane"], seen: two, site: other)
        _ = try await both.run(on: other.page, site: other)
        #expect(two.asked == ["Corvanne", "Brask"] && two.calls == [["click Sabran"], ["click Sabran", "click Tolva"]] && other.calls == ["click Sabran", "click Tolva", "click Ilvane"])
    }

    @Test("Where it doesn't go back, home goes on for good as at any question: all of it is decided again but that one, which nobody's asked twice", arguments: [Handlers.Decider.person, .localLayer, .code])
    func staysAtHome(by: Handlers.Decider) async throws {
        let seen = Seen(), site = Reopened.Site(Self.three)
        let handlers = try Self.handlers(["Sabran", "Oster"], home: ["Ferrowyn", "Tolva", "Ilvane"], by: by, back: { _ in false }, seen: seen, site: site)
        let after = try await handlers.run(on: site.page, site: site)
        #expect(seen.asked == ["Corvanne", "Quillon", "Brask"] && seen.beyond.count == 1 && seen.answered.count == 1 && seen.calls == [["click Sabran"]])
        #expect(Reopened.chosen(after) == ["Ferrowyn", "Tolva", "Ilvane"])
    }

    @Test("What nothing home has settles is answered on the person's card while it's still home's one question: that's their answer, and what stands below it is for whoever goes on")
    func answeredOnACard() async throws {
        for back in [true, false] {
            let seen = Seen(), site = Reopened.Site(Array(Self.three.dropFirst(2)))
            let handlers = try Self.handlers(["Oster"], home: ["Ilvane"], back: { _ in back }, seen: seen, site: site, full: { $0.offered = { _ in .unchecked } })
            var cards: [[String]] = []
            handlers.answersOpen = { open, _ in
                cards.append(open.boxes.map(\.question))
                return open.boxes.map { _ in (.option(1), .person) }
            }
            let after = try await handlers.run(on: site.page, site: site)
            #expect(cards == [["Corvanne"]] && seen.beyond.count == 1 && seen.answered.map { $0?.pick } == [Handlers.Pick(index: 1, by: .person)] && seen.answered.first??.isInAForm == true, "\(back): \(cards) \(seen.answered)")
            #expect(seen.calls == [[]] && Reopened.chosen(after) == ["Tolva", back ? "Oster" : "Ilvane"], "\(back): \(site.calls)")
        }
    }

    @Test("With something else to decide first, home has it all: that's decided by nobody who knows more while an answer may still go back")
    func somethingElseFirst() async throws {
        // As the person is deciding, the page asks something new, above the question or below it.
        for new in [0, 2] {
            let seen = Seen(), site = Reopened.Site(Reopened.options(["Merrin", "Tolva"], group: 1, legend: "Corvanne"))
            var changed = false
            let handlers = try Self.handlers([], home: ["Tolva", "Ilvane"], seen: seen, site: site, while: {
                guard !changed else { return }
                changed = true
                let more = Reopened.options(["Ilvane", "Oster"], group: 0, legend: "Brask"), asked = Reopened.options(["Merrin", "Corra"], group: 1, legend: "Corvanne")
                site.open(new == 0 ? more + asked : asked + more)
            })
            // What they picked is theirs, though the page doesn't offer it any more; what it asks now is a question of its own, and so is the new one.
            _ = try? await handlers.run(on: site.page, site: site)
            #expect(seen.answered.first??.pick.by == .person && seen.answered.first??.choice.options == ["Merrin", "Tolva"] && seen.beyond.count > 1)
        }
        // Another question stands below it, and nobody answers the first: that's settled before home decides the other, knowing more.
        var optional = Reopened.options(["Merrin", "Tolva"], group: 1, legend: "Corvanne")
        for index in optional.indices { optional[index].structure.required = false }
        let below = Seen(), both = Reopened.Site(optional + Reopened.options(["Ilvane", "Oster"], group: 2, legend: "Brask"))
        let unanswered = try Self.handlers([], home: ["Ilvane"], back: { $0.pick.by == .person }, seen: below, site: both, full: { $0.offered = { _ in .unchecked } })
        let settled = try await unanswered.run(on: both.page, site: both)
        #expect(below.answered.count == 1 && below.askedBy == [1] && below.beyond.count == 1 && Reopened.chosen(settled) == ["Ilvane"], "\(below.askedBy) \(below.asked)")
        // The question's gone by the time there's a page to decide: whatever else is asked there isn't the one that may go back.
        let seen = Seen(), site = Reopened.Site(Reopened.options(["Merrin", "Tolva"], group: 1, legend: "Corvanne")), other = Reopened.options(["Ilvane", "Oster"], group: 0, legend: "Brask")
        let handlers = try Self.handlers([], home: ["Ilvane"], seen: seen, site: site, full: { full in
            full.offered = { choice in
                guard choice.heading == "Corvanne" else { return .unchecked }
                site.open(other)
                throw Handlers.Stop(description: "gone")
            }
        })
        await #expect(throws: Handlers.Stop.self) { _ = try await handlers.run(on: site.page, site: site) }
        #expect(seen.answered.isEmpty, "a run that stops there never says how it was settled")
        let after = try await handlers.run(on: site.page, site: site)
        #expect(seen.answered.count == 1 && seen.answered[0] == nil && Reopened.chosen(after) == ["Ilvane"] && handlers.deciders.settles == nil)
    }

    @Test("A question nobody answers goes back as none, whatever became of it: the site's own option kept, times ruled out")
    func nobody() async throws {
        // The site had set one, and nothing picks another: it's the site's, not the person's.
        var set = Reopened.options(["Merrin", "Tolva"], group: 1, legend: "Corvanne")
        set[0].value = .selected(true)
        let seen = Seen(), site = Reopened.Site(set), kept = try Self.handlers([], home: [], seen: seen, site: site, full: { $0.offered = { _ in .unchecked } })
        _ = try await kept.run(on: site.page, site: site)
        #expect(seen.answered.map { $0?.pick.by } == [.site] && kept.deciders.settles == nil)

        // None of the page's times is one the person's free for: the run goes on from it, and it's home's from there.
        let times = ["09:30", "11:00"].map { PageElement(kind: .link, text: $0, structure: PageStructure(group: 0, when: "2027-01-08T\($0)", target: "/at/\($0)")) }
        let on = PageElement(kind: .link, text: "Oster", structure: PageStructure(target: "/week/2")), late = Seen(), week = Reopened.Site(times + [on])
        let ruled = try Self.handlers([], home: [], seen: late, site: week, full: { $0.free = { _, _ in .none(orElse: []) } })
        _ = try? await ruled.run(on: week.page, site: week)
        #expect(late.answered.count == 1 && late.answered[0] == nil && ruled.deciders.settles == nil)
    }

    @Test("A box's answer is what goes in it, under the box's own words; links are the site's things, and so is a list of its items, however it's laid out")
    func shapes() async throws {
        let box = OutlineHandlersTests.field("Merrows", "number", kind: .number), seen = Seen(), site = Reopened.Site([box])
        let handlers = try Self.handlers([], home: [], seen: seen, site: site, full: { full in
            full.value = { _, _, _ in .choose(["2", "3"]) }
            full.pick = { _ in Handlers.Pick(index: 1, by: .person) }
        })
        _ = try await handlers.run(on: site.page, site: site)
        #expect(seen.answered.first??.choice.options == ["3"] && seen.answered.first??.choice.heading == "Merrows" && seen.answered.first??.pick == Handlers.Pick(index: 0, by: .person) && seen.answered.first??.isInAForm == true)
        #expect(seen.calls == [[]] && site.calls == ["insert 3"])

        for (kind, items, inAForm) in [(OutlineKind.link, false, false), (.option, true, false), (.option, false, true)] {
            let seen = Seen(), site = Reopened.Site(Reopened.options(["Merrin", "Tolva"], kind: kind))
            let handlers = try Self.handlers([], home: ["Tolva"], seen: seen, site: site)
            var its = handlers.deciders
            if items { its.listing = { _ in .items } }
            handlers.deciders = its
            _ = try await handlers.run(on: site.page, site: site)
            #expect(seen.answered.first??.isInAForm == inAForm && seen.beyond.first?.items == items, "\(kind) \(items)")
        }
    }

    @Test("After a look at another page of the list, home has that one question alone, and its answer goes back as at any: the agent's own deciders are asked for no look before")
    func afterALook() async throws {
        let seen = Seen(), site = LookedAtTests.Site()
        var looks = 0
        let handlers = try Self.handlers([], home: ["Sabran"], seen: seen, site: Reopened.Site([]))
        handlers.deciders.looks = { _ in
            looks += 1
            return Handlers.Deciders.Look(place: 0, deciders: Handlers.Deciders())
        }
        _ = try await handlers.run(on: try await site.read(), site: site)
        #expect(handlers.looksAt?.address == "/a" && seen.beyond.isEmpty && seen.asked.isEmpty && looks == 1, "nobody has heard of the question")
        handlers.goesOn()
        #expect(handlers.looksAt == nil && seen.beyond.count == 1)
        let after = try await handlers.run(on: try await site.read(), site: site)
        #expect(seen.asked.count == 1 && seen.answered.map { $0?.choice.options } == [["Appointment", "Reference", "Sabran"]] && seen.answered.first??.pick == Handlers.Pick(index: 2, by: .person) && looks == 1)
        #expect(after.elements.first { $0.text == "Sabran" }?.handled == .chosenByYou && handlers.deciders.beyond != nil && handlers.deciders.settles == nil)
    }

    @Test("A list laid out as cards is no question for anybody to answer: after the look home has the page for good, marks the one it can prove, asked of each once, and nobody is asked which")
    func afterALookAtCards() async throws {
        for proves in ["Sabran", nil] {
            let seen = Seen(), site = LookedAtTests.Site(LookedAtTests.cards)
            var checked: [String] = []
            let handlers = try Self.handlers([], home: ["Sabran"], seen: seen, site: Reopened.Site([]), full: { full in
                full.offered = { checked += $0.options; return $0.options == [proves] ? .one(0) : .unchecked }
            })
            handlers.deciders.offered = { _ in .unchecked }
            handlers.deciders.looks = { _ in Handlers.Deciders.Look(place: 0, deciders: Handlers.Deciders()) }
            _ = try await handlers.run(on: try await site.read(), site: site)
            #expect(handlers.looksAt?.address == "/a" && seen.beyond.isEmpty && checked.isEmpty, "nobody has heard of the question")
            handlers.goesOn()
            let after = try await handlers.run(on: try await site.read(), site: site)
            #expect(seen.beyond.count == 1 && seen.asked.isEmpty && handlers.deciders.beyond == nil && handlers.deciders.settles == nil)
            #expect(seen.answered.count == 1 && seen.answered[0] == nil && checked == ["Appointment", "Reference", "Sabran"], "\(checked)")
            #expect(after.elements.map(\.handled) == [nil, nil, nil, proves.map { _ in .chosenByThreshold }])
        }
    }
}
