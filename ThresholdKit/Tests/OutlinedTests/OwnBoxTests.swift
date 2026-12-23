import Envelope
import Outline
@testable import Outlined
import Testing

/// The site's own box of words in a run outlined only because its ask keeps the pick (milestone 9,
/// C3): the agent's to write in, alone on its page, under Threshold's name for it where its label
/// holds a word off the list; any other box of words, and that one in every other run, is
/// Threshold's to fill.
@MainActor
@Suite("The site's own box of words behind the pick's outline")
struct OwnBoxTests {
    typealias T = OutlineHandlersTests

    /// The boxes a page of `boxes` leaves to Threshold, by their labels, where the run's own is `own`.
    static func threshold(_ boxes: [String], own: String?) throws -> [String] {
        let page = T.page([PageElement(kind: .heading(level: 1), text: "Book")] + boxes.map { T.field($0, "textarea", required: true) })
        return try T.handlers(deciders: OutlineHandlers.Deciders(ownBox: own)).find(page).filter { $0.kind == .note }.flatMap(\.elements).map { page.elements[$0].text }
    }

    @Test("Alone under the site's own label, whatever its words, it's the agent's; in every other run, under another label, or beside a second box, it's Threshold's")
    func whose() throws {
        // "book" and "next" are on the tests' list, "parish" isn't.
        #expect(try T.list().tokens("Book next").contains(.unlisted) == false && T.list().tokens("Parish").contains(.unlisted))
        for label in ["Book next", "Parish"] {
            #expect(try Self.threshold([label], own: label) == [])
            #expect(try Self.threshold([label], own: nil) == [label], "any other run")
            #expect(try Self.threshold(["Next"], own: label) == ["Next"], "another box than the site's own")
            #expect(try Self.threshold([label, "Next"], own: label) == [label, "Next"], "two boxes: neither is the agent's")
        }
    }

    /// A message page whose box's label holds a word off the list, `box` in the box's place, and
    /// `beside` after it.
    static func message(_ box: PageElement, beside: [PageElement] = []) -> PageRead {
        T.page([PageElement(kind: .heading(level: 1), text: "Quernmoor"), box] + beside + [PageElement(kind: .button, text: "Next")])
    }

    static let label = "What Quernmoor should pass on"
    static func box(_ label: String = label, autocomplete: [String] = []) -> PageElement { T.field(label, "textarea", autocomplete: autocomplete, required: true) }

    /// The outline of `page` on a run's own list, where the run's own box is `own`, and its site.
    static func shown(_ page: PageRead, own: String? = label) async throws -> (screen: OutlineScreen, site: T.Site) {
        let site = T.Site(page), list = WordList.interface
        let screen = OutlineScreen(site: site, list: list, origin: page.origin)
        screen.handlers = OutlineHandlers(list: list, signInOrigin: nil, deciders: OutlineHandlers.Deciders(ownBox: own))
        _ = try await screen.screenshot()
        return (screen, site)
    }

    /// What the outline calls the element at `index`, as it's drawn.
    static func name(_ screen: OutlineScreen, _ index: Int = 1) throws -> String { WordList.interface.text(try #require(screen.outline).elements[index].label) }

    /// Whether the agent, having clicked the element at `index`, may type there.
    static func types(_ screen: OutlineScreen, _ index: Int = 1) async throws -> Bool {
        let at = try OutlineScreenTests.point(screen, index)
        do {
            try await screen.act(.click(x: at.x, y: at.y, button: .left, count: 1))
            try await screen.act(.type(text: "Your parcel came today."))
            return true
        } catch is Door.ActionError { return false }
    }

    @Test("Its label holding a word off the list, it's shown as Threshold's \"Message\", on every list a run draws with, and the agent writes in it; none of the page's words reach the picture, and each picture draws again the same")
    func named() async throws {
        for list in [WordList.interface, .run(brief: "Tell them the parcel came.")] {
            #expect(list.tokens(OutlineHandlers.ownBoxName) == [.word(try #require(list.number("message")))], "a word every run's list has")
            #expect(list.tokens(Self.label).contains(.unlisted))
        }
        let (screen, site) = try await Self.shown(Self.message(Self.box()))
        #expect(try Self.name(screen) == "Message" && screen.handlers?.namedOwnBox == true)
        #expect(try Self.name(screen, 0) == "▢", "only the box is named: the page's heading is as it was")
        #expect(try await Self.types(screen))
        #expect(site.page.elements[1].value == .text("Your parcel came today."), "the real box holds what the agent wrote")
        #expect(try Self.name(screen) == "Message" && screen.outline?.elements[1].value == .typed(index: 0), "read again, it keeps the name and shows the agent's own words")
        #expect(screen.redrawMismatches() == 0)
    }

    @Test("Beside a detail the release fills, the box is named all the same, and the detail stays Threshold's")
    func besideADetail() async throws {
        let (screen, _) = try await Self.shown(Self.message(Self.box(), beside: [T.field("Phone", "tel", autocomplete: ["tel"])]))
        #expect(try Self.name(screen) == "Message" && screen.outline?.elements[2].value == .chip(.filledByThreshold))
        #expect(try await Self.types(screen))
        #expect(try await Self.types(screen, 2) == false)
    }

    @Test("A label the agent can read is shown as the page writes it; in every other run the box keeps its label and stays Threshold's")
    func listedStays() async throws {
        let (listed, _) = try await Self.shown(Self.message(Self.box("Your message")), own: "Your message")
        #expect(try Self.name(listed) == "Your message" && listed.handlers?.namedOwnBox == false)
        #expect(try await Self.types(listed))
        let (other, site) = try await Self.shown(Self.message(Self.box()), own: nil)
        #expect(try Self.name(other) == WordList.interface.text(WordList.interface.tokens(Self.label)) && other.handlers?.namedOwnBox == false)
        #expect(try await Self.types(other) == false && site.page.elements[1].value == .text(""))
    }

    /// Each under the record's own label for its box, the closest a page can come to it.
    @Test("What isn't the one box stays closed under the very same label: a second box of words, a box for a code, a code's field and a question's typed one",
          arguments: ["a second box", "a box for a code", "a code's field", "a question's typed field"])
    func closed(_ what: String) async throws {
        let page = switch what {
        case "a second box": Self.message(Self.box(), beside: [Self.box("Your message")])
        case "a box for a code": Self.message(Self.box(autocomplete: ["one-time-code"]))
        case "a code's field": Self.message(T.field(Self.label, "text", autocomplete: ["one-time-code"]))
        default: Self.message(T.field(Self.label, "text"))
        }
        let (screen, site) = try await Self.shown(page)
        #expect(try Self.name(screen) != "Message" && screen.handlers?.namedOwnBox == false)
        #expect(try await Self.types(screen) == false && site.page.elements[1].value == .text(""), "nothing is typed there")
        if what == "a second box" { #expect(try await Self.types(screen, 2) == false, "nor in the other") }
    }

    @Test("A password box under that label still stops the run")
    func password() async throws {
        await #expect(throws: OutlineScreen.Stop.self) { try await Self.shown(Self.message(T.field(Self.label, "password"))) }
    }

    @Test("What else a page has is found as it was: with the site's own box named, a page without it gives the same parts")
    func elsewhere() throws {
        let elements = [T.field("Note", "textarea"), T.field("File", "file", kind: .file), T.field("Phone", "tel", autocomplete: ["tel"]), T.field("Next", "text")]
        let page = T.page(elements)
        #expect(try T.handlers(deciders: OutlineHandlers.Deciders(ownBox: "Book next")).find(page) == T.handlers().find(page))
        #expect(try T.handlers().find(page).count == 3)
    }
}
