import Fields
import Foundation
import Testing

/// The order the phone shows before Face ID (2026-12-08): what makes one showable, and how the
/// total reads.
struct CheckoutOrderTests {
    static let tee = CheckoutOrder.Line(name: "Plain white t-shirt", size: "M", quantity: 1)

    /// Each case breaks one rule and keeps the others, so each rule is the only one that can
    /// refuse it.
    @Test func onlyAnOrderTheSheetCanShowWholeIsShowable() {
        #expect(CheckoutOrder(lines: [Self.tee]).isShowable)
        #expect(CheckoutOrder(lines: [Self.tee, CheckoutOrder.Line(name: "Cap", size: "", quantity: 3)]).isShowable, "no size is fine")
        #expect(!CheckoutOrder(lines: []).isShowable, "no lines")
        #expect(!CheckoutOrder(lines: [Self.tee, CheckoutOrder.Line(name: "Cap", size: "M", quantity: 0)]).isShowable, "a quantity of none")
        #expect(!CheckoutOrder(lines: [CheckoutOrder.Line(name: "Cap", size: "M", quantity: -1), Self.tee]).isShowable, "a quantity under none")
        #expect(!CheckoutOrder(lines: [Self.tee, CheckoutOrder.Line(name: " \n", size: "M", quantity: 1)]).isShowable, "a blank name")
    }

    @Test func theTotalReadsInItsCurrency() {
        let us = Locale(identifier: "en_US")
        #expect(CheckoutOrder.Total(minorUnits: 5400, currency: "USD").shown(locale: us) == "$54.00")
        #expect(CheckoutOrder.Total(minorUnits: 1805, currency: "USD").shown(locale: us) == "$18.05")
        // A currency with no minor units reads its amount whole.
        #expect(CheckoutOrder.Total(minorUnits: 5400, currency: "JPY").shown(locale: us) == "¥5,400")
        #expect(CheckoutOrder.Total(minorUnits: 5400, currency: "EUR").shown(locale: Locale(identifier: "de_DE")) == "54,00\u{a0}€")
    }

    @Test func theReportsWordsNameEachLineAndTheTotal() {
        let order = CheckoutOrder(lines: [Self.tee, CheckoutOrder.Line(name: "Cap", size: "", quantity: 2)],
                                  total: CheckoutOrder.Total(minorUnits: 3800, currency: "USD"))
        #expect(order.description == "Plain white t-shirt M ×1, Cap ×2, total $38.00")
        #expect(CheckoutOrder(lines: [Self.tee]).description == "Plain white t-shirt M ×1")
    }

    @Test func itsJSONHasItsFieldsAndNoMore() throws {
        let order = CheckoutOrder(lines: [Self.tee], total: CheckoutOrder.Total(minorUnits: 1800, currency: "USD"))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = String(decoding: try encoder.encode(order), as: UTF8.self)
        #expect(json == #"{"lines":[{"name":"Plain white t-shirt","quantity":1,"size":"M"}],"total":{"currency":"USD","minorUnits":1800}}"#)
        #expect(try JSONDecoder().decode(CheckoutOrder.self, from: Data(json.utf8)) == order)
    }
}
