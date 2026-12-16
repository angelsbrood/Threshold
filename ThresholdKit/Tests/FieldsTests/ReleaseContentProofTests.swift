import CryptoKit
import Fields
import Foundation
import Testing

/// The person's own content in a release (milestone 8, C5): the ask names its kinds, the proof
/// covers them when there are any, and an ask without them signs the same bytes as before.
struct ReleaseContentProofTests {
    static let request = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
    static let profile = UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!
    static let nonce = Data([0xA1, 0xB2, 0xC3])
    static let approvedAt = Date(timeIntervalSince1970: 1_800_000_000.123)
    static let visit = Commitment(kind: .visit, parts: [
        Commitment.Part(Commitment.Role.line, .line(Commitment.Line(what: "New concern or symptom", detail: "30 minutes"))),
        Commitment.Part(Commitment.Role.subject, .text("Dr. Ada Quillfeather")),
        Commitment.Part(Commitment.Role.when, .time(DateInterval(start: Date(timeIntervalSince1970: 1_796_893_200), duration: 1800))),
        Commitment.Part(Commitment.Role.at, .party("Ferrowyn Clinic")),
    ])

    static func message(_ content: [ReleaseContentKind]) -> Data {
        ReleaseProof.message(request: request, profile: profile, nonce: nonce, endpoint: "http://ferrowyn.test", fields: [.tel], fromDefault: [],
                             commitment: visit, approvedAt: approvedAt, content: content)
    }

    @Test func anAskWithoutContentSignsTheSameBytesAsBefore() {
        let before = ReleaseProof.message(request: Self.request, profile: Self.profile, nonce: Self.nonce, endpoint: "http://ferrowyn.test", fields: [.tel],
                                          fromDefault: [], commitment: Self.visit, approvedAt: Self.approvedAt)
        #expect(Self.message([]) == before)
    }

    @Test func theContentsKindsFollowTheTimeSortedAndOnce() {
        let without = Self.message([])
        let with = Self.message([.summary, .note, .summary])
        #expect(with.prefix(without.count) == without)
        var tail = Data([0, 0, 0, 2])
        tail += [0, 0, 0, 4] + Data("note".utf8)
        tail += [0, 0, 0, 7] + Data("summary".utf8)
        #expect(with.dropFirst(without.count) == tail)
        // Never the words: the message is the same whatever the note says.
        #expect(Self.message([.note]) != Self.message([.summary]))
    }

    @Test func aSignatureOverTheKindsVerifiesOnlyWithThoseKinds() throws {
        let key = P256.Signing.PrivateKey()
        let signature = try key.signature(for: Self.message([.note, .summary])).derRepresentation
        func verify(_ content: [ReleaseContentKind]) -> Bool {
            ReleaseProof.verify(signature: signature, releaseKey: key.publicKey.x963Representation, request: Self.request, profile: Self.profile,
                                nonce: Self.nonce, endpoint: "http://ferrowyn.test", fields: [.tel], fromDefault: [], commitment: Self.visit,
                                approvedAt: Self.approvedAt, content: content)
        }
        #expect(verify([.note, .summary]) && verify([.summary, .note]))
        #expect(!verify([]) && !verify([.note]) && !verify([.summary]))
    }

    @Test func theRequestNamesTheKindsSortedAndOnceAndContentIsNeverPrinted() {
        let request = AuthorizationRequest(endpoint: "http://ferrowyn.test", fields: [.tel], commitment: Self.visit, content: [.summary, .note, .note])
        #expect(request.content == [.note, .summary])
        let piece = ReleasedContent(kind: .note, text: "Headaches on about 6 days a month.")
        #expect(String(describing: piece) == "‹released note, 34 bytes›" && String(reflecting: piece) == "‹released note, 34 bytes›")
        #expect(!String(describing: [piece]).contains("Headaches") && Mirror(reflecting: piece).children.isEmpty)
    }

    @Test func theVisitKindTakesTheNoteAndSummaryAndNoOtherKindDoes() {
        #expect(Commitment.Kind.visit.descriptor?.content == [.note, .summary])
        for kind in CommitmentKinds.builtIn.map(\.kind) { #expect(kind.descriptor?.content == nil) }
        #expect(!CommitmentKinds.builtIn.map(\.kind).contains(.visit))
    }
}
