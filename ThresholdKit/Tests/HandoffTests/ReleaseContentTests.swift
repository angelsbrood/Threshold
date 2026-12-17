import Fields
import Foundation
@testable import Handoff
import Testing

/// The stand-in's release of the person's own content (milestone 8, C5): it gives what the ask
/// names, refuses an ask it can't answer, and the release drops the content when cleared.
@MainActor
struct ReleaseContentTests {
    static let note = ReleasedContent(kind: .note, text: "Headaches on about 6 days a month.")
    static let summary = ReleasedContent(kind: .summary, text: "Headache days: about 6 a month\n", fileName: "headache-summary.txt", fileType: "text/plain")

    /// An ask whose commitment has the phone make `kinds` (since milestone 9, A1, what an ask's
    /// content is), each under a label of the site's.
    static func asking(_ kinds: ReleaseContentKind...) -> AuthorizationRequest {
        let visit = Commitment(site: "Ferrowyn Clinic", action: "Book", facts: [Fact("Reason", .option("New concern"), origin: .chosen)],
                               made: kinds.map { Commitment.Made("Your \($0.rawValue)", $0) })
        return AuthorizationRequest(endpoint: "http://ferrowyn.test", fields: [.tel], commitment: visit)
    }

    @Test func theStubReleasesWhatTheAskNamesAndTheReleaseDropsItWhenCleared() async throws {
        let stub = StubAuthorizer()
        stub.content = [Self.note, Self.summary]
        let release = try await stub.authorize(Self.asking(.summary))
        #expect(release.authorization.content == [.summary])
        #expect(release.content(.summary) == Self.summary && release.content(.note) == nil)
        release.clear()
        #expect(release.content(.summary) == nil && release.isCleared)
    }

    @Test func anAskWithoutContentReleasesNoneAndOneTheStubCantAnswerIsRefused() async throws {
        let stub = StubAuthorizer()
        stub.content = [Self.note]
        let plain = try await stub.authorize(AuthorizationRequest(endpoint: "http://ferrowyn.test", fields: [.tel]))
        #expect(plain.authorization.content == nil && plain.content(.note) == nil)
        await #expect(throws: (any Error).self) {
            _ = try await stub.authorize(Self.asking(.note, .summary))
        }
        #expect(stub.approvals.count == 1)
    }

    @Test func withReleaseClearsTheContentHoweverTheHandoffEnds() async throws {
        let stub = StubAuthorizer()
        stub.content = [Self.note]
        var held: Release?
        struct Stop: Error {}
        await #expect(throws: Stop.self) {
            try await stub.withRelease(Self.asking(.note)) { release in
                held = release
                #expect(release.content(.note) != nil)
                throw Stop()
            }
        }
        #expect(held?.isCleared == true && held?.content(.note) == nil)
    }
}
