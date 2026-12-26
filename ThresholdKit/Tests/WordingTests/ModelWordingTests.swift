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

    @Test("The model isn't asked for a title, which is code's", arguments: WordingRequest.Moment.allCases)
    func rulesWithNoTitle(moment: WordingRequest.Moment) {
        let asked = ModelWording.rules + ModelWording.moment(WordingRequest(moment: moment, site: "Harbor & Pine", facts: Self.cart))
        #expect(asked.contains("a phrase for each fact") && !asked.lowercased().contains("title"))
    }

    @Test("The model isn't told that a stopped task sent nothing: the request says only why it stopped (milestone 9)")
    func aStoppedTaskClaimsNothing() {
        let told = ModelWording.moment(WordingRequest(moment: .stopped, site: nil, facts: Self.cart, reason: "The site was down."))
        #expect(told == "This stopped before it was done. Why: The site was down.")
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
        // Drawn by code, so with the time as the fact shows it: the space before "PM" is a narrow one.
        let closes = "Closes: \(WordingCheckTests.bid[3].shown)"
        // The title holds the desk: its phrase goes, and the text passes as a whole.
        let title = "Bid on the Walnut writing desk at Quillmoor Auctions?"
        let kept = ModelWording.composed(phrases, slots: slots, title: title, request: request, locale: WordingCheckTests.locale)
        #expect(kept == ["Lot: 14", "A maximum bid of $60.00", closes])
        #expect(WordingCheckTests.problems(Wording(title: title, lines: kept), request).isEmpty)
        // A phrase that is its value alone ("14", "$60.00") is shown as "label: value": the line
        // says what the value is, and the text still passes (C2's moments).
        let bare = ["14", "Walnut writing desk", "$60.00.", "Closes Friday, December 18 at 6:00 PM"]
        let named = ModelWording.composed(bare, slots: slots, title: "Place a bid at Quillmoor Auctions?", request: request, locale: WordingCheckTests.locale)
        #expect(named == ["Lot: 14", "Item: Walnut writing desk", "Maximum bid: $60.00", closes])
        #expect(WordingCheckTests.problems(Wording(title: "Place a bid at Quillmoor Auctions?", lines: named), request).isEmpty)
        // A group's phrase of its values alone, the same; one that says more is kept.
        #expect(ModelWording.bare("Canvas tote bag, 2", [Self.cart[2], Self.cart[3]]))
        #expect(!ModelWording.bare("Canvas tote bag, 2 of them", [Self.cart[2], Self.cart[3]]))
        #expect(ModelWording.labelled([Self.cart[2], Self.cart[3]]) == "Item: Canvas tote bag; Quantity: 2")
        // Control: a title with no fact's value keeps every phrase, in place.
        #expect(ModelWording.composed(phrases, slots: slots, title: "Place a bid at Quillmoor Auctions?", request: request, locale: WordingCheckTests.locale) == ["Lot: 14", phrases[1], phrases[2], closes])

        // A party whose value is inside the site's name: the title's place is the site's, as the
        // full check reads it, so the party's own phrase stays (P2: 12 texts lost a fact here).
        let clinic = WordingRequest(moment: .approve, site: "Ferncroft Dental", facts: [Self.rendering.words("With", "Ferncroft", kind: .party)])
        let held = ModelWording.composed(["With Ferncroft"], slots: ModelWording.slots(clinic.facts), title: "Book at Ferncroft Dental?",
                                         request: clinic, locale: WordingCheckTests.locale)
        #expect(held == ["With: Ferncroft"])

        // A group's phrase stays even when the title names one of its values: the check then
        // finds it shown again, and the fallback is shown.
        let cart = WordingRequest(moment: .approve, site: "Harbor & Pine", facts: [Self.cart[0], Self.cart[1], Self.cart[4]])
        let cartPhrases = ["Plain white t-shirt in size M", "$50.00 in all"]
        let cartTitle = "Order a Plain white t-shirt from Harbor & Pine?"
        let cartLines = ModelWording.composed(cartPhrases, slots: ModelWording.slots(cart.facts), title: cartTitle, request: cart, locale: WordingCheckTests.locale)
        #expect(cartLines == cartPhrases)
        #expect(WordingCheckTests.problems(Wording(title: cartTitle, lines: cartLines), cart).contains(.shownAgain(fact: 1)))
    }

    @Test("A phrase that says no more than the site's label and the value has the colon, as code's own lines do; one that says more, or whose label has its own mark, stays as it's written")
    func colons() {
        func shown(_ phrase: String, _ label: String, _ value: String, kind: ShownFact.Kind = .text) -> String {
            let request = WordingRequest(moment: .approve, site: "Loom Hall", facts: [Self.rendering.words(label, value, kind: kind)])
            return ModelWording.composed([phrase], slots: ModelWording.slots(request.facts), title: "Book places?", request: request, locale: WordingCheckTests.locale)[0]
        }
        #expect(shown("Start noon", "Start", "noon") == "Start: noon" && shown("start: noon.", "Start", "noon") == "Start: noon")
        #expect(shown("Starts at noon", "Start", "noon") == "Starts at noon" && shown("4 people", "People", "4") == "4 people")
        #expect(shown("How many people? 4", "How many people?", "4") == "How many people? 4")
        #expect(shown("Walnut desk", "Walnut", "Walnut desk") == "Walnut: Walnut desk", "a value that starts as its label does is found whole")
    }

    /// A change as a site holds it: what it was booked for, a time, and the new one, a window. Only
    /// its times are two of a kind.
    static var change: [ShownFact] {
        let old = WordingCheckTests.closes, new = old.addingTimeInterval(3 * 86_400)
        return [
            rendering.words("Booking", "Pottery class"),
            rendering.words("Reference", "PK-2207", kind: .reference),
            rendering.words("Change", "Move it", kind: .option),
            rendering.time("Booked for", old),
            rendering.window("New time", from: new, to: new.addingTimeInterval(1800)),
        ]
    }

    @Test("With two days or times, code draws each as \"label: value\" on a line of its own, whatever the model wrote for them")
    func timesByCode() {
        let request = WordingRequest(moment: .approve, site: "Kiln & Clay", facts: Self.change)
        let slots = ModelWording.slots(request.facts), title = "Change a booking at Kiln & Clay?"
        let (old, new) = (Self.change[3].shown, Self.change[4].shown)
        // The model gives each time the other's words, and each value still shows once: the check
        // finds nothing wrong, so it can't be what keeps them apart.
        let swapped = ["A Pottery class", "Reference PK-2207", "Move it, as you asked", "Was \(new)", "New time \(old)"]
        #expect(WordingCheckTests.problems(Wording(title: title, lines: ModelWording.lines(swapped)), request).isEmpty)

        let lines = ModelWording.lines(swapped, slots: slots, title: title, request: request, locale: WordingCheckTests.locale)
        #expect(lines == ["A Pottery class", "Reference: PK-2207. Move it, as you asked.", "Booked for: \(old)", "New time: \(new)"])
        #expect(WordingCheckTests.problems(Wording(title: title, lines: lines), request).isEmpty)

        // A title that says one of them doesn't take its row away: the text shows it twice, so it
        // doesn't pass, and the facts' own lines are shown.
        let told = "Move a booking from \(old) at Kiln & Clay?"
        let kept = ModelWording.lines(swapped, slots: slots, title: told, request: request, locale: WordingCheckTests.locale)
        #expect(kept.contains("Booked for: \(old)"))
        #expect(WordingCheckTests.problems(Wording(title: told, lines: kept), request).contains(.shownAgain(fact: 4)))

        // The other time drawn beside the text (a marked one) counts too.
        var marked = WordingRequest(moment: .approve, site: "Kiln & Clay", facts: Array(Self.change.dropLast()))
        let left = ["A Pottery class", "Reference PK-2207", "Move it, as you asked", "New time \(old)"]
        func written() -> [String] {
            ModelWording.lines(left, slots: ModelWording.slots(marked.facts), title: title, request: marked, locale: WordingCheckTests.locale)
        }
        #expect(written().last == "New time \(old)", "the control: one time alone is the model's to word")
        marked.beside = [Self.change[4]]
        #expect(written().last == "Booked for: \(old)")

        // More rows than a text holds: none is joined to another, so the check refuses the text
        // and each fact has its own line.
        let four = WordingRequest(moment: .approve, site: "Kiln & Clay", facts: Self.change + Self.change.suffix(2))
        let many = ModelWording.lines(swapped + swapped.suffix(2), slots: ModelWording.slots(four.facts), title: title, request: four, locale: WordingCheckTests.locale)
        #expect(many.count == 7)
    }

    /// Two facts of one kind, and the model's phrases for them: each holds its own value, in the
    /// facts' order, in the other's words.
    static var pairs: [(facts: [ShownFact], swapped: [String])] {
        [
            ([rendering.money("Deposit", minorUnits: 2000, currency: "USD"), rendering.money("Price", minorUnits: 8000, currency: "USD")],
             ["$20.00 is the whole price", "A deposit of $80.00"]),
            ([rendering.count("Guests", 2), rendering.count("Nights", 3)], ["2 nights", "3 guests"]),
            ([rendering.number("Rating", 4.5), rendering.number("Handicap", 9)], ["A handicap of 4.5", "Rated 9"]),
            ([rendering.quantity("Weight", 3, unit: "kg"), rendering.quantity("Most allowed", 9, unit: "kg")], ["At most 3 kg", "It weighs 9 kg"]),
            ([rendering.duration("Lesson", seconds: 2700), rendering.duration("Break", seconds: 600)], ["A break of 45 minutes", "10 minutes of lesson"]),
            ([rendering.words("From", "Fernhill", kind: .option), rendering.words("To", "Ostlemere", kind: .option)], ["To Fernhill", "From Ostlemere"]),
            ([rendering.words("Sender", "Maren Holt", kind: .party), rendering.words("Recipient", "Idris Vane", kind: .party)], ["To Maren Holt", "From Idris Vane"]),
            ([rendering.words("Order", "PK-2207", kind: .reference), rendering.words("Replaces", "PK-1180", kind: .reference)], ["Replaces PK-2207", "The order is PK-1180"]),
            ([rendering.words("Send", "the blue mug"), rendering.words("Return", "the green bowl")], ["Returning the blue mug", "Sending the green bowl"]),
        ]
    }

    @Test("With two facts of any one kind, code draws each as \"label: value\": in the right order with the other's words, the check can't tell", arguments: pairs.indices)
    func twoOfAKindByCode(place: Int) {
        let (facts, swapped) = Self.pairs[place]
        let title = "Go ahead at Kiln & Clay?"
        func text(_ phrases: [String], _ request: WordingRequest) -> Wording {
            Wording(title: title, lines: ModelWording.lines(phrases, slots: ModelWording.slots(request.facts), title: title, request: request, locale: WordingCheckTests.locale))
        }
        let request = WordingRequest(moment: .approve, site: "Kiln & Clay", facts: facts)
        // The words are each other's, and the check finds nothing wrong: it can't be what keeps them apart.
        #expect(WordingCheckTests.problems(Wording(title: title, lines: swapped), request).isEmpty)

        let shown = text(swapped, request)
        #expect(shown.lines == facts.map { "\($0.label): \($0.shown)" })
        #expect(WordingCheckTests.problems(shown, request).isEmpty)

        // The control: one of the kind alone is the model's to word.
        var alone = WordingRequest(moment: .approve, site: "Kiln & Clay", facts: [facts[0]])
        #expect(text([swapped[0]], alone).lines == [swapped[0]])
        // The other drawn beside the text (a marked one) counts too.
        alone.beside = [facts[1]]
        #expect(text([swapped[0]], alone).lines == ["\(facts[0].label): \(facts[0].shown)"])
    }

    @Test("Two lines of a cart are code's, each whole; a yes or no is said with its label, so two of them stay the model's")
    func groupsAndYesOrNo() {
        let cart = WordingRequest(moment: .approve, site: "Harbor & Pine", facts: Self.cart)
        // The one count, written with the other line's item: right by the check, and wrong.
        let phrases = ["2 × Plain white t-shirt in size M", "A Canvas tote bag", "$50.00 in all"]
        #expect(WordingCheckTests.problems(Wording(title: "Order at Harbor & Pine?", lines: phrases), cart).isEmpty)
        let lines = ModelWording.lines(phrases, slots: ModelWording.slots(cart.facts), title: "Order at Harbor & Pine?", request: cart, locale: WordingCheckTests.locale)
        #expect(lines == ["Item: Plain white t-shirt; Size: M", "Item: Canvas tote bag; Quantity: 2", "$50.00 in all"])
        #expect(WordingCheckTests.problems(Wording(title: "Order at Harbor & Pine?", lines: lines), cart).isEmpty)

        let said = WordingRequest(moment: .approve, site: "Harbor & Pine", facts: [Self.rendering.yesNo("Gift wrap", true), Self.rendering.yesNo("Insured", false)])
        #expect(ModelWording.byCode(ModelWording.slots(said.facts), request: said).isEmpty)
    }
}
#endif
