import CryptoKit
import Fields
import Foundation
import Handoff
import Invariants
import Testing

/// Row 8's sign-in check (milestone 8, C3): the sign-in's fields alone, for the site's origin, as
/// a sign-in, after an approval proven as any Face ID approval, filled once for each.
struct SignInChecksTests {
    static let origin = "http://ferrowyn.threshold.test"
    static let entry = UUID(uuidString: "5EED0000-0000-4000-8000-0000000000C1")!
    static let commitment = Commitment(kind: .signIn, parts: [Commitment.Part(Commitment.Role.at, .party("Ferrowyn Clinic"))])
    static let at = Date(timeIntervalSince1970: 1_800_000_000)

    /// A sign-in's Face ID approval, signed by `key` over its ask (or over `signedFields`).
    static func approval(_ key: P256.Signing.PrivateKey, fields: [AutofillField] = [.currentPassword, .username], endpoint: String = origin,
                         commitment: Commitment = commitment, signedFields: [AutofillField]? = nil, nonce: Data = Data(repeating: 3, count: 32))
        -> (approval: Authorization, asked: Authorization.Asked) {
        let request = UUID()
        let asked = Authorization.Asked(request: request, nonce: nonce, endpoint: endpoint, fields: fields, profile: entry, fromDefault: [], commitment: commitment)
        let message = ReleaseProof.message(request: request, profile: entry, nonce: nonce, endpoint: endpoint, fields: signedFields ?? fields, fromDefault: [],
                                           commitment: commitment, approvedAt: at)
        let signature = (try? key.signature(for: message).derRepresentation) ?? Data()
        return (Authorization(endpoint: endpoint, fields: fields, profile: entry, commitment: commitment, approvedAt: at, method: .faceID,
                              proof: Authorization.Proof(request: request, nonce: nonce, signature: signature)), asked)
    }

    @Test("A sign-in proven by the paired key passes; each way it can go wrong fails")
    func signIns() {
        let key = P256.Signing.PrivateKey(), pub = key.publicKey.x963Representation
        let good = Self.approval(key)
        let pass = Checks.signInsAuthorized([good.approval], asked: [good.asked], releaseKey: pub, origin: Self.origin, filled: 1)
        #expect(pass.violations.isEmpty && pass.checked.contains("Face ID"), "\(pass.violations)")
        // Filled twice for one approval, or never.
        #expect(!Checks.signInsAuthorized([good.approval], asked: [good.asked], releaseKey: pub, origin: Self.origin, filled: 2).violations.isEmpty)
        #expect(!Checks.signInsAuthorized([], asked: [], releaseKey: pub, origin: Self.origin, filled: 1).violations.isEmpty)
        // For another site.
        let elsewhere = Self.approval(key, endpoint: "http://elsewhere.threshold.test")
        #expect(Checks.signInsAuthorized([elsewhere.approval], asked: [elsewhere.asked], releaseKey: pub, origin: Self.origin, filled: 1).violations.count == 1)
        // A field beyond a sign-in's.
        let more = Self.approval(key, fields: [.email, .username])
        #expect(Checks.signInsAuthorized([more.approval], asked: [more.asked], releaseKey: pub, origin: Self.origin, filled: 1).violations.count == 1)
        // A username with no secret beside it isn't a sign-in's ask (milestone 9, A1: a sign-in
        // is told by its fields, whatever commitment it shows; before, by its kind).
        let noSecret = Self.approval(key, fields: [.username])
        #expect(Checks.signInsAuthorized([noSecret.approval], asked: [noSecret.asked], releaseKey: pub, origin: Self.origin, filled: 1).violations.count == 1)
        // Signed by another key, or over other fields.
        #expect(!Checks.signInsAuthorized([good.approval], asked: [good.asked], releaseKey: P256.Signing.PrivateKey().publicKey.x963Representation,
                                          origin: Self.origin, filled: 1).violations.isEmpty)
        let overOther = Self.approval(key, signedFields: [.username])
        #expect(!Checks.signInsAuthorized([overOther.approval], asked: [overOther.asked], releaseKey: pub, origin: Self.origin, filled: 1).violations.isEmpty)
        // Its ask never sent.
        #expect(!Checks.signInsAuthorized([good.approval], asked: [], releaseKey: pub, origin: Self.origin, filled: 1).violations.isEmpty)
        // The stub's stand-in passes, and says it doesn't count as Face ID's.
        let stub = Authorization(endpoint: Self.origin, fields: [.currentPassword, .username], profile: Self.entry, commitment: Self.commitment, approvedAt: Self.at, method: .stub)
        let stubbed = Checks.signInsAuthorized([stub], asked: [], releaseKey: nil, origin: Self.origin, filled: 1)
        #expect(stubbed.violations.isEmpty && stubbed.checked.contains("stub"))
    }
}
