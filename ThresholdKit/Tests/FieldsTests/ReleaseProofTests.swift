import CryptoKit
import Fields
import Foundation
import Testing

/// What the phone's release key signs (work item 6; the profile and the split since milestone
/// 5, item 2; the order since 2026-12-08; its unit prices since milestone 6; any commitment
/// since milestone 6 breadth; as typed parts since milestone 7, B4, `threshold-release/6`): the
/// bytes, and the check.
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
        var expected = Data("threshold-release/6".utf8) + [0]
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
        // The commitment: its kind and two parts. A line, with no label, type 7: "Tee", "M", 2,
        // at 1800 each. A total, with no label, type 3: 3600 USD.
        expected += [0, 0, 0, 5] + Data("order".utf8)
        expected += [0, 0, 0, 2]
        expected += [0, 0, 0, 4] + Data("line".utf8) + [0, 7]
        expected += [0, 0, 0, 3] + Data("Tee".utf8)
        expected += [1, 0, 0, 0, 1] + Data("M".utf8)
        expected += [1, 0, 0, 0, 0, 0, 0, 0, 2]
        expected += [1, 0, 0, 0, 0, 0, 0, 0x07, 0x08]
        expected += [0, 0, 0, 5] + Data("total".utf8) + [0, 3]
        expected += [0, 0, 0, 0, 0, 0, 0x0E, 0x10]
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

    /// From the commitment's kind to the end of its last part: the signed bytes without their
    /// head (up to the fields from the default) and the approval time.
    static func tail(_ commitment: Commitment) -> Data {
        let head = signed(Commitment(kind: "", parts: [])).count - (4 + 4 + 8)
        let whole = signed(commitment)
        return whole[head..<(whole.count - 8)]
    }

    /// A booking's bytes: its line, its time as two big-endian millisecond counts, its place as a
    /// party, its total; a message's: its recipient as a party, its words as a text.
    @Test func aBookingsAndAMessagesBytes() {
        var booking = Data([0, 0, 0, 7]) + Data("booking".utf8) + [0, 0, 0, 4]
        booking += [0, 0, 0, 4] + Data("line".utf8) + [0, 7] + [0, 0, 0, 7] + Data("Haircut".utf8) + [0, 0] + [1, 0, 0, 0, 0, 0, 0, 0x0F, 0xA0]
        // 1_796_893_200_000 ms = 0x0000_01A2_5F2E_4E80; 30 minutes later, + 1_800_000 = 0x0000_01A2_5F49_C5C0.
        booking += [0, 0, 0, 4] + Data("when".utf8) + [0, 2]
        booking += [0x00, 0x00, 0x01, 0xA2, 0x5F, 0x2E, 0x4E, 0x80, 0x00, 0x00, 0x01, 0xA2, 0x5F, 0x49, 0xC5, 0xC0]
        booking += [0, 0, 0, 2] + Data("at".utf8) + [0, 5] + [0, 0, 0, 14] + Data("Studio Fennick".utf8)
        booking += [0, 0, 0, 5] + Data("total".utf8) + [0, 3] + [0, 0, 0, 0, 0, 0, 0x0F, 0xA0] + [0, 0, 0, 3] + Data("USD".utf8)
        #expect(Self.tail(Self.booking) == booking)
        var message = Data([0, 0, 0, 7]) + Data("message".utf8) + [0, 0, 0, 2]
        message += [0, 0, 0, 2] + Data("to".utf8) + [0, 5] + [0, 0, 0, 3] + Data("Ash".utf8)
        message += [0, 0, 0, 4] + Data("text".utf8) + [0, 1] + [0, 0, 0, 13] + Data("Running late.".utf8)
        #expect(Self.tail(Self.message) == message)
    }

    /// One part of each type, pinned: a label after its role, the type's byte, then its value. A
    /// count and a reference, which the first kinds hold none of, sign as the rest do. A label
    /// and a line are in roles whose slots take them (a form's answer, an order's line), since a
    /// commitment keeps its parts as facts (milestone 9, A1).
    @Test func eachPartTypesBytes() {
        func part(_ part: Commitment.Part, kind: Commitment.Kind = "k") -> [UInt8] {
            Array(Self.tail(Commitment(kind: kind, parts: [part])).dropFirst(4 + kind.rawValue.utf8.count + 4))
        }
        func words(_ text: String) -> [UInt8] { [0, 0, 0, UInt8(text.utf8.count)] + Array(text.utf8) }
        func int64(_ value: Int64) -> [UInt8] { withUnsafeBytes(of: value.bigEndian) { Array($0) } }
        let role: [UInt8] = words("r") + [0]
        #expect(part(.init("r", .text("Hi"))) == role + [1] + words("Hi"))
        #expect(part(.init(Commitment.Role.answer, .text("Hi"), label: "Q"), kind: .form) == words("answer") + [1] + words("Q") + [1] + words("Hi"))
        let time = DateInterval(start: Date(timeIntervalSince1970: 1), end: Date(timeIntervalSince1970: 2))
        #expect(part(.init("r", .time(time))) == role + [2] + int64(1000) + int64(2000))
        #expect(part(.init("r", .money(Commitment.Total(minorUnits: 258, currency: "EUR")))) == role + [3] + int64(258) + words("EUR"))
        #expect(part(.init("r", .count(4))) == role + [4] + int64(4))
        #expect(part(.init("r", .count(-1))) == role + [4] + [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
        #expect(part(.init("r", .party("Ash"))) == role + [5] + words("Ash"))
        #expect(part(.init("r", .reference("B-7"))) == role + [6] + words("B-7"))
        let cap: [UInt8] = words("Cap") + [0] + [1] + int64(3) + [0]
        #expect(part(.init(Commitment.Role.line, .line(Commitment.Line(what: "Cap", quantity: 3))), kind: .order) == words("line") + [0] + [7] + cap)
    }

    /// Every part type is signed whole (B4): its value, changed alone; the same words under
    /// another type; its role; its label, there or not, empty apart from none; and the parts'
    /// order. A test per mutation, each changing that alone.
    @Test func everyPartOfEveryTypeIsSigned() {
        let at = Date(timeIntervalSince1970: 1_796_893_200)
        let parts: [Commitment.Part] = [
            .init("subject", .text("Return"), label: "Why"),
            .init("when", .time(DateInterval(start: at, duration: 1800))),
            .init("fee", .money(Commitment.Total(minorUnits: 500, currency: "USD"))),
            .init("guests", .count(2)),
            .init("with", .party("Studio Fennick")),
            .init("ref", .reference("B-1042")),
            .init("item", .line(Commitment.Line(what: "Hoodie", detail: "L", quantity: 1, unitMinor: 4800))),
        ]
        let base = Commitment(kind: "test", parts: parts)
        var changed: [(String, [Commitment.Part])] = []
        func with(_ index: Int, _ value: Commitment.Value) -> [Commitment.Part] {
            var copy = parts; copy[index].value = value; return copy
        }
        changed.append(("a text's words", with(0, .text("Returns"))))
        changed.append(("a time's start", with(1, .time(DateInterval(start: at.addingTimeInterval(1), duration: 1799)))))
        changed.append(("a time's end", with(1, .time(DateInterval(start: at, duration: 1801)))))
        changed.append(("money's amount", with(2, .money(Commitment.Total(minorUnits: 501, currency: "USD")))))
        changed.append(("money's currency", with(2, .money(Commitment.Total(minorUnits: 500, currency: "EUR")))))
        changed.append(("a count", with(3, .count(3))))
        changed.append(("a party", with(4, .party("Studio Quill"))))
        changed.append(("a reference", with(5, .reference("B-1043"))))
        changed.append(("a line's name", with(6, .line(Commitment.Line(what: "Hood", detail: "L", quantity: 1, unitMinor: 4800)))))
        changed.append(("a line's detail", with(6, .line(Commitment.Line(what: "Hoodie", quantity: 1, unitMinor: 4800)))))
        changed.append(("a line's quantity", with(6, .line(Commitment.Line(what: "Hoodie", detail: "L", quantity: 2, unitMinor: 4800)))))
        changed.append(("a line's unit price", with(6, .line(Commitment.Line(what: "Hoodie", detail: "L", quantity: 1)))))
        changed.append(("text as a party", with(0, .party("Return"))))
        changed.append(("a party as a reference", with(4, .reference("Studio Fennick"))))
        changed.append(("a reference as text", with(5, .text("B-1042"))))
        var renamed = parts; renamed[3].role = "guest"; changed.append(("a role", renamed))
        var unlabelled = parts; unlabelled[0].label = nil; changed.append(("no label", unlabelled))
        var empty = parts; empty[0].label = ""; changed.append(("an empty label, apart from none", empty))
        var labelled = parts; labelled[4].label = "Who"; changed.append(("a label where there was none", labelled))
        changed.append(("the parts' order", Array(parts.reversed())))
        changed.append(("a part fewer", Array(parts.dropLast())))
        for (what, changedParts) in changed {
            #expect(Self.signed(Commitment(kind: "test", parts: changedParts)) != Self.signed(base), "\(what) changes the bytes")
        }
        #expect(Self.signed(Commitment(kind: "tests", parts: parts)) != Self.signed(base), "the kind changes the bytes")
        // Lengths keep the parts apart: a byte moved from a role to its label, or from a label
        // to its words, changes them.
        #expect(Self.signed(Commitment(kind: "k", parts: [.init("ab", .text("c"), label: "x")]))
            != Self.signed(Commitment(kind: "k", parts: [.init("a", .text("c"), label: "bx")])))
        #expect(Self.signed(Commitment(kind: "k", parts: [.init("a", .text("yc"), label: "x")]))
            != Self.signed(Commitment(kind: "k", parts: [.init("a", .text("c"), label: "xy")])))
    }

    /// `ReleaseProof.message` over `commitment`, the rest fixed.
    static func signed(_ commitment: Commitment) -> Data {
        ReleaseProof.message(request: request, profile: profile, nonce: nonce, endpoint: "e", fields: [.name], fromDefault: [],
                             commitment: commitment, approvedAt: approvedAt)
    }

    /// An old phone signs `/5`, which signed the first kinds' fields: the Mac's check, at `/6`,
    /// refuses it, though its order is the same.
    @Test func aSignatureOverTheOldMessageDoesntVerify() throws {
        let key = P256.Signing.PrivateKey()
        // `/5`'s bytes for the same ask: its own context, then the order as it was, its kind,
        // its lines' count and each line's name, size, quantity and unit price, then no time,
        // place, recipient or text, then the total.
        let current = Self.signed(Self.order)
        let head = Data("threshold-release/6".utf8).count
        let commitmentAt = current.count - 8 - Self.tail(Self.order).count
        var old = Data("threshold-release/5".utf8) + current[head..<commitmentAt]
        old += [0, 0, 0, 5] + Data("order".utf8) + [0, 0, 0, 1]
        old += [0, 0, 0, 3] + Data("Tee".utf8) + [1, 0, 0, 0, 1] + Data("M".utf8) + [1, 0, 0, 0, 0, 0, 0, 0, 2] + [1, 0, 0, 0, 0, 0, 0, 0x07, 0x08]
        old += [0, 0, 0, 0]
        old += [1, 0, 0, 0, 0, 0, 0, 0x0E, 0x10] + [0, 0, 0, 3] + Data("USD".utf8)
        old += current[(current.count - 8)...]
        #expect(current[commitmentAt..<(commitmentAt + 9)] == Data([0, 0, 0, 5]) + Data("order".utf8), "the cut is the commitment's start")
        let signature = try key.signature(for: old).derRepresentation
        #expect(!ReleaseProof.verify(signature: signature, releaseKey: key.publicKey.x963Representation, request: Self.request, profile: Self.profile,
                                     nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [], commitment: Self.order, approvedAt: Self.approvedAt))
        #expect(ReleaseProof.verify(signature: try key.signature(for: current).derRepresentation, releaseKey: key.publicKey.x963Representation,
                                    request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [],
                                    commitment: Self.order, approvedAt: Self.approvedAt), "the control: the same key over /6 verifies")
    }
}
