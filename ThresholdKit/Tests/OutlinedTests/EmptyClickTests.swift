import CoreGraphics
import Envelope
import Foundation
import ImageIO
import Loop
import Outline
@testable import Outlined
import Testing

/// Milestone 9 (the planner, 2026-12-23, after the third set's outline runs: 21 clicks on nothing
/// in five runs): what a click on nothing does and says.
@MainActor
struct EmptyClickTests {
    /// A page of the test's own rows, with the keyboard's focus where the test puts it.
    final class Page: OutlineSite {
        let origin = "http://portal.test"
        var elements: [PageElement]
        var calls: [String] = []
        /// Where each key press moves the focus, in order.
        var focusAfter: [Int?] = []
        /// Set when a key goes on to another page.
        var goesOn = false
        private var path = "/"

        init(_ elements: [PageElement]) { self.elements = elements }
        func read() async throws -> PageRead { PageRead(origin: origin, path: path, elements: elements) }
        func click(_ element: Int) async throws { calls.append("click \(element)") }
        func focus(_ element: Int) async throws { calls.append("focus \(element)") }
        func insert(_ text: String) async throws { calls.append("insert") }
        func press(_ key: OutlineKey) async throws {
            calls.append("press")
            if !focusAfter.isEmpty {
                let to = focusAfter.removeFirst()
                for index in elements.indices { elements[index].focused = index == to }
            }
            if goesOn { path = "/next" }
        }
        func settle() async throws -> Bool { goesOn }
    }

    static func screen(_ elements: [PageElement]) async throws -> (screen: OutlineScreen, page: Page) {
        let page = Page(elements)
        let screen = OutlineScreen(site: page, list: try OutlineScreenTests.probeList(), origin: page.origin)
        _ = try await screen.screenshot()
        return (screen, page)
    }

    static func click(_ screen: OutlineScreen, _ x: Int, _ y: Int) async throws -> String? {
        do {
            try await screen.act(.click(x: x, y: y, button: .left, count: 1))
            return nil
        } catch let refusal as Door.ActionError {
            return refusal.description
        }
    }

    static func text(_ words: String) -> PageElement { PageElement(kind: .text, text: words) }
    static func link(_ words: String, handled: PageElement.Handling? = nil) -> PageElement { PageElement(kind: .link, text: words, handled: handled) }

    /// The y of the middle of row `row`, from the window's top.
    static func middle(_ row: Int) -> Int { OutlineLayout.header + row * OutlineLayout.rowHeight + OutlineLayout.rowHeight / 2 }

    @Test("A click on nothing names the nearest thing in view that takes one, by its label as drawn and its place; a \"▢\" on that row is said to be no button")
    func nearest() async throws {
        let elements = [Self.link("Book"), Self.text("Review"), Self.text("With Ferrowyn"), Self.text("Review"), Self.link("Next"), Self.text("Quillon")]
        let (screen, page) = try await Self.screen(elements)
        let next = "the nearest thing to click is the link \u{201C}Next\u{201D}, at 640, \(Self.middle(4))"
        let box = "\u{201C}▢\u{201D} on that row stands for words Threshold can't show you and isn't a button; "
        #expect(try await Self.click(screen, 45, Self.middle(3)) == "there's nothing there to click: " + next)
        #expect(try await Self.click(screen, 40, Self.middle(5)) == "there's nothing there to click: " + box + next)
        #expect(try await Self.click(screen, 45, Self.middle(1)) == "there's nothing there to click: the nearest thing to click is the link \u{201C}Book\u{201D}, at 640, \(Self.middle(0))")
        // Below every row: nothing was under it, and the last link is still the nearest.
        #expect(try await Self.click(screen, 1200, 773) == "there's nothing there to click: " + next)
        #expect(page.calls.isEmpty && screen.steps.allSatisfy { $0.act == .refused })
        // The place it gives takes the click.
        #expect(try await Self.click(screen, 640, Self.middle(4)) == nil && page.calls == ["click 4"])
    }

    @Test("What a click wouldn't be taken on is never named; what's out of view is brought into it, once nothing in view takes a click; with nothing to name the refusal is bare; a chosen link comes first")
    func whatIsNamed() async throws {
        let handled = try await Self.screen([Self.text("Review"), Self.link("Next", handled: .handledElsewhere),
                                             PageElement(kind: .field(.text), text: "Number", value: .text(""), handled: .filledByThreshold),
                                             Self.link("Book")])
        #expect(try await Self.click(handled.screen, 45, Self.middle(0)) == "there's nothing there to click: the nearest thing to click is the link \u{201C}Book\u{201D}, at 640, \(Self.middle(3))")
        let below = try await Self.screen((0..<30).map { _ in Self.text("Review") } + [Self.link("Next")])
        let named = "there's nothing there to click: the nearest thing to click is the link \u{201C}Next\u{201D}, at 640, "
        let said = try #require(try await Self.click(below.screen, 45, Self.middle(3)))
        let shown = try #require(below.screen.outline.map(OutlineLayout.rows)?.first { $0.element.kind == .link })
        #expect(said == named + "\(Int(shown.target.midY))" && below.screen.redrawMismatches() == 0)
        #expect(try await Self.click(below.screen, 640, Int(shown.target.midY)) == nil && below.page.calls == ["click 30"])
        // One in view is named before a nearer one that isn't, and the page stays where it is.
        let further = try await Self.screen([Self.link("Book")] + (0..<OutlineLayout.rowsInView).map { _ in Self.text("Review") } + [Self.link("Next")])
        #expect(try await Self.click(further.screen, 45, Self.middle(OutlineLayout.rowsInView - 2))
            == "there's nothing there to click: the nearest thing to click is the link \u{201C}Book\u{201D}, at 640, \(Self.middle(0))")
        #expect(further.screen.outline?.window == 0)
        let bare = try await Self.screen((0..<30).map { _ in Self.text("Review") })
        #expect(try await Self.click(bare.screen, 45, Self.middle(3)) == "there's nothing there to click")
        let chosen = try await Self.screen([Self.text("Ferrowyn"), Self.link("Book"), Self.link("Next", handled: .chosenByThreshold)])
        #expect(try await Self.click(chosen.screen, 45, Self.middle(0))
            == "there's nothing there to click: \u{201C}▢\u{201D} on that row stands for words Threshold can't show you and isn't a button; click the link chosen to go on, at 640, \(Self.middle(2))")
    }

    /// `element` in one of the parts of a page that are the same on every page of its site.
    static func round(_ element: PageElement, _ part: (inout PageStructure) -> Void) -> PageElement {
        var element = element
        part(&element.structure)
        return element
    }

    @Test("The site's banner, menus and search are never what's named, however near: the page's own link is, from any screen of it; a page with nothing of its own says so; one that has sent what was chosen says to go on (the planner, 2026-12-24, after hollinbeck-cars-a1)")
    func neverTheHeader() async throws {
        let around = [Self.round(Self.link("Home")) { $0.apart = true }, Self.round(Self.link("Account")) { $0.landmark = true },
                      Self.round(PageElement(kind: .field(.text), text: "Search", value: .text(""))) { ($0.form, $0.control) = (0, "search") },
                      Self.round(PageElement(kind: .button, text: "Search")) { $0.form = 0 }]
        let own = PageElement(kind: .button, text: "Book")
        for gap in [1, 12, 30] {
            for row in [4, 4 + min(gap, 10) - 1] {
                let (screen, page) = try await Self.screen(around + (0..<gap).map { _ in Self.text("Quillon") } + [own])
                let said = try #require(try await Self.click(screen, 45, Self.middle(row)))
                let button = try #require(screen.outline.map(OutlineLayout.rows)?.first { $0.element.kind == .button && $0.element.label != screen.outline?.elements[3].label })
                #expect(said.hasSuffix("isn't a button; the nearest thing to click is the button \u{201C}Book\u{201D}, at 640, \(Int(button.target.midY))"), "\(gap) rows, clicked \(row)")
                #expect(try await Self.click(screen, 640, Int(button.target.midY)) == nil && page.calls == ["click \(4 + gap)"])
            }
        }
        let empty = try await Self.screen(around + [Self.text("Review")])
        #expect(try await Self.click(empty.screen, 45, Self.middle(4)) == "there's nothing there to click: " + OutlineScreen.nothingOfItsOwn)
        let sent = try await Self.screen(around + [Self.text("Review"), PageElement(kind: .button, text: "Book", handled: .sentAlready)])
        #expect(try await Self.click(sent.screen, 45, Self.middle(4)) == "there's nothing there to click: " + OutlineScreen.sentAlready)
        #expect([empty, sent].allSatisfy { $0.page.calls.isEmpty })
    }

    @Test("A refusal says no word of the page the picture doesn't draw: unlisted words are \"▢\", and a label the picture cuts is cut there too",
          arguments: [OutlineKind.link, .button, .checkbox, .option, .field(.text)])
    func noNewWord(kind: OutlineKind) async throws {
        let list = try OutlineScreenTests.probeList()
        let long = Array(repeating: "Appointment", count: 20).joined(separator: " ") + " Password"
        for label in ["Ferrowyn next Quillon", long] {
            let (screen, _) = try await Self.screen([Self.text("Review"), PageElement(kind: kind, text: label, value: kind == .field(.text) ? .text("") : .none)])
            let said = try #require(try await Self.click(screen, 45, Self.middle(0)))
            #expect(!said.contains("Ferrowyn") && !said.contains("Quillon") && !said.lowercased().contains("password"))
            let outline = try #require(screen.outline)
            let row = OutlineLayout.rows(outline)[1]
            let drawn = OutlineRenderer.labelDrawn(row, list: list)
            #expect(said.contains("\u{201C}\(drawn)\u{201D}"))
            if label == long {
                // What's left of it is really drawn: the same row with only those words is drawn
                // the same up to where they end.
                #expect(drawn.hasSuffix(" …") && drawn.split(separator: " ").count > 3)
            } else {
                #expect(drawn == "▢ next ▢")
            }
        }
    }

    @Test("A click on \"more below\" or \"more above\" scrolls a page less two rows, and nothing reaches the site; where the words aren't drawn it's a click on nothing")
    func moreScrolls() async throws {
        let (screen, page) = try await Self.screen((0..<40).map { _ in Self.text("Review") })
        // Where three runs clicked it.
        for (x, y) in [(1231, 773), (1193, 773), (1218, 772)] {
            let fresh = try await Self.screen((0..<40).map { _ in Self.text("Review") }).screen
            #expect(try await Self.click(fresh, x, y) == nil && fresh.outline?.window == OutlineLayout.rowsPerPage)
        }
        #expect(OutlineLayout.rowsPerPage == OutlineLayout.rowsInView - 2)
        // Nothing above yet.
        #expect(try await Self.click(screen, 1200, 26)?.hasPrefix("there's nothing there to click") == true && screen.outline?.window == 0)
        #expect(try await Self.click(screen, 1200, 773) == nil)
        #expect(try await Self.click(screen, 1200, 773) == nil && screen.outline?.window == 40 - OutlineLayout.rowsInView)
        // At the end the words are gone, and so is what they do.
        #expect(try await Self.click(screen, 1200, 773) == "there's nothing there to click")
        #expect(try await Self.click(screen, 1200, 26) == nil && screen.outline?.window == 40 - OutlineLayout.rowsInView - OutlineLayout.rowsPerPage)
        // Beside the words, along the same edge, it's a click on nothing.
        #expect(try await Self.click(screen, 600, 773)?.hasPrefix("there's nothing there to click") == true)
        #expect(page.calls.isEmpty && screen.steps.map(\.act) == [.refused, .scroll, .scroll, .refused, .scroll, .refused])
        #expect(screen.redrawMismatches() == 0 && screen.pagesSeen == 1)
    }

    @Test("The words \"more above\" and \"more below\" are drawn whole inside the place that takes their click")
    func wordsWithinTheirPlace() throws {
        let list = try OutlineScreenTests.probeList()
        let built = try OutlineBuilder.build((0..<60).map { _ in PageElement(kind: .text, text: "") }, list: list, typed: [], firstID: 1, window: 20)
        let png = try OutlineRenderer.png(built.outline, list: list, typed: [])
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Every dark point in the right half is one of the two words' own.
        var above = 0, below = 0
        for y in 0..<height {
            for x in width / 2..<width where pixels[(y * width + x) * 4] < 160 {
                switch OutlineLayout.scrollAt(built.outline, x: x, y: y) {
                case let rows? where rows < 0: above += 1
                case .some: below += 1
                case nil: Issue.record("a dark point at \(x), \(y) takes no click")
                }
            }
        }
        #expect(above > 100 && below > 100)
    }
}
