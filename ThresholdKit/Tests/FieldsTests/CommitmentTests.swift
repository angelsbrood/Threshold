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
        // An order approved without a total is matched on its lines alone.
        #expect(Commitment.order([Self.tee, cap]).mismatch(shop([Self.tee, cap], Self.usd(9900))) == nil)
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

    /// Its JSON is its kind and its parts, each a role, a label when it has one, and one typed
    /// value (milestone 7, B4); milestone 6 breadth's, the first kinds' fields, reads as the
    /// same parts.
    @Test func itsJSONHasItsKindAndPartsAndNoMore() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let order = Commitment.order([Self.tee], total: Self.usd(1800))
        let json = String(decoding: try encoder.encode(order), as: UTF8.self)
        #expect(json == #"{"kind":"order","parts":[{"line":{"detail":"M","quantity":1,"what":"Plain white t-shirt"},"role":"line"},{"money":{"currency":"USD","minorUnits":1800},"role":"total"}]}"#)
        #expect(try JSONDecoder().decode(Commitment.self, from: Data(json.utf8)) == order)
        let message = String(decoding: try encoder.encode(Self.note), as: UTF8.self)
        #expect(message == #"{"kind":"message","parts":[{"party":"Ash","role":"to"},{"role":"text","text":"Running ten minutes late."}]}"#)
        let labelled = Commitment(kind: .form, parts: [Commitment.Part("answer", .text("Too small"), label: "Reason")])
        #expect(String(decoding: try encoder.encode(labelled), as: UTF8.self)
            == #"{"kind":"form","parts":[{"label":"Reason","role":"answer","text":"Too small"}]}"#)
        for commitment in [Self.haircut, Self.note, labelled] {
            #expect(try JSONDecoder().decode(Commitment.self, from: encoder.encode(commitment)) == commitment)
        }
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
}
