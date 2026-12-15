import Foundation
@testable import Outline
import Testing

/// The outline holds no string (DESIGN-Outline, 2.6): every case of every part of the type is
/// encoded and walked, and the walk finds only keys, numbers, booleans and nulls. The planted
/// controls show the walk would find a string, data or an address if the type ever held one.
struct OutlineTypeTests {
    /// Every value that's a string in the encoded form, by its path: what the walk refuses.
    /// Data encodes as base64 text and an address as text, so both are caught here too.
    static func strings<T: Encodable>(in value: T) throws -> [String] {
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
        var found: [String] = []
        func walk(_ node: Any, _ path: String) {
            switch node {
            case let dictionary as [String: Any]:
                for (key, child) in dictionary { walk(child, path + "." + key) }
            case let array as [Any]:
                for (index, child) in array.enumerated() { walk(child, path + "[\(index)]") }
            case is String:
                found.append(path)
            default:
                break
            }
        }
        walk(json, "$")
        return found
    }

    // When one of these switches stops compiling, a case was added: add it to the lists below.
    static func covered(_ kind: OutlineKind) {
        switch kind { case .heading, .text, .button, .link, .field, .checkbox, .option, .listItem, .row, .cell, .padding: break }
    }
    static func covered(_ kind: OutlineFieldKind) {
        switch kind { case .text, .number, .choice, .date, .time, .file: break }
    }
    static func covered(_ value: OutlineValue) {
        switch value { case .none, .chip, .typed, .checked, .selected: break }
    }
    static func covered(_ chip: OutlineChip) {
        switch chip { case .unlisted, .filledByThreshold, .chosenByThreshold, .chosenByYou: break }
    }
    static func covered(_ token: OutlineToken) {
        switch token { case .word, .unlisted: break }
    }

    static let fieldKinds: [OutlineFieldKind] = [.text, .number, .choice, .date, .time, .file]
    static let kinds: [OutlineKind] = [.heading(level: 1), .heading(level: 2), .heading(level: 3), .text, .button, .link, .checkbox, .option, .listItem, .row, .cell, .padding]
        + fieldKinds.map { .field($0) }
    static let chips: [OutlineChip] = [.unlisted(nil), .filledByThreshold, .chosenByThreshold, .chosenByYou]
        + OutlineFieldHint.allCases.map { .unlisted($0) }
    static let values: [OutlineValue] = [.none, .typed(index: 0), .typed(index: 65_535), .checked(true), .checked(false), .selected(true), .selected(false)]
        + chips.map { .chip($0) }
    static let labels: [[OutlineToken]] = [[], [.unlisted], [.word(1), .unlisted, .word(65_535)]]

    /// An outline holding every kind with every value and label, under every list.
    static func everyCase(_ list: WordList.ID) -> Outline {
        var elements: [OutlineElement] = []
        var next: UInt32 = 0
        for kind in kinds {
            for value in values {
                for label in labels {
                    elements.append(OutlineElement(id: .init(next), kind: kind, label: label, value: value, depth: UInt8(next % 3)))
                    next &+= 1
                }
            }
        }
        return Outline(list: list, elements: elements, focus: .init(UInt32.max), window: 3)
    }

    @Test("Every case of the outline encodes with no string, data or address in it")
    func everyCaseHoldsNoString() throws {
        for list in WordList.ID.allCases {
            let outline = Self.everyCase(list)
            #expect(outline.elements.count == Self.kinds.count * Self.values.count * Self.labels.count)
            #expect(try Self.strings(in: outline) == [])
            let decoded = try JSONDecoder().decode(Outline.self, from: JSONEncoder().encode(outline))
            #expect(decoded == outline, "it round-trips")
        }
    }

    /// The planted controls: the same walk finds a string, data and an address beside an outline.
    struct Planted<Extra: Codable>: Codable {
        var outline: Outline
        var extra: Extra
    }

    @Test("Planted control: the walk finds a string, data or an address placed beside an outline")
    func plantedValuesAreFound() throws {
        let outline = Self.everyCase(.probe)
        #expect(try Self.strings(in: Planted(outline: outline, extra: "Ferrowyn Clinic")) == ["$.extra"])
        #expect(try Self.strings(in: Planted(outline: outline, extra: Data([1, 2, 3]))) == ["$.extra"])
        #expect(try Self.strings(in: Planted(outline: outline, extra: URL(string: "https://portal.example")!)) == ["$.extra"])
        #expect(try Self.strings(in: Planted(outline: outline, extra: 7)) == [], "a number isn't refused")
    }

    @Test("Only buttons, links, fields, checkboxes and options can be acted on")
    func actionable() {
        let actionable = Self.kinds.filter { OutlineElement(id: .init(0), kind: $0, label: []).isActionable }
        #expect(actionable == [.button, .link, .checkbox, .option] + Self.fieldKinds.map { .field($0) })
    }
}
