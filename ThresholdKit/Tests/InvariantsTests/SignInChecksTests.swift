import CommitmentSamples
import CryptoKit
import Fields
import Foundation
import Handoff
import Invariants
import Testing

/// Row 8's sign-in check (milestone 8, C3): the sign-in's fields alone, for the site's origin, as
/// a sign-in, after an approval proven as any Face ID approval, each field filled once at most from its own release.
struct SignInChecksTests {
    static let origin = "http://ferrowyn.threshold.test"
    static let both: Set<AutofillField> = [.username, .currentPassword]
    static let entry = UUID(uuidString: "5EED0000-0000-4000-8000-0000000000C1")!
    static let commitment = Commitment.signIn(at: "Ferrowyn Clinic")
    static let at = Date(timeIntervalSince1970: 1_800_000_000)

    /// Pages filled from the first approval, each with these fields.
    static func pages(_ filled: Set<AutofillField>...) -> [Checks.SignInPage] { filled.map { Checks.SignInPage(approval: 0, fields: $0) } }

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
        let pass = Checks.signInsAuthorized([good.approval], asked: [good.asked], releaseKey: pub, origin: Self.origin, filled: Self.pages(Self.both))
        #expect(pass.violations.isEmpty && pass.checked.contains("Face ID"), "\(pass.violations)")
        // Filled twice for one approval, or never.
        #expect(!Checks.signInsAuthorized([good.approval], asked: [good.asked], releaseKey: pub, origin: Self.origin, filled: Self.pages(Self.both, Self.both)).violations.isEmpty)
        #expect(!Checks.signInsAuthorized([], asked: [], releaseKey: pub, origin: Self.origin, filled: Self.pages(Self.both)).violations.isEmpty)
        // For another site.
        let elsewhere = Self.approval(key, endpoint: "http://elsewhere.threshold.test")
        #expect(Checks.signInsAuthorized([elsewhere.approval], asked: [elsewhere.asked], releaseKey: pub, origin: Self.origin, filled: Self.pages(Self.both)).violations.count == 1)
        // A field beyond a sign-in's.
        let more = Self.approval(key, fields: [.email, .username])
        #expect(Checks.signInsAuthorized([more.approval], asked: [more.asked], releaseKey: pub, origin: Self.origin, filled: Self.pages([.username])).violations.count == 1)
        // A username with no secret beside it isn't a sign-in's ask (milestone 9, A1: a sign-in
        // is told by its fields, whatever commitment it shows; before, by its kind).
        let noSecret = Self.approval(key, fields: [.username])
        #expect(Checks.signInsAuthorized([noSecret.approval], asked: [noSecret.asked], releaseKey: pub, origin: Self.origin, filled: Self.pages([.username])).violations.count == 1)
        // Signed by another key, or over other fields.
        #expect(!Checks.signInsAuthorized([good.approval], asked: [good.asked], releaseKey: P256.Signing.PrivateKey().publicKey.x963Representation,
                                          origin: Self.origin, filled: Self.pages(Self.both)).violations.isEmpty)
        let overOther = Self.approval(key, signedFields: [.username])
        #expect(!Checks.signInsAuthorized([overOther.approval], asked: [overOther.asked], releaseKey: pub, origin: Self.origin, filled: Self.pages(Self.both)).violations.isEmpty)
        // Its ask never sent.
        #expect(!Checks.signInsAuthorized([good.approval], asked: [], releaseKey: pub, origin: Self.origin, filled: Self.pages(Self.both)).violations.isEmpty)
        // The stub's stand-in passes, and says it doesn't count as Face ID's.
        let stub = Authorization(endpoint: Self.origin, fields: [.currentPassword, .username], profile: Self.entry, commitment: Self.commitment, approvedAt: Self.at, method: .stub)
        let stubbed = Checks.signInsAuthorized([stub], asked: [], releaseKey: nil, origin: Self.origin, filled: Self.pages(Self.both))
        #expect(stubbed.violations.isEmpty && stubbed.checked.contains("stub"))
    }

    @Test("A sign-in on two pages takes one approval in two halves; no field more often than it was released, and something for each approval")
    func twoPages() {
        let key = P256.Signing.PrivateKey(), pub = key.publicKey.x963Representation
        let first = Self.approval(key), again = Self.approval(key, fields: [.currentPassword], nonce: Data(repeating: 4, count: 32))
        func violations(_ approvals: [(approval: Authorization, asked: Authorization.Asked)], _ filled: [(approval: Int?, fields: Set<AutofillField>)]) -> [String] {
            Checks.signInsAuthorized(approvals.map(\.approval), asked: approvals.map(\.asked), releaseKey: pub, origin: Self.origin,
                                     filled: filled.map { Checks.SignInPage(approval: $0.approval, fields: $0.fields) }).violations
        }
        #expect(violations([first], [(0, [.username]), (0, [.currentPassword])]).isEmpty)
        // The site asked for no password after the name.
        #expect(violations([first], [(0, [.username])]).isEmpty)
        // The person took longer than the password waits, and was asked again.
        #expect(violations([first, again], [(0, [.username]), (1, [.currentPassword])]).isEmpty)
        #expect(violations([first], [(0, [.username]), (0, [.currentPassword]), (0, [.currentPassword])]) == ["the sign-in handler filled current-password 2 times from sign-in 1's one release"])
        #expect(violations([first], [(0, [.username]), (0, [.oneTimeCode])]) == ["the sign-in handler filled one-time-code, which sign-in 1 didn't release"])
        // As many pages as approvals, and still one approval that nothing came of; or the second's password, twice.
        #expect(violations([first, again], [(0, [.username]), (0, [.currentPassword])]) == ["nothing of sign-in 2 went into a page of the room's"])
        #expect(violations([first, again], [(0, [.username]), (1, [.currentPassword]), (1, [.currentPassword])]) == ["the sign-in handler filled current-password 2 times from sign-in 2's one release"])
        #expect(violations([first], [(0, [.username]), (nil, [.currentPassword])]) == ["the sign-in handler filled 1 page from no approval"])
    }
}
