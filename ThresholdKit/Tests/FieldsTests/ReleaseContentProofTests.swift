import CryptoKit
import Fields
import Foundation
import Testing

/// The person's own content in a release (milestone 8, C5): since `threshold-release/7`
/// (milestone 9, A1) what the commitment has the phone make, each under the site's label, signed
/// with the commitment's facts and never its words; a commitment that makes nothing signs a count
/// of none.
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

    static func visit(making made: [Commitment.Made]) -> Commitment {
        var visit = visit
        visit.made = made
        return visit
    }

    static func message(_ made: [Commitment.Made]) -> Data {
        ReleaseProof.message(request: request, profile: profile, nonce: nonce, endpoint: "http://ferrowyn.test", fields: [.tel], fromDefault: [],
                             commitment: visit(making: made), approvedAt: approvedAt)
    }

    static let asked = [Commitment.Made("A note for the clinic", .note), Commitment.Made("Attach a file", .summary)]

    @Test func aVisitMadeByItsKindMakesTheNoteAndSummary() {
        #expect(Self.visit.made == [Commitment.Made("Note", .note), Commitment.Made("Summary", .summary)])
        #expect(AuthorizationRequest(endpoint: "http://ferrowyn.test", fields: [.tel], commitment: Self.visit).content == [.note, .summary])
    }

    @Test func whatsMadeFollowsTheFactsEachUnderItsLabel() {
        let none = Self.message([])
        let made = Self.message(Self.asked)
        // Both end with the made count, its pieces, and the time's 8 bytes.
        let shared = none.count - 4 - 8
        #expect(made.prefix(shared) == none.prefix(shared))
        #expect(none.dropFirst(shared).prefix(4) == Data([0, 0, 0, 0]))
        var pieces = Data([0, 0, 0, 2])
        pieces += [0, 0, 0, 21] + Data("A note for the clinic".utf8) + [0, 0, 0, 4] + Data("note".utf8)
        pieces += [0, 0, 0, 13] + Data("Attach a file".utf8) + [0, 0, 0, 7] + Data("summary".utf8)
        #expect(made.dropFirst(shared).dropLast(8) == pieces)
        #expect(made.suffix(8) == none.suffix(8))
        // The site's label is signed, and the order the site gives.
        #expect(Self.message([Commitment.Made("Your note", .note)]) != Self.message([Commitment.Made("A note", .note)]))
        #expect(Self.message(Self.asked) != Self.message(Self.asked.reversed()))
        #expect(Self.message([Commitment.Made("Note", .note)]) != Self.message([Commitment.Made("Note", .summary)]))
    }

    @Test func aSignatureOverWhatsMadeVerifiesOnlyWithIt() throws {
        let key = P256.Signing.PrivateKey()
        let signature = try key.signature(for: Self.message(Self.asked)).derRepresentation
        func verify(_ made: [Commitment.Made]) -> Bool {
            ReleaseProof.verify(signature: signature, releaseKey: key.publicKey.x963Representation, request: Self.request, profile: Self.profile,
                                nonce: Self.nonce, endpoint: "http://ferrowyn.test", fields: [.tel], fromDefault: [], commitment: Self.visit(making: made),
                                approvedAt: Self.approvedAt)
        }
        #expect(verify(Self.asked))
        #expect(!verify([]) && !verify([Self.asked[0]]) && !verify([Self.asked[1]]) && !verify(Self.asked.reversed()))
    }

    @Test func theRequestNamesTheKindsSortedAndOnceAndContentIsNeverPrinted() {
        let request = AuthorizationRequest(endpoint: "http://ferrowyn.test", fields: [.tel],
                                           commitment: Self.visit(making: [Self.asked[1], Self.asked[0], Commitment.Made("Another note", .note)]))
        #expect(request.content == [.note, .summary])
        #expect(AuthorizationRequest(endpoint: "http://ferrowyn.test", fields: [.tel], commitment: Self.visit(making: [])).content.isEmpty)
        let piece = ReleasedContent(kind: .note, text: "Headaches on about 6 days a month.")
        #expect(String(describing: piece) == "‹released note, 34 bytes›" && String(reflecting: piece) == "‹released note, 34 bytes›")
        #expect(!String(describing: [piece]).contains("Headaches") && Mirror(reflecting: piece).children.isEmpty)
    }

    @Test func theVisitKindTakesTheNoteAndSummaryAndNoOtherKindDoes() {
        #expect(Commitment.Kind.visit.descriptor?.content == [.note, .summary])
        for kind in CommitmentKinds.builtIn.map(\.kind) {
            #expect(kind.descriptor?.content == nil)
            #expect(Commitment(kind: kind, parts: []).made.isEmpty)
        }
        #expect(!CommitmentKinds.builtIn.map(\.kind).contains(.visit))
    }

    @Test func aMadeThingDecodesStrictly() throws {
        let made = try JSONDecoder().decode(Commitment.Made.self, from: Data(#"{"label":"Attach a file","made":"summary"}"#.utf8))
        #expect(made == Self.asked[1])
        for broken in [#"{"label":"Attach a file","made":"summary","words":"x"}"#, #"{"label":"  ","made":"note"}"#,
                       #"{"label":"Attach a file","made":"photo"}"#, #"{"made":"note"}"#] {
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(Commitment.Made.self, from: Data(broken.utf8)) }
        }
    }
}
