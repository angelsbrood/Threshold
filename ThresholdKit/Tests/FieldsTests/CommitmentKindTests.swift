import Fields
import Foundation
import Testing

extension Commitment {
    /// Whether its kind's descriptor admits it (`CommitmentKind.admits(_:)`): a kind's shape,
    /// which A5 deletes with the kinds. Whether the phone can show it is `isShowable`, from its
    /// facts (milestone 9).
    var admitted: Bool { kind.descriptor?.admits(self) ?? false }
}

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

    /// The sign-in (milestone 8, C3): registered as a step released like a commitment, never one
    /// of the task kinds; it names its site and fills only the sign-in's fields.
    @Test("The sign-in is registered apart from the task kinds, and shows only with its site")
    func signIn() throws {
        #expect(CommitmentKinds.access.map(\.kind) == [.signIn] && !CommitmentKinds.builtIn.map(\.kind).contains(.signIn))
        #expect(CommitmentKinds.descriptor(.signIn) == CommitmentKinds.signIn)
        #expect(try JSONDecoder().decode(CommitmentKind.self, from: JSONEncoder().encode(CommitmentKinds.signIn)) == CommitmentKinds.signIn)
        #expect(CommitmentKinds.signIn.fills == AutofillField.signIn && AutofillField.signIn == [.username, .currentPassword, .oneTimeCode])
        #expect(AutofillField.signIn.isDisjoint(with: AutofillField.fulfilment), "no task's fill set holds a sign-in's field")
        let site = Commitment.Part(Commitment.Role.at, .party("Ferrowyn Clinic"))
        #expect(Commitment(kind: .signIn, parts: [site]).admitted)
        #expect(Commitment(kind: .signIn, parts: [site, Commitment.Part(Commitment.Role.subject, .text("a reason, a doctor and a time"))]).admitted)
        #expect(!Commitment(kind: .signIn, parts: []).admitted, "a sign-in that names no site isn't shown")
    }

    @Test("The first kinds are registered, and their descriptors survive JSON whole")
    func builtInRoundTrip() throws {
        #expect(CommitmentKinds.builtIn.map(\.kind) == [.order, .booking, .message, .form, .change, .answer])
        for kind in CommitmentKinds.builtIn {
            #expect(CommitmentKinds.descriptor(kind.kind) == kind)
            #expect(try JSONDecoder().decode(CommitmentKind.self, from: JSONEncoder().encode(kind)) == kind)
        }
        #expect(CommitmentKinds.descriptor("no-such-kind") == nil)
        #expect(CommitmentKinds.order.fills == AutofillField.fulfilment)
        #expect(CommitmentKinds.message.fills.isEmpty)
        #expect(CommitmentKinds.booking.fills == AutofillField.contact && CommitmentKinds.change.fills == AutofillField.contact)
        #expect(CommitmentKinds.form.fills == AutofillField.contact.union(AutofillField.address))
        #expect(AutofillField.fulfilment == AutofillField.contact.union(AutofillField.address).union(AutofillField.card))
    }

    @Test("A form and a change: what they admit, count and say, and a report quotes no answer")
    func formAndChange() {
        let form = Commitment(kind: .form, parts: [
            .init(Commitment.Role.subject, .text("Ask for a payment break")),
            .init(Commitment.Role.to, .party("Brook Energy")),
            .init(Commitment.Role.answer, .text("Change in income"), label: "What's changed?"),
            .init(Commitment.Role.answer, .text("3"), label: "For how many months?"),
        ])
        #expect(form.admitted && form.count == 1)
        #expect(form.description == "Ask for a payment break, to Brook Energy, 17 characters", "the answers are counted, never quoted")
        var other = form
        other.parts[3].value = .text("6")
        #expect(form.mismatch(other) == "the endpoint's answers was another, of 17 characters")
        other = form
        other.parts[0].value = .text("Report a meter fault")
        #expect(form.mismatch(other) == "the endpoint's form was Report a meter fault")
        var broken = form; broken.parts.removeFirst()
        #expect(!broken.admitted, "a form names itself")
        broken = form; broken.parts[2].label = nil
        #expect(!broken.admitted, "an answer carries its question")
        #expect(Commitment(kind: .form, parts: [.init(Commitment.Role.subject, .text("Join the list"))]).admitted, "a form with no questions")

        let start = Date(timeIntervalSince1970: 1_796_997_600)
        let change = Commitment(kind: .change, parts: [
            .init(Commitment.Role.subject, .text("Saturday 08:00 to Fennwick")),
            .init(Commitment.Role.reference, .reference("FR-4821")),
            .init(Commitment.Role.action, .text("Move it")),
            .init(Commitment.Role.when, .time(DateInterval(start: start, duration: 3000))),
        ])
        #expect(change.admitted && change.count == 1)
        #expect(change.description == "Saturday 08:00 to Fennwick, reference FR-4821, Move it, to 2026-12-11 14:00–14:50 UTC")
        other = change
        other.parts[1].value = .reference("FR-7310")
        #expect(change.mismatch(other) == "the endpoint's reference was FR-7310")
        broken = change; broken.parts.remove(at: 1)
        #expect(!broken.admitted, "a change names its reference")
        broken = change; broken.parts[1].value = .text("FR-4821")
        #expect(!broken.admitted, "a reference is typed as one")
        #expect(Commitment(kind: .change, parts: Array(change.parts.prefix(3))).admitted, "a cancellation has no new time")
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
        #expect(!petition.admitted && petition.count == nil, "unregistered")
        try CommitmentKinds.register(json: Data(Self.petitionJSON.utf8))
        #expect(petition.admitted)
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
        #expect(!broken.admitted, "a required part missing")
        broken = petition; broken.parts.swapAt(0, 1)
        #expect(!broken.admitted, "out of the slots' order")
        broken = petition; broken.parts[2].label = nil
        #expect(!broken.admitted, "a labelled slot's part without its label")
        broken = petition; broken.parts[0].label = "Reason"
        #expect(!broken.admitted, "a label on an unlabelled slot's part")
        // Kept as facts (milestone 9, A1), a part in an unlabelled slot is labelled by the slot,
        // as the sheet shows it: its own label there is no other.
        broken = petition; broken.parts[0].label = "Cause"
        #expect(broken.admitted && broken.parts[0].label == nil, "the slot's own label")
        broken = petition; broken.parts[0].value = .party("A crossing on Elm Row")
        #expect(!broken.admitted, "the slot's type, not another")
        broken = petition; broken.parts[0].value = .text("  ")
        #expect(!broken.admitted, "blank words in a named slot")
        broken = petition; broken.parts.insert(.init("signers", .count(3)), at: 2)
        #expect(!broken.admitted, "a second part in a slot that doesn't repeat")
        broken = petition; broken.parts.append(.init("total", .money(.init(minorUnits: 100, currency: "USD"))))
        #expect(!broken.admitted, "a part no slot holds")
        broken = petition; broken.parts.append(.init("answer", .text("Twice a day"), label: "How often"))
        #expect(broken.admitted, "a repeating slot takes more")
    }

    @Test("An answer commits to nothing: the phone shows no commitment of its kind, and its result is typed rows")
    func answer() throws {
        #expect(!CommitmentKinds.answer.commits && CommitmentKinds.builtIn.filter { $0.kind != .answer }.allSatisfy(\.commits))
        #expect(!Commitment(kind: .answer, parts: []).admitted, "no commitment of an answer is shown, even an empty one")
        #expect(!Commitment(kind: .answer, parts: [.init(Commitment.Role.text, .text("x"))]).admitted)
        #expect(Commitment(kind: .answer, parts: []).count == nil)
        let answer = Answer(kind: .answer, host: "brook-help.threshold.test", subject: "Direct debit",
                            rows: [TypedRow(label: "Payment day", value: "The 1st of each month")])
        #expect(try JSONDecoder().decode(Answer.self, from: JSONEncoder().encode(answer)) == answer)
        #expect(answer.description == "Direct debit, 1 row from brook-help.threshold.test", "a report names no row's value")
    }

    @Test("The first kinds' accessors read and write their parts, in their slots' order")
    func accessors() {
        var booking = Commitment(kind: .booking, lines: [.init(what: "Haircut")])
        booking.total = .init(minorUnits: 4000, currency: "USD")
        booking.at = "Studio Fennick"
        booking.when = DateInterval(start: Date(timeIntervalSince1970: 1_796_893_200), duration: 1800)
        #expect(booking.parts.map(\.role) == ["line", "when", "at", "total"])
        #expect(booking.admitted)
        booking.at = nil
        #expect(booking.parts.map(\.role) == ["line", "when", "total"])
        booking.lines = [.init(what: "Colour"), .init(what: "Cut")]
        #expect(booking.parts.map(\.role) == ["line", "line", "when", "total"] && booking.lines.map(\.what) == ["Colour", "Cut"])
        var message = Commitment(kind: .message, text: "Hi")
        message.to = "Ash"
        #expect(message.parts.map(\.role) == ["to", "text"] && message.admitted)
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
