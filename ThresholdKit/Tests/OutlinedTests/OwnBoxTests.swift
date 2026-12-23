import Outline
@testable import Outlined
import Testing

/// The site's own box of words in a run outlined only because its ask keeps the pick (milestone 9,
/// C3): the agent's to write in, alone on its page and under a label it can read; any other box of
/// words, and that one in every other run, is Threshold's to fill.
@MainActor
@Suite("The site's own box of words behind the pick's outline")
struct OwnBoxTests {
    typealias T = OutlineHandlersTests

    /// The boxes a page of `boxes` leaves to Threshold, by their labels, where the run's own is `own`.
    static func threshold(_ boxes: [String], own: String?) throws -> [String] {
        let page = T.page([PageElement(kind: .heading(level: 1), text: "Book")] + boxes.map { T.field($0, "textarea", required: true) })
        return try T.handlers(deciders: OutlineHandlers.Deciders(ownBox: own)).find(page).filter { $0.kind == .note }.flatMap(\.elements).map { page.elements[$0].text }
    }

    @Test("Alone under the site's own label, one the agent can read, it's the agent's; in every other run, under another label, beside a second box, or under a word not on the list, it's Threshold's")
    func whose() throws {
        // "book" and "next" are on the tests' list, "parish" isn't.
        #expect(try T.list().tokens("Book next").contains(.unlisted) == false && T.list().tokens("Parish").contains(.unlisted))
        #expect(try Self.threshold(["Book next"], own: "Book next") == [])
        #expect(try Self.threshold(["Book next"], own: nil) == ["Book next"], "any other run")
        #expect(try Self.threshold(["Next"], own: "Book next") == ["Next"], "another box than the site's own")
        #expect(try Self.threshold(["Book next", "Next"], own: "Book next") == ["Book next", "Next"], "two boxes: neither is the agent's")
        #expect(try Self.threshold(["Parish"], own: "Parish") == ["Parish"], "a label the agent can't read")
    }

    @Test("What else a page has is found as it was: with the site's own box named, a page without it gives the same parts")
    func elsewhere() throws {
        let elements = [T.field("Note", "textarea"), T.field("File", "file", kind: .file), T.field("Phone", "tel", autocomplete: ["tel"]), T.field("Next", "text")]
        let page = T.page(elements)
        #expect(try T.handlers(deciders: OutlineHandlers.Deciders(ownBox: "Book next")).find(page) == T.handlers().find(page))
        #expect(try T.handlers().find(page).count == 3)
    }
}
