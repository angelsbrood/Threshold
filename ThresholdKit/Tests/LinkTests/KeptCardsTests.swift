import Fields
import Foundation
@testable import Link
import Testing

/// Milestone 9, A5: the cards a phone kept outlive a change to how a commitment is written.
struct KeptCardsTests {
    private struct Kept: Codable, Equatable {
        var card: LinkWire.Card
        var seen: Date
    }

    /// `card` as an older version kept it: its first release's commitment as `commitment`, by
    /// default a form this version can't read.
    private static func older(_ card: LinkWire.Card, seen: Date, commitment: [String: Any] = ["facts": [], "aFormFromBefore": true]) throws -> [String: Any] {
        var kept = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(Kept(card: card, seen: seen))) as? [String: Any])
        var body = try #require(kept["card"] as? [String: Any]), footprint = try #require(body["footprint"] as? [String: Any])
        var releases = try #require(footprint["releases"] as? [[String: Any]])
        releases[0]["commitment"] = commitment
        footprint["releases"] = releases
        body["footprint"] = footprint
        kept["card"] = body
        return kept
    }

    @Test("A kept list keeps every card it can: an unreadable commitment is none on its release, and a card that can't be read is left out alone")
    func oneAtATime() throws {
        let seen = Date(timeIntervalSince1970: 1_800_000_000)
        let card = FootprintTests.card(FootprintTests.footprint())
        let whole = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Kept(card: card, seen: seen)))
        let list = try JSONSerialization.data(withJSONObject: [whole, try Self.older(card, seen: seen), ["card": "not one"]])
        let read = try KeptCards.read(Kept.self, from: list)
        #expect(read.kept.count == 2 && read.unread == 1)
        #expect(read.kept.first == Kept(card: card, seen: seen) && card.footprint?.releases.first?.commitment == .shirt)
        // The older one's release has no commitment, and the rest of the card is as it was.
        var without = card
        without.footprint?.releases[0].commitment = nil
        #expect(read.kept.last == Kept(card: without, seen: seen))
        // Control: read as one list, nothing is kept; and it isn't a list at all, so it throws.
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([Kept].self, from: list) }
        #expect(throws: DecodingError.self) { try KeptCards.read(Kept.self, from: Data("{}".utf8)) }
    }

    @Test("A card kept in an earlier version's form still shows what it released: its commitment is read into the facts, with no kind")
    func earlierForms() throws {
        let seen = Date(timeIntervalSince1970: 1_800_000_000)
        let card = FootprintTests.card(FootprintTests.footprint())
        let line: [String: Any] = ["what": "Plain white t-shirt", "detail": "M", "quantity": 1], total: [String: Any] = ["currency": "USD", "minorUnits": 1800]
        let forms: [[String: Any]] = [["kind": "order", "parts": [["role": "line", "line": line], ["role": "total", "money": total]]],
                                      ["kind": "order", "lines": [line], "total": total],
                                      ["kind": "order", "facts": [["label": "Item", "origin": "chosen", "text": "Plain white t-shirt"]]]]
        let list = try forms.map { form in
            try Self.older(card, seen: seen, commitment: form)
        }
        let read = try KeptCards.read(Kept.self, from: JSONSerialization.data(withJSONObject: list))
        #expect(read.unread == 0)
        let commitments = read.kept.compactMap { $0.card.footprint?.releases.first?.commitment }
        try #require(commitments.count == 3)
        #expect(commitments[0] == commitments[1] && commitments[0].facts.map(\.label) == ["Item", "Detail", "Quantity", "Total"])
        #expect(commitments[2] == Commitment(facts: [Fact("Item", .text("Plain white t-shirt"), origin: .chosen)]))
    }

    @Test("On the wire a card whose release holds an unreadable commitment is refused, as before")
    func theWireStaysStrict() throws {
        let older = try Self.older(FootprintTests.card(FootprintTests.footprint()), seen: Date(timeIntervalSince1970: 0))
        let body = try JSONSerialization.data(withJSONObject: try #require(older["card"]))
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(LinkWire.Card.self, from: body) }
    }
}
