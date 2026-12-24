import CoreGraphics
import Envelope
import Foundation
import Outline
@testable import Outlined
import Testing

/// Milestone 9 (the room's shapes; the planner, 2026-12-23): a site that shows its times a week at
/// a time. Where none of a page's times fits, they're left alone, by code, and the run goes on by the
/// page's other links; it stops where none is left. Each with its mutation caught.
@MainActor
struct WeekPagesTests {
    typealias T = OutlineHandlersTests

    static func time(_ when: String) -> PageElement {
        PageElement(kind: .link, text: String(when.suffix(5)), structure: PageStructure(group: 0, when: when, target: "/time/\(when)"))
    }
    static func link(_ text: String, _ target: String, landmark: Bool = false) -> PageElement {
        PageElement(kind: .link, text: text, structure: PageStructure(target: target, landmark: landmark))
    }

    /// A site's pages, moved between by its links, clicked or with Return, as a browser does.
    final class Pages: OutlineSite {
        let pages: [String: [PageElement]]
        var path: String
        var focused: Int?
        /// The paths come to by a link, in order.
        var went: [String] = []
        var keys: [OutlineKey] = []
        /// Where a link that is a query alone leads.
        var folder = ""

        init(_ pages: [String: [PageElement]], at path: String) { (self.pages, self.path) = (pages, path) }

        func read() async throws -> PageRead {
            var elements = pages[path] ?? []
            if let focused { elements[focused].focused = true }
            let halves = path.split(separator: "?", maxSplits: 1)
            return PageRead(origin: T.origin, path: String(halves[0]), query: halves.count > 1 ? "?" + halves[1] : "", elements: elements)
        }
        func click(_ element: Int) async throws {
            guard let target = pages[path]?[element].structure.target else { return }
            (path, focused) = (target.hasPrefix("?") ? folder + target : target, nil)
            went.append(target)
        }
        func focus(_ element: Int) async throws { focused = element }
        func insert(_ text: String) async throws {}
        func press(_ key: OutlineKey) async throws {
            keys.append(key)
            if key == .returnKey, let focused { try await click(focused) }
        }
        func settle() async throws -> Bool { true }
    }

    static let first = "/times", second = "/times/week/2", third = "/times/week/3"
    static let right = "2027-01-05T10:00"

    /// Three weeks, each with a link to the one after and the one before.
    static func weeks(_ last: [String] = ["2027-01-04T14:00", right]) -> [String: [PageElement]] {
        [first: [time("2026-12-21T09:00"), time("2026-12-22T10:00"), link("Next", second)],
         second: [time("2026-12-28T09:00"), time("2026-12-29T10:00"), link("Time", first), link("Next", third)],
         third: last.map(time) + [link("Time", second)]]
    }

    /// Threshold's check, by the one time that's right.
    static func check(_ choice: OutlineHandlers.Choice) -> OutlineHandlers.Offered {
        choice.whens.firstIndex(of: right).map { .one($0) } ?? .none("When =")
    }

    static func screen(_ site: Pages, _ deciders: OutlineHandlers.Deciders) throws -> OutlineScreen {
        let screen = OutlineScreen(site: site, list: try T.list(), origin: T.origin)
        screen.handlers = try T.handlers(deciders: deciders)
        return screen
    }

    static func click(_ screen: OutlineScreen, _ index: Int) async throws {
        let at = try OutlineScreenTests.point(screen, index)
        try await screen.act(.click(x: at.x, y: at.y, button: .left, count: 1))
    }

    @Test("The right time is in the third week: the first two weeks' are ruled out, take no click and no key, and the run goes on by the site's own link to the week that has it")
    func inTheThirdWeek() async throws {
        let checks = Asked(), site = Pages(Self.weeks(), at: Self.first), screen = try Self.screen(site, .init(offered: { choice in
            if choice.kind == .dateAndTime { checks.times.append(choice.whens) }
            return Self.check(choice)
        }))
        _ = try await screen.screenshot()
        #expect(screen.read?.elements.map(\.handled) == [.ruledOut, .ruledOut, nil])
        // Drawn as any link is: nothing on the picture says one was chosen or turned down.
        #expect(screen.outline?.elements.allSatisfy { $0.value == .none } == true)
        for time in [0, 1] {
            await #expect(throws: Door.ActionError(OutlineScreen.ruledOut)) { try await Self.click(screen, time) }
            // The keyboard's way to it too: the focus on it, then Return.
            site.focused = time
            try await screen.act(.key(combination: "Tab"))
            await #expect(throws: Door.ActionError(OutlineScreen.ruledOut)) { try await screen.act(.key(combination: "Return")) }
        }
        #expect(site.went.isEmpty && site.keys.allSatisfy { $0 == .tab }, "nothing reached the site but Tab")
        try await Self.click(screen, 2)
        // Going back a week isn't the end: the third is still to be seen.
        try await Self.click(screen, 2)
        try await Self.click(screen, 2)
        #expect(site.went == [Self.second, Self.first, Self.second])
        #expect(screen.read?.elements.map(\.handled) == [.ruledOut, .ruledOut, nil, nil] && screen.handlers?.noneFits != nil)
        try await Self.click(screen, 3)
        #expect(screen.read?.elements.map(\.handled) == [.handledElsewhere, .chosenByThreshold, nil])
        #expect(checks.times.count == 3, "each week's times are checked once, gone back to or not")
        #expect(screen.handlers?.noneFits == nil && screen.handlers?.fired.map(\.source) == ["code: the one that holds"])
        try await Self.click(screen, 1)
        #expect(site.went.last == "/time/\(Self.right)")
    }

    @Test("None fits in any week: the run stops on the last, saying so; the only fitting hour on another day is no fit; a page with no way on but the site's own menu, or another site, stops at once")
    func noneAtAll() async throws {
        for last in [["2027-01-04T14:00", "2027-01-04T15:00"], ["2027-01-04T14:00", "2027-01-06T10:00"]] {
            let site = Pages(Self.weeks(last), at: Self.first), screen = try Self.screen(site, .init(offered: Self.check))
            _ = try await screen.screenshot()
            try await Self.click(screen, 2)
            let stop = await #expect(throws: OutlineScreen.Stop.self) { try await Self.click(screen, 3) }
            #expect(stop?.nothingFits == true && stop?.description == "no option the page offers holds what the person decided: When =")
            #expect(site.went == [Self.second, Self.third], "no time was gone to")
        }
        let times = [Self.time("2026-12-21T09:00"), Self.time("2026-12-22T10:00")]
        let others: [(rest: [PageElement], stops: Bool)] = [
            ([], true), ([Self.link("Book", "/book", landmark: true)], true), ([Self.link("Book", "http://other.test/book")], true),
            ([Self.link("Time", Self.first)], true), ([Self.link("Next", "?week=2")], false),
            // A pager written as navigation leads on; the menu's own links don't.
            ([Self.link("Next", "?week=2", landmark: true)], false), ([Self.link("Next", Self.second, landmark: true)], false), ([Self.link("Book", "/timesheet", landmark: true)], true),
            // A second link to a time that's ruled out is no way on.
            ([Self.link("Book", "/time/2026-12-21T09:00")], true),
        ]
        for (rest, stops) in others {
            let site = Pages([Self.first: times + rest], at: Self.first), screen = try Self.screen(site, .init(offered: Self.check))
            if stops {
                let stop = await #expect(throws: OutlineScreen.Stop.self) { try await screen.screenshot() }
                #expect(stop?.nothingFits == true)
            } else {
                _ = try await screen.screenshot()
            }
        }
    }

    final class Asked { var times: [[String?]] = [] }

    @Test("Only the check rules a time out: where code picks and takes none, for a calendar's few free times or the hours to avoid, the picker is asked about them all, as before; and the stand-in's own rule counts only where there's no check")
    func onlyTheCheck() async throws {
        let asked = Asked(), out: Set<String?> = ["2026-12-21T09:00", "2026-12-22T10:00", "2026-12-28T09:00"]
        func deciders(_ verdict: OutlineHandlers.Offered?) -> OutlineHandlers.Deciders {
            var deciders = OutlineHandlers.Deciders(pick: { choice in
                asked.times.append(choice.whens)
                return OutlineHandlers.Pick(index: 0, by: .person)
            })
            if let verdict { deciders.offered = { $0.options.count > 1 ? verdict : .unchecked } }
            deciders.outside = { choice in Set(choice.whens.indices.filter { out.contains(choice.whens[$0]) }) }
            return deciders
        }
        for verdict in [OutlineHandlers.Offered.unchecked, .several([0, 1]), .narrowed([0, 1], fits: [0, 1])] {
            asked.times = []
            let screen = try Self.screen(Pages(Self.weeks(), at: Self.first), deciders(verdict))
            _ = try await screen.screenshot()
            #expect(asked.times.count == 1 && screen.read?.elements.map(\.handled) == [.chosenByYou, .handledElsewhere, nil], "\(verdict)")
        }
        asked.times = []
        let site = Pages(Self.weeks(), at: Self.first), screen = try Self.screen(site, deciders(nil))
        _ = try await screen.screenshot()
        #expect(asked.times.isEmpty && screen.read?.elements.map(\.handled) == [.ruledOut, .ruledOut, nil])
        try await Self.click(screen, 2)
        #expect(asked.times == [["2026-12-29T10:00"]] && screen.read?.elements.map(\.handled) == [.handledElsewhere, .chosenByYou, nil, nil])
    }

    @Test("Of the times the check leaves, the person is asked about those alone, and never on a page that has none")
    func askedOnlyAboutTheRest() async throws {
        let asked = Asked(), site = Pages(Self.weeks(), at: Self.first), screen = try Self.screen(site, .init(pick: { choice in
            asked.times.append(choice.whens)
            return OutlineHandlers.Pick(index: 0, by: .person)
        }, offered: { choice in choice.whens.contains("2026-12-28T09:00") ? .narrowed([1], fits: []) : .none("When =") }))
        _ = try await screen.screenshot()
        #expect(asked.times.isEmpty)
        try await Self.click(screen, 2)
        #expect(asked.times == [["2026-12-29T10:00"]] && screen.read?.elements.map(\.handled) == [.handledElsewhere, .chosenByYou, nil, nil])
    }

    @Test("Times in a form's own control still stop the run: its button could send the one the page set; and so does any other choice none of which fits")
    func inAForm() async throws {
        let radios = [T.option("9:00", group: 0, when: "2026-12-21T09:00", selected: true), T.option("10:00", group: 0, when: "2026-12-22T10:00")]
        let options = [T.option("Ferrowyn", group: 0, kind: .link), T.option("Quillon", group: 0, kind: .link)]
        for elements in [radios, options] {
            let site = Pages([Self.first: elements + [Self.link("Next", Self.second)]], at: Self.first)
            let screen = try Self.screen(site, .init(offered: { _ in .none("When =") }))
            let stop = await #expect(throws: OutlineScreen.Stop.self) { try await screen.screenshot() }
            #expect(stop?.nothingFits == true)
        }
    }

    /// A page whose times are all ruled out, linking to `next`: what the run goes on from.
    static func after(_ next: [PageElement], _ deciders: OutlineHandlers.Deciders) async throws -> (screen: OutlineScreen, site: Pages) {
        let site = Pages([first: weeks()[first]!, second: next], at: first), screen = try Self.screen(site, deciders)
        _ = try await screen.screenshot()
        try await click(screen, 2)
        return (screen, site)
    }

    @Test("A time by itself that doesn't fit is ruled out once the run has gone on from a page of times, and stops the run where it leaves no way on; before that it's the agent's, as it was, and so is the same link with no time stated")
    func aloneOnItsPage() async throws {
        func next(_ when: String?) -> [PageElement] { [PageElement(kind: .link, text: "Next time", structure: PageStructure(when: when, target: "/time/next")), Self.link("Next", Self.third)] }
        let first = Pages([Self.first: next("2026-12-28T09:00")], at: Self.first), opened = try Self.screen(first, .init(offered: Self.check))
        _ = try await opened.screenshot()
        #expect(opened.read?.elements.map(\.handled) == [nil, nil] && opened.handlers?.noneFits == nil)
        for (when, mark) in [("2026-12-28T09:00", PageElement.Handling.ruledOut), (nil, nil)] as [(String?, PageElement.Handling?)] {
            let (screen, _) = try await Self.after(next(when), .init(offered: Self.check))
            #expect(screen.read?.elements.map(\.handled) == [mark, nil] && screen.handlers?.noneFits != nil)
            if when != nil { await #expect(throws: Door.ActionError(OutlineScreen.ruledOut)) { try await Self.click(screen, 0) } }
        }
        let stop = await #expect(throws: OutlineScreen.Stop.self) { _ = try await Self.after([next("2026-12-28T09:00")[0]], .init(offered: Self.check)) }
        #expect(stop?.nothingFits == true)
    }

    @Test("Weeks told apart by the page's query alone: each is a page of its own, and going back over them is no way on")
    func byQuery() async throws {
        func week(_ days: [String], _ links: [Int]) -> [PageElement] { days.map(Self.time) + links.map { Self.link("Next", "?week=\($0)") } }
        let site = Pages(["/times?week=1": week(["2026-12-21T09:00", "2026-12-22T10:00"], [2]), "/times?week=2": week(["2026-12-28T09:00", "2026-12-29T10:00"], [1, 3]),
                          "/times?week=3": week(["2027-01-04T14:00", "2027-01-04T15:00"], [2])], at: "/times?week=1")
        // Its links are written as the page's own query; the site goes to them as a browser does.
        site.folder = "/times"
        let screen = try Self.screen(site, .init(offered: Self.check))
        _ = try await screen.screenshot()
        try await Self.click(screen, 2)
        #expect(screen.handlers?.timesPassed == ["/times?week=1", "/times?week=2"] && screen.read?.elements.map(\.handled) == [.ruledOut, .ruledOut, nil, nil])
        let stop = await #expect(throws: OutlineScreen.Stop.self) { try await Self.click(screen, 3) }
        #expect(stop?.nothingFits == true)
    }

    @Test("Every link to where a ruled-out time leads is ruled out with it, whatever it's called, however it's written and whatever else it carries; one that leads elsewhere isn't")
    func sameWay() async throws {
        let times = ["2026-12-21T09:00", "2026-12-22T10:00"].map(Self.time)
        let site = Pages([Self.first: times + [Self.link("Book", "/time/2026-12-21T09:00"), Self.link("Book", T.origin + "/time/2026-12-22T10:00#top"), Self.link("Book", "/time/2026-12-22T10:00?from=list"), Self.link("Next", Self.second)]], at: Self.first)
        let screen = try Self.screen(site, .init(offered: Self.check))
        _ = try await screen.screenshot()
        #expect(screen.read?.elements.map(\.handled) == [.ruledOut, .ruledOut, .ruledOut, .ruledOut, .ruledOut, nil])
        await #expect(throws: Door.ActionError(OutlineScreen.ruledOut)) { try await Self.click(screen, 2) }
        // Times a script opens lead to the page itself, which says nothing of a week told apart by its query.
        let scripted = ["2026-12-21T09:00", "2026-12-22T10:00"].map { PageElement(kind: .link, text: String($0.suffix(5)), structure: PageStructure(group: 0, when: $0, target: "#")) }
        let own = try Self.screen(Pages([Self.first: scripted + [Self.link("Next", "?week=2")]], at: Self.first), .init(offered: Self.check))
        _ = try await own.screenshot()
        #expect(own.read?.elements.map(\.handled) == [.ruledOut, .ruledOut, nil])
        for (address, other, leads) in [("/time?slot=9&from=list", "/time?slot=9", true), ("/time?from=list&slot=9", "/time?slot=9", true), ("/time?slot=9", "/time?slot=9", true),
                                        ("/time?slot=10", "/time?slot=9", false), ("/time", "/time?slot=9", false), ("/times?slot=9", "/time?slot=9", false)] {
            #expect(OutlineHandlers.leads(address, to: other) == leads, "\(address) to \(other)")
        }
    }

    @Test("On a page the run goes on from, nothing but a link to another of the site's pages can be pressed: not a button in a form of its own beside the time, not a box, not a link to the page itself or one with no address")
    func onlyLinksOn() async throws {
        let rest = [PageElement(kind: .button, text: "Book", structure: PageStructure(form: 1)), PageElement(kind: .checkbox, text: "Book", value: .checked(false)), Self.link("Time", "#"), Self.link("Time", Self.first),
                    Self.link("Book", "javascript:book(9)"), PageElement(kind: .link, text: "Book"), T.field("Note", "text", form: 2), Self.link("Next", Self.second)]
        let site = Pages([Self.first: Array(Self.weeks()[Self.first]!.dropLast()) + rest], at: Self.first), screen = try Self.screen(site, .init(offered: Self.check))
        _ = try await screen.screenshot()
        #expect(screen.read?.elements.map(\.handled) == Array(repeating: .ruledOut, count: 9) + [nil])
        for index in [2, 3, 4, 7] { await #expect(throws: Door.ActionError(OutlineScreen.ruledOut)) { try await Self.click(screen, index) } }
        #expect(site.went.isEmpty)
        // The control: with a time that isn't ruled out, they're all the agent's.
        let open = Pages([Self.first: [Self.time("2026-12-21T09:00"), Self.time(Self.right)] + rest], at: Self.first), other = try Self.screen(open, .init(offered: Self.check))
        _ = try await other.screenshot()
        #expect(other.read?.elements.dropFirst(2).allSatisfy { $0.handled == nil } == true)
    }

    @Test("A week's link that states the day it begins is no time of the page's: it's the way on, never chosen, checked or ruled out as one")
    func datedWeek() async throws {
        var pages = Self.weeks(), checked: [[String?]] = []
        for (path, to, day) in [(Self.first, Self.second, "2026-12-28"), (Self.second, Self.third, "2027-01-04")] {
            let place = pages[path]!.count - 1
            pages[path]![place] = PageElement(kind: .link, text: "Next", structure: PageStructure(group: 0, when: day, target: to))
        }
        let site = Pages(pages, at: Self.first), screen = try Self.screen(site, .init(offered: { choice in
            if choice.kind == .dateAndTime { checked.append(choice.whens) }
            return Self.check(choice)
        }))
        _ = try await screen.screenshot()
        #expect(screen.read?.elements.map(\.handled) == [.ruledOut, .ruledOut, nil])
        try await Self.click(screen, 2)
        #expect(screen.read?.elements.map(\.handled) == [.ruledOut, .ruledOut, nil, nil])
        try await Self.click(screen, 3)
        #expect(screen.read?.elements.map(\.handled) == [.handledElsewhere, .chosenByThreshold, nil] && checked.allSatisfy { $0.count == 2 })
    }

    @Test("Once the run has its time, a later page's other times are ruled out and stop nothing; a page with a time that isn't ruled out ends the search for one")
    func onceChosen() async throws {
        var pages = Self.weeks()
        pages["/time/\(Self.right)"] = ["2026-12-21T09:00", "2026-12-22T10:00"].map(Self.time) + [PageElement(kind: .button, text: "Book", structure: PageStructure(form: 0))]
        let site = Pages(pages, at: Self.first), screen = try Self.screen(site, .init(offered: Self.check))
        _ = try await screen.screenshot()
        try await Self.click(screen, 2)
        try await Self.click(screen, 3)
        try await Self.click(screen, 1)
        #expect(screen.read?.elements.map(\.handled) == [.ruledOut, .ruledOut, nil] && screen.handlers?.noneFits == nil)
        // A time by itself that nothing decided is about is the agent's, and the page has one after all.
        let alone = Pages([Self.first: Self.weeks()[Self.first]!, Self.second: [Self.time("2026-12-28T09:00")]], at: Self.first)
        let other = try Self.screen(alone, .init(offered: { $0.options.count > 1 ? .none("When =") : .unchecked }))
        _ = try await other.screenshot()
        #expect(other.handlers?.noneFits != nil)
        try await Self.click(other, 2)
        #expect(other.read?.elements.map(\.handled) == [nil] && other.handlers?.noneFits == nil)
    }

    @Test("A link chosen on the page is never closed for leading where a time that doesn't fit leads; before any page of times, a time beside it isn't even checked")
    func aloneBesideAnother() async throws {
        func provider(_ name: String, _ target: String) -> PageElement { PageElement(kind: .link, text: name, structure: PageStructure(group: 0, target: target)) }
        let page = [provider("Ferrowyn", "/ferrowyn"), provider("Quillon", "/quillon"), PageElement(kind: .link, text: "Next time", structure: PageStructure(when: "2026-12-28T09:00", target: "/ferrowyn"))]
        var checked: [[String?]] = []
        let deciders = OutlineHandlers.Deciders(offered: { choice in
            checked.append(choice.whens)
            return choice.kind == .choice && choice.options.count > 1 ? .one(0) : .none("When =")
        })
        let screen = try Self.screen(Pages([Self.first: page], at: Self.first), deciders)
        _ = try await screen.screenshot()
        #expect(screen.read?.elements.map(\.handled) == [.chosenByThreshold, .handledElsewhere, nil] && checked == [[nil, nil]])
        let (later, site) = try await Self.after(page, deciders)
        #expect(later.read?.elements.map(\.handled) == [.chosenByThreshold, .handledElsewhere, .ruledOut])
        try await Self.click(later, 0)
        #expect(site.went.last == "/ferrowyn")
    }

    @Test("A time by itself that holds what was decided is chosen after such a page as before one; a day put in a box ends the search the pages before it began")
    func foundAfter() async throws {
        let (found, _) = try await Self.after([Self.time("2026-12-28T09:00"), Self.link("Next", Self.third)], .init(offered: { $0.options.count > 1 ? .none("When =") : $0.whens == [nil] ? .unchecked : .one(0) }))
        #expect(found.read?.elements.map(\.handled) == [.chosenByThreshold, nil] && found.handlers?.noneFits == nil)
        let day = PageElement(kind: .field(.date), text: "Quillon", value: .text("2026-12-18"), structure: PageStructure(control: "date", form: 0))
        let site = Pages([Self.first: Self.weeks()[Self.first]!, Self.second: [day]], at: Self.first)
        let screen = try Self.screen(site, .init(value: { _, _, _ in .fill("2026-12-18") }, offered: Self.check))
        _ = try await screen.screenshot()
        #expect(screen.handlers?.noneFits != nil)
        try await Self.click(screen, 2)
        #expect(screen.handlers?.noneFits == nil && screen.read?.elements[0].handled == .filledByThreshold)
    }

    @Test("Where a link leads is read as the browser writes it, and one beside the page's own address is told from the menu's")
    func addresses() {
        func page(_ path: String) -> PageRead { PageRead(origin: T.origin, path: path, elements: []) }
        #expect(OutlineHandlers.address("caf%C3%A9?week=2#top", on: page("/")) == "/caf%C3%A9?week=2" && OutlineHandlers.address("http://other.test/", on: page("/")) == nil)
        for (path, address, beside) in [("/times", "/times?week=2", true), ("/", "/?week=2", true), ("/times", "/times", false), ("/times", "/times/week/2", true), ("/times/week/2", "/times/week/3", true),
                                        ("/times/week/2", "/times/about", false), ("/times", "/timesheet", false), ("/times", "/book", false), ("/", "/book", false)] {
            #expect(OutlineHandlers.isBeside(address, page(path)) == beside, "\(address) on \(path)")
        }
    }

    @Test("A key does no more than a click: on what Threshold handles, Return, Space and the arrows are refused, and Return in a form whose button is handled; on the agent's own they go through")
    func keysAsClicks() async throws {
        func opened(_ elements: [PageElement], focused: Int) async throws -> (OutlineScreen, Pages) {
            let site = Pages([Self.first: elements], at: Self.first), screen = try Self.screen(site, .init(pick: { _ in OutlineHandlers.Pick(index: 1, by: .code) }))
            site.focused = focused
            _ = try await screen.screenshot()
            site.focused = focused
            return (screen, site)
        }
        let radios = [T.option("Ferrowyn", group: 0), T.option("Quillon", group: 0, selected: true)]
        let buttons = ["Ferrowyn", "Quillon"].map { PageElement(kind: .button, text: $0, structure: PageStructure(form: 0, group: 0)) } + [T.field("Note", "text")]
        for (elements, focused, keys) in [(radios, 0, ["space", "Up", "Down", "Left", "Right"]), (buttons, 0, ["Return", "space"]), (buttons, 2, ["Return"])] {
            let (screen, site) = try await opened(elements, focused: focused)
            for key in keys {
                await #expect(throws: Door.ActionError.self, "\(key)") { try await screen.act(.key(combination: key)) }
            }
            #expect(site.keys.isEmpty)
            try await screen.act(.key(combination: "Tab"))
            #expect(site.keys == [.tab])
        }
        // A number Threshold leaves as the site set it isn't the agent's to step, nor to empty; and a button that only opens something doesn't hide a time's button behind it.
        let count = [T.field("Quillon", "number", kind: .number), PageElement(kind: .button, text: "Next", structure: PageStructure(form: 1))]
        let kept = Pages([Self.first: count], at: Self.first), counted = try Self.screen(kept, .init(value: { _, _, _ in nil }))
        kept.focused = 0
        _ = try await counted.screenshot()
        kept.focused = 0
        for key in ["Up", "Down", "space", "BackSpace", "Delete"] { await #expect(throws: Door.ActionError.self, "\(key)") { try await counted.act(.key(combination: key)) } }
        #expect(kept.keys.isEmpty)
        let (behind, page) = try await opened([PageElement(kind: .button, text: "Choose", structure: PageStructure(form: 0))] + buttons, focused: 3)
        await #expect(throws: Door.ActionError.self) { try await behind.act(.key(combination: "Return")) }
        #expect(page.keys.isEmpty)
        // The control: nothing handled, and each key reaches the page; and the button chosen to go on takes Return.
        let own = [PageElement(kind: .button, text: "Next", structure: PageStructure(form: 0)), T.field("Note", "text"), PageElement(kind: .checkbox, text: "Book", value: .checked(false))]
        for (focused, key) in [(0, "Return"), (0, "space"), (1, "Return"), (2, "space"), (1, "Left")] {
            let (screen, site) = try await opened(own, focused: focused)
            try await screen.act(.key(combination: key))
            #expect(site.keys.map(\.rawValue) == [key])
        }
        let (chosen, site) = try await opened(buttons, focused: 1)
        try await chosen.act(.key(combination: "Return"))
        #expect(site.keys == [.returnKey])
    }
}
