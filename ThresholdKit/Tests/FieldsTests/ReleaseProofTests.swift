import CryptoKit
import Fields
import Foundation
import Testing

/// What the phone's release key signs (work item 6; the profile and the split since milestone
/// 5, item 2; the order since 2026-12-08; its unit prices since milestone 6; any commitment
/// since milestone 6 breadth, `threshold-release/5`): the bytes, and the check.
struct ReleaseProofTests {
    static let request = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
    static let profile = UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!
    static let nonce = Data([0xA1, 0xB2, 0xC3])
    static let approvedAt = Date(timeIntervalSince1970: 1_800_000_000.123)
    static let order = Commitment.order([Commitment.Line(what: "Tee", detail: "M", quantity: 2, unitMinor: 1800)],
                                        total: Commitment.Total(minorUnits: 3600, currency: "USD"))
    /// 2026-12-10, 09:00 to 09:30 UTC.
    static let booking = Commitment(kind: .booking, lines: [Commitment.Line(what: "Haircut", unitMinor: 4000)],
                                    when: DateInterval(start: Date(timeIntervalSince1970: 1_796_893_200), duration: 30 * 60),
                                    at: "Studio Fennick", total: Commitment.Total(minorUnits: 4000, currency: "USD"))
    static let message = Commitment(kind: .message, to: "Ash", text: "Running late.")

    @Test func theMessageIsTheAskAndTheTimeAndNoValue() {
        let message = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "http://a.test",
                                           fields: [.name, .ccCSC], fromDefault: [.ccCSC], commitment: Self.order, approvedAt: Self.approvedAt)
        var expected = Data("threshold-release/5".utf8) + [0]
        expected += [0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]
        expected += [0x5E, 0xED, 0x00, 0x00, 0x00, 0x00, 0x40, 0x00, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02]
        expected += [0, 0, 0, 3, 0xA1, 0xB2, 0xC3]
        expected += [0, 0, 0, 13] + Data("http://a.test".utf8)
        // The fields, sorted: "cc-csc" before "name".
        expected += [0, 0, 0, 2]
        expected += [0, 0, 0, 6] + Data("cc-csc".utf8)
        expected += [0, 0, 0, 4] + Data("name".utf8)
        // The fields from the default.
        expected += [0, 0, 0, 1]
        expected += [0, 0, 0, 6] + Data("cc-csc".utf8)
        // The commitment: its kind, one line ("Tee", "M", 2, at 1800 each), no time, place,
        // recipient or text, then a total of 3600 USD.
        expected += [0, 0, 0, 5] + Data("order".utf8)
        expected += [0, 0, 0, 1]
        expected += [0, 0, 0, 3] + Data("Tee".utf8)
        expected += [1, 0, 0, 0, 1] + Data("M".utf8)
        expected += [1, 0, 0, 0, 0, 0, 0, 0, 2]
        expected += [1, 0, 0, 0, 0, 0, 0, 0x07, 0x08]
        expected += [0, 0, 0, 0]
        expected += [1, 0, 0, 0, 0, 0, 0, 0x0E, 0x10]
        expected += [0, 0, 0, 3] + Data("USD".utf8)
        // 1_800_000_000_123 ms = 0x0000_01A3_185C_507B.
        expected += [0x00, 0x00, 0x01, 0xA3, 0x18, 0x5C, 0x50, 0x7B]
        #expect(message == expected)
        #expect(ReleaseProof.milliseconds(Self.approvedAt) == 1_800_000_000_123)
    }

    @Test func theFieldsOrderDoesntMatter() {
        let one = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name, .email],
                                       fromDefault: [.email, .tel], commitment: Self.order, approvedAt: Self.approvedAt)
        let two = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.email, .name],
                                       fromDefault: [.tel, .email], commitment: Self.order, approvedAt: Self.approvedAt)
        #expect(one == two)
    }

    /// The two lists keep apart: a field moved from the fields to the default's changes it.
    @Test func theListsKeepApart() {
        let one = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name, .email],
                                       fromDefault: [], commitment: Self.order, approvedAt: Self.approvedAt)
        let two = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name],
                                       fromDefault: [.email], commitment: Self.order, approvedAt: Self.approvedAt)
        #expect(one != two)
    }

    /// Lengths keep the parts apart: moving a byte from the endpoint to the nonce changes it.
    @Test func lengthsKeepThePartsApart() {
        let one = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Data("ab".utf8), endpoint: "c", fields: [],
                                       fromDefault: [], commitment: Self.order, approvedAt: Self.approvedAt)
        let two = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Data("a".utf8), endpoint: "bc", fields: [],
                                       fromDefault: [], commitment: Self.order, approvedAt: Self.approvedAt)
        #expect(one != two)
    }

    @Test func aTimeCutToMillisecondsSignsTheSame() {
        let raw = Date(timeIntervalSince1970: 1_800_000_000.123_456)
        let cut = ReleaseProof.truncated(raw)
        #expect(ReleaseProof.milliseconds(cut) == 1_800_000_000_123)
        // A JSON round trip of the cut time keeps its milliseconds.
        let decoded = try? JSONDecoder().decode(Date.self, from: JSONEncoder().encode(cut))
        #expect(decoded.map(ReleaseProof.milliseconds) == 1_800_000_000_123)
    }

    /// The sheet shows each value whole, except the card number's last four digits only.
    @Test func theSheetMasksTheCardNumber() {
        #expect(ProfileValue.text("4111 1111 1111 1234").shown(as: .ccNumber) == "•••• 1234")
        #expect(ProfileValue.text("4111111111111234").shown(as: .ccNumber) == "•••• 1234")
        #expect(ProfileValue.text("Ottoline").shown(as: .name) == "Ottoline")
        #expect(ProfileValue.month(year: 2031, month: 4).shown(as: .ccExp) == "04/2031")
        #expect(ProfileValue.country(code: "US", name: "United States").shown(as: .country) == "United States (US)")
        #expect(ProfileValue.country(code: "US", name: "United States").shown(as: .countryName) == "United States")
        #expect(ProfileValue.integer(7).shown(as: .ccCSC) == "7")
        let card = SyntheticProfile.values[.ccNumber].map { $0.shown(as: .ccNumber) } ?? ""
        #expect(card.hasPrefix("•••• ") && card.count == 9)
    }

    @Test func verifyTakesOnlyTheKeysSignatureOverThisAsk() throws {
        let key = P256.Signing.PrivateKey()
        let pub = key.publicKey.x963Representation
        let message = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name, .email],
                                           fromDefault: [.email], commitment: Self.order, approvedAt: Self.approvedAt)
        let signature = try key.signature(for: message).derRepresentation
        func verify(_ signature: Data, key: Data = pub, profile: UUID = Self.profile, nonce: Data = Self.nonce, endpoint: String = "e",
                    fields: [AutofillField] = [.name, .email], fromDefault: [AutofillField] = [.email], commitment: Commitment = Self.order,
                    at time: Date = Self.approvedAt) -> Bool {
            ReleaseProof.verify(signature: signature, releaseKey: key, request: Self.request, profile: profile, nonce: nonce, endpoint: endpoint,
                                fields: fields, fromDefault: fromDefault, commitment: commitment, approvedAt: time)
        }
        #expect(verify(signature))
        #expect(!verify(signature, profile: SyntheticProfile.id), "another profile")
        #expect(!verify(signature, fromDefault: []), "another split")
        var more = Self.order
        more.lines[0].quantity = 3
        #expect(!verify(signature, commitment: more), "another order")
        #expect(!verify(signature, commitment: Self.booking), "another kind")
        #expect(!verify(signature, key: P256.Signing.PrivateKey().publicKey.x963Representation))
        #expect(!verify(signature, nonce: Data([0xA1, 0xB2, 0xC4])))
        #expect(!verify(signature, endpoint: "f"))
        #expect(!verify(signature, fields: [.name, .email, .tel]))
        #expect(!verify(signature, at: Self.approvedAt.addingTimeInterval(0.001)))
        #expect(!verify(Data()))
        #expect(!verify(signature, key: Data([4, 1, 2])))
    }

    /// Each part of the order is signed: a line's name, size, quantity and unit price, the
    /// lines' order, and the total's presence, amount and currency. A test per part, each
    /// changing that part alone.
    @Test func everyPartOfTheOrderIsSigned() {
        let two = Commitment.order([Commitment.Line(what: "Tee", detail: "M", quantity: 1, unitMinor: 1800),
                                    Commitment.Line(what: "Cap", quantity: 1, unitMinor: 1200)],
                                   total: Commitment.Total(minorUnits: 3000, currency: "USD"))
        let base = Self.signed(two)
        var changed: [(String, Commitment)] = []
        var order = two; order.lines[0].what = "Top"; changed.append(("a name", order))
        order = two; order.lines[0].detail = "L"; changed.append(("a size", order))
        order = two; order.lines[0].detail = nil; changed.append(("no size", order))
        order = two; order.lines[1].detail = ""; changed.append(("an empty size, apart from none", order))
        order = two; order.lines[0].quantity = 2; changed.append(("a quantity", order))
        order = two; order.lines[0].quantity = nil; changed.append(("no quantity", order))
        order = two; order.lines[0].unitMinor = 1801; changed.append(("a unit price", order))
        order = two; order.lines[0].unitMinor = nil; changed.append(("no unit price", order))
        order = two; order.lines[0].unitMinor = 0; changed.append(("a unit price of nothing", order))
        order = two; order.lines.reverse(); changed.append(("the lines' order", order))
        order = two; order.lines.removeLast(); changed.append(("a line fewer", order))
        order = two; order.total = nil; changed.append(("no total", order))
        order = two; order.total?.minorUnits = 3001; changed.append(("the total's amount", order))
        order = two; order.total?.currency = "EUR"; changed.append(("the total's currency", order))
        order = two; order.kind = .booking; changed.append(("the kind", order))
        for (what, order) in changed {
            #expect(Self.signed(order) != base, "\(what) changes the bytes")
        }
        // Lengths keep a line's parts apart: a byte moved from the name to the size changes it.
        let one = Commitment.order([Commitment.Line(what: "Tee", detail: "M", quantity: 1)])
        let shifted = Commitment.order([Commitment.Line(what: "Te", detail: "eM", quantity: 1)])
        #expect(Self.signed(one) != Self.signed(shifted))
    }

    /// A booking's and a message's parts are signed too (milestone 6 breadth): its time, place,
    /// recipient and text, each changed or dropped alone. Dropping the time, the recipient or
    /// the text from the signed bytes is a mutation these catch.
    @Test func everyPartOfABookingAndAMessageIsSigned() {
        var changed: [(String, Commitment, Commitment)] = []
        var booking = Self.booking
        booking.when = DateInterval(start: Self.booking.when!.start.addingTimeInterval(60), duration: 30 * 60); changed.append(("a start", Self.booking, booking))
        booking = Self.booking; booking.when = DateInterval(start: Self.booking.when!.start, duration: 31 * 60); changed.append(("an end", Self.booking, booking))
        booking = Self.booking; booking.when = nil; changed.append(("no time", Self.booking, booking))
        booking = Self.booking; booking.at = "Studio Quill"; changed.append(("a place", Self.booking, booking))
        booking = Self.booking; booking.at = nil; changed.append(("no place", Self.booking, booking))
        booking = Self.booking; booking.lines[0].what = "Colour"; changed.append(("a service", Self.booking, booking))
        var message = Self.message
        message.to = "Bryn"; changed.append(("a recipient", Self.message, message))
        message = Self.message; message.to = nil; changed.append(("no recipient", Self.message, message))
        message = Self.message; message.text = "Running later."; changed.append(("a text", Self.message, message))
        message = Self.message; message.text = nil; changed.append(("no text", Self.message, message))
        message = Self.message; message.text = ""; changed.append(("an empty text, apart from none", Self.message, message))
        message = Self.message; message.kind = .booking; changed.append(("the kind", Self.message, message))
        for (what, base, commitment) in changed {
            #expect(Self.signed(commitment) != Self.signed(base), "\(what) changes the bytes")
        }
        // Lengths keep the parts apart: a byte moved from the recipient to the text changes it.
        let one = Commitment(kind: .message, to: "Ash", text: "Hi")
        let shifted = Commitment(kind: .message, to: "As", text: "hHi")
        #expect(Self.signed(one) != Self.signed(shifted))
    }

    /// A booking's bytes: the time as two big-endian millisecond counts after its flag, then the
    /// place; a message's: no lines, then its recipient and text.
    @Test func aBookingsAndAMessagesBytes() {
        func tail(_ commitment: Commitment) -> Data {
            // From the commitment's kind to the end of its total: the message without its head
            // (up to the fields from the default) and its approval time.
            let head = Self.signed(Commitment.order([])).count - (4 + 5 + 4 + 4 + 1 + 8)
            let whole = Self.signed(commitment)
            return whole[head..<(whole.count - 8)]
        }
        var booking = Data([0, 0, 0, 7]) + Data("booking".utf8) + [0, 0, 0, 1]
        booking += [0, 0, 0, 7] + Data("Haircut".utf8) + [0, 0] + [1, 0, 0, 0, 0, 0, 0, 0x0F, 0xA0]
        // 1_796_893_200_000 ms = 0x0000_01A2_5F2E_4E80; 30 minutes later, + 1_800_000 = 0x0000_01A2_5F49_C5C0.
        booking += [1, 0x00, 0x00, 0x01, 0xA2, 0x5F, 0x2E, 0x4E, 0x80, 0x00, 0x00, 0x01, 0xA2, 0x5F, 0x49, 0xC5, 0xC0]
        booking += [1, 0, 0, 0, 14] + Data("Studio Fennick".utf8) + [0, 0]
        booking += [1, 0, 0, 0, 0, 0, 0, 0x0F, 0xA0] + [0, 0, 0, 3] + Data("USD".utf8)
        #expect(tail(Self.booking) == booking)
        var message = Data([0, 0, 0, 7]) + Data("message".utf8) + [0, 0, 0, 0] + [0, 0]
        message += [1, 0, 0, 0, 3] + Data("Ash".utf8) + [1, 0, 0, 0, 13] + Data("Running late.".utf8) + [0]
        #expect(tail(Self.message) == message)
    }

    /// `ReleaseProof.message` over `commitment`, the rest fixed.
    static func signed(_ commitment: Commitment) -> Data {
        ReleaseProof.message(request: request, profile: profile, nonce: nonce, endpoint: "e", fields: [.name], fromDefault: [],
                             commitment: commitment, approvedAt: approvedAt)
    }

    /// An old phone signs `/4`, which named an order and no other commitment: the Mac's check,
    /// at `/5`, refuses it, though its order is the same.
    @Test func aSignatureOverTheOldMessageDoesntVerify() throws {
        let key = P256.Signing.PrivateKey()
        // `/4`'s bytes for the same ask: its own context, and the order as it was, each line's
        // name and size length-prefixed, its quantity a bare `Int64`, then its unit price, then
        // the total; no kind, time, place, recipient or text.
        let current = Self.signed(Self.order)
        let head = Data("threshold-release/5".utf8).count
        let commitmentAt = current.count - 8 - (4 + 5 + 4 + 4 + 3 + 5 + 1 + 9 + 9 + 4 + 9 + 4 + 3)
        var old = Data("threshold-release/4".utf8) + current[head..<commitmentAt]
        old += [0, 0, 0, 1] + [0, 0, 0, 3] + Data("Tee".utf8) + [0, 0, 0, 1] + Data("M".utf8) + [0, 0, 0, 0, 0, 0, 0, 2]
        old += [1, 0, 0, 0, 0, 0, 0, 0x07, 0x08] + [1, 0, 0, 0, 0, 0, 0, 0x0E, 0x10] + [0, 0, 0, 3] + Data("USD".utf8)
        old += current[(current.count - 8)...]
        #expect(current[commitmentAt..<(commitmentAt + 9)] == Data([0, 0, 0, 5]) + Data("order".utf8), "the cut is the commitment's start")
        let signature = try key.signature(for: old).derRepresentation
        #expect(!ReleaseProof.verify(signature: signature, releaseKey: key.publicKey.x963Representation, request: Self.request, profile: Self.profile,
                                     nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [], commitment: Self.order, approvedAt: Self.approvedAt))
        #expect(ReleaseProof.verify(signature: try key.signature(for: current).derRepresentation, releaseKey: key.publicKey.x963Representation,
                                    request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [],
                                    commitment: Self.order, approvedAt: Self.approvedAt), "the control: the same key over /5 verifies")
    }
}
