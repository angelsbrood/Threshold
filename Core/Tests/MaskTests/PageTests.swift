import Foundation
import Mask
import Testing

@Test func aLineIsFoundByTheNumberClaudeNames() {
    let page = Page(title: "Messages", lines: [Line(.heading, "Messages", place: 0), Line(.link, "Robin", number: 1, place: 4)])
    #expect(page.line(1)?.place == 4)
    #expect(page.line(4) == nil)
}
