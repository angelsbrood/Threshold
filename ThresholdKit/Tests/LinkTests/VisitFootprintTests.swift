import Fields
import Foundation
@testable import Link
import Testing

/// Milestone 8, C5: the card of a visit behind a sign-in says how many pages the agent saw as
/// outlines, and which kinds of the person's own content the release carried, never the words.
struct VisitFootprintTests {
    static let visit = Commitment(facts: [
        Fact("Reason", .text("New concern or symptom"), origin: .chosen),
        Fact("Provider", .text("Dr. Ada Quillfeather"), origin: .site),
        Fact("When", .window(from: Date(timeIntervalSince1970: 1_800_000_000), to: Date(timeIntervalSince1970: 1_800_001_800), zone: "UTC"), origin: .chosen),
        Fact("Clinic", .party("Ferrowyn Clinic"), origin: .site),
    ], made: [Commitment.Made("Note", .note), Commitment.Made("Summary", .summary)])

    @Test("The pages outlined and a release's content kinds ride on the card, only when there are some; a card from before decodes without them")
    func pagesAndContentKinds() throws {
        let plain = FootprintTests.footprint()
        let before = String(decoding: try FootprintTests.body(FootprintTests.card(plain)), as: UTF8.self)
        #expect(!before.contains("outlinePages") && !before.contains("\"content\""), "a card without them is as before")

        var footprint = plain
        footprint.outlinePages = 9
        footprint.releases.append(.init(endpoint: "http://ferrowyn.threshold.test", profile: FootprintTests.two, fields: [.tel], fromDefault: [],
                                        commitment: Self.visit, approvedAt: Date(timeIntervalSince1970: 1_800_000_000), faceID: true,
                                        content: [.note, .summary]))
        let card = FootprintTests.card(footprint)
        let body = try FootprintTests.body(card)
        let decoded = try JSONDecoder().decode(LinkWire.Card.self, from: body)
        #expect(decoded == card)
        #expect(decoded.footprint?.outlinePages == 9)
        #expect(decoded.footprint?.committed.last?.content == [.note, .summary])
        #expect(decoded.footprint?.committed.first?.content == nil, "the order's release carried none")
    }

    @Test("An empty content list is written as none")
    func emptyIsNone() {
        let release = Footprint.Release(endpoint: "http://ferrowyn.threshold.test", profile: FootprintTests.two, fields: [.tel], fromDefault: [],
                                        commitment: Self.visit, approvedAt: Date(timeIntervalSince1970: 1_800_000_000), faceID: true, content: [])
        #expect(release.content == nil)
    }
}
