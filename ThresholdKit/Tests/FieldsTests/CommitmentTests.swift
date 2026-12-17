import Fields
import Foundation
import Testing

/// The commitment the phone shows before Face ID (2026-12-08; any kind since milestone 6
/// breadth): what makes one showable, what it counts, how the total reads, and the one rule
/// for the endpoint's matching it.
struct CommitmentTests {
    static let tee = Commitment.Line(what: "Plain white t-shirt", detail: "M", quantity: 1)
    static func usd(_ minor: Int) -> Commitment.Total { Commitment.Total(minorUnits: minor, currency: "USD") }
    /// 2026-12-10, 09:00 to 09:30 UTC.
    static let slot = DateInterval(start: Date(timeIntervalSince1970: 1_796_893_200), duration: 30 * 60)
    static let haircut = Commitment(kind: .booking, lines: [Commitment.Line(what: "Haircut", unitMinor: 4000)], when: slot,
                                    at: "Studio Fennick", total: usd(4000))
    static let note = Commitment(kind: .message, to: "Ash", text: "Running ten minutes late.")

    /// Each case breaks one rule and keeps the others, so each rule is the only one that can
    /// refuse it.
    @Test func onlyAnOrderTheSheetCanShowWholeIsShowable() {
        #expect(Commitment.order([Self.tee]).isShowable)
        #expect(Commitment.order([Self.tee, Commitment.Line(what: "Cap", quantity: 3)]).isShowable, "no size is fine")
        #expect(!Commitment.order([]).isShowable, "no lines")
        #expect(!Commitment.order([Self.tee, Commitment.Line(what: "Cap", detail: "M", quantity: 0)]).isShowable, "a quantity of none")
        #expect(!Commitment.order([Commitment.Line(what: "Cap", detail: "M", quantity: -1), Self.tee]).isShowable, "a quantity under none")
        #expect(!Commitment.order([Commitment.Line(what: "Cap", detail: "M"), Self.tee]).isShowable, "no quantity")
        #expect(!Commitment.order([Self.tee, Commitment.Line(what: " \n", detail: "M", quantity: 1)]).isShowable, "a blank name")
    }

    /// The sheet shows a commitment by kind, so a part its kind's sheet doesn't show would be
    /// signed unseen: each such part makes it unshowable.
    @Test func aPartTheKindsSheetDoesntShowIsNeverSigned() {
        var order = Commitment.order([Self.tee], total: Self.usd(1800))
        order.when = Self.slot
        #expect(!order.isShowable, "an order with a time")
        order = Commitment.order([Self.tee]); order.at = "Studio Fennick"
        #expect(!order.isShowable, "an order with a place")
        order = Commitment.order([Self.tee]); order.to = "Ash"
        #expect(!order.isShowable, "an order with a recipient")
        order = Commitment.order([Self.tee]); order.text = "Hello"
        #expect(!order.isShowable, "an order with a text")
        var booking = Self.haircut
        booking.to = "Ash"
        #expect(!booking.isShowable, "a booking with a recipient")
        booking = Self.haircut; booking.text = "See you then"
        #expect(!booking.isShowable, "a booking with a text")
        var message = Self.note
        message.lines = [Self.tee]
        #expect(!message.isShowable, "a message with lines")
        message = Self.note; message.when = Self.slot
        #expect(!message.isShowable, "a message with a time")
        message = Self.note; message.at = "Studio Fennick"
        #expect(!message.isShowable, "a message with a place")
        message = Self.note; message.total = Self.usd(100)
        #expect(!message.isShowable, "a message with a total")
    }

    @Test func aBookingIsShowableWithItsServiceAndTime() {
        #expect(Self.haircut.isShowable)
        var booking = Self.haircut
        booking.at = nil
        #expect(booking.isShowable, "no place is fine")
        booking = Self.haircut; booking.total = nil; booking.lines[0].unitMinor = nil
        #expect(booking.isShowable, "no price is fine")
        booking = Self.haircut; booking.when = nil
        #expect(!booking.isShowable, "no time")
        booking = Self.haircut; booking.lines = []
        #expect(!booking.isShowable, "no service")
        booking = Self.haircut; booking.lines.append(Commitment.Line(what: "Shave"))
        #expect(!booking.isShowable, "two services")
        booking = Self.haircut; booking.lines[0].what = " "
        #expect(!booking.isShowable, "a blank service")
        booking = Self.haircut; booking.lines[0].quantity = 2
        #expect(!booking.isShowable, "a service with a quantity")
        booking = Self.haircut; booking.at = " "
        #expect(!booking.isShowable, "a blank place")
    }

    @Test func aMessageIsShowableWithItsRecipientAndText() {
        #expect(Self.note.isShowable)
        var message = Self.note
        message.to = nil
        #expect(!message.isShowable, "no recipient")
        message = Self.note; message.to = "  "
        #expect(!message.isShowable, "a blank recipient")
        message = Self.note; message.text = nil
        #expect(!message.isShowable, "no text")
        message = Self.note; message.text = "\n"
        #expect(!message.isShowable, "a blank text")
    }

    /// The count check's side: an order's quantities, one slot, one message.
    @Test func theCountIsTheKindsOwn() {
        #expect(Commitment.order([Self.tee, Commitment.Line(what: "Cap", quantity: 3)]).count == 4)
        #expect(Commitment.order([]).count == nil)
        #expect(Self.haircut.count == 1)
        var booking = Self.haircut
        booking.when = nil
        #expect(booking.count == nil)
        #expect(Self.note.count == 1)
        var message = Self.note
        message.to = nil
        #expect(message.count == nil)
    }

    @Test func theTotalReadsInItsCurrency() {
        let us = Locale(identifier: "en_US")
        #expect(Commitment.Total(minorUnits: 5400, currency: "USD").shown(locale: us) == "$54.00")
        #expect(Commitment.Total(minorUnits: 1805, currency: "USD").shown(locale: us) == "$18.05")
        // A currency with no minor units reads its amount whole.
        #expect(Commitment.Total(minorUnits: 5400, currency: "JPY").shown(locale: us) == "¥5,400")
        #expect(Commitment.Total(minorUnits: 5400, currency: "EUR").shown(locale: Locale(identifier: "de_DE")) == "54,00\u{a0}€")
    }

    @Test func theReportsWordsNameEachPartAndNeverAMessagesText() {
        let order = Commitment.order([Self.tee, Commitment.Line(what: "Cap", quantity: 2)], total: Self.usd(3800))
        #expect(order.description == "Plain white t-shirt M ×1, Cap ×2, total $38.00")
        #expect(Commitment.order([Self.tee]).description == "Plain white t-shirt M ×1")
        #expect(Self.haircut.description == "Haircut, 2026-12-10 09:00–09:30 UTC, at Studio Fennick, total $40.00")
        #expect(Self.note.description == "a message to Ash, 25 characters")
        #expect(!Self.note.description.contains("late"))
    }

    /// The one rule for the handoff's stop and the report's check (2026-12-08). Each case
    /// changes one thing and keeps the rest, so only that part of the rule can catch it.
    @Test func theShopsOrderIsTheOrderApprovedOnlyWithTheSameLinesAndTotal() {
        let cap = Commitment.Line(what: "Cap", quantity: 2)
        let approved = Commitment.order([Self.tee, cap], total: Self.usd(3800))
        func shop(_ lines: [Commitment.Line], _ total: Commitment.Total? = Self.usd(3800)) -> Commitment { .order(lines, total: total) }
        var inL = Self.tee
        inL.detail = "L"
        var renamed = Self.tee
        renamed.what = "Plain grey t-shirt"
        var three = cap
        three.quantity = 3

        #expect(approved.mismatch(approved) == nil)
        #expect(approved.mismatch(shop([inL, cap])) == "the shop's was Plain white t-shirt L ×1, Cap ×2")
        #expect(approved.mismatch(shop([renamed, cap])) == "the shop's was Plain grey t-shirt M ×1, Cap ×2")
        #expect(approved.mismatch(shop([Self.tee, three])) == "the shop's was Plain white t-shirt M ×1, Cap ×3")
        #expect(approved.mismatch(shop([cap, Self.tee])) == "the shop's was Cap ×2, Plain white t-shirt M ×1")
        #expect(approved.mismatch(shop([Self.tee, cap, cap])) == "the shop's was Plain white t-shirt M ×1, Cap ×2, Cap ×2")
        #expect(approved.mismatch(shop([])) == "the shop's was ")
        #expect(approved.mismatch(shop([Self.tee, cap], Self.usd(4000))) == "the shop's total was $40.00")
        #expect(approved.mismatch(shop([Self.tee, cap], Commitment.Total(minorUnits: 3800, currency: "EUR"))) == "the shop's total was €38.00")
        #expect(approved.mismatch(shop([Self.tee, cap], nil)) == "the shop's total was none")
        // The unit price (milestone 6): the same lines at another price, or with none.
        var dearer = cap
        dearer.unitMinor = 1100
        let priced = Commitment.order([Self.tee, dearer], total: Self.usd(3800))
        var cheaper = dearer
        cheaper.unitMinor = 1000
        #expect(priced.mismatch(priced) == nil)
        #expect(priced.mismatch(shop([Self.tee, cheaper])) == "the shop's price for Cap was $10.00")
        #expect(priced.mismatch(shop([Self.tee, cap])) == "the shop's price for Cap was none")
        #expect(approved.mismatch(shop([Self.tee, dearer])) == "the shop's price for Cap was $11.00")
        // An order approved without a total isn't the one held with a total: a fact on one side
        // only is a difference (milestone 9, A1; every order a run makes has its total).
        #expect(Commitment.order([Self.tee, cap]).mismatch(shop([Self.tee, cap], Self.usd(9900))) == "the site's Total was $99.00")
    }

    /// The same rule for a booking and a message: each part, changed alone, is caught, and a
    /// message's text is never quoted.
    @Test func aBookingOrAMessageHeldIsTheOneApprovedOnlyWhole() {
        #expect(Self.haircut.mismatch(Self.haircut) == nil)
        var held = Self.haircut
        held.when = DateInterval(start: Self.slot.start.addingTimeInterval(3600), duration: 30 * 60)
        #expect(Self.haircut.mismatch(held) == "the endpoint's time was 2026-12-10 10:00–10:30 UTC")
        held = Self.haircut; held.at = "Studio Quill"
        #expect(Self.haircut.mismatch(held) == "the endpoint's place was Studio Quill")
        held = Self.haircut; held.lines[0].what = "Colour"
        #expect(Self.haircut.mismatch(held) == "the endpoint's was Colour")
        held = Self.haircut; held.total = Self.usd(4500)
        #expect(Self.haircut.mismatch(held) == "the endpoint's total was $45.00")
        #expect(Self.haircut.mismatch(Self.note) == "the endpoint's was a message, not a booking")
        #expect(Self.note.mismatch(Self.note) == nil)
        var other = Self.note
        other.to = "Bryn"
        #expect(Self.note.mismatch(other) == "the endpoint's recipient was Bryn")
        other = Self.note; other.text = "Running twenty minutes late."
        #expect(Self.note.mismatch(other) == "the endpoint's text was another, of 28 characters")
        #expect(Self.note.mismatch(.order([Self.tee])) == "the endpoint's was an order, not a message")
        #expect(Commitment.order([Self.tee]).mismatch(Self.note) == "the shop's was a message, not an order")
    }

    /// Its JSON is its facts (milestone 9, A1, dialect 5): the kind while a kind path made it
    /// (until A5), the site and its action when named, the facts, and what the phone makes when
    /// there is something. Any other key is refused with its path, and a released value too.
    /// Dialect 4's, its kind and parts (milestone 7, B4), and milestone 6 breadth's, its kind's
    /// fields, read as the same facts.
    @Test func itsJSONIsItsFacts() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let order = Commitment.order([Self.tee], total: Self.usd(1800))
        let json = String(decoding: try encoder.encode(order), as: UTF8.self)
        #expect(json == #"{"facts":[{"group":1,"label":"Item","origin":"chosen","text":"Plain white t-shirt"},{"group":1,"label":"Detail","origin":"chosen","text":"M"},{"count":1,"group":1,"label":"Quantity","origin":"chosen"},{"label":"Total","money":{"currency":"USD","minorUnits":1800},"origin":"site"}],"kind":"order"}"#)
        #expect(try JSONDecoder().decode(Commitment.self, from: Data(json.utf8)) == order)
        let message = String(decoding: try encoder.encode(Self.note), as: UTF8.self)
        #expect(message == #"{"facts":[{"label":"To","origin":"chosen","party":"Ash"},{"label":"Text","origin":"entered","text":"Running ten minutes late."}],"kind":"message"}"#)
        let labelled = Commitment(kind: .form, parts: [Commitment.Part("answer", .text("Too small"), label: "Reason")])
        #expect(String(decoding: try encoder.encode(labelled), as: UTF8.self)
            == #"{"facts":[{"label":"Reason","origin":"entered","text":"Too small"}],"kind":"form"}"#)
        for commitment in [Self.haircut, Self.note, labelled] {
            #expect(try JSONDecoder().decode(Commitment.self, from: encoder.encode(commitment)) == commitment)
        }
        // Dialect 4's JSON, its kind and parts, as a card kept on the phone holds it.
        #expect(try JSONDecoder().decode(Commitment.self, from: Data(#"{"kind":"order","parts":[{"line":{"detail":"M","quantity":1,"what":"Plain white t-shirt"},"role":"line"},{"money":{"currency":"USD","minorUnits":1800},"role":"total"}]}"#.utf8)) == order)
        #expect(try JSONDecoder().decode(Commitment.self, from: Data(#"{"kind":"message","parts":[{"party":"Ash","role":"to"},{"role":"text","text":"Running ten minutes late."}]}"#.utf8)) == Self.note)

        // Facts alone, with labels no kind has: a site's record (A2).
        let bid = Commitment(site: "Quillmoor Auctions", action: "Place bid", facts: [
            Fact("Lot", .text("Walnut writing desk"), origin: .site),
            Fact("Maximum bid", .money(Money(minorUnits: 6000, currency: "GBP")), origin: .chosen),
            Fact("Bidding ends", .time(Date(timeIntervalSince1970: 1_797_613_200), zone: "Europe/London"), origin: .site),
        ], made: [Commitment.Made("A note for the seller", .note)])
        let bidJSON = String(decoding: try encoder.encode(bid), as: UTF8.self)
        #expect(bidJSON == #"{"action":"Place bid","facts":[{"label":"Lot","origin":"site","text":"Walnut writing desk"},{"label":"Maximum bid","money":{"currency":"GBP","minorUnits":6000},"origin":"chosen"},{"label":"Bidding ends","origin":"site","time":{"at":"2026-12-18T17:00:00Z","zone":"Europe\/London"}}],"made":[{"label":"A note for the seller","made":"note"}],"site":"Quillmoor Auctions"}"#)
        let read = try JSONDecoder().decode(Commitment.self, from: Data(bidJSON.utf8))
        #expect(read == bid && read.kind == .factsOnly && !read.isShowable, "no kind: the old sheet can't show it, so the phone declines it until C2")
        #expect(bid.description == "Lot: Walnut writing desk, Maximum bid: £60.00, Bidding ends: 2026-12-18 17:00 Europe/London")
        // A key it doesn't know, at any level, is refused with its path; and a released value.
        for (broken, path) in [
            (#"{"facts":[],"seller":"Ash"}"#, "seller"),
            (#"{"facts":[{"label":"Lot","origin":"site","text":"Desk","colour":"red"}]}"#, "facts[0].colour"),
            (#"{"facts":[],"made":[{"label":"Note","made":"note","words":"x"}]}"#, "made[0].words"),
        ] {
            #expect(throws: DecodingError.self, "\(path)") { try JSONDecoder().decode(Commitment.self, from: Data(broken.utf8)) }
            do {
                _ = try JSONDecoder().decode(Commitment.self, from: Data(broken.utf8))
            } catch let DecodingError.dataCorrupted(context) {
                #expect(Strict.path(context.codingPath) == path)
            }
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Commitment.self, from: Data(#"{"facts":[{"label":"Card","origin":"released","text":"x"}]}"#.utf8))
        }
        #expect(try JSONDecoder().decode(Commitment.self, from: Data(#"{"facts":[]}"#.utf8)) == Commitment(facts: []))
        // Milestone 6 breadth's JSON, as a card kept on the phone or a run's log holds it.
        #expect(try JSONDecoder().decode(Commitment.self, from: Data(#"{"kind":"order","lines":[{"detail":"M","quantity":1,"what":"Plain white t-shirt"}],"total":{"currency":"USD","minorUnits":1800}}"#.utf8)) == order)
        #expect(try JSONDecoder().decode(Commitment.self, from: Data(#"{"kind":"message","lines":[],"text":"Running ten minutes late.","to":"Ash"}"#.utf8)) == Self.note)
        let breadth = try JSONSerialization.data(withJSONObject: ["kind": "booking", "lines": [["what": "Haircut", "unitMinor": 4000]],
                                                                  "when": ["start": Self.slot.start.timeIntervalSinceReferenceDate, "duration": 1800],
                                                                  "at": "Studio Fennick", "total": ["currency": "USD", "minorUnits": 4000]])
        #expect(try JSONDecoder().decode(Commitment.self, from: breadth) == Self.haircut)
        // A part holds one typed value.
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Commitment.self, from: Data(#"{"kind":"order","parts":[{"role":"line"}]}"#.utf8)) }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Commitment.self, from: Data(#"{"kind":"message","parts":[{"role":"to","party":"Ash","text":"Ash"}]}"#.utf8))
        }
        // A kind this build holds no descriptor for decodes, and isn't showable, so the phone
        // never reviews it.
        let lease = try JSONDecoder().decode(Commitment.self, from: Data(#"{"kind":"lease","parts":[{"party":"Ash","role":"to"}]}"#.utf8))
        #expect(lease.kind == "lease" && !lease.isShowable && lease.count == nil)
    }

    /// Two commitments of facts alone (milestone 9, A1) differ by the first fact either holds
    /// that the other doesn't, named by its label; a typed text by its length, never its words.
    @Test func factsAloneDifferByTheirFirstFact() {
        let lot = Fact("Lot", .text("Walnut writing desk"), origin: .site)
        let bid = Fact("Maximum bid", .money(Money(minorUnits: 6000, currency: "GBP")), origin: .chosen)
        let note = Fact("Message to the seller", .text("Please hold it for me."), origin: .entered)
        let mine = Commitment(site: "Quillmoor Auctions", facts: [lot, bid, note])
        #expect(mine.mismatch(mine) == nil)
        var raised = bid
        raised.value = .money(Money(minorUnits: 9000, currency: "GBP"))
        #expect(mine.mismatch(Commitment(facts: [lot, raised, note])) == "the site's Maximum bid was £90.00")
        var other = note
        other.value = .text("Hold it.")
        #expect(mine.mismatch(Commitment(facts: [lot, bid, other])) == "the site's Message to the seller was another, of 8 characters")
        #expect(mine.mismatch(Commitment(facts: [lot, bid])) == "the site's record has no Message to the seller")
        #expect(mine.mismatch(Commitment(facts: [bid, lot, note])) == "the site's facts were in another order")
        // Where a fact came from isn't what it says: the same label, group and value is the same.
        var chosen = lot
        chosen.origin = .chosen
        #expect(mine.mismatch(Commitment(site: "Quillmoor Auctions", facts: [chosen, bid, note])) == nil)
        var grouped = lot
        grouped.group = 2
        #expect(mine.mismatch(Commitment(facts: [grouped, bid, note])) == "the site's Lot was Walnut writing desk")
    }

    /// Every approved fact is held against the endpoint's, on a kind's path too (milestone 9, A1:
    /// the planner's review of the audit): a fact on one side only is a difference, such as a
    /// total the endpoint holds where none was approved.
    @Test func aFactOnOneSideOnlyIsADifference() {
        let line = Commitment.Line(what: "Plain white t-shirt", detail: "M", quantity: 1, unitMinor: 1800)
        let approved = Commitment.order([line])
        let held = Commitment.order([line], total: .init(minorUnits: 1800, currency: "USD"))
        #expect(approved.mismatch(approved) == nil)
        // Before, the lines matched and no total was approved, so nothing differed. A unit price
        // is money only beside a total's currency, so the first fact to differ is the price.
        #expect(approved.mismatch(held) == "the site's Price each was $18.00")
        #expect(held.mismatch(approved) == "the shop's total was none")
    }
}
