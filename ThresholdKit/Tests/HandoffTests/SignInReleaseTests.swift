import CommitmentSamples
import CryptoKit
import Fields
import Foundation
@testable import Handoff
import Link
import Testing

/// A sign-in's release (milestone 8, C3): asked of the phone like any release, from the sign-ins
/// compartment's entry, for the sign-in's fields alone, its values readable only as a sign-in's.
@MainActor
struct SignInReleaseTests {
    nonisolated static let origin = "http://ferrowyn.threshold.test"
    nonisolated static let entry = UUID(uuidString: "5EED0000-0000-4000-8000-0000000000C1")!
    nonisolated static let commitment = Commitment.signIn(at: "Ferrowyn Clinic")
    nonisolated static let request = AuthorizationRequest(endpoint: origin, fields: [.username, .currentPassword], commitment: commitment)
    nonisolated static let values: [AutofillField: ProfileValue] = [.username: .text("wren.tally@example.test"), .currentPassword: .text("Orrelwick Tansymoor")]

    /// The phone's answer: the ask's fields from the entry, signed by `key` over the ask.
    nonisolated static func answer(_ ask: LinkWire.AuthorizationAsk, key: P256.Signing.PrivateKey) -> LinkDesk.Answer {
        let approvedAt = Date(timeIntervalSince1970: 1_800_000_000.5)
        let entry = ask.profile ?? UUID()
        let message = ReleaseProof.message(request: ask.request, profile: entry, nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields,
                                           fromDefault: ask.fromDefault, commitment: ask.commitment, approvedAt: approvedAt)
        return LinkDesk.Answer(ask: ask, profile: entry, fromDefault: [], approvedAt: approvedAt, signature: (try? key.signature(for: message).derRepresentation) ?? Data(),
                               values: ask.fields.compactMap { field in values[field].map { .init(field: field, value: $0) } })
    }

    @Test func thePhoneReleasesTheEntrysSignInAndTheRunsChoiceStays() async throws {
        let key = P256.Signing.PrivateKey()
        final class Made: @unchecked Sendable { var choice: ReleaseChoice?, whose: [ReleaseRow]? }
        let made = Made()
        let authorizer = PhoneAuthorizer(releaseKey: key.publicKey.x963Representation, ask: { endpoint, fields, choice, fromDefault, commitment, _, _, _, whose, _ in
            (made.choice, made.whose) = (choice, whose)
            let ask = LinkWire.AuthorizationAsk(request: UUID(), task: UUID(), endpoint: endpoint, fields: fields, profile: choice?.profile, label: choice?.label,
                                                fromDefault: fromDefault, commitment: commitment, nonce: Data(repeating: 7, count: 32), expires: .distantFuture)
            return Self.answer(ask, key: key)
        }, cleared: { _, _ in })
        try authorizer.choose(.synthetic)
        let release = try await authorizer.authorizeSignIn(Self.request, entry: Self.entry, site: "Ferrowyn Clinic", holds: [.username, .currentPassword, .name])
        #expect(made.choice?.profile == Self.entry && made.choice?.held == [.username, .currentPassword], "only the sign-in's fields are answerable from the entry")
        #expect(release.authorization.method == .faceID && release.authorization.profile == Self.entry && release.authorization.commitment == Self.commitment)
        #expect(release.signInText(.username) == "wren.tally@example.test" && release.signInText(.currentPassword) == "Orrelwick Tansymoor")
        #expect(authorizer.choices == .synthetic, "the run's profile choice is untouched")
        #expect(made.whose == [] && release.authorization.pick == nil, "a sign-in is the site's own entry, with nobody else's to change to")
        release.clear()
        #expect(release.signInText(.username) == nil)
    }

    @Test func onlyASignInsFieldsAreReleasedOrReadAsOne() async throws {
        let authorizer = PhoneAuthorizer(releaseKey: Data(), ask: { _, _, _, _, _, _, _, _, _, _ in throw CancellationError() }, cleared: { _, _ in })
        let notASignIn = AuthorizationRequest(endpoint: Self.origin, fields: [.username], commitment: .order([]))
        await #expect(throws: AuthorizationError.noCommitment) { try await authorizer.authorizeSignIn(notASignIn, entry: Self.entry, site: "x", holds: [.username]) }
        let tooMuch = AuthorizationRequest(endpoint: Self.origin, fields: [.username, .email], commitment: Self.commitment)
        await #expect(throws: AuthorizationError.noCommitment) { try await authorizer.authorizeSignIn(tooMuch, entry: Self.entry, site: "x", holds: [.username, .email]) }
        // A profile's release isn't readable as a sign-in's.
        let stub = StubAuthorizer()
        let profile = try await stub.authorize(AuthorizationRequest(endpoint: Self.origin, fields: [.name, .email]))
        #expect(profile.signInText(.name) == nil && profile.signInText(.email) == nil)
    }

    @Test func theStubsStandInIsMarkedAndKeptApartFromTheHandoffs() async throws {
        let stub = StubAuthorizer()
        let release = try stub.authorizeSignIn(Self.request, entry: Self.entry, values: [.username: "u@example.test", .currentPassword: "p w"])
        #expect(release.authorization.method == .stub && release.signInText(.currentPassword) == "p w" && stub.approvals.isEmpty)
        #expect(throws: AuthorizationError.unanswerable([.currentPassword])) {
            try stub.authorizeSignIn(Self.request, entry: Self.entry, values: [.username: "u@example.test"])
        }
    }
}
