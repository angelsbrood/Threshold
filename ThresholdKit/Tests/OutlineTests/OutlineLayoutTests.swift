import CoreGraphics
@testable import Outline
import Testing

/// Where an outline's elements sit (DESIGN-Outline, 2.5), and how a point maps to one.
struct OutlineLayoutTests {
    static func outline(_ count: Int, window: Int = 0) -> Outline {
        let kinds: [OutlineKind] = [.heading(level: 1), .text, .button, .link, .field(.text), .field(.choice), .option, .checkbox, .padding]
        let elements = (0..<count).map { OutlineElement(id: .init(UInt32($0)), kind: kinds[$0 % kinds.count], label: [.word(1)], depth: $0 % kinds.count == 6 ? 1 : 0) }
        return Outline(list: .probe, elements: elements, window: window)
    }

    @Test("Seventeen rows of 40 points under a 56-point header")
    func rows() {
        #expect(OutlineLayout.rowsInView == 17)
        let rows = OutlineLayout.rows(Self.outline(30))
        #expect(rows.count == 17)
        #expect(rows[0].rect == CGRect(x: 32, y: 56, width: 1216, height: 40))
        #expect(rows[6].rect == CGRect(x: 64, y: 56 + 6 * 40, width: 1184, height: 40), "an option sits one indent in")
        #expect(rows[4].target == CGRect(x: 640, y: 56 + 4 * 40 + 4, width: 608, height: 32), "a field's box")
        #expect(rows[5].target == rows[5].rect, "a choice field has no box")
    }

    @Test("A point maps to the actionable element whose row holds it, and to nothing else")
    func hit() {
        let outline = Self.outline(30)
        #expect(OutlineLayout.hit(outline, x: 100, y: 56 + 2 * 40 + 20)?.id == .init(2), "the button")
        #expect(OutlineLayout.hit(outline, x: 700, y: 56 + 4 * 40 + 20)?.id == .init(4), "the field")
        #expect(OutlineLayout.hit(outline, x: 100, y: 56 + 20) == nil, "a heading")
        #expect(OutlineLayout.hit(outline, x: 100, y: 56 + 8 * 40 + 20) == nil, "padding")
        #expect(OutlineLayout.hit(outline, x: 100, y: 20) == nil, "the header")
        #expect(OutlineLayout.hit(outline, x: 10, y: 56 + 2 * 40 + 20) == nil, "the margin")
        #expect(OutlineLayout.hit(outline, x: 100, y: 790) == nil, "the footer")
        #expect(OutlineLayout.hit(Self.outline(3), x: 100, y: 56 + 5 * 40 + 20) == nil, "below the last row")
    }

    @Test("Scrolling moves the window and stays in the outline")
    func scrolling() {
        let outline = Self.outline(30)
        #expect(!OutlineLayout.moreAbove(outline) && OutlineLayout.moreBelow(outline))
        let down = OutlineLayout.scrolled(outline, by: 5)
        #expect(down.window == 5 && OutlineLayout.rows(down)[0].element.id == .init(5))
        #expect(OutlineLayout.hit(down, x: 100, y: 56 + 20)?.id == .init(5), "the choice field, now on the first row")
        #expect(OutlineLayout.scrolled(outline, by: 100).window == 13, "the last full window")
        #expect(!OutlineLayout.moreBelow(OutlineLayout.scrolled(outline, by: 100)))
        #expect(OutlineLayout.scrolled(down, by: -100).window == 0)
        #expect(OutlineLayout.scrolled(Self.outline(5), by: 3).window == 0, "a short outline doesn't scroll")
    }
}
