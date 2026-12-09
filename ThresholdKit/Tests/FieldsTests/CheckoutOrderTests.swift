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

    /// The one rule for the handoff's stop and the report's check (2026-12-08). Each case
    /// changes one thing and keeps the rest, so only that part of the rule can catch it.
    @Test func theShopsOrderIsTheOrderApprovedOnlyWithTheSameLinesAndTotal() {
        let cap = CheckoutOrder.Line(name: "Cap", size: "", quantity: 2)
        let usd = { CheckoutOrder.Total(minorUnits: $0, currency: "USD") }
        let approved = CheckoutOrder(lines: [Self.tee, cap], total: usd(3800))
        func shop(_ lines: [CheckoutOrder.Line], _ total: CheckoutOrder.Total? = usd(3800)) -> CheckoutOrder { CheckoutOrder(lines: lines, total: total) }
        var inL = Self.tee
        inL.size = "L"
        var renamed = Self.tee
        renamed.name = "Plain grey t-shirt"
        var three = cap
        three.quantity = 3

        #expect(approved.mismatch(approved) == nil)
        #expect(approved.mismatch(shop([inL, cap])) == "the shop's was Plain white t-shirt L ×1, Cap ×2")
        #expect(approved.mismatch(shop([renamed, cap])) == "the shop's was Plain grey t-shirt M ×1, Cap ×2")
        #expect(approved.mismatch(shop([Self.tee, three])) == "the shop's was Plain white t-shirt M ×1, Cap ×3")
        #expect(approved.mismatch(shop([cap, Self.tee])) == "the shop's was Cap ×2, Plain white t-shirt M ×1")
        #expect(approved.mismatch(shop([Self.tee, cap, cap])) == "the shop's was Plain white t-shirt M ×1, Cap ×2, Cap ×2")
        #expect(approved.mismatch(shop([])) == "the shop's was ")
        #expect(approved.mismatch(shop([Self.tee, cap], usd(4000))) == "the shop's total was $40.00")
        #expect(approved.mismatch(shop([Self.tee, cap], CheckoutOrder.Total(minorUnits: 3800, currency: "EUR"))) == "the shop's total was €38.00")
        #expect(approved.mismatch(shop([Self.tee, cap], nil)) == "the shop's total was none")
        // The unit price (milestone 6): the same lines at another price, or with none.
        var dearer = cap
        dearer.unitMinor = 1100
        let priced = CheckoutOrder(lines: [Self.tee, dearer], total: usd(3800))
        var cheaper = dearer
        cheaper.unitMinor = 1000
        #expect(priced.mismatch(priced) == nil)
        #expect(priced.mismatch(shop([Self.tee, cheaper])) == "the shop's price for Cap was $10.00")
        #expect(priced.mismatch(shop([Self.tee, cap])) == "the shop's price for Cap was none")
        #expect(approved.mismatch(shop([Self.tee, dearer])) == "the shop's price for Cap was $11.00")
        // An order approved without a total is matched on its lines alone.
        #expect(CheckoutOrder(lines: [Self.tee, cap]).mismatch(shop([Self.tee, cap], usd(9900))) == nil)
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
