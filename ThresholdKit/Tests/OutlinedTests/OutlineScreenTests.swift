import CryptoKit
import Envelope
import Foundation
import Loop
import Outline
@testable import Outlined
import Testing

/// The outline screen against a fake site (DESIGN-Outline, section 4): what each tool does on an
/// outline, what's refused, and that every picture an agent gets is one Threshold drew.
@MainActor
struct OutlineScreenTests {
    /// A two-page site: a home page with a heading, a link and a form, and a page it links to.
    final class FakeSite: OutlineSite {
        var origin = "http://portal.test"
        var path = "/"
        var reads = 0
        var calls: [String] = []
        var fieldValue = ""
        /// What the site adds to whatever is typed.
        var adds = ""
        /// Whether what's typed is Threshold's from then on, and whether the last page has the site's name in its banner.
        var takesOver = false, hasBanner = false
        var focused: Int?
        var handled: [Int: PageElement.Handling] = [:]

        func elements() -> [PageElement] {
            if path == "/" {
                return [
                    PageElement(kind: .heading(level: 1), text: "Book an appointment"),
                    PageElement(kind: .text, text: "With Ferrowyn Clinic"),
                    PageElement(kind: .link, text: "Next", focused: focused == 2),
                    PageElement(kind: .field(.text), text: "Reference", value: .text(fieldValue), focused: focused == 3),
                    PageElement(kind: .field(.text), text: "Ferrowyn number", value: .text(""), focused: focused == 4),
                    PageElement(kind: .field(.text), text: "Password", hint: .password, value: .text(""), focused: focused == 5),
                    PageElement(kind: .button, text: "Continue"),
                ]
            }
            return (hasBanner ? [PageElement(kind: .link, text: "Ferrowyn Clinic", structure: PageStructure(landmark: true))] : [])
                + [PageElement(kind: .heading(level: 1), text: "Review"), PageElement(kind: .button, text: "Confirm")]
        }

        func read() async throws -> PageRead {
            reads += 1
            var elements = elements()
            for (index, handling) in handled where elements.indices.contains(index) { elements[index].handled = handling }
            return PageRead(origin: origin, path: path, elements: elements)
        }

        func click(_ element: Int) async throws {
            calls.append("click \(element)")
            if path == "/", element == 2 { path = "/review" }
        }

        func focus(_ element: Int) async throws {
            calls.append("focus \(element)")
            focused = element
        }

        func insert(_ text: String) async throws {
            calls.append("insert")
            if focused == 3 { fieldValue = text + adds }
            if takesOver { handled[3] = .filledByThreshold }
        }

        func press(_ key: OutlineKey) async throws { calls.append("press \(key.rawValue)") }

        var navigatedSinceRead = false
        func settle() async throws -> Bool { false }
    }

    static func probeList() throws -> WordList {
        try WordList(id: .probe, text: "book\nan\nappointment\nwith\nnext\nreference\ncontinue\nreview\nconfirm\npassword\nnumber\n")
    }

    /// The centre of the row the element with `index` sits on.
    static func point(_ screen: OutlineScreen, _ index: Int) throws -> (x: Int, y: Int) {
        let outline = try #require(screen.outline)
        let row = try #require(OutlineLayout.rows(outline).first { $0.element.id == outline.elements[index].id })
        return (Int(row.target.midX), Int(row.target.midY))
    }

    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    @Test("The first screenshot reads the page and draws it; every picture sent is one drawn")
    func firstPicture() async throws {
        let site = FakeSite()
        let screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        let image = try await screen.screenshot()
        #expect(image.width == 1280 && image.height == 800)
        #expect(site.reads == 1 && screen.drawn == [Self.hash(image.png)])
        #expect(try await screen.screenshot() == image, "a screenshot alone reads nothing new")
        #expect(site.reads == 1)
    }

    @Test("A click on a link clicks the real element; the new page is read and drawn")
    func clickLink() async throws {
        let site = FakeSite()
        let screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await screen.screenshot()
        let at = try Self.point(screen, 2)
        try await screen.act(.click(x: at.x, y: at.y, button: .left, count: 1))
        #expect(site.calls == ["click 2"])
        #expect(site.path == "/review" && screen.outline?.elements.count == 2)
        let image = try await screen.screenshot()
        #expect(screen.drawn.last == Self.hash(image.png) && screen.drawn.count == 2)
        #expect(screen.steps.map(\.act) == [.click])
        #expect(screen.pagesSeen == 2, "the card's count: two pages seen, each once (milestone 8, C5)")
    }

    @Test("Refused: a point on no actionable element, other clicks, a drag, keys outside the outline's")
    func refusals() async throws {
        let site = FakeSite()
        let screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await screen.screenshot()
        let heading = try Self.point(screen, 0), link = try Self.point(screen, 2)
        await #expect(throws: Door.ActionError("there's nothing there to click: the nearest thing to click is the link \u{201C}Next\u{201D}, at \(link.x), \(link.y)")) {
            try await screen.act(.click(x: heading.x, y: heading.y, button: .left, count: 1))
        }
        await #expect(throws: Door.ActionError.self) { try await screen.act(.click(x: link.x, y: link.y, button: .right, count: 1)) }
        await #expect(throws: Door.ActionError.self) { try await screen.act(.click(x: link.x, y: link.y, button: .left, count: 2)) }
        await #expect(throws: Door.ActionError.self) { try await screen.act(.drag(fromX: 10, fromY: 10, toX: 20, toY: 20)) }
        for combination in ["ctrl+l", "ctrl+t", "alt+Left", "F12", "ctrl+shift+i"] {
            await #expect(throws: Door.ActionError.self) { try await screen.act(.key(combination: combination)) }
        }
        await #expect(throws: Door.ActionError.self) { try await screen.act(.scroll(x: 10, y: 100, direction: .left, amount: 1)) }
        #expect(site.calls.isEmpty, "nothing reached the page")
        #expect(screen.steps.allSatisfy { $0.act == .refused })
        try await screen.act(.key(combination: "Tab"))
        try await screen.act(.key(combination: "shift+Tab"))
        #expect(site.calls == ["press Tab", "press shift+Tab"])
    }

    @Test("Once an agent inside has taken over, what it types goes in as home has it for that box: the same, home's own words, which it isn't shown, or nothing, and then nothing reaches the page")
    func typedAtHome() async throws {
        let site = FakeSite(), screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await screen.screenshot()
        let reference = try Self.point(screen, 3)
        try await screen.act(.click(x: reference.x, y: reference.y, button: .left, count: 1))
        var asked: [String] = [], home: String? = "AB12"
        screen.reads = { typed, box, page in
            asked.append("\(typed) in \(box.text) on \(page.path)")
            return home.map { ($0, .localLayer) }
        }
        try await screen.act(.type(text: "AB12"))
        #expect(site.fieldValue == "AB12" && screen.typed == ["AB12"] && screen.outline?.elements[3].value == .typed(index: 0))
        home = "CD34"
        try await screen.act(.type(text: "AB12"))
        #expect(site.fieldValue == "CD34" && screen.typed == ["AB12"] && screen.outline?.elements[3].value != .typed(index: 0))
        home = nil
        let calls = site.calls
        await #expect(throws: Door.ActionError.self) { try await screen.act(.type(text: "AB12")) }
        #expect(site.calls == calls && site.fieldValue == "CD34" && screen.steps.last?.act == .refused)
        #expect(asked == Array(repeating: "AB12 in Reference on /", count: 3))
    }

    @Test("Typing: only into the focused field whose label is all listed words; the agent's words come back")
    func typing() async throws {
        let site = FakeSite()
        let screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await screen.screenshot()
        await #expect(throws: Door.ActionError.self, "no focus") { try await screen.act(.type(text: "AB12")) }

        let unlisted = try Self.point(screen, 4)
        try await screen.act(.click(x: unlisted.x, y: unlisted.y, button: .left, count: 1))
        await #expect(throws: Door.ActionError("Threshold can't show you what this field is for")) { try await screen.act(.type(text: "AB12")) }

        let password = try Self.point(screen, 5)
        try await screen.act(.click(x: password.x, y: password.y, button: .left, count: 1))
        await #expect(throws: Door.ActionError("Threshold fills this field")) { try await screen.act(.type(text: "AB12")) }

        let reference = try Self.point(screen, 3)
        try await screen.act(.click(x: reference.x, y: reference.y, button: .left, count: 1))
        try await screen.act(.type(text: "AB12"))
        #expect(site.calls == ["focus 4", "focus 5", "focus 3", "insert"])
        #expect(screen.typed == ["AB12"])
        #expect(screen.outline?.elements[3].value == .typed(index: 0), "the agent's own words, by index")

        site.fieldValue = "AB12 changed by the site"
        try await screen.act(.wait(milliseconds: 0))
        #expect(screen.outline?.elements[3].value == .chip(.unlisted(nil)), "text the agent didn't send is a chip")
    }

    @Test("A handler's elements: a chosen link goes on; anything else handled is refused")
    func handled() async throws {
        let site = FakeSite()
        site.handled = [2: .chosenByThreshold, 3: .filledByThreshold, 6: .handledElsewhere]
        let screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await screen.screenshot()
        #expect(screen.outline?.elements[2].value == .chip(.chosenByThreshold) && screen.outline?.elements[3].value == .chip(.filledByThreshold))
        let field = try Self.point(screen, 3), button = try Self.point(screen, 6)
        await #expect(throws: Door.ActionError("Threshold fills this field")) { try await screen.act(.click(x: field.x, y: field.y, button: .left, count: 1)) }
        // The refusal says what the click landed on (C6: Inkling clicked where an earlier screen drew
        // a button and took the refusal for it), and points to the link chosen to go on, by its
        // place on the picture (C6: Inkling missed it by a row, and stopped; milestone 9, C3).
        let link = try Self.point(screen, 2)
        await #expect(throws: Door.ActionError("the click landed on a button, which Threshold handles: click the link chosen to go on, at \(link.x), \(link.y)")) {
            try await screen.act(.click(x: button.x, y: button.y, button: .left, count: 1))
        }
        // A click on nothing points there too (the planner's (i), 2026-12-17: Inkling clicked
        // empty space on chipstead's, fernhollow's and brightnest's pages); with nothing chosen,
        // the bare refusal (`refusals`).
        let heading = try Self.point(screen, 0)
        await #expect(throws: Door.ActionError("there's nothing there to click: click the link chosen to go on, at \(link.x), \(link.y)")) {
            try await screen.act(.click(x: heading.x, y: heading.y, button: .left, count: 1))
        }
        #expect(site.calls.isEmpty)
        try await screen.act(.click(x: link.x, y: link.y, button: .left, count: 1))
        #expect(site.calls == ["click 2"] && site.path == "/review")
        // With nothing chosen to go on (an option chosen on the page), the refusal names none.
        let unchosen = FakeSite()
        unchosen.handled = [4: .handledElsewhere, 6: .handledElsewhere]
        let plain = OutlineScreen(site: unchosen, list: try Self.probeList(), origin: unchosen.origin)
        _ = try await plain.screenshot()
        let other = try Self.point(plain, 6), number = try Self.point(plain, 4)
        await #expect(throws: Door.ActionError("the click landed on a button, which Threshold handles")) { try await plain.act(.click(x: other.x, y: other.y, button: .left, count: 1)) }
        await #expect(throws: Door.ActionError("the click landed on a field, which Threshold handles")) { try await plain.act(.click(x: number.x, y: number.y, button: .left, count: 1)) }
        #expect(unchosen.calls.isEmpty)
    }

    @Test("A refused click names what it landed on, by the outline's kinds alone")
    func landedOn() {
        let kinds: [(OutlineKind?, String)] = [(.button, "a button"), (.link, "a link"), (.option, "an option"), (.checkbox, "a checkbox"),
                                               (.field(.choice), "a field"), (.field(.text), "a field"), (.text, "a row"), (.heading(level: 2), "a row"), (nil, "a row")]
        for (kind, words) in kinds { #expect(OutlineScreen.named(kind) == words) }
    }

    @Test("A refused click brings the chosen row back into view and points to it: a link to click, anything else chosen already (C3)")
    func refusalPointsToTheChosen() async throws {
        for (kind, handling, words) in [(OutlineKind.link, PageElement.Handling.chosenByThreshold, "click the link chosen to go on, at"),
                                        (.checkbox, .chosenByYou, "the checkbox at")] {
            let site = LongSite()
            site.kind = kind
            site.others = .handledElsewhere
            site.chosen = (36, handling)
            let screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
            _ = try await screen.screenshot()
            // The agent scrolls to the top, out of the chosen row's sight, and clicks a handled row there.
            try await screen.act(.scroll(x: 640, y: 400, direction: .up, amount: 20))
            #expect(screen.outline?.window == 0)
            let drawn = screen.drawn.count
            let top = try Self.point(screen, 3)
            var said = ""
            do {
                try await screen.act(.click(x: top.x, y: top.y, button: .left, count: 1))
            } catch let refusal as Door.ActionError {
                said = refusal.description
            }
            // Its row is in view again, drawn once more, at the point the refusal gives.
            let chosen = try #require(screen.element(atRead: 36))
            let outline = try #require(screen.outline)
            let row = try #require(OutlineLayout.rows(outline).first { $0.element.id == chosen.id })
            let at = "\(Int(row.target.midX)), \(Int(row.target.midY))"
            let expected = kind == .link ? "\(words) \(at)" : "\(words) \(at) is chosen already"
            #expect(said == "the click landed on \(OutlineScreen.named(kind)), which Threshold handles: \(expected)")
            #expect(screen.drawn.count == drawn + 1 && screen.redrawMismatches() == 0 && site.clicks == 0)
        }
        // The control: nothing chosen, the refusal names only what it landed on, and nothing moves.
        let site = LongSite()
        site.others = .handledElsewhere
        let screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await screen.screenshot()
        let drawn = screen.drawn.count
        let top = try Self.point(screen, 3)
        await #expect(throws: Door.ActionError("the click landed on a link, which Threshold handles")) {
            try await screen.act(.click(x: top.x, y: top.y, button: .left, count: 1))
        }
        #expect(screen.outline?.window == 0 && screen.drawn.count == drawn)
    }

    @Test("A choice made on the page the agent is on brings its row into view; otherwise the window stays where the agent left it (C3)")
    func choiceMadeInView() async throws {
        let site = LongSite()
        site.navigates = false
        let screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await screen.screenshot()
        try await screen.act(.scroll(x: 640, y: 400, direction: .down, amount: 3))
        let scrolled = try #require(screen.outline?.window)
        #expect(scrolled == 9)
        // The control: the page read again with nothing newly chosen keeps the agent's window.
        try await screen.act(.wait(milliseconds: 0))
        #expect(screen.outline?.window == scrolled)
        // The person's pick, selected by Threshold on this page: its row comes into view.
        site.chosen = (36, .chosenByYou)
        try await screen.act(.wait(milliseconds: 0))
        let outline = try #require(screen.outline)
        let chosen = try #require(screen.element(atRead: 36))
        #expect(OutlineLayout.rows(outline).contains { $0.element.id == chosen.id } && outline.window != scrolled)
        // Once in view and unchanged, the agent's own scrolling stands.
        try await screen.act(.scroll(x: 640, y: 400, direction: .up, amount: 1))
        let moved = try #require(screen.outline?.window)
        try await screen.act(.wait(milliseconds: 0))
        #expect(screen.outline?.window == moved)
    }

    @Test("Scrolling moves the outline's window and reads nothing")
    func scrolling() async throws {
        let site = FakeSite()
        let screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await screen.screenshot()
        try await screen.act(.scroll(x: 100, y: 100, direction: .down, amount: 1))
        #expect(site.reads == 1 && screen.outline?.window == 0, "seven rows fit in the window: nothing to scroll")
        #expect(screen.drawn.count == 2)
        #expect(screen.pagesSeen == 1, "a page drawn again after a scroll is still one page seen")
    }

    @Test("A page off the site's origin stops the run")
    func offOrigin() async throws {
        let site = FakeSite()
        let screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await screen.screenshot()
        site.origin = "http://elsewhere.test"
        await #expect(throws: OutlineScreen.Stop.self) { try await screen.act(.wait(milliseconds: 0)) }
    }

    @Test("A handler's stop comes out of the screen as it was, so the run can say why: a day the page requires and nobody gave, or options none of which fits")
    func aStopKeepsItsReason() async throws {
        typealias T = OutlineHandlersTests
        func stopped(_ elements: [PageElement], _ deciders: OutlineHandlers.Deciders) async throws -> OutlineScreen.Stop? {
            let screen = OutlineScreen(site: T.Site(T.page(elements)), list: try T.list(), origin: T.origin)
            screen.handlers = try T.handlers(deciders: deciders)
            return await #expect(throws: OutlineScreen.Stop.self) { try await screen.screenshot() }
        }
        #expect(try await stopped(DateBoxTests.box(.date), .init(value: { _, _, _ in nil }))?.missing == .dateAndTime)
        let none = try await stopped([T.option("Ferrowyn", group: 0), T.option("Quillon", group: 0)], .init(offered: { _ in .none("Where =") }))
        #expect(none?.nothingFits == true && none?.missing == nil)
    }

    @Test("Each outline's ids are fresh")
    func freshIDs() async throws {
        let site = FakeSite()
        let screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await screen.screenshot()
        let first = Set(try #require(screen.outline).elements.map(\.id))
        try await screen.act(.wait(milliseconds: 0))
        let second = Set(try #require(screen.outline).elements.map(\.id))
        #expect(first.isDisjoint(with: second))
    }

    /// A long list of links: a times page, one of which Threshold chose.
    final class LongSite: OutlineSite {
        /// The row chosen, and by whom.
        var chosen: (index: Int, by: PageElement.Handling)?
        /// The kind of the 40 rows, and how the rest are handled.
        var kind: OutlineKind = .link
        var others: PageElement.Handling?
        /// Whether a settle reports a new page.
        var navigates = true
        var clicks = 0
        let origin = "http://portal.test"
        func read() async throws -> PageRead {
            var elements = [PageElement(kind: .heading(level: 1), text: "Book an appointment")]
            elements += (0..<40).map { _ in PageElement(kind: kind, text: "Next", handled: others) }
            if let chosen { elements[chosen.index].handled = chosen.by }
            return PageRead(origin: origin, path: "/times", elements: elements)
        }
        func click(_ element: Int) async throws { clicks += 1 }
        func focus(_ element: Int) async throws {}
        func insert(_ text: String) async throws {}
        func press(_ key: OutlineKey) async throws {}
        func settle() async throws -> Bool { navigates }
    }

    @Test("A new page opens with Threshold's chosen link in view; with none chosen, at its top (P4's note)")
    func chosenInView() async throws {
        let site = LongSite()
        site.chosen = (36, .chosenByThreshold)
        let screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await screen.screenshot()
        let outline = try #require(screen.outline)
        let row = try #require(outline.elements.firstIndex { screen.element(atRead: 36)?.id == $0.id })
        #expect(OutlineLayout.rows(outline).contains { $0.element.id == outline.elements[row].id }, "the chosen link is on the first picture")
        #expect(outline.window == min(row - 2, outline.elements.count - OutlineLayout.rowsInView), "two rows above it, or as far as the page scrolls")
        // The control: nothing chosen, the page opens at its top and the same row is out of view.
        site.chosen = nil
        let plain = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await plain.screenshot()
        let plainOutline = try #require(plain.outline)
        let far = plain.element(atRead: 36)?.id
        #expect(plainOutline.window == 0 && !OutlineLayout.rows(plainOutline).contains { $0.element.id == far })
        // A chosen row already in view leaves the window at the top.
        site.chosen = (3, .chosenByThreshold)
        let near = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await near.screenshot()
        #expect(near.outline?.window == 0)
    }

    /// A list with a chosen link, button or option among others, whose every element leads to one page.
    final class ListSite: OutlineSite {
        var handled: [Int: PageElement.Handling] = [:]
        /// Whether what's pressed goes anywhere, and whether the browser says so.
        var goes = true, navigates = true
        var path = "/list", focused: Int?
        private var went = false
        let origin = "http://portal.test"
        func read() async throws -> PageRead {
            let page: [(OutlineKind, String)] = path == "/list" ? [(.heading(level: 1), "Book"), (.link, "Next"), (.link, "Review"), (.button, "Confirm"), (.option, "Number"), (.button, "Continue")]
                : [(.heading(level: 1), "Review"), (.field(.text), "Reference"), (.button, "Continue")]
            return PageRead(origin: origin, path: path, elements: page.enumerated().map { place, element in
                PageElement(kind: element.0, text: element.1, value: element.0 == .field(.text) ? PageElement.Value.text("") : .none, focused: focused == place, handled: path == "/list" ? handled[place] : nil)
            })
        }
        func go(_ path: String) { (self.path, focused, went) = (path, nil, navigates) }
        func click(_ element: Int) async throws { if goes { go(path == "/list" ? "/page" : "/next") } }
        func focus(_ element: Int) async throws { focused = element }
        func insert(_ text: String) async throws {}
        func press(_ key: OutlineKey) async throws {
            if key == .tab { focused = (focused ?? 0) + 1 } else if key == .returnKey, goes { go("/page") }
        }
        func settle() async throws -> Bool { defer { went = false }; return went }
    }

    @Test("The page a chosen link or button led to is known as that while it's open, whatever is typed there, and no other page is")
    func whereTheChosenLed() async throws {
        func opened(_ handled: [Int: PageElement.Handling], press: Int, byKey: Bool = false, goes: Bool = true, navigates: Bool = true) async throws -> (screen: OutlineScreen, site: ListSite) {
            let site = ListSite()
            (site.handled, site.goes, site.navigates) = (handled, goes, navigates)
            let screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
            _ = try await screen.screenshot()
            #expect(!screen.isWhereChosenLed, "nothing pressed yet")
            if byKey {
                for _ in 0..<press { try await screen.act(.key(combination: "Tab")) }
                try await screen.act(.key(combination: "Return"))
            } else {
                let at = try Self.point(screen, press)
                try await screen.act(.click(x: at.x, y: at.y, button: .left, count: 1))
            }
            #expect(site.path == (goes ? "/page" : "/list"))
            return (screen, site)
        }
        let link: [Int: PageElement.Handling] = [1: .chosenByYou]
        for (name, handled, press, byKey, navigates) in [("the person's link", link, 1, false, true), ("Threshold's link", [1: .chosenByThreshold], 1, false, true), ("a button", [3: .chosenByYou], 3, false, true),
                                                         ("Return on the link", link, 1, true, true), ("a page that changes by itself", link, 1, false, false)] {
            #expect(try await opened(handled, press: press, byKey: byKey, navigates: navigates).screen.isWhereChosenLed, "\(name)")
        }
        for (name, handled, press, byKey, goes) in [("nothing chosen", [:], 1, false, true), ("the link beside it", link, 2, false, true), ("Return on the link beside it", link, 2, true, true),
                                                    ("the button after a chosen option", [4: .chosenByYou], 5, false, true), ("the link leads nowhere", link, 1, false, false)] as [(String, [Int: PageElement.Handling], Int, Bool, Bool)] {
            #expect(try await !opened(handled, press: press, byKey: byKey, goes: goes).screen.isWhereChosenLed, "\(name)")
        }
        // It stays so while the page is open, and no longer.
        let (screen, site) = try await opened(link, press: 1)
        let box = try Self.point(screen, 1)
        try await screen.act(.click(x: box.x, y: box.y, button: .left, count: 1))
        try await screen.act(.type(text: "7"))
        try await screen.act(.wait(milliseconds: 0))
        #expect(screen.isWhereChosenLed && site.path == "/page")
        let on = try Self.point(screen, 2)
        try await screen.act(.click(x: on.x, y: on.y, button: .left, count: 1))
        #expect(!screen.isWhereChosenLed && site.path == "/next")
        // Back on the list, by the site's own doing.
        site.go("/list")
        try await screen.act(.wait(milliseconds: 0))
        #expect(!screen.isWhereChosenLed && screen.read?.elements[1].handled == .chosenByYou)
    }

    // MARK: For an agent inside that goes on (the planner, 2026-12-27, after the 50)

    @Test("What the box it typed in holds is said where one inside is told so, and only where all it holds is what the agent typed; the next step says nothing of it")
    func saysWhatABoxHolds() async throws {
        let site = FakeSite(), screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        _ = try await screen.screenshot()
        func typing(_ words: String) async throws -> String? {
            let at = try Self.point(screen, 3)
            try await screen.act(.click(x: at.x, y: at.y, button: .left, count: 1))
            #expect(screen.told == nil)
            try await screen.act(.type(text: words))
            return screen.told
        }
        #expect(try await typing("AB12") == nil, "the control: nobody inside is told so")
        screen.says = { "now: " + $0 }
        #expect(try await typing("a line that's longer than its box") == "now: a line that's longer than its box")
        try await screen.act(.key(combination: "Tab"))
        #expect(screen.told == nil)
        // The site adds something of its own, which the agent isn't shown.
        site.adds = " for Ros"
        #expect(try await typing("AB12") == nil)
        site.adds = ""
        #expect(try await typing("CD34") == "now: CD34")
        // It's Threshold's box from then on, whatever it holds.
        site.takesOver = true
        #expect(try await typing("EF56") == nil && site.fieldValue == "EF56")
    }

    @Test("What the page is compared by changes with its words, its boxes and its address, and not with the focus or what's in view")
    func state() async throws {
        let site = FakeSite(), screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        #expect(try await screen.state() == nil, "nothing has been read")
        _ = try await screen.screenshot()
        let first = try await screen.state(), at = try Self.point(screen, 3), next = try Self.point(screen, 2)
        #expect(first != nil)
        try await screen.act(.click(x: at.x, y: at.y, button: .left, count: 1))
        try await screen.act(.scroll(x: 10, y: 100, direction: .down, amount: 1))
        #expect(site.focused == 3 && screen.steps.count == 2 && screen.steps.allSatisfy { $0.act != .refused })
        #expect(try await screen.state() == first)
        try await screen.act(.type(text: "AB12"))
        let typed = try await screen.state()
        #expect(typed != first)
        try await screen.act(.click(x: next.x, y: next.y, button: .left, count: 1))
        #expect(try await screen.state() != typed)
    }

    @Test("An outline keeps words from the agent where a label of the page's own isn't on the list, not where all of them are")
    func hidesWords() async throws {
        let site = FakeSite(), screen = OutlineScreen(site: site, list: try Self.probeList(), origin: site.origin)
        #expect(!screen.hidesWords)
        _ = try await screen.screenshot()
        #expect(screen.hidesWords, "the clinic's name")
        let next = try Self.point(screen, 2)
        try await screen.act(.click(x: next.x, y: next.y, button: .left, count: 1))
        #expect(site.path == "/review" && !screen.hidesWords)
        // The site's name round the page isn't the page's.
        site.hasBanner = true
        _ = try await screen.act(.wait(milliseconds: 0))
        #expect(screen.outline?.elements.contains { $0.label.contains(.unlisted) } == true && !screen.hidesWords)
    }
}
