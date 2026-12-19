import CryptoKit
import Fields
import Foundation
@testable import Handoff
import Link
import Synchronization
import Testing

/// The phone's release of the person's own content (milestone 8, C5): the Mac takes it only
/// when it's exactly the kinds asked for, each with words, and the release key's signature
/// covers those kinds.
@MainActor
struct PhoneContentTests {
    nonisolated static let endpoint = "http://ferrowyn.threshold.test"
    nonisolated static let key = P256.Signing.PrivateKey()
    nonisolated static let approvedAt = Date(timeIntervalSince1970: 1_800_000_000.123)
    nonisolated static let visit = Commitment(kind: .visit, parts: [
        Commitment.Part(Commitment.Role.line, .line(Commitment.Line(what: "New concern or symptom", detail: "30 minutes"))),
        Commitment.Part(Commitment.Role.subject, .text("Dr. Ada Quillfeather")),
        Commitment.Part(Commitment.Role.when, .time(DateInterval(start: Date(timeIntervalSince1970: 1_796_893_200), duration: 1800))),
        Commitment.Part(Commitment.Role.at, .party("Ferrowyn Clinic")),
    ])
    nonisolated static let note = ReleasedContent(kind: .note, text: "Headaches on about 6 days a month.")
    nonisolated static let summary = ReleasedContent(kind: .summary, text: "Headache days: about 6 a month\n", fileName: "headache-summary.txt", fileType: "text/plain")

    /// The phone's answer to an ask for `asked`: `sent` as its content, signed over the ask's
    /// commitment making only `signed`'s kinds (all it makes by default; since milestone 9, A1,
    /// what's made is signed as part of the commitment).
    nonisolated static func answer(_ ask: LinkWire.AuthorizationAsk, sent: [ReleasedContent], signed: [ReleaseContentKind]? = nil) -> LinkDesk.Answer {
        var commitment = ask.commitment
        if let signed { commitment.made.removeAll { !signed.contains($0.made) } }
        let message = ReleaseProof.message(request: ask.request, profile: ask.profile, nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields,
                                           fromDefault: ask.fromDefault, commitment: commitment, approvedAt: approvedAt)
        return LinkDesk.Answer(ask: ask, profile: ask.profile, fromDefault: ask.fromDefault, approvedAt: approvedAt,
                               signature: (try? key.signature(for: message).derRepresentation) ?? Data(),
                               values: ask.fields.compactMap { field in SyntheticProfile.values[field].map { .init(field: field, value: $0) } }, content: sent)
    }

    /// The content kinds each ask's commitment made.
    final class Asked: Sendable {
        let kinds = Mutex<[[ReleaseContentKind]]>([])
    }

    /// An authorizer whose phone answers each ask with `reply`, given the ask it was sent.
    func authorizer(_ reply: @escaping @Sendable (LinkWire.AuthorizationAsk) -> LinkDesk.Answer) -> (PhoneAuthorizer, Asked) {
        let asked = Asked()
        let authorizer = PhoneAuthorizer(releaseKey: Self.key.publicKey.x963Representation, ask: { endpoint, fields, choice, fromDefault, commitment, _ in
            asked.kinds.withLock { $0.append(commitment.made.map(\.made)) }
            let ask = LinkWire.AuthorizationAsk(request: UUID(), task: UUID(), endpoint: endpoint, fields: fields.sorted(), profile: choice.profile, label: choice.label,
                                                fromDefault: fromDefault.sorted(), commitment: commitment, nonce: Data(repeating: 7, count: 32), expires: .distantFuture)
            return reply(ask)
        }, cleared: { _, _ in })
        try? authorizer.choose(ReleaseChoice(profile: SyntheticProfile.id, label: SyntheticProfile.label, held: [.tel]))
        return (authorizer, asked)
    }

    /// The visit's kind makes the note and the summary.
    static let request = AuthorizationRequest(endpoint: endpoint, fields: [.tel], commitment: visit)

    @Test func theContentAskedForAndSignedOverIsReleasedAndRecorded() async throws {
        let (authorizer, asked) = authorizer { Self.answer($0, sent: [Self.summary, Self.note]) }
        let release = try await authorizer.authorize(Self.request)
        #expect(asked.kinds.withLock { $0 } == [[.note, .summary]])
        #expect(release.content(.note) == Self.note && release.content(.summary) == Self.summary)
        #expect(release.authorization.content == [.note, .summary] && authorizer.asked.last?.content == [.note, .summary])
        release.clear()
        #expect(release.content(.note) == nil)
    }

    @Test(arguments: [
        ("only the note", [note], nil),
        ("the note twice", [note, note], nil),
        ("a note with no words", [ReleasedContent(kind: .note, text: ""), summary], nil),
        ("signed over the note alone", [note, summary], [ReleaseContentKind.note]),
        ("signed over no content", [note, summary], []),
    ] as [(String, [ReleasedContent], [ReleaseContentKind]?)])
    func contentThatIsntExactlyWhatWasAskedAndSignedIsRefused(_ what: String, sent: [ReleasedContent], signed: [ReleaseContentKind]?) async throws {
        let (authorizer, _) = authorizer { Self.answer($0, sent: sent, signed: signed) }
        await #expect(throws: AuthorizationError.self, "\(what)") { _ = try await authorizer.authorize(Self.request) }
    }

    @Test func contentNoAskNamedIsRefusedAndAnAskWithoutContentSignsAsBefore() async throws {
        var makingNothing = Self.visit
        makingNothing.made = []
        let plain = AuthorizationRequest(endpoint: Self.endpoint, fields: [.tel], commitment: makingNothing)
        let (extra, _) = authorizer { Self.answer($0, sent: [Self.note]) }
        await #expect(throws: AuthorizationError.self) { _ = try await extra.authorize(plain) }
        let (none, asked) = authorizer { Self.answer($0, sent: []) }
        let release = try await none.authorize(plain)
        #expect(asked.kinds.withLock { $0 } == [[]] && release.authorization.content == nil && release.content(.note) == nil)
    }
}
