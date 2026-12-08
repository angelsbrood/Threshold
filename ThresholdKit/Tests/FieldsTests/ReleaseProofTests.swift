import CryptoKit
import Fields
import Foundation
import Testing

/// What the phone's release key signs (work item 6; the profile and the split since milestone
/// 5, item 2): the bytes, and the check.
struct ReleaseProofTests {
    static let request = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
    static let profile = UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!
    static let nonce = Data([0xA1, 0xB2, 0xC3])
    static let approvedAt = Date(timeIntervalSince1970: 1_800_000_000.123)

    @Test func theMessageIsTheAskAndTheTimeAndNoValue() {
        let message = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "http://a.test",
                                           fields: [.name, .ccCSC], fromDefault: [.ccCSC], approvedAt: Self.approvedAt)
        var expected = Data("threshold-release/2".utf8) + [0]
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
        // 1_800_000_000_123 ms = 0x0000_01A3_185C_507B.
        expected += [0x00, 0x00, 0x01, 0xA3, 0x18, 0x5C, 0x50, 0x7B]
        #expect(message == expected)
        #expect(ReleaseProof.milliseconds(Self.approvedAt) == 1_800_000_000_123)
    }

    @Test func theFieldsOrderDoesntMatter() {
        let one = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name, .email],
                                       fromDefault: [.email, .tel], approvedAt: Self.approvedAt)
        let two = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.email, .name],
                                       fromDefault: [.tel, .email], approvedAt: Self.approvedAt)
        #expect(one == two)
    }

    /// The two lists keep apart: a field moved from the fields to the default's changes it.
    @Test func theListsKeepApart() {
        let one = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name, .email],
                                       fromDefault: [], approvedAt: Self.approvedAt)
        let two = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "e", fields: [.name],
                                       fromDefault: [.email], approvedAt: Self.approvedAt)
        #expect(one != two)
    }

    /// Lengths keep the parts apart: moving a byte from the endpoint to the nonce changes it.
    @Test func lengthsKeepThePartsApart() {
        let one = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Data("ab".utf8), endpoint: "c", fields: [],
                                       fromDefault: [], approvedAt: Self.approvedAt)
        let two = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Data("a".utf8), endpoint: "bc", fields: [],
                                       fromDefault: [], approvedAt: Self.approvedAt)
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
                                           fromDefault: [.email], approvedAt: Self.approvedAt)
        let signature = try key.signature(for: message).derRepresentation
        func verify(_ signature: Data, key: Data = pub, profile: UUID = Self.profile, nonce: Data = Self.nonce, endpoint: String = "e",
                    fields: [AutofillField] = [.name, .email], fromDefault: [AutofillField] = [.email], at time: Date = Self.approvedAt) -> Bool {
            ReleaseProof.verify(signature: signature, releaseKey: key, request: Self.request, profile: profile, nonce: nonce, endpoint: endpoint,
                                fields: fields, fromDefault: fromDefault, approvedAt: time)
        }
        #expect(verify(signature))
        #expect(!verify(signature, profile: SyntheticProfile.id), "another profile")
        #expect(!verify(signature, fromDefault: []), "another split")
        #expect(!verify(signature, key: P256.Signing.PrivateKey().publicKey.x963Representation))
        #expect(!verify(signature, nonce: Data([0xA1, 0xB2, 0xC4])))
        #expect(!verify(signature, endpoint: "f"))
        #expect(!verify(signature, fields: [.name, .email, .tel]))
        #expect(!verify(signature, at: Self.approvedAt.addingTimeInterval(0.001)))
        #expect(!verify(Data()))
        #expect(!verify(signature, key: Data([4, 1, 2])))
    }
}
