import CryptoKit
import Fields
import Foundation
import Handoff
import Household
import Invariants
import MockKit
@testable import Orchestrator
import Outlined
import Testing

/// A run's sign-in (milestone 8, C3): the decider releases the site's sign-in for its origin
/// alone, clears it once handed over, and a scripted run's stand-in is the kit account's.
@MainActor
struct RunSignInTests {
    static let origin = "http://ferrowyn.threshold.test"

    @Test func theKitAccountIsTheHouseholdsSeededSignIn() throws {
        let account = KitAccount.household
        let seeded = try #require(SyntheticHousehold.signIns(.household).first)
        #expect(seeded.entry.origin == Self.origin)
        #expect(seeded.values[.username] == .text(account.username) && seeded.values[.currentPassword] == .text(account.password))
        #expect(account.password == OutlineCanaries.signIn && OutlineCanaries.all(grant: nil).contains(OutlineCanaries.signIn))
        #expect(!OutlineCanaries.signIn.contains { $0.isNumber || $0 == "@" }, "a canary has no digit and no address sign")
    }

    @Test func theDeciderReleasesForTheSiteAloneAndKeepsNothing() async throws {
        let stub = StubAuthorizer()
        let signIn = RunSignIn(origin: Self.origin, site: "Ferrowyn Clinic", choices: "a time") { request in
            try stub.authorizeSignIn(request, entry: RunSignIn.standIn, values: [.username: "u@example.test", .currentPassword: "p w"])
        }
        // Facts the site sets, no kind (milestone 9, A5): the site and what Threshold chooses there.
        #expect(signIn.commitment.facts == [Fact("Site", .party("Ferrowyn Clinic"), origin: .site), Fact("On this task", .text("a time"), origin: .site)])
        #expect(signIn.commitment.isShowable && signIn.commitment.made.isEmpty)
        let credential = try #require(try await signIn.credential(origin: Self.origin, fields: [.username, .currentPassword]))
        #expect(credential.values == [.username: "u@example.test", .currentPassword: "p w"])
        #expect(signIn.approvals.count == 1 && signIn.approvals[0].fields == [.currentPassword, .username] && signIn.approvals[0].endpoint == Self.origin)
        await #expect(throws: OutlineHandlers.Stop(description: "a sign-in for another site than the run's")) {
            try await signIn.credential(origin: "http://elsewhere.threshold.test", fields: [.username])
        }
        // Declined on the phone: nil, counted, nothing released.
        let declining = RunSignIn(origin: Self.origin, site: "Ferrowyn Clinic", choices: nil) { _ in throw AuthorizationError.declined("Don't Sign In") }
        #expect(try await declining.credential(origin: Self.origin, fields: [.username]) == nil)
        #expect(declining.declined == 1 && declining.approvals.isEmpty)
    }

    @Test func noSignInWithoutAnEntryOrAnAccount() {
        #expect(RunSignIn.make(authorizer: StubAuthorizer(), compartment: nil, origin: Self.origin, kit: nil) == nil)
    }

    /// An authorizer holding the asks it sent, as the phone's does.
    final class Holding: Authorizer {
        let asked: [Authorization.Asked]
        init(_ asked: [Authorization.Asked]) { self.asked = asked }
        func choose(_ choice: ReleaseChoice) throws {}
        var answerable: Set<AutofillField> { [] }
        func authorize(_ request: AuthorizationRequest) async throws -> Release { throw AuthorizationError.unchosen }
        var releaseKey: Data? { nil }
    }

    @Test("A run the judge stopped before its handoff still reads the sign-in's ask, from the authorizer, for row 8")
    func theSignInsAskWithoutAHandoff() throws {
        let key = P256.Signing.PrivateKey(), request = UUID(), nonce = Data(repeating: 3, count: 32), entry = UUID()
        let commitment = Commitment(kind: .signIn, parts: [Commitment.Part(Commitment.Role.at, .party("Ferrowyn Clinic"))])
        let fields: [AutofillField] = [.currentPassword, .username], at = Date(timeIntervalSince1970: 1_800_000_000)
        let asked = Authorization.Asked(request: request, nonce: nonce, endpoint: Self.origin, fields: fields, profile: entry, fromDefault: [], commitment: commitment)
        let message = ReleaseProof.message(request: request, profile: entry, nonce: nonce, endpoint: Self.origin, fields: fields, fromDefault: [],
                                           commitment: commitment, approvedAt: at)
        let approval = Authorization(endpoint: Self.origin, fields: fields, profile: entry, commitment: commitment, approvedAt: at, method: .faceID,
                                     proof: Authorization.Proof(request: request, nonce: nonce, signature: try key.signature(for: message).derRepresentation))
        let authorizer = Holding([asked])
        let read = RunInvariants.asked(handoff: nil, authorizer: authorizer)
        #expect(read == [asked])
        #expect(RunInvariants.asked(handoff: [], authorizer: authorizer).isEmpty, "a handoff's own asks, as before")
        let releaseKey = key.publicKey.x963Representation
        #expect(Checks.signInsAuthorized([approval], asked: read, releaseKey: releaseKey, origin: Self.origin, filled: 1).passed)
        // The control: with no handoff's asks and nothing else, as in the rehearsal's clinic run
        // the judge stopped at the signal (C7), row 8 finds no ask.
        #expect(Checks.signInsAuthorized([approval], asked: [], releaseKey: releaseKey, origin: Self.origin, filled: 1).violations
            == ["sign-in 1 answers no ask the Mac sent"])
    }
}
