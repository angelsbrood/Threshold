import Envelope
import Fields
import Foundation
import Household
@testable import Link
import Testing

/// Milestone 6, item 5: the footprint on the card, and the tripwire's one exempt key path.
struct FootprintTests {
    static let one = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let two = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static var canary: String { SyntheticProfile.canaries[0] }

    static let order = Commitment.order([.init(what: "Plain white t-shirt", detail: "M", quantity: 1, unitMinor: 1800)],
                                     total: .init(minorUnits: 1800, currency: "USD"))

    static func footprint(brief: String = "Buy a plain white t-shirt in size M.", provider: String = "scripted") -> Footprint {
        Footprint(agents: [.init(provider: provider, brief: brief, wroteBrief: true, sawNoValue: true, steps: 4, seconds: 31)],
                  draw: .init(brief: [one], allowed: [one], profileSource: "answered"),
                  releases: [.init(endpoint: "http://shop.threshold.test", profile: two, fields: [.name, .email], fromDefault: [.email], commitment: order,
                                   approvedAt: Date(timeIntervalSince1970: 1_800_000_000), faceID: true)],
                  pushes: [.authorization], roomErased: true, checksPassed: true)
    }

    static func card(_ footprint: Footprint?, text: String = "buy a shirt") -> LinkWire.Card {
        LinkWire.Card(id: one, revision: 4, state: .completed, text: text, result: "1000", footprint: footprint)
    }

    static func body(_ frame: some WireFrame<LinkWire.FrameType>) throws -> Data {
        try FrameCodec.encode(frame).dropFirst(5)
    }

    // MARK: - On the wire

    @Test("The footprint rides on the card; a card without one reads and writes as before")
    func onTheCard() throws {
        let card = Self.card(Self.footprint())
        let decoded = try JSONDecoder().decode(LinkWire.Card.self, from: try Self.body(card))
        #expect(decoded == card)
        let text = String(decoding: try Self.body(card), as: UTF8.self)
        #expect(text.contains(#""footprint":{"agents":[{"brief":"Buy a plain white t-shirt in size M.","provider":"scripted","sawNoValue":true,"seconds":31,"steps":4,"wroteBrief":true}]"#))
        #expect(!text.contains("briefWithheld"), "written only when true")
        #expect(!String(decoding: try Self.body(Self.card(nil)), as: UTF8.self).contains("footprint"))
        // A card from before the footprint decodes with none.
        let old = #"{"id":"00000000-0000-0000-0000-000000000001","revision":2,"state":"completed"}"#
        #expect(try JSONDecoder().decode(LinkWire.Card.self, from: Data(old.utf8)).footprint == nil)
        // A newer Mac's push kind is left out, and the card kept; item 7's progress is known.
        let newer = #"{"id":"00000000-0000-0000-0000-000000000001","revision":2,"state":"completed","footprint":{"agents":[],"pushes":["question","progress","watch"],"roomErased":true,"checksPassed":true}}"#
        #expect(try JSONDecoder().decode(LinkWire.Card.self, from: Data(newer.utf8)).footprint?.pushes == [.question, .progress])
    }

    @Test("The release block is the signed one's, field for field (rule 7)")
    func theReleaseIsTheApproval() {
        let approval = Authorization(endpoint: "http://shop.threshold.test", fields: [.name, .email], profile: Self.two, fromDefault: [.email],
                                     commitment: Self.order, approvedAt: Date(timeIntervalSince1970: 1_800_000_000), method: .faceID,
                                     proof: .init(request: Self.one, nonce: Data(repeating: 1, count: 32), signature: Data([1])))
        let release = Footprint.Release(approval)
        #expect(release == Self.footprint().releases[0])
    }

    // MARK: - The tripwire's one exempt key path

    @Test("A value in a brief doesn't refuse the card: each end drops the brief and marks it withheld")
    func aValueInABriefIsDroppedNotRefused() throws {
        let card = Self.card(Self.footprint(brief: "Ship to \(Self.canary)."))
        #expect(LinkTripwire.profile.admits(card), "the brief is left to the ends' own check")
        let screened = LinkTripwire.profile.screened(card)
        #expect(screened.footprint?.agents[0].brief == nil && screened.footprint?.agents[0].briefWithheld == true)
        #expect(LinkTripwire.profile.admits(LinkWire.Card.frameType, body: try Self.body(screened)))
        // The rest of the footprint is kept.
        #expect(screened.footprint?.releases == card.footprint?.releases && screened.text == card.text)
        // A brief without a value is kept as it is.
        let clean = Self.card(Self.footprint())
        #expect(LinkTripwire.profile.screened(clean) == clean)
    }

    @Test("A value anywhere else in the card still refuses it: only the briefs are exempt")
    func aValueElsewhereStillRefuses() throws {
        #expect(!LinkTripwire.profile.admits(Self.card(Self.footprint(), text: "for \(Self.canary)")))
        #expect(!LinkTripwire.profile.admits(Self.card(Self.footprint(provider: Self.canary))), "an agent's other fields")
        var release = Self.footprint()
        release.releases[0].endpoint = "http://\(Self.canary)"
        #expect(!LinkTripwire.profile.admits(Self.card(release)), "the release block")
        // A key named "brief" outside an agent isn't exempt.
        let raw = #"{"id":"00000000-0000-0000-0000-000000000001","revision":1,"state":"completed","footprint":{"agents":[],"brief":"\#(Self.canary)","releases":[],"pushes":[],"roomErased":true,"checksPassed":true}}"#
        #expect(!LinkTripwire.profile.admits(.card, body: Data(raw.utf8)))
        // Nor is another frame's.
        let task = #"{"id":"00000000-0000-0000-0000-000000000001","source":"typed","text":"x","footprint":{"agents":[{"brief":"\#(Self.canary)"}]}}"#
        #expect(!LinkTripwire.profile.admits(.taskSubmit, body: Data(task.utf8)))
    }

    @Test("The phone's own tripwire, with the vault's digest, drops a brief holding a written value")
    func thePhonesDigestScreensTheBrief() throws {
        let written = "7/9 Pemberwick Lane"
        var digest = CheckDigest(key: CheckDigest.newKey())
        digest.set([.streetAddress: .text(written)], for: Self.two)
        let card = Self.card(Self.footprint(brief: "Send it to \(written) please"))
        #expect(LinkTripwire.profile.screened(card) == card, "the canaries alone don't know it")
        let screened = LinkTripwire.phone(CheckDigestBox(digest)).screened(card)
        #expect(screened.footprint?.agents[0].brief == nil && screened.footprint?.agents[0].briefWithheld == true)
    }

    @Test("An answer rides on the footprint, written only when there is one; the largest, with the longest briefs, fits the frame cap")
    func anAnswerRides() throws {
        var footprint = Self.footprint()
        footprint.releases = []
        footprint.answer = Answer(kind: .answer, host: "brook-help.threshold.test", subject: "Direct debit",
                                  rows: [TypedRow(label: "Payment day", value: "The 1st of each month")])
        let card = Self.card(footprint)
        #expect(try JSONDecoder().decode(LinkWire.Card.self, from: try Self.body(card)) == card)
        #expect(!String(decoding: try Self.body(Self.card(Self.footprint())), as: UTF8.self).contains(#""answer":"#))

        let long = String(repeating: "é", count: Answer.textLimit)
        let largest = Answer(kind: .answer, host: "brook-help.threshold.test", subject: long,
                             rows: Array(repeating: TypedRow(label: long, value: long), count: Answer.rowLimit + 5))
        #expect(largest.rows.count == Answer.rowLimit && largest.subject.utf8.count <= Answer.textLimit)
        #expect(largest.rows.allSatisfy { $0.label.utf8.count <= Answer.textLimit && $0.value.utf8.count <= Answer.textLimit })
        let agent = Footprint.Agent(provider: "claude", brief: String(repeating: "x", count: Footprint.briefLimit), wroteBrief: true,
                                    sawNoValue: true, steps: 40, seconds: 900)
        footprint.agents = [agent, agent, agent]
        footprint.answer = largest
        let wire = try FrameCodec.encode(Self.card(footprint, text: String(repeating: "x", count: 4000)))
        #expect(wire.count - 4 <= Int(LinkWire.maxFrameLength), "\(wire.count) bytes")
    }

    @Test("A long brief fits the frame cap")
    func aLongBriefFits() throws {
        let brief = String(repeating: "Buy a plain white t-shirt in size M. ", count: Footprint.briefLimit / 37 + 50)
        let agent = Footprint.Agent(provider: "claude", brief: brief, wroteBrief: true, sawNoValue: true, steps: 40, seconds: 900)
        #expect(agent.brief!.utf8.count <= Footprint.briefLimit && agent.briefCut)
        var footprint = Self.footprint()
        footprint.agents = [agent, agent, agent]
        let wire = try FrameCodec.encode(Self.card(footprint, text: String(repeating: "x", count: 4000)))
        #expect(wire.count - 4 <= Int(LinkWire.maxFrameLength))
    }
}
