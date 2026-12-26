import CommitmentSamples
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

    static let order = Commitment.shirt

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

    @Test("A reply's time and the thread it went on ride on the footprint, only when there are ones (milestone 7, A7)")
    func aReplyAndItsThread() throws {
        var footprint = Self.footprint()
        let before = String(decoding: try Self.body(Self.card(footprint)), as: UTF8.self)
        #expect(!before.contains("replied") && !before.contains("thread"), "a first turn's card is as before")
        footprint.replied = Date(timeIntervalSince1970: 1_800_000_060)
        footprint.thread = Self.two
        let card = Self.card(footprint)
        let decoded = try JSONDecoder().decode(LinkWire.Card.self, from: try Self.body(card))
        #expect(decoded == card)
        #expect(decoded.footprint?.replied == Date(timeIntervalSince1970: 1_800_000_060) && decoded.footprint?.thread == Self.two)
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

    @Test("The site's status after the commit and the stopped decided fact are facts (milestone 9, A1); a dialect-4 card's reply reads as one")
    func statusAndStop() throws {
        var footprint = Self.footprint()
        let reference = Fact("Bid number", .reference("QA-88213"), origin: .site)
        let state = Fact("Status", .option("Leading"), origin: .site)
        footprint.status = [reference, state]
        footprint.replied = Date(timeIntervalSince1970: 1_800_000_060.75)
        #expect(footprint.status == [reference, state, Fact("Replied", .time(Date(timeIntervalSince1970: 1_800_000_060), zone: "UTC"), origin: .site)],
                "a reply's time is a status fact, to the whole second")
        footprint.stop = Footprint.Stop(label: "Maximum bid", relation: .atMost)
        footprint.unconfirmed = "Day"
        footprint.shown = ["£52 a year"]
        footprint.lacking = [.tel, .postalCode]
        footprint.reached = .beforeTheLastStep
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = String(decoding: try encoder.encode(footprint), as: UTF8.self)
        #expect(json.contains(#""status":[{"label":"Bid number","origin":"site","reference":"QA-88213"},{"label":"Status","option":"Leading","origin":"site"},{"label":"Replied","origin":"site","time":{"at":"2027-01-15T08:01:00Z","zone":"UTC"}}]"#))
        #expect(json.contains(#""stop":{"label":"Maximum bid","relation":"atMost"}"#) && json.contains(#""unconfirmed":"Day""#) && json.contains(#""shown":["£52 a year"]"#) && json.contains(#""reached":"before-the-last-step""#) && json.contains(#""lacking":["tel","postal-code"]"#) && !json.contains(#""replied""#))
        let card = Self.card(footprint)
        #expect(try JSONDecoder().decode(LinkWire.Card.self, from: try Self.body(card)) == card)
        footprint.replied = nil
        #expect(footprint.status == [reference, state])
        footprint.status = nil
        footprint.stop = nil
        footprint.unconfirmed = nil
        footprint.lacking = nil
        footprint.shown = nil
        footprint.reached = nil
        let plain = String(decoding: try encoder.encode(footprint), as: UTF8.self)
        #expect(!plain.contains("status") && !plain.contains("stop") && !plain.contains("unconfirmed") && !plain.contains("shown") && !plain.contains("lacking") && !plain.contains("reached"), "written only when there are some")
        // How far it got, in a word this build doesn't know (a newer Mac's), is left out, and the card stays.
        var newer = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.footprint())) as? [String: Any])
        newer["reached"] = "some-step"
        #expect(try JSONDecoder().decode(Footprint.self, from: JSONSerialization.data(withJSONObject: newer)) == Self.footprint())
        // A card kept from dialect 4: its reply's time reads as the status fact.
        var kept = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.footprint())) as? [String: Any])
        kept["replied"] = Date(timeIntervalSince1970: 1_800_000_060).timeIntervalSinceReferenceDate
        let read = try JSONDecoder().decode(Footprint.self, from: JSONSerialization.data(withJSONObject: kept))
        #expect(read.replied == Date(timeIntervalSince1970: 1_800_000_060) && read.status?.count == 1)
        // A site's words are never more than a card can hold, however many a run found.
        footprint.shown = Array(repeating: String(repeating: "a", count: 900), count: 20)
        #expect(footprint.shown?.count == Footprint.mostShown && footprint.shown?.allSatisfy { $0.count == Footprint.shownLimit } == true)
    }

    @Test("A sign-in's release is told by its fields, whatever its commitment (milestone 9, A1)")
    func signInsByFields() {
        var footprint = Self.footprint()
        let signIn = Footprint.Release(endpoint: "http://ferrowyn.threshold.test", profile: Self.one, fields: [.currentPassword, .username], fromDefault: [],
                                       commitment: Commitment(site: "Ferrowyn Clinic", facts: []), approvedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                       faceID: true)
        let code = Footprint.Release(endpoint: "http://ferrowyn.threshold.test", profile: Self.one, fields: [.oneTimeCode], fromDefault: [],
                                     commitment: Commitment(site: "Ferrowyn Clinic", facts: []), approvedAt: Date(timeIntervalSince1970: 1_800_000_001),
                                     faceID: true)
        footprint.releases = [signIn, code] + footprint.releases
        #expect(footprint.signIns == [signIn, code] && footprint.committed == Array(footprint.releases.suffix(1)))
    }

    @Test("The card tells a site's sign-ins together: signed in only where the site went on behind them, else what it was given: all of it, the name alone or nothing; one from before is told as it was (milestone 9)")
    func signInsTold() {
        let whole: [AutofillField] = [.currentPassword, .username]
        func told(_ filled: [[AutofillField]?], at sites: [String] = [], signedIn: Bool?) -> [Footprint.SignInTold.Use] {
            var footprint = Self.footprint()
            footprint.releases = filled.enumerated().map { place, filled in
                var release = Footprint.Release(endpoint: sites.isEmpty ? "http://ferrowyn.threshold.test" : sites[place], profile: Self.one, fields: whole, fromDefault: [],
                                                commitment: nil, approvedAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(place)), faceID: true)
                (release.filled, release.signedIn) = (filled, signedIn)
                return release
            }
            return footprint.signInsTold.map(\.use)
        }
        #expect(told([whole], signedIn: true) == [.signedIn] && told([whole], signedIn: false) == [.given])
        #expect(told([nil], signedIn: nil) == [.signedIn] && told([], signedIn: nil) == [])
        #expect(told([[.username]], signedIn: false) == [.nameAlone] && told([[]], signedIn: false) == [.unused] && told([[.username], []], signedIn: false) == [.nameAlone])
        // The name from one approval, the password from the next; a code after both; and a second
        // approval that nothing came of.
        for filled in [[[.username], [.currentPassword]], [whole, [.oneTimeCode]], [whole, []]] as [[[AutofillField]?]] {
            #expect(told(filled, signedIn: true) == [.signedIn] && told(filled, signedIn: false) == [.given])
        }
        #expect(told([[.username], whole], at: ["http://a.test", "http://b.test"], signedIn: true) == [.nameAlone, .signedIn])
    }

    @Test("A sign-in's release keeps which of its fields the site's pages got, and one from before that says nothing of it (milestone 9)")
    func whatASignInUsed() throws {
        var release = Footprint.Release(endpoint: "http://ferrowyn.threshold.test", profile: Self.one, fields: [.currentPassword, .username], fromDefault: [],
                                        commitment: nil, approvedAt: Date(timeIntervalSince1970: 1_800_000_000), faceID: true)
        let before = try JSONEncoder().encode(release)
        #expect(!["filled", "signedIn"].contains { String(decoding: before, as: UTF8.self).contains($0) })
        let kept = try JSONDecoder().decode(Footprint.Release.self, from: before)
        #expect(kept.filled == nil && kept.signedIn == nil)
        for filled in [[], [.username], [.currentPassword, .username]] as [[AutofillField]] {
            (release.filled, release.signedIn) = (filled, filled.count == 2)
            #expect(try JSONDecoder().decode(Footprint.Release.self, from: JSONEncoder().encode(release)) == release)
        }
    }

    @Test("An answer is the site's facts (milestone 9, A1): any other key or origin is refused, and a kept answer's rows read as texts")
    func anAnswersFacts() throws {
        let answer = Answer(host: "brook-help.threshold.test", subject: "Direct debit", facts: [
            Fact("Payment day", .date(CalendarDay(year: 2027, month: 1, day: 1)!), origin: .site),
            Fact("Amount", .money(Money(minorUnits: 4250, currency: "GBP")), origin: .site),
        ])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = String(decoding: try encoder.encode(answer), as: UTF8.self)
        #expect(json == #"{"facts":[{"date":"2027-01-01","label":"Payment day","origin":"site"},{"label":"Amount","money":{"currency":"GBP","minorUnits":4250},"origin":"site"}],"host":"brook-help.threshold.test","subject":"Direct debit"}"#)
        #expect(try JSONDecoder().decode(Answer.self, from: Data(json.utf8)) == answer)
        #expect(answer.facts.map(\.description) == ["Payment day: 2027-01-01", "Amount: £42.50"])
        #expect(answer.description == "Direct debit, 2 rows from brook-help.threshold.test")
        for broken in [
            #"{"facts":[],"host":"h","subject":"s","kind":"answer"}"#,
            #"{"facts":[{"label":"Amount","origin":"chosen","text":"x"}],"host":"h","subject":"s"}"#,
            #"{"facts":[{"label":"Amount","origin":"site","text":"x","rows":1}],"host":"h","subject":"s"}"#,
            #"{"host":"h","kind":"answer","rows":[{"label":"Payment day","value":"The 1st"}],"subject":"s"}"#,
        ] {
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(Answer.self, from: Data(broken.utf8)) }
        }
        let kept = #"{"host":"brook-help.threshold.test","kind":"answer","rows":[{"label":"Payment day","value":"The 1st"}],"subject":"Direct debit"}"#
        let decoder = JSONDecoder()
        decoder.userInfo[.keptCommitments] = true
        #expect(try decoder.decode(Answer.self, from: Data(kept.utf8)).facts == [Fact("Payment day", .text("The 1st"), origin: .site)])
    }

    @Test("An answer rides on the footprint, written only when there is one; the largest, with the longest briefs, fits the frame cap")
    func anAnswerRides() throws {
        var footprint = Self.footprint()
        footprint.releases = []
        footprint.answer = Answer(host: "brook-help.threshold.test", subject: "Direct debit", words: [("Payment day", "The 1st of each month")])
        let card = Self.card(footprint)
        #expect(try JSONDecoder().decode(LinkWire.Card.self, from: try Self.body(card)) == card)
        #expect(!String(decoding: try Self.body(Self.card(Self.footprint())), as: UTF8.self).contains(#""answer":"#))

        let long = String(repeating: "é", count: Answer.textLimit)
        let largest = Answer(host: "brook-help.threshold.test", subject: long, words: Array(repeating: (long, long), count: Answer.rowLimit + 5))
        #expect(largest.facts.count == Answer.rowLimit && largest.subject.utf8.count <= Answer.textLimit)
        #expect(largest.facts.allSatisfy { $0.label.utf8.count <= Answer.textLimit && $0.value.shown.utf8.count <= Answer.textLimit })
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

    // MARK: - Several agents (milestone 7, A2)

    @Test("An agent's role, engine, side and own seconds ride on the card, and a card from before decodes without them")
    func agentFields() throws {
        let agent = Footprint.Agent(provider: "claude", brief: "Buy a plain white t-shirt in size M.", wroteBrief: true, sawNoValue: true, steps: 4, seconds: 31,
                                    role: "planner", engine: "claude", inside: false, ownSeconds: 6)
        var footprint = Self.footprint()
        footprint.agents.append(agent)
        let card = Self.card(footprint)
        let body = try Self.body(card)
        let back = try JSONDecoder().decode(LinkWire.Card.self, from: body)
        #expect(back == card)
        let text = String(decoding: body, as: UTF8.self)
        #expect(text.contains(#""engine":"claude","inside":false,"ownSeconds":6,"provider":"claude","role":"planner""#))
        // The first agent, made the old way, writes none of them: its bytes are milestone 6's.
        #expect(text.contains(#"{"agents":[{"brief":"Buy a plain white t-shirt in size M.","provider":"scripted","sawNoValue":true,"seconds":31,"steps":4,"wroteBrief":true}"#))
        let old = #"{"provider":"claude","wroteBrief":true,"sawNoValue":true,"steps":4,"seconds":31}"#
        let decoded = try JSONDecoder().decode(Footprint.Agent.self, from: Data(old.utf8))
        #expect(decoded.role == nil && decoded.engine == nil && decoded.inside == nil && decoded.ownSeconds == nil)
    }

    @Test("Short briefs keep their length; long ones share what's left of the budget")
    func briefsShareTheBudget() {
        let short = Footprint.Agent(provider: "scripted", brief: "Buy socks.", wroteBrief: true, sawNoValue: true, steps: 1, seconds: 1)
        let long = Footprint.Agent(provider: "claude", brief: String(repeating: "a", count: Footprint.briefLimit), wroteBrief: true, sawNoValue: true, steps: 1, seconds: 1)
        let shared = Footprint.sharingBriefs([short, long, long, long])
        #expect(shared[0] == short)
        let lengths = shared.dropFirst().map { Footprint.encodedLength($0.brief!) }
        #expect(lengths.allSatisfy { $0 <= (Footprint.briefBudget - Footprint.encodedLength("Buy socks.")) / 3 } && shared.dropFirst().allSatisfy { $0.briefCut })
        #expect(Footprint.sharingBriefs([short, long]) == [short, long], "under the budget, nothing is cut")
    }

    @Test("The ledger's held rules ride on the card (milestone 7, A6): written only when checked, and a card from before decodes with none")
    func theHeldRules() throws {
        var footprint = Self.footprint()
        #expect(!String(decoding: try JSONEncoder().encode(footprint), as: UTF8.self).contains("held"))
        footprint.held = ["address-and-browsing"]
        let decoded = try JSONDecoder().decode(Footprint.self, from: try JSONEncoder().encode(footprint))
        #expect(decoded.held == ["address-and-browsing"] && decoded == footprint)
        footprint.held = []
        #expect(try JSONDecoder().decode(Footprint.self, from: try JSONEncoder().encode(footprint)).held == [])
    }

    @Test("The largest card fits the frame cap: six agents, each brief at the limit in characters the wire escapes")
    func theLargestCardFits() throws {
        // A quote takes two bytes on the wire, a control character six.
        let escaped = String(repeating: "\"\u{01}\n", count: Footprint.briefLimit / 3)
        let roles = ["planner", "researcher", "buyer", "executor", "overseer", "researcher"]
        let agents = roles.map {
            Footprint.Agent(provider: "claude", brief: escaped, wroteBrief: true, sawNoValue: true, steps: 400, seconds: 99_999,
                            role: $0, engine: "Qwen4-35B-A3B-oQ4e-mtp", inside: false, ownSeconds: 99_999)
        }
        let entries = (0..<40).map { _ in UUID() }
        let release = Footprint.Release(endpoint: "http://book.threshold.test", profile: Self.two, fields: Array(AutofillField.allCases), fromDefault: Array(AutofillField.allCases),
                                        commitment: Self.order, approvedAt: Date(timeIntervalSince1970: 1_800_000_000), faceID: true)
        let footprint = Footprint(agents: agents, draw: .init(brief: entries, allowed: entries, profileSource: "answered"),
                                  releases: [release, release, release], pushes: [.authorization, .authorization], roomErased: true, checksPassed: true)
        var withAChoice = footprint
        withAChoice.choice = Footprint.Choice(shown: 3, dropped: 3, topPriceCents: Int.max, picked: true)
        #expect(try FrameCodec.encode(Self.card(withAChoice, text: String(repeating: "\u{01}", count: 2000))).count - 4 <= Int(LinkWire.maxFrameLength))
        let wire = try FrameCodec.encode(Self.card(footprint, text: String(repeating: "\u{01}", count: 2000)))
        #expect(wire.count - 4 <= Int(LinkWire.maxFrameLength))
        // Each brief is the longest beginning that fits its share: within a character of it.
        let share = Footprint.briefBudget / roles.count
        #expect(footprint.agents.allSatisfy { $0.briefCut && (share - 6...share).contains(Footprint.encodedLength($0.brief!)) },
                "\(footprint.agents.map { Footprint.encodedLength($0.brief!) }) against \(share)")
        // Set afterwards, the agents share it too.
        var later = Self.footprint()
        later.agents = agents
        let laterWire = try FrameCodec.encode(Self.card(later))
        #expect(laterWire.count - 4 <= Int(LinkWire.maxFrameLength))
    }

    @Test("Every part at once fits the frame cap: six agents' escaped briefs, the largest answer in escaped characters, a choice and the ledger's ids")
    func everyPartAtOnceFits() throws {
        let escaped = String(repeating: "\"\u{01}\n", count: Footprint.briefLimit / 3)
        let agents = (0..<6).map { _ in
            Footprint.Agent(provider: "claude", brief: escaped, wroteBrief: true, sawNoValue: true, steps: 400, seconds: 99_999,
                            role: "researcher", engine: "Qwen4-35B-A3B-oQ4e-mtp", inside: false, ownSeconds: 99_999)
        }
        let control = String(repeating: "\u{01}", count: Answer.textLimit)
        let largest = Answer(host: "brook-help.threshold.test", subject: control, words: Array(repeating: (control, control), count: Answer.rowLimit))
        let answerLength = try JSONEncoder().encode(largest).count
        let entries = (0..<40).map { _ in UUID() }
        let release = Footprint.Release(endpoint: "http://book.threshold.test", profile: Self.two, fields: Array(AutofillField.allCases), fromDefault: Array(AutofillField.allCases),
                                        commitment: Self.order, approvedAt: Date(timeIntervalSince1970: 1_800_000_000), faceID: true)
        func fits(_ footprint: Footprint) throws {
            let wire = try FrameCodec.encode(Self.card(footprint, text: String(repeating: "\u{01}", count: 2000)))
            #expect(wire.count - 4 <= Int(LinkWire.maxFrameLength), "\(wire.count) bytes")
            // The briefs share what the answer leaves of the budget, each within a character of its share.
            let briefs = footprint.agents.map { Footprint.encodedLength($0.brief!) }
            let share = (Footprint.briefBudget - answerLength) / agents.count
            #expect(briefs.allSatisfy { (share - 6...share).contains($0) }, "\(briefs) against \(share)")
        }
        var footprint = Footprint(agents: agents, draw: .init(brief: entries, allowed: entries, profileSource: "answered"),
                                  releases: [release, release, release], pushes: [.authorization, .authorization], roomErased: true, checksPassed: true,
                                  answer: largest)
        footprint.choice = Footprint.Choice(shown: 3, dropped: 3, topPriceCents: Int.max, picked: true)
        footprint.held = ["address-and-browsing", "identity-and-calendar", "contact-and-browsing"]
        try fits(footprint)
        // An answer set afterwards takes its room from the briefs too.
        var later = footprint
        later.answer = nil
        later.agents = agents
        later.answer = largest
        try fits(later)
    }
}
