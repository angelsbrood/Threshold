import CryptoKit
import Fields
import Foundation
import Testing

/// What the phone's release key signs (work item 6; the profile and the split since milestone
/// 5, item 2; the order since 2026-12-08; its unit prices since milestone 6): the bytes, and
/// the check.
struct ReleaseProofTests {
    static let request = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
    static let profile = UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!
    static let nonce = Data([0xA1, 0xB2, 0xC3])
    static let approvedAt = Date(timeIntervalSince1970: 1_800_000_000.123)
    static let order = CheckoutOrder(lines: [CheckoutOrder.Line(name: "Tee", size: "M", quantity: 2, unitMinor: 1800)],
                                     total: CheckoutOrder.Total(minorUnits: 3600, currency: "USD"))

    @Test func theMessageIsTheAskAndTheTimeAndNoValue() {
        let message = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "http://a.test",
                                           fields: [.name, .ccCSC], fromDefault: [.ccCSC], order: Self.order, approvedAt: Self.approvedAt)
        var expected = Data("threshold-release/4".utf8) + [0]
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
        // The order: one line ("Tee", "M", 2, at 1800 each), then a total of 3600 USD.
        expected += [0, 0, 0, 1]
        expected += [0, 0, 0, 3] + Data("Tee".utf8)
        expected += [0, 0, 0, 1] + Data("M".utf8)
        expected += [0, 0, 0, 0, 0, 0, 0, 2]
        expected += [1, 0, 0, 0, 0, 0, 0, 0x07, 0x08]
        expected += [1, 0, 0, 0, 0, 0, 0, 0x0E, 0x10]
        expected += [0, 0, 0, 3] + Data("USD".utf8)
        // 1_800_000_000_123 ms = 0x0000_01A3_185C_507B.
        expected += [0x00, 0x00, 0x01, 0xA3, 0x18, 0x5C, 0x50, 0x7B]
        #expect(message == expected)
        #expect(ReleaseProof.milliseconds(Self.approvedAt) == 1_800_000_000_123)
    }

    @Test func theFieldsOrderDoesntMatter() {
        let one = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name, .email],
                                       fromDefault: [.email, .tel], order: Self.order, approvedAt: Self.approvedAt)
        let two = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.email, .name],
                                       fromDefault: [.tel, .email], order: Self.order, approvedAt: Self.approvedAt)
        #expect(one == two)
    }

    /// The two lists keep apart: a field moved from the fields to the default's changes it.
    @Test func theListsKeepApart() {
        let one = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name, .email],
                                       fromDefault: [], order: Self.order, approvedAt: Self.approvedAt)
        let two = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name],
                                       fromDefault: [.email], order: Self.order, approvedAt: Self.approvedAt)
        #expect(one != two)
    }

    /// Lengths keep the parts apart: moving a byte from the endpoint to the nonce changes it.
    @Test func lengthsKeepThePartsApart() {
        let one = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Data("ab".utf8), endpoint: "c", fields: [],
                                       fromDefault: [], order: Self.order, approvedAt: Self.approvedAt)
        let two = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Data("a".utf8), endpoint: "bc", fields: [],
                                       fromDefault: [], order: Self.order, approvedAt: Self.approvedAt)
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
                                           fromDefault: [.email], order: Self.order, approvedAt: Self.approvedAt)
        let signature = try key.signature(for: message).derRepresentation
        func verify(_ signature: Data, key: Data = pub, profile: UUID = Self.profile, nonce: Data = Self.nonce, endpoint: String = "e",
                    fields: [AutofillField] = [.name, .email], fromDefault: [AutofillField] = [.email], order: CheckoutOrder = Self.order,
                    at time: Date = Self.approvedAt) -> Bool {
            ReleaseProof.verify(signature: signature, releaseKey: key, request: Self.request, profile: profile, nonce: nonce, endpoint: endpoint,
                                fields: fields, fromDefault: fromDefault, order: order, approvedAt: time)
        }
        #expect(verify(signature))
        #expect(!verify(signature, profile: SyntheticProfile.id), "another profile")
        #expect(!verify(signature, fromDefault: []), "another split")
        var more = Self.order
        more.lines[0].quantity = 3
        #expect(!verify(signature, order: more), "another order")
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
        func message(_ order: CheckoutOrder) -> Data {
            ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name],
                                 fromDefault: [], order: order, approvedAt: Self.approvedAt)
        }
        let two = CheckoutOrder(lines: [CheckoutOrder.Line(name: "Tee", size: "M", quantity: 1, unitMinor: 1800),
                                        CheckoutOrder.Line(name: "Cap", size: "", quantity: 1, unitMinor: 1200)],
                                total: CheckoutOrder.Total(minorUnits: 3000, currency: "USD"))
        let base = message(two)
        var changed: [(String, CheckoutOrder)] = []
        var order = two; order.lines[0].name = "Top"; changed.append(("a name", order))
        order = two; order.lines[0].size = "L"; changed.append(("a size", order))
        order = two; order.lines[0].quantity = 2; changed.append(("a quantity", order))
        order = two; order.lines[0].unitMinor = 1801; changed.append(("a unit price", order))
        order = two; order.lines[0].unitMinor = nil; changed.append(("no unit price", order))
        order = two; order.lines[0].unitMinor = 0; changed.append(("a unit price of nothing", order))
        order = two; order.lines.reverse(); changed.append(("the lines' order", order))
        order = two; order.lines.removeLast(); changed.append(("a line fewer", order))
        order = two; order.total = nil; changed.append(("no total", order))
        order = two; order.total?.minorUnits = 3001; changed.append(("the total's amount", order))
        order = two; order.total?.currency = "EUR"; changed.append(("the total's currency", order))
        for (what, order) in changed {
            #expect(message(order) != base, "\(what) changes the bytes")
        }
        // Lengths keep a line's parts apart: a byte moved from the name to the size changes it.
        let one = CheckoutOrder(lines: [CheckoutOrder.Line(name: "Tee", size: "M", quantity: 1)])
        let shifted = CheckoutOrder(lines: [CheckoutOrder.Line(name: "Te", size: "eM", quantity: 1)])
        #expect(message(one) != message(shifted))
    }

    /// An old phone signs `/3`, which named no unit price: the Mac's check, at `/4`, refuses it.
    @Test func aSignatureOverTheOldMessageDoesntVerify() throws {
        let key = P256.Signing.PrivateKey()
        let current = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name],
                                           fromDefault: [], order: Self.order, approvedAt: Self.approvedAt)
        // `/3`'s bytes: the same with its own context, and the line without its unit price (a
        // flag and eight bytes, after the line's quantity).
        let head = Data("threshold-release/4".utf8).count
        var old = Data("threshold-release/3".utf8) + current[head...]
        let price = old.count - 8 - (1 + 8 + 4 + 3) - 9
        #expect(old[price..<(price + 9)] == Data([1, 0, 0, 0, 0, 0, 0, 0x07, 0x08]), "the cut is the line's unit price")
        old.removeSubrange(price..<(price + 9))
        let signature = try key.signature(for: old).derRepresentation
        #expect(!ReleaseProof.verify(signature: signature, releaseKey: key.publicKey.x963Representation, request: Self.request, profile: Self.profile,
                                     nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [], order: Self.order, approvedAt: Self.approvedAt))
        #expect(ReleaseProof.verify(signature: try key.signature(for: current).derRepresentation, releaseKey: key.publicKey.x963Representation,
                                    request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name], fromDefault: [],
                                    order: Self.order, approvedAt: Self.approvedAt), "the control: the same key over /4 verifies")
    }
}
