#if canImport(FoundationModels)
import Foundation
import Testing
@testable import Wording

/// The writer's code around the model (milestone 9, C1, P2's escalation): its slots, its lines
/// and what it leaves out. The model isn't run here; `threshold-dev phone words` measures it.
struct ModelWordingTests {
    static let rendering = WordingCheckTests.rendering

    /// A cart: two lines, each a group, and a total.
    static var cart: [ShownFact] {
        [
            ShownFact(label: "Item", kind: .text, renderings: ["Plain white t-shirt"], group: 1),
            ShownFact(label: "Size", kind: .option, renderings: ["M"], group: 1),
            ShownFact(label: "Item", kind: .text, renderings: ["Canvas tote bag"], group: 2),
            ShownFact(label: "Quantity", kind: .count, renderings: rendering.count(2), group: 2),
            rendering.money("Total", minorUnits: 5000, currency: "USD"),
        ]
    }

    @Test("A group's facts share one slot, in order; any other fact has its own")
    func slots() {
        let slots = ModelWording.slots(Self.cart)
        #expect(slots.map(\.count) == [2, 2, 1])
        #expect(slots.flatMap { $0 } == Self.cart)
        #expect(ModelWording.slots(WordingCheckTests.bid).map(\.count) == [1, 1, 1, 1])
        // The prompt numbers the slots as the schema names them.
        let prompt = ModelWording.prompt(WordingRequest(moment: .approve, site: "Harbor & Pine", facts: Self.cart), slots: slots)
        #expect(prompt.contains("1. Item: Plain white t-shirt; Size: M") && prompt.contains("3. Total: $50.00"))
        #expect(ModelWording.slotName(2) == "fact3")
    }

    @Test("Each phrase is a line; past four, the rest join the fourth as sentences, so a capital still starts one")
    func lines() {
        #expect(ModelWording.lines(["One", " Two ", "", "Three"]) == ["One", "Two", "Three"])
        let six = ModelWording.lines(["A", "B", "C", "Kit provided: yes", "Starts at noon.", "Parking free"])
        #expect(six == ["A", "B", "C", "Kit provided: yes. Starts at noon. Parking free."])
        #expect(six.count == WordingCheck.maxLines)
    }

    @Test("A lone fact's phrase is left out when the title shows its value among every fact checked; a group's never")
    func composed() {
        let request = WordingRequest(moment: .approve, site: "Quillmoor Auctions", facts: WordingCheckTests.bid)
        let slots = ModelWording.slots(request.facts)
        let phrases = ["Lot 14", "The Walnut writing desk", "A maximum bid of $60.00", "Closes Friday, December 18 at 6:00 PM"]
        // The title holds the desk: its phrase goes, and the text passes as a whole.
        let title = "Bid on the Walnut writing desk at Quillmoor Auctions?"
        let kept = ModelWording.composed(phrases, slots: slots, title: title, request: request, locale: WordingCheckTests.locale)
        #expect(kept == ["Lot 14", "A maximum bid of $60.00", "Closes Friday, December 18 at 6:00 PM"])
        #expect(WordingCheckTests.problems(Wording(title: title, lines: kept), request).isEmpty)
        // A phrase that is its value alone ("14", "$60.00") is shown as "label: value": the line
        // says what the value is, and the text still passes (C2's moments).
        let bare = ["14", "Walnut writing desk", "$60.00.", "Closes Friday, December 18 at 6:00 PM"]
        let named = ModelWording.composed(bare, slots: slots, title: "Place a bid at Quillmoor Auctions?", request: request, locale: WordingCheckTests.locale)
        #expect(named == ["Lot: 14", "Item: Walnut writing desk", "Maximum bid: $60.00", "Closes Friday, December 18 at 6:00 PM"])
        #expect(WordingCheckTests.problems(Wording(title: "Place a bid at Quillmoor Auctions?", lines: named), request).isEmpty)
        // A group's phrase of its values alone, the same; one that says more is kept.
        #expect(ModelWording.bare("Canvas tote bag, 2", [Self.cart[2], Self.cart[3]]))
        #expect(!ModelWording.bare("Canvas tote bag, 2 of them", [Self.cart[2], Self.cart[3]]))
        #expect(ModelWording.labelled([Self.cart[2], Self.cart[3]]) == "Item: Canvas tote bag; Quantity: 2")
        // Control: a title with no fact's value keeps every phrase.
        #expect(ModelWording.composed(phrases, slots: slots, title: "Place a bid at Quillmoor Auctions?", request: request, locale: WordingCheckTests.locale) == phrases)

        // A party whose value is inside the site's name: the title's place is the site's, as the
        // full check reads it, so the party's own phrase stays (P2: 12 texts lost a fact here).
        let clinic = WordingRequest(moment: .approve, site: "Ferncroft Dental", facts: [Self.rendering.words("With", "Ferncroft", kind: .party)])
        let held = ModelWording.composed(["With Ferncroft"], slots: ModelWording.slots(clinic.facts), title: "Book at Ferncroft Dental?",
                                         request: clinic, locale: WordingCheckTests.locale)
        #expect(held == ["With Ferncroft"])

        // A group's phrase stays even when the title names one of its values: the check then
        // finds it shown again, and the fallback is shown.
        let cart = WordingRequest(moment: .approve, site: "Harbor & Pine", facts: Self.cart)
        let cartPhrases = ["Plain white t-shirt in size M", "2 × Canvas tote bag", "$50.00 in all"]
        let cartTitle = "Order a Plain white t-shirt from Harbor & Pine?"
        let cartLines = ModelWording.composed(cartPhrases, slots: ModelWording.slots(cart.facts), title: cartTitle, request: cart, locale: WordingCheckTests.locale)
        #expect(cartLines == cartPhrases)
        #expect(WordingCheckTests.problems(Wording(title: cartTitle, lines: cartLines), cart).contains(.shownAgain(fact: 1)))
    }
}
#endif
