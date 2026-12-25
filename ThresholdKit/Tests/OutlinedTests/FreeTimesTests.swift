import Foundation
import Outline
@testable import Outlined
import Testing

/// "At a time I'm free" on the outline (milestone 9; the person, 2026-12-24): the handler asks the run
/// which of a page's times that is, once the check has ruled out what it can, and marks it by code; a
/// page with none is left for the site's other times, and only then does the person pick. Each with its
/// mutation caught.
@MainActor
struct FreeTimesTests {
    typealias T = OutlineHandlersTests
    typealias W = WeekPagesTests

    /// The run's two sources, scripted: what the iPhone made of the times, and the person's pick.
    final class Asked {
        var times: [[String?]] = []
        var places: [[Int]] = []
        var picks: [[String]] = []
        var answers: [OutlineHandlers.Free]
        /// The place the person picks, of those they're shown; nil when nobody is there to.
        var pick: Int?
        init(_ answers: [OutlineHandlers.Free], pick: Int? = 0) { (self.answers, self.pick) = (answers, pick) }

        @MainActor func deciders(_ offered: OutlineHandlers.Offered? = nil) -> OutlineHandlers.Deciders {
            var deciders = OutlineHandlers.Deciders(pick: { choice in
                self.picks.append(choice.options)
                return self.pick.map { OutlineHandlers.Pick(index: $0, by: .person) }
            })
            if let offered { deciders.offered = { _ in offered } }
            deciders.free = { choice, places in
                self.times.append(choice.whens)
                self.places.append(places)
                return self.answers.count > 1 ? self.answers.removeFirst() : self.answers[0]
            }
            return deciders
        }
    }

    static func run(_ asked: Asked, _ elements: [PageElement] = OfferedHandlersTests.slots, offered: OutlineHandlers.Offered? = nil) async throws -> (marks: [PageElement.Handling?], handlers: OutlineHandlers) {
        let handlers = try T.handlers(deciders: asked.deciders(offered))
        let page = T.page(elements)
        return (try await handlers.run(on: page, site: T.Site(page)).elements.map(\.handled), handlers)
    }

    @Test("The first free one is marked chosen by Threshold, by code, and the record says so; the person isn't asked. With no iPhone in the run it's the pick's, as before")
    func first() async throws {
        let asked = Asked([.first(1)])
        let (marks, handlers) = try await Self.run(asked)
        #expect(marks == [.handledElsewhere, .chosenByThreshold, .handledElsewhere])
        #expect(handlers.fired.map(\.source) == ["code: first free"] && asked.picks.isEmpty)
        #expect(asked.places == [[0, 1, 2]] && asked.times[0].count == 3)
        // Mutation: no iPhone's answer in the run.
        let other = Asked([.first(1)])
        var deciders = other.deciders()
        deciders.free = nil
        let page = T.page(OfferedHandlersTests.slots)
        #expect(try await T.handlers(deciders: deciders).run(on: page, site: T.Site(page)).elements.map(\.handled) == [.chosenByYou, .handledElsewhere, .handledElsewhere])
        #expect(other.picks.count == 1 && other.places.isEmpty)
    }

    @Test("Only the times the check left are asked about, one alone too; the one that holds what they decided stands when nothing says they're busy at it, and gives way when something does")
    func afterTheCheck() async throws {
        for (offered, places) in [(OutlineHandlers.Offered.several([0, 2]), [0, 2]), (.narrowed([1, 2]), [1, 2]), (.one(2), [2])] {
            let asked = Asked([.first(2)])
            #expect(try await Self.run(asked, offered: offered).marks == [.handledElsewhere, .handledElsewhere, .chosenByThreshold], "\(offered)")
            #expect(asked.places == [places])
        }
        // The calendar can't be asked: the one time that holds what they decided is chosen, as in any run.
        let holds = Asked([.among([2])])
        let (marks, handlers) = try await Self.run(holds, offered: .one(2))
        #expect(marks == [.handledElsewhere, .handledElsewhere, .chosenByThreshold] && holds.picks.isEmpty)
        #expect(handlers.fired.map(\.source) == ["code: the one that holds"])
        // They're busy at it, and nothing is left to ask: the person says.
        let busy = Asked([.among([])])
        #expect(try await Self.run(busy, offered: .one(2)).marks == [.handledElsewhere, .handledElsewhere, .chosenByYou] && busy.picks == [["17:00"]])
        // Mutation: every time ruled out by the check, and nobody is asked about any.
        let none = Asked([.first(0)])
        await #expect(throws: OutlineHandlers.Stop.self) { try await Self.run(none, offered: OutlineHandlers.Offered.none("When ≥")) }
        #expect(none.places.isEmpty && none.picks.isEmpty)
    }

    @Test("Which are the person's to pick among: those the iPhone didn't rule out, or all when it ruled out them all; an answer the page doesn't hold chooses nothing")
    func thePersonPicks() async throws {
        let some = Asked([.among([1, 2])])
        #expect(try await Self.run(some).marks == [.handledElsewhere, .chosenByYou, .handledElsewhere] && some.picks == [["14:00", "17:00"]])
        let all = Asked([.among([])])
        #expect(try await Self.run(all).marks == [.chosenByYou, .handledElsewhere, .handledElsewhere] && all.picks == [["9:30", "14:00", "17:00"]])
        let astray = Asked([.first(7)])
        #expect(try await Self.run(astray).marks == [.chosenByYou, .handledElsewhere, .handledElsewhere])
        // One the check ruled out isn't chosen, whatever the answer.
        let ruledOut = Asked([.first(1)])
        #expect(try await Self.run(ruledOut, offered: .several([0, 2])).marks == [.chosenByYou, .handledElsewhere, .handledElsewhere] && ruledOut.picks == [["9:30", "17:00"]])
        // Mutation: nobody picks, and the run stops rather than take one nobody checked.
        await #expect(throws: OutlineHandlers.Stop.self) { try await Self.run(Asked([.among([])], pick: nil)) }
    }

    @Test("A time the iPhone chose, restated on its own page, says it was chosen only where the check held it to what they decided")
    func restated() async throws {
        for (offered, chip) in [(OutlineHandlers.Offered.several([1, 2]), PageElement.Handling?.some(.chosenByThreshold)), (.unchecked, nil)] {
            let handlers = try T.handlers(deciders: Asked([.first(1)]).deciders(offered))
            _ = try await handlers.run(on: T.page(OfferedHandlersTests.slots, path: "/slots"), site: T.Site(T.page(OfferedHandlersTests.slots, path: "/slots")))
            let page = T.page(OfferedHandlersTests.timePage("2026-12-16T14:00"), path: "/time/d0-1400")
            #expect(try await handlers.run(on: page, site: T.Site(page)).elements[2].handled == chip, "\(offered)")
        }
    }

    // MARK: - Pages of times

    static func weeks(_ asked: Asked, offered: OutlineHandlers.Offered? = nil) throws -> (W.Pages, OutlineScreen) {
        let site = W.Pages(W.weeks(), at: W.first)
        return (site, try W.screen(site, asked.deciders(offered)))
    }

    @Test("None free on a page leaves its times and leads on: the next page's are asked about, and the first free there is chosen")
    func theNextPage() async throws {
        let asked = Asked([.none(orElse: [0, 1]), .first(1)])
        let (site, screen) = try Self.weeks(asked)
        _ = try await screen.screenshot()
        #expect(screen.handlers?.timesPassed.count == 1 && asked.places.count == 1 && asked.picks.isEmpty)
        try await W.click(screen, 2)
        _ = try await screen.screenshot()
        #expect(site.path == W.second && asked.places.count == 2 && asked.picks.isEmpty)
        #expect(screen.handlers?.fired.last?.source == "code: first free")
    }

    @Test("None on the last page either: the run doesn't end there, the person picks among that page's times")
    func theLastPage() async throws {
        let asked = Asked([.none(orElse: [0, 1])], pick: 1)
        let (site, screen) = try Self.weeks(asked)
        _ = try await screen.screenshot()
        try await W.click(screen, 2)
        _ = try await screen.screenshot()
        try await W.click(screen, 3)
        _ = try await screen.screenshot()
        #expect(site.path == W.third && asked.picks == [["14:00", "10:00"]])
        #expect(screen.handlers?.fired.last?.decidedBy == .person)
        // Mutation: times ruled out by what they decided, none left on any page: that ends the run, as before.
        let decided = Asked([.none(orElse: [0, 1])])
        let (_, stopping) = try Self.weeks(decided, offered: OutlineHandlers.Offered.none("When ≥"))
        _ = try await stopping.screenshot()
        try await W.click(stopping, 2)
        let stop = await #expect(throws: OutlineScreen.Stop.self) { try await W.click(stopping, 3) }
        #expect(stop?.nothingFits == true)
        #expect(decided.places.isEmpty && decided.picks.isEmpty)
    }

    @Test("Of the last page's times, those in the hours to avoid or past aren't shown while there are others")
    func orElse() async throws {
        let asked = Asked([.none(orElse: [2])])
        #expect(try await Self.run(asked).marks == [.handledElsewhere, .handledElsewhere, .chosenByYou] && asked.picks == [["17:00"]])
    }

    @Test("A page's one time, by itself, is asked about as several are; a time the run has come from isn't, nor once it has one")
    func aLoneTime() async throws {
        let time = PageElement(kind: .link, text: "9:30", structure: PageStructure(when: "2026-12-16T09:30", target: "/time/2026-12-16T09:30"))
        let asked = Asked([.first(0)])
        #expect(try await Self.run(asked, [time]).marks == [.chosenByThreshold] && asked.places == [[0]])
        // Mutation: a run that asks for no free time leaves it the agent's.
        let page = T.page([time])
        #expect(try await T.handlers(deciders: .init(pick: { _ in nil })).run(on: page, site: T.Site(page)).elements.map(\.handled) == [nil])
        // Two of them, each apart from the other, are one question.
        let later = PageElement(kind: .link, text: "10:30", structure: PageStructure(when: "2026-12-16T10:30", target: "/time/2026-12-16T10:30"))
        let two = Asked([.first(1)])
        #expect(try await Self.run(two, [time, later]).marks == [.handledElsewhere, .chosenByThreshold] && two.places == [[0, 1]])
        // With a time chosen, the link on its page back to the same time is the agent's.
        let handlers = try T.handlers(deciders: Asked([.first(0)]).deciders())
        _ = try await handlers.run(on: T.page([time], path: "/times"), site: T.Site(T.page([time], path: "/times")))
        let after = T.page([time], path: "/review")
        #expect(try await handlers.run(on: after, site: T.Site(after)).elements.map(\.handled).contains(.handledElsewhere) == false)
    }

    // MARK: - A page that changes while the person answers

    /// A page whose first time goes each time it's read again, as one booked by others meanwhile.
    final class Going: OutlineSite {
        var left: [PageElement]
        let stops: Int
        var reads = 0
        init(_ times: [PageElement], stops: Int) { (left, self.stops) = (times, stops) }
        func read() async throws -> PageRead {
            reads += 1
            if reads <= stops { left.removeFirst() }
            return T.page(left)
        }
        func click(_ element: Int) async throws {}
        func focus(_ element: Int) async throws {}
        func insert(_ text: String) async throws {}
        func press(_ key: OutlineKey) async throws {}
        func settle() async throws -> Bool { true }
    }

    @Test("The time given goes while the person answers: asked again about those left, up to four times in all; a page that never stands still ends the run")
    func taken() async throws {
        let times = (0..<9).map { T.option("1\($0):00", group: 0, when: "2026-12-16T1\($0):00", kind: .link) }
        for (stops, ends) in [(1, false), (3, false), (4, true)] {
            let asked = Asked([.first(0)])
            let handlers = try T.handlers(deciders: asked.deciders())
            let site = Going(times, stops: stops)
            if ends {
                await #expect(throws: OutlineHandlers.Stop.self) { try await handlers.run(on: T.page(times), site: site) }
            } else {
                let marks = try await handlers.run(on: T.page(times), site: site).elements.map(\.handled)
                #expect(marks.first == .chosenByThreshold && marks.count == 9 - stops, "\(marks)")
            }
            #expect(asked.places.count == min(stops + 1, 4), "\(stops): \(asked.places)")
        }
    }
}
