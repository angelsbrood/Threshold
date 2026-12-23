import Foundation
@testable import Outline
import Testing

/// The builder (DESIGN-Outline, section 4, stage 4): the page's elements to an outline, with
/// fresh ids, the agent's own words by index, and chips for everything else.
struct OutlineBuilderTests {
    static let page: [PageElement] = [
        PageElement(kind: .heading(level: 1), text: "Book an appointment"),
        PageElement(kind: .field(.text), text: "Room", value: .text("next")),
        PageElement(kind: .field(.date), text: "The next", hint: .date, value: .text("2026-12-18")),
        PageElement(kind: .field(.text), text: "Room", value: .text(""), focused: true),
        PageElement(kind: .checkbox, text: "I can", value: .checked(true)),
        PageElement(kind: .option, text: "Ferrowyn", value: .selected(false), depth: 1),
    ]

    @Test("Labels become numbers, typed text its index, other text a chip, with its kind or without")
    func builds() throws {
        let list = try WordListTests.probe()
        let built = try OutlineBuilder.build(Self.page, list: list, typed: ["room", "next"], firstID: 100)
        let elements = built.outline.elements
        #expect(elements.map(\.id.raw) == Array(100..<106))
        #expect(elements[0].label == list.tokens("Book an appointment"))
        #expect(elements[1].value == .typed(index: 1))
        #expect(elements[2].value == .chip(.unlisted(.date)))
        #expect(elements[3].value == .none && built.outline.focus == elements[3].id)
        #expect(elements[4].value == .checked(true) && elements[5].value == .selected(false) && elements[5].depth == 1)
        #expect(elements[5].label == [.unlisted])
        #expect(built.handles[elements[2].id] == 2)
        let plain = try OutlineBuilder.build(Self.page, list: list, typed: [], firstID: 0, kindChips: false)
        #expect(plain.outline.elements[2].value == .chip(.unlisted(nil)))
        #expect(plain.outline.elements[1].value == .chip(.unlisted(nil)), "text the agent never typed")
    }

    @Test("A handler's mark is drawn as Threshold's chip, over what the page holds")
    func handled() throws {
        let list = try WordListTests.probe()
        var page = Self.page
        page[1].handled = .filledByThreshold
        page[5].handled = .chosenByThreshold
        page[4].handled = .handledElsewhere
        let built = try OutlineBuilder.build(page, list: list, typed: ["next"], firstID: 0)
        #expect(built.outline.elements[1].value == .chip(.filledByThreshold), "not the agent's typed text, though it matches")
        #expect(built.outline.elements[5].value == .chip(.chosenByThreshold))
        #expect(built.outline.elements[4].value == .checked(true), "drawn as it is")
        page[5].handled = .chosenByYou
        #expect(try OutlineBuilder.build(page, list: list, typed: [], firstID: 0).outline.elements[5].value == .chip(.chosenByYou))
    }

    @Test("Refused: a page past 400 elements, and padding from the page")
    func refusals() throws {
        let list = try WordListTests.probe()
        let many = Array(repeating: PageElement(kind: .text, text: "next"), count: 401)
        #expect(throws: OutlineBuilder.Refusal.self) { try OutlineBuilder.build(many, list: list, typed: [], firstID: 0) }
        #expect(throws: Never.self) { try OutlineBuilder.build(Array(many.prefix(400)), list: list, typed: [], firstID: 0) }
        #expect(throws: OutlineBuilder.Refusal.self) { try OutlineBuilder.build([PageElement(kind: .padding, text: "")], list: list, typed: [], firstID: 0) }
    }

    @Test("The window carries over and stays in the outline")
    func window() throws {
        let list = try WordListTests.probe()
        let many = Array(repeating: PageElement(kind: .text, text: "next"), count: 30)
        #expect(try OutlineBuilder.build(many, list: list, typed: [], firstID: 0, window: 5).outline.window == 5)
        #expect(try OutlineBuilder.build(many, list: list, typed: [], firstID: 0, window: 99).outline.window == 13)
    }

    @Test("The numbers a number field takes, by its own attributes: its least, its most, and steps from its least, else from the site's value (milestone 9, B3)")
    func numbersTaken() {
        let counted = NumbersTaken(min: "1", max: "6", step: nil, value: "1")
        #expect([1, 4, 6].allSatisfy { counted.contains($0) } && ![0, 7, 2.5].contains { counted.contains($0) })
        let fives = NumbersTaken(min: "10", max: nil, step: "5", value: nil)
        #expect(fives.contains(10) && fives.contains(60) && !fives.contains(62) && !fives.contains(5))
        let cents = NumbersTaken(min: nil, max: nil, step: "0.01", value: nil)
        #expect(cents.contains(Decimal(string: "59.99")!) && !cents.contains(Decimal(string: "59.995")!))
        // With no least, the steps start at the value the site set.
        let odd = NumbersTaken(min: nil, max: nil, step: "2", value: "3")
        #expect(odd.contains(5) && odd.contains(1) && !odd.contains(4))
        // Any number; and an unreadable or empty step or bound is as if it weren't there.
        #expect(NumbersTaken(min: "0", max: nil, step: "any", value: nil).contains(Decimal(string: "2.75")!))
        let plain = NumbersTaken(min: "", max: "many", step: "0", value: "")
        #expect(plain.contains(1000) && !plain.contains(Decimal(string: "0.5")!))
    }
}
