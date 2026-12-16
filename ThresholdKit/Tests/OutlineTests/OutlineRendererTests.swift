import CoreGraphics
import Foundation
import ImageIO
@testable import Outline
import Testing

/// The renderer (DESIGN-Outline, 2.5): one size, the same bytes for the same outline, and a
/// refusal for anything it can't draw from the outline, the list and the agent's own words.
struct OutlineRendererTests {
    static func list() throws -> WordList { try WordListTests.probe() }

    static func outline(_ list: WordList, focus: Bool = false) -> Outline {
        let elements: [OutlineElement] = [
            .init(id: .init(10), kind: .heading(level: 1), label: list.tokens("Book an appointment")),
            .init(id: .init(11), kind: .text, label: list.tokens("With Dr. Ferrowyn")),
            .init(id: .init(12), kind: .field(.text), label: list.tokens("Room"), value: .typed(index: 0)),
            .init(id: .init(13), kind: .field(.date), label: list.tokens("The next"), value: .chip(.unlisted(.date))),
            .init(id: .init(14), kind: .field(.text), label: list.tokens("Ferrowyn"), value: .chip(.filledByThreshold)),
            .init(id: .init(15), kind: .field(.choice), label: list.tokens("Room")),
            .init(id: .init(16), kind: .option, label: list.tokens("3:30"), value: .chip(.chosenByThreshold), depth: 1),
            .init(id: .init(17), kind: .option, label: list.tokens("the next"), value: .selected(true), depth: 1),
            .init(id: .init(18), kind: .checkbox, label: list.tokens("I can"), value: .checked(true)),
            .init(id: .init(19), kind: .listItem, label: list.tokens("an appointment")),
            .init(id: .init(20), kind: .link, label: list.tokens("next")),
            .init(id: .init(21), kind: .padding, label: []),
            .init(id: .init(22), kind: .button, label: list.tokens("Continue")),
        ]
        return Outline(list: .probe, elements: elements, focus: focus ? .init(22) : nil)
    }

    @Test("A 1280×800 PNG, the same bytes each time it's drawn")
    func draws() throws {
        let list = try Self.list()
        let png = try OutlineRenderer.png(Self.outline(list), list: list, typed: ["room"])
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 1280 && image.height == 800)
        #expect(try OutlineRenderer.png(Self.outline(list), list: list, typed: ["room"]) == png, "deterministic")
        #expect(try OutlineRenderer.png(Self.outline(list, focus: true), list: list, typed: ["room"]) != png, "the focus shows")
        #expect(try OutlineRenderer.png(Self.outline(list), list: list, typed: ["next"]) != png, "the agent's own words show")
        for index in [10, 12] {
            var chosen = Self.outline(list)
            chosen.elements[index].value = .chip(.chosenByThreshold)
            #expect(try OutlineRenderer.png(chosen, list: list, typed: ["room"]) != png, "a \(chosen.elements[index].kind)'s chip shows")
        }
    }

    @Test("Refused: another list, a number the list doesn't hold, typed text the record doesn't hold")
    func refusals() throws {
        let list = try Self.list()
        var other = Self.outline(list)
        other.list = .interface
        #expect(throws: OutlineRenderer.Refusal.self) { try OutlineRenderer.png(other, list: list, typed: ["room"]) }
        var unknown = Self.outline(list)
        unknown.elements[0].label = [.word(999)]
        #expect(throws: OutlineRenderer.Refusal.self) { try OutlineRenderer.png(unknown, list: list, typed: ["room"]) }
        #expect(throws: OutlineRenderer.Refusal.self) { try OutlineRenderer.png(Self.outline(list), list: list, typed: []) }
    }

    @Test("The chips' and the header's words are Threshold's own, fixed")
    func fixedWords() {
        #expect(OutlineRenderer.words(.unlisted(nil)) == "▢")
        #expect(OutlineRenderer.words(.unlisted(.date)) == "▢ a date")
        #expect(OutlineRenderer.words(.filledByThreshold) == "filled by Threshold")
        #expect(OutlineRenderer.words(.chosenByThreshold) == "chosen by Threshold")
        #expect(OutlineRenderer.words(.chosenByYou) == "chosen by you")
        // A chosen link or button is the way on, and its chip says so; a chosen option, a filled
        // field or words not shown don't.
        #expect(OutlineRenderer.words(.chosenByThreshold, onLinkOrButton: true) == "chosen by Threshold: click it to go on")
        #expect(OutlineRenderer.words(.chosenByYou, onLinkOrButton: true) == "chosen by you: click it to go on")
        #expect(OutlineRenderer.words(.chosenByThreshold, onLinkOrButton: false) == "chosen by Threshold")
        #expect(OutlineRenderer.words(.filledByThreshold, onLinkOrButton: true) == "filled by Threshold")
        #expect(OutlineRenderer.words(.unlisted(nil), onLinkOrButton: true) == "▢")
        #expect(Set(OutlineFieldHint.allCases.map { OutlineRenderer.words($0) }).count == OutlineFieldHint.allCases.count)
    }
}
