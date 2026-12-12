import Fields
import Foundation
import Testing

/// Commitment kinds as data (milestone 7, B4): the registry, a descriptor read from JSON, what
/// a descriptor admits, counts and says, and the templates the phone builds its keys from.
@Suite("Commitment kinds as data")
struct CommitmentKindTests {
    /// A kind no build ships: a petition signed, with a reference and a count of signers.
    static let petitionJSON = #"""
    [{"kind": "petition-\#(UUID().uuidString)",
      "slots": [
        {"role": "cause", "type": 1, "required": true, "repeats": false, "named": true, "labelled": false, "quantity": "any",
         "report": {"style": "value", "noun": "cause", "prefix": ""},
         "shown": {"row": "value", "label": "Cause", "id": "release.petition.cause", "phrase": "value", "template": "for {value}"}},
        {"role": "signers", "type": 4, "required": false, "repeats": false, "named": false, "labelled": false, "quantity": "any",
         "report": {"style": "value", "noun": "signers", "prefix": "signers "},
         "shown": {"row": "value", "label": "Signers", "id": "release.petition.signers", "phrase": "none"}},
        {"role": "answer", "type": 1, "required": false, "repeats": true, "named": true, "labelled": true, "quantity": "any",
         "report": {"style": "characters", "noun": "answer", "prefix": ""},
         "shown": {"row": "value", "id": "release.petition.answer", "phrase": "none"}}
      ],
      "count": {"way": "presence", "role": "cause"},
      "fills": ["name", "email"],
      "words": {"article": "a petition", "holder": "the endpoint's", "holds": "petition", "approved": "the one approved"},
      "sheet": {"title": "Sign at {host}?", "header": "Petition", "held": "{host} holds this for {countdown}.",
                "nothingSent": "Nothing was sent to {host}.", "notSent": "Not sent. {host} got nothing.", "expired": "This request expired.",
                "completed": "Signed {summary}, as {label}.", "block": "The petition: {summary}."}}]
    """#

    @Test("The first kinds are registered, and their descriptors survive JSON whole")
    func builtInRoundTrip() throws {
        #expect(CommitmentKinds.builtIn.map(\.kind) == [.order, .booking, .message])
        for kind in CommitmentKinds.builtIn {
            #expect(CommitmentKinds.descriptor(kind.kind) == kind)
            #expect(try JSONDecoder().decode(CommitmentKind.self, from: JSONEncoder().encode(kind)) == kind)
        }
        #expect(CommitmentKinds.descriptor("no-such-kind") == nil)
        #expect(CommitmentKinds.order.fills == AutofillField.fulfilment)
        #expect(CommitmentKinds.message.fills.isEmpty)
    }

    @Test("A kind read from JSON is showable, counted and described as its descriptor says; before it registers, it's none of these")
    func aKindAsData() throws {
        let decoded = try JSONDecoder().decode([CommitmentKind].self, from: Data(Self.petitionJSON.utf8))
        let kind = try #require(decoded.first).kind
        let petition = Commitment(kind: kind, parts: [
            .init("cause", .text("A crossing on Elm Row")),
            .init("signers", .count(1)),
            .init("answer", .text("I walk there daily"), label: "Why it matters to you"),
        ])
        #expect(!petition.isShowable && petition.count == nil, "unregistered")
        try CommitmentKinds.register(json: Data(Self.petitionJSON.utf8))
        #expect(petition.isShowable)
        #expect(petition.count == 1)
        #expect(petition.description == "A crossing on Elm Row, signers 1, 18 characters")
        #expect(kind.article == "a petition")
        var other = petition
        other.parts[1].value = .count(2)
        #expect(petition.mismatch(other) == "the endpoint's signers was 2")
        other = petition
        other.parts[2].value = .text("I don't")
        #expect(petition.mismatch(other) == "the endpoint's answer was another, of 7 characters", "the person's words aren't quoted")
        // Each rule refuses alone.
        var broken = petition; broken.parts.removeFirst()
        #expect(!broken.isShowable, "a required part missing")
        broken = petition; broken.parts.swapAt(0, 1)
        #expect(!broken.isShowable, "out of the slots' order")
        broken = petition; broken.parts[2].label = nil
        #expect(!broken.isShowable, "a labelled slot's part without its label")
        broken = petition; broken.parts[0].label = "Cause"
        #expect(!broken.isShowable, "a label on an unlabelled slot's part")
        broken = petition; broken.parts[0].value = .party("A crossing on Elm Row")
        #expect(!broken.isShowable, "the slot's type, not another")
        broken = petition; broken.parts[0].value = .text("  ")
        #expect(!broken.isShowable, "blank words in a named slot")
        broken = petition; broken.parts.insert(.init("signers", .count(3)), at: 2)
        #expect(!broken.isShowable, "a second part in a slot that doesn't repeat")
        broken = petition; broken.parts.append(.init("total", .money(.init(minorUnits: 100, currency: "USD"))))
        #expect(!broken.isShowable, "a part no slot holds")
        broken = petition; broken.parts.append(.init("answer", .text("Twice a day"), label: "How often"))
        #expect(broken.isShowable, "a repeating slot takes more")
    }

    @Test("The first kinds' accessors read and write their parts, in their slots' order")
    func accessors() {
        var booking = Commitment(kind: .booking, lines: [.init(what: "Haircut")])
        booking.total = .init(minorUnits: 4000, currency: "USD")
        booking.at = "Studio Fennick"
        booking.when = DateInterval(start: Date(timeIntervalSince1970: 1_796_893_200), duration: 1800)
        #expect(booking.parts.map(\.role) == ["line", "when", "at", "total"])
        #expect(booking.isShowable)
        booking.at = nil
        #expect(booking.parts.map(\.role) == ["line", "when", "total"])
        booking.lines = [.init(what: "Colour"), .init(what: "Cut")]
        #expect(booking.parts.map(\.role) == ["line", "line", "when", "total"] && booking.lines.map(\.what) == ["Colour", "Cut"])
        var message = Commitment(kind: .message, text: "Hi")
        message.to = "Ash"
        #expect(message.parts.map(\.role) == ["to", "text"] && message.isShowable)
    }

    @Test("A template's pieces: its words, each slot, and a slot's fallback")
    func templates() {
        #expect(Template.pieces("Book at {host}?") == [.words("Book at "), .slot("host", fallback: nil), .words("?")])
        #expect(Template.pieces("{host} holds this time for {countdown}.")
            == [.slot("host", fallback: nil), .words(" holds this time for "), .slot("countdown", fallback: nil), .words(".")])
        #expect(Template.pieces("Send this message to {to|host}?") == [.words("Send this message to "), .slot("to", fallback: "host"), .words("?")])
        #expect(Template.pieces("Order") == [.words("Order")])
        #expect(Template.filled("Send this message to {to|host}?", ["host": "talk.threshold.test"]) == "Send this message to talk.threshold.test?")
        #expect(Template.filled("Send this message to {to|host}?", ["to": "Ash", "host": "h"]) == "Send this message to Ash?")
        #expect(Template.filled("The message: “{text}”, to {to}.", ["to": "Ash"]) == "The message: “”, to Ash.")
    }
}
