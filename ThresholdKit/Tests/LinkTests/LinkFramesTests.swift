import Envelope
import Fields
import Foundation
import Grants
import Household
@testable import Link
import Testing

/// Item 5's frames: their bytes, who may send each and where, the tripwire, and the cap.
struct LinkFramesTests {
    static let one = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let two = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static let three = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    static let four = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!

    /// A compartment of one entry and one profile, for the context's frames.
    static let compartment = Compartment(
        entries: [Compartment.Entry(id: four, text: "No wool.", kind: .avoid, sensitive: true, written: Date(timeIntervalSinceReferenceDate: 2), profile: three)],
        profiles: [Compartment.Profile(id: three, label: "Home", fields: [.name, .email])], defaultProfile: three, heldBack: 1)

    static func body(_ frame: some WireFrame<LinkWire.FrameType>) throws -> String {
        let wire = try FrameCodec.encode(frame)
        #expect(wire[4] == type(of: frame).frameType.rawValue)
        return String(decoding: wire.dropFirst(5), as: UTF8.self)
    }

    // MARK: - Bytes

    @Test func tasksOnTheWire() throws {
        #expect(try Self.body(LinkWire.TaskSubmit(id: Self.one, text: "buy", source: .typed))
            == #"{"id":"00000000-0000-0000-0000-000000000001","source":"typed","text":"buy"}"#)
        #expect(try Self.body(LinkWire.TaskSubmit(id: Self.one, text: "buy", source: .intent)).contains(#""source":"intent""#))
        #expect(try Self.body(LinkWire.TaskAccepted(id: Self.one)) == #"{"id":"00000000-0000-0000-0000-000000000001"}"#)
        #expect(try Self.body(LinkWire.TaskCancel(id: Self.one)) == #"{"id":"00000000-0000-0000-0000-000000000001"}"#)
    }

    @Test func cardsOnTheWire() throws {
        #expect(try Self.body(LinkWire.CardsSubscribe(held: [.init(id: Self.one, revision: 3)]))
            == #"{"held":[{"id":"00000000-0000-0000-0000-000000000001","revision":3}]}"#)
        #expect(try Self.body(LinkWire.Card(id: Self.one, revision: 2, state: .waitingForYou))
            == #"{"id":"00000000-0000-0000-0000-000000000001","revision":2,"state":"waiting-for-you"}"#)
        #expect(try Self.body(LinkWire.Card(id: Self.one, revision: 5, state: .completed, provider: "scripted", plan: "p", result: "1000", detail: "d"))
            == #"{"detail":"d","id":"00000000-0000-0000-0000-000000000001","plan":"p","provider":"scripted","result":"1000","revision":5,"state":"completed"}"#)
        #expect(try Self.body(LinkWire.Card(id: Self.one, revision: 1, state: .accepted, text: "buy oat milk"))
            == #"{"id":"00000000-0000-0000-0000-000000000001","revision":1,"state":"accepted","text":"buy oat milk"}"#)
        // The reason in the person's terms (milestone 6), by its name; nil leaves it out, above.
        #expect(try Self.body(LinkWire.Card(id: Self.one, revision: 3, state: .refused, reason: .noFaceID))
            == #"{"id":"00000000-0000-0000-0000-000000000001","reason":"no-face-id","revision":3,"state":"refused"}"#)
        #expect(LinkWire.CardState.allCases.map(\.rawValue) == ["accepted", "working", "waiting-for-you", "completed", "refused", "failed", "cancelled"])
        #expect(LinkWire.CardState.allCases.filter(\.isFinal) == [.completed, .refused, .failed, .cancelled])
    }

    /// A reason from a newer Mac that this build doesn't know reads as `other`, so its card
    /// still decodes; every known reason reads as itself.
    @Test func anUnknownStopReasonReadsAsOther() throws {
        let newer = Data(#"{"id":"00000000-0000-0000-0000-000000000001","reason":"a-reason-from-later","revision":3,"state":"failed"}"#.utf8)
        #expect(try JSONDecoder().decode(LinkWire.Card.self, from: newer).reason == .other)
        for reason in StopReason.allCases {
            let card = LinkWire.Card(id: Self.one, revision: 1, state: .failed, reason: reason)
            #expect(try JSONDecoder().decode(LinkWire.Card.self, from: JSONEncoder().encode(card)).reason == reason)
        }
        #expect(Set(StopReason.allCases.map(\.rawValue)).count == StopReason.allCases.count)
    }

    @Test func authorizationOnTheWire() throws {
        let ask = LinkWire.AuthorizationAsk(request: Self.one, task: Self.two, endpoint: "http://shop.threshold.test", fields: [.email, .name],
                                            profile: Self.three, label: "Studio", fromDefault: [.email], commitment: .shirt, nonce: Data([1, 2, 3]),
                                            expires: Date(timeIntervalSinceReferenceDate: 0))
        #expect(try Self.body(ask)
            == #"{"commitment":{"kind":"order","parts":[{"line":{"detail":"M","quantity":1,"unitMinor":1800,"what":"Plain white t-shirt"},"role":"line"},{"money":{"currency":"USD","minorUnits":1800},"role":"total"}]},"endpoint":"http:\/\/shop.threshold.test","expires":0,"fields":["email","name"],"fromDefault":["email"],"label":"Studio","nonce":"AQID","profile":"00000000-0000-0000-0000-000000000003","request":"00000000-0000-0000-0000-000000000001","task":"00000000-0000-0000-0000-000000000002"}"#)
        // An older Mac's ask, without the commitment, doesn't decode: the phone then refuses the
        // frame. Dialect 1's ask, with an order, doesn't either (milestone 6 breadth). Dialect
        // 2's commitment, its first kinds' fields, reads as the same parts (a card kept on the
        // phone), though a dialect-2 peer is refused at `Hello`.
        var older = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(ask)) as? [String: Any])
        #expect(try JSONDecoder().decode(LinkWire.AuthorizationAsk.self, from: JSONSerialization.data(withJSONObject: older)) == ask)
        older["commitment"] = ["kind": "order", "lines": [["what": "Plain white t-shirt", "detail": "M", "quantity": 1, "unitMinor": 1800]],
                               "total": ["currency": "USD", "minorUnits": 1800]]
        #expect(try JSONDecoder().decode(LinkWire.AuthorizationAsk.self, from: JSONSerialization.data(withJSONObject: older)) == ask)
        older["commitment"] = nil
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(LinkWire.AuthorizationAsk.self, from: JSONSerialization.data(withJSONObject: older)) }
        older["order"] = ["lines": [["name": "Plain white t-shirt", "quantity": 1, "size": "M", "unitMinor": 1800]], "total": ["currency": "USD", "minorUnits": 1800]]
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(LinkWire.AuthorizationAsk.self, from: JSONSerialization.data(withJSONObject: older)) }
        #expect(try Self.body(LinkWire.AuthorizationDecline(request: Self.one, reason: "not now"))
            == #"{"reason":"not now","request":"00000000-0000-0000-0000-000000000001"}"#)
        let release = LinkWire.Release(request: Self.one, profile: Self.three, fromDefault: [.ccExp], approvedAt: Date(timeIntervalSinceReferenceDate: 1),
                                       signature: Data([9]),
                                       values: [.init(field: .name, value: .text("x")), .init(field: .ccExp, value: .month(year: 2030, month: 4))])
        #expect(try Self.body(release)
            == #"{"approvedAt":1,"fromDefault":["cc-exp"],"profile":"00000000-0000-0000-0000-000000000003","request":"00000000-0000-0000-0000-000000000001","signature":"CQ==","values":[{"field":"name","value":{"text":{"_0":"x"}}},{"field":"cc-exp","value":{"month":{"month":4,"year":2030}}}]}"#)
        #expect(try Self.body(LinkWire.ReleaseCleared(request: Self.one, heldMilliseconds: 840))
            == #"{"heldMilliseconds":840,"request":"00000000-0000-0000-0000-000000000001"}"#)
        #expect(try Self.body(LinkWire.AuthorizationWithdrawn(request: Self.one, because: .taskEnded))
            == #"{"because":"task-ended","request":"00000000-0000-0000-0000-000000000001"}"#)
        #expect([LinkWire.WithdrawnBecause.expired, .cancelled].map(\.rawValue) == ["expired", "cancelled"])
    }

    /// The context's frames (milestone 5, item 2): ids, entries and labels, never a value.
    @Test func contextOnTheWire() throws {
        #expect(try Self.body(LinkWire.ContextAsk(request: Self.one, task: Self.two, expires: Date(timeIntervalSinceReferenceDate: 30)))
            == #"{"expires":30,"request":"00000000-0000-0000-0000-000000000001","task":"00000000-0000-0000-0000-000000000002"}"#)
        #expect(try Self.body(LinkWire.ContextGrant(request: Self.one, compartment: Self.compartment))
            == #"{"compartment":{"defaultProfile":"00000000-0000-0000-0000-000000000003","entries":[{"id":"00000000-0000-0000-0000-000000000004","kind":"avoid","profile":"00000000-0000-0000-0000-000000000003","sensitive":true,"text":"No wool.","written":2}],"heldBack":1,"profiles":[{"fields":["email","name"],"id":"00000000-0000-0000-0000-000000000003","label":"Home"}]},"request":"00000000-0000-0000-0000-000000000001"}"#)
        #expect(try Self.body(LinkWire.ContextGrant(request: Self.one, unavailable: .tooLarge))
            == #"{"request":"00000000-0000-0000-0000-000000000001","unavailable":"too-large"}"#)
        #expect(Unavailability.allCases.map(\.rawValue) == ["vault-unreadable", "too-large", "label", "tripwire"])
        let question = Household.DrawQuestion(profiles: [Self.three], sensitive: [Self.four])
        #expect(try Self.body(LinkWire.DrawQuestion(request: Self.one, task: Self.two, question: question, expires: Date(timeIntervalSinceReferenceDate: 300)))
            == #"{"expires":300,"profiles":["00000000-0000-0000-0000-000000000003"],"request":"00000000-0000-0000-0000-000000000001","sensitive":["00000000-0000-0000-0000-000000000004"],"task":"00000000-0000-0000-0000-000000000002"}"#)
        #expect(try Self.body(LinkWire.DrawAnswer(request: Self.one, answer: Household.DrawAnswer(profile: Self.three, allowed: [])))
            == #"{"allowed":[],"profile":"00000000-0000-0000-0000-000000000003","request":"00000000-0000-0000-0000-000000000001"}"#)
        #expect(try Self.body(LinkWire.Card(id: Self.one, revision: 3, state: .working, draw: DrawLine(drawn: [Self.four], profile: Self.three, stayed: 12, heldBack: 1)))
            == #"{"draw":{"drawn":["00000000-0000-0000-0000-000000000004"],"heldBack":1,"profile":"00000000-0000-0000-0000-000000000003","stayed":12},"id":"00000000-0000-0000-0000-000000000001","revision":3,"state":"working"}"#)
        // Item 3's fields, written only when true (item 2's bytes above don't change).
        #expect(try Self.body(LinkWire.DrawQuestion(request: Self.one, task: Self.two, question: Household.DrawQuestion(missing: true), expires: Date(timeIntervalSinceReferenceDate: 300)))
            == #"{"expires":300,"missing":true,"profiles":[],"request":"00000000-0000-0000-0000-000000000001","sensitive":[],"task":"00000000-0000-0000-0000-000000000002"}"#)
        #expect(try Self.body(LinkWire.Card(id: Self.one, revision: 3, state: .working, draw: DrawLine(drawn: [], profile: nil, stayed: 13, followedTheAsk: true)))
            == #"{"draw":{"drawn":[],"followedTheAsk":true,"heldBack":0,"stayed":13},"id":"00000000-0000-0000-0000-000000000001","revision":3,"state":"working"}"#)
        // Milestone 6 breadth's follow-up: notes that disagree, and the one kept, written only
        // when there are some (the bytes above don't change).
        #expect(try Self.body(LinkWire.DrawQuestion(request: Self.one, task: Self.two, question: Household.DrawQuestion(contradictions: [[Self.three, Self.four]]),
                                                    expires: Date(timeIntervalSinceReferenceDate: 300)))
            == #"{"contradictions":[["00000000-0000-0000-0000-000000000003","00000000-0000-0000-0000-000000000004"]],"expires":300,"profiles":[],"request":"00000000-0000-0000-0000-000000000001","sensitive":[],"task":"00000000-0000-0000-0000-000000000002"}"#)
        #expect(try Self.body(LinkWire.DrawAnswer(request: Self.one, answer: Household.DrawAnswer(kept: [Self.four])))
            == #"{"allowed":[],"kept":["00000000-0000-0000-0000-000000000004"],"request":"00000000-0000-0000-0000-000000000001"}"#)
        // Milestone 8, B3: the task's kind, written only when the Mac knows it (the bytes above
        // don't change), and read back; a frame without it, an older Mac's, reads as nil.
        let booking = LinkWire.DrawQuestion(request: Self.one, task: Self.two, question: Household.DrawQuestion(profiles: [Self.three], kind: "booking"),
                                            expires: Date(timeIntervalSinceReferenceDate: 300))
        #expect(try Self.body(booking)
            == #"{"expires":300,"kind":"booking","profiles":["00000000-0000-0000-0000-000000000003"],"request":"00000000-0000-0000-0000-000000000001","sensitive":[],"task":"00000000-0000-0000-0000-000000000002"}"#)
        #expect(try JSONDecoder().decode(LinkWire.DrawQuestion.self, from: JSONEncoder().encode(booking)).question.kind == "booking")
        #expect(try JSONDecoder().decode(LinkWire.DrawQuestion.self, from: Data(#"{"expires":300,"profiles":[],"request":"00000000-0000-0000-0000-000000000001","sensitive":[],"task":"00000000-0000-0000-0000-000000000002"}"#.utf8)).kind == nil)
        // Milestone 6's, written only when true.
        #expect(try Self.body(LinkWire.Card(id: Self.one, revision: 3, state: .working, draw: DrawLine(drawn: [], profile: nil, stayed: 13, wentOnWithout: true)))
            == #"{"draw":{"drawn":[],"heldBack":0,"stayed":13,"wentOnWithout":true},"id":"00000000-0000-0000-0000-000000000001","revision":3,"state":"working"}"#)
    }

    /// A task's Live Activity's token (milestone 6, item 7): the task's id and the token.
    @Test func theActivitysTokenOnTheWire() throws {
        #expect(try Self.body(LinkWire.ActivityToken(task: Self.one, token: Data([1, 2, 3])))
            == #"{"task":"00000000-0000-0000-0000-000000000001","token":"AQID"}"#)
    }

    /// A card kept before the draw line, as the phone stored it, still decodes.
    @Test func aCardWithoutADrawLineStillDecodes() throws {
        let old = Data(#"{"id":"00000000-0000-0000-0000-000000000001","revision":2,"state":"completed","result":"1000"}"#.utf8)
        #expect(try JSONDecoder().decode(LinkWire.Card.self, from: old) == LinkWire.Card(id: Self.one, revision: 2, state: .completed, result: "1000"))
    }

    @Test func eachFrameDecodesToItself() throws {
        let frames: [any WireFrame<LinkWire.FrameType>] = [
            LinkWire.TaskSubmit(id: Self.one, text: "buy", source: .typed),
            LinkWire.Card(id: Self.one, revision: 2, state: .refused, detail: "no form", draw: DrawLine(drawn: [], profile: nil, stayed: 3)),
            LinkWire.Release(request: Self.one, profile: Self.three, fromDefault: [.bday], approvedAt: Date(timeIntervalSinceReferenceDate: 1), signature: Data([9]),
                             values: [.init(field: .bday, value: .date(year: 1990, month: 1, day: 2)), .init(field: .country, value: .country(code: "NZ", name: "New Zealand"))]),
            LinkWire.ContextAsk(request: Self.one, task: Self.two, expires: Date(timeIntervalSinceReferenceDate: 30)),
            LinkWire.ContextGrant(request: Self.one, compartment: Self.compartment),
            LinkWire.ContextGrant(request: Self.one, unavailable: .vaultUnreadable),
            LinkWire.DrawQuestion(request: Self.one, task: Self.two, question: .init(profiles: [Self.three], sensitive: []), expires: Date(timeIntervalSinceReferenceDate: 300)),
            LinkWire.DrawQuestion(request: Self.one, task: Self.two, question: .init(missing: true), expires: Date(timeIntervalSinceReferenceDate: 300)),
            LinkWire.DrawAnswer(request: Self.one, answer: .init(profile: nil, allowed: [Self.four])),
            LinkWire.DrawQuestion(request: Self.one, task: Self.two, question: .init(contradictions: [[Self.three, Self.four]]), expires: Date(timeIntervalSinceReferenceDate: 300)),
            LinkWire.DrawAnswer(request: Self.one, answer: .init(kept: [Self.three])),
            LinkWire.ActivityToken(task: Self.one, token: Data([1, 2, 3])),
            LinkWire.GrantAsk(grant: GrantDeskTests.find(task: Self.two, id: Self.one), expires: Date(timeIntervalSinceReferenceDate: 300)),
            LinkWire.GrantAsk(grant: GrantDeskTests.free(task: Self.two, id: Self.one), expires: Date(timeIntervalSinceReferenceDate: 300)),
            LinkWire.GrantAnswer(request: Self.one, outcome: .found(GrantDeskTests.dinner)),
            LinkWire.GrantAnswer(request: Self.one, outcome: .unavailable(.noModel)),
        ]
        for frame in frames {
            func roundTrip<T: WireFrame<LinkWire.FrameType> & Equatable>(_ frame: T) throws -> Bool {
                try raw(frame).decode(T.self) == frame
            }
            switch frame {
            case let frame as LinkWire.TaskSubmit: #expect(try roundTrip(frame))
            case let frame as LinkWire.Card: #expect(try roundTrip(frame))
            case let frame as LinkWire.Release: #expect(try roundTrip(frame))
            case let frame as LinkWire.ContextAsk: #expect(try roundTrip(frame))
            case let frame as LinkWire.ContextGrant: #expect(try roundTrip(frame))
            case let frame as LinkWire.DrawQuestion: #expect(try roundTrip(frame))
            case let frame as LinkWire.DrawAnswer: #expect(try roundTrip(frame))
            case let frame as LinkWire.ActivityToken: #expect(try roundTrip(frame))
            case let frame as LinkWire.GrantAsk: #expect(try roundTrip(frame))
            case let frame as LinkWire.GrantAnswer: #expect(try roundTrip(frame))
            default: Issue.record("no case for \(frame)")
            }
        }
    }

    // MARK: - Who sends what, where

    static let fromPhone: Set<LinkWire.FrameType> = [.hello, .enrollBegin, .enrollCertRequest, .enrollComplete, .taskSubmit, .taskCancel, .cardsSubscribe, .authorizationDecline, .release,
                                                     .contextGrant, .drawAnswer, .activityToken, .grantAnswer, .choiceAnswer]
    static let fromMac: Set<LinkWire.FrameType> = [.helloAck, .enrollChallenge, .enrollGrant, .enrollConfirmed, .taskAccepted, .card, .authorizationAsk, .releaseCleared, .authorizationWithdrawn,
                                                   .contextAsk, .drawQuestion, .grantAsk, .choiceAsk]
    static let ceremony: Set<LinkWire.FrameType> = [.enrollBegin, .enrollChallenge, .enrollCertRequest, .enrollGrant, .enrollComplete, .enrollConfirmed]

    @Test(arguments: LinkWire.FrameType.allCases)
    func eachTypeNamesItsSenderAndChannel(type: LinkWire.FrameType) {
        let either = !Self.fromPhone.contains(type) && !Self.fromMac.contains(type)
        #expect(type.sender == (either ? .either : Self.fromPhone.contains(type) ? .phone : .mac))
        #expect(type.channels == (type == .errorFrame ? [.session, .ceremony] : Self.ceremony.contains(type) ? [.ceremony] : [.session]))
        // The ask's body is a commitment since dialect 2 (milestone 6 breadth), as typed parts
        // since dialect 3 (milestone 7, B4); the choice mid-task is new in dialect 3 (A5); a
        // grant may be for Health since dialect 4 (milestone 8, C4).
        let introduced: UInt8 = [.grantAsk, .grantAnswer].contains(type) ? 4 : [.authorizationAsk, .choiceAsk, .choiceAnswer].contains(type) ? 3 : 1
        #expect(type.introducedIn == introduced)
    }

    @Test(arguments: LinkWire.FrameType.allCases)
    func theWiresRulesRefuseTheWrongSideTheWrongChannelAndAnUnspokenDialect(type: LinkWire.FrameType) {
        for side in [LinkWire.Side.phone, .mac] {
            for channel in [LinkWire.Channel.session, .ceremony] {
                let senderOK = side == .phone ? !Self.fromMac.contains(type) : !Self.fromPhone.contains(type)
                let channelOK = type == .errorFrame || Self.ceremony.contains(type) == (channel == .ceremony)
                let expected = senderOK && channelOK ? nil : LinkWire.Code.unexpectedFrame
                #expect(LinkWire.refusal(of: type, from: side, on: channel, dialect: 4) == expected, "\(type) from \(side) on \(channel)")
                #expect(LinkWire.refusal(of: type, from: side, on: channel, dialect: type.introducedIn - 1) == expected ?? LinkWire.Code.wireVersion)
            }
        }
    }

    // MARK: - The tripwire

    @Test func theTripwireCatchesAValueInAnyFrameButARelease() throws {
        let tripwire = LinkTripwire.profile
        #expect(!tripwire.admits(LinkWire.TaskSubmit(id: Self.one, text: "send it to \(Desks.canary) please", source: .typed)))
        #expect(!tripwire.admits(LinkWire.Card(id: Self.one, revision: 1, state: .failed, detail: Desks.canary)))
        #expect(!tripwire.admits(LinkWire.AuthorizationDecline(request: Self.one, reason: Desks.canary)))
        #expect(tripwire.admits(LinkWire.TaskSubmit(id: Self.one, text: "buy the thing", source: .typed)))
        #expect(tripwire.admits(LinkWire.Release(request: Self.one, profile: SyntheticProfile.id, fromDefault: [], approvedAt: Date(), signature: Data(),
                                                 values: Desks.released(Desks.fields))))
        #expect(throws: LinkTripwire.Tripped(type: .card)) {
            try tripwire.check(LinkWire.Card(id: Self.one, revision: 1, state: .failed, result: Desks.canary))
        }
        #expect(LinkTripwire.Tripped(type: .card).description == "a card frame held a value the vault could release, so it was refused")
    }

    /// A grant is checked like any frame: an entry holding a canary trips the Mac's tripwire,
    /// and one holding a value the person wrote trips the phone's (milestone 5, item 2).
    @Test func theTripwiresCheckAGrantsEntriesAndLabels() throws {
        func grant(text: String = "No wool.", label: String = "Home") -> LinkWire.ContextGrant {
            var compartment = Self.compartment
            compartment.entries[0].text = text
            compartment.profiles[0].label = label
            return LinkWire.ContextGrant(request: Self.one, compartment: compartment)
        }
        let phone = LinkTripwire.phone(Self.writtenBox())
        #expect(LinkTripwire.profile.admits(grant()) && phone.admits(grant()), "the control: a clean grant passes both")
        #expect(!LinkTripwire.profile.admits(grant(text: "leave it with \(Desks.canary)")))
        #expect(LinkTripwire.profile.admits(grant(text: "leave it at \(Self.writtenStreet)")), "the canaries alone let a written value by")
        #expect(!phone.admits(grant(text: "leave it at \(Self.writtenStreet)")))
        #expect(!phone.admits(grant(label: Self.writtenStreet)), "a label is checked too")
    }

    /// A value with a character JSON escapes is caught in its escaped form too.
    @Test func theTripwireCatchesAValueAsJSONEscapesIt() throws {
        let tripwire = LinkTripwire(["https://example.test/a"])
        let frame = LinkWire.Card(id: Self.one, revision: 1, state: .failed, detail: "https://example.test/a")
        #expect(try Self.body(frame).contains(#"https:\/\/example.test\/a"#))
        #expect(!tripwire.admits(frame))
        #expect(!tripwire.admits(.card, body: Data("https://example.test/a".utf8)))
        #expect(LinkTripwire([""]).admits(frame))
    }

    // MARK: - The phone's tripwire (milestone 5, item 1)

    /// Values the person wrote, which only the digest knows: none of them is a canary.
    static let writtenStreet = "7/9 Pemberwick Lane"
    static let written: [AutofillField: ProfileValue] = [.streetAddress: .text(writtenStreet), .tel: .text("+1 202 555 0147")]

    static func writtenBox() -> CheckDigestBox {
        var digest = CheckDigest(key: CheckDigest.newKey())
        digest.set(written, for: two)
        return CheckDigestBox(digest)
    }

    @Test func thePhonesTripwireCatchesAWrittenValueTheCanariesDont() throws {
        let box = Self.writtenBox()
        let phone = LinkTripwire.phone(box)
        let held = LinkWire.Card(id: Self.one, revision: 1, state: .failed, detail: "left at \(Self.writtenStreet.uppercased())")
        #expect(LinkTripwire.profile.admits(held), "the control: the canaries alone let it by")
        #expect(!phone.admits(held))
        // JSON escapes the slash: only the body's strings, read back, hold the value.
        #expect(try Self.body(held).contains(#"7\/9"#))
        #expect(!phone.admits(LinkWire.TaskSubmit(id: Self.one, text: "call 1 (202) 555-0147", source: .typed)), "a phone number by its digits")
        #expect(!phone.admits(.card, body: Data(Self.writtenStreet.utf8)), "a body that isn't JSON is read as text")
        #expect(!phone.admits(LinkWire.Card(id: Self.one, revision: 1, state: .failed, detail: Desks.canary)), "the canaries still trip it")
        #expect(phone.admits(LinkWire.Release(request: Self.one, profile: Self.two, fromDefault: [], approvedAt: Date(), signature: Data(),
                                               values: [LinkWire.ReleasedValue(field: .streetAddress, value: .text(Self.writtenStreet))])))
        #expect(phone.admits(LinkWire.TaskSubmit(id: Self.one, text: "buy the thing", source: .typed)))
        // An edit counts at once: the box is read as each frame is checked.
        box.set(nil)
        #expect(phone.admits(held))
    }

    // MARK: - The cap

    @Test func theLinksFramesAreCappedAt64KiBAtTheHeader() throws {
        #expect(LinkWire.maxFrameLength == 65536)
        var reader = FrameReassembler<LinkWire.FrameType>(maxFrameLength: LinkWire.maxFrameLength)
        #expect(throws: EnvelopeError.frameTooLarge(65537)) { try reader.feed(Data([0, 1, 0, 1, 50])) }
        var atTheCap = FrameReassembler<LinkWire.FrameType>(maxFrameLength: LinkWire.maxFrameLength)
        #expect(try atTheCap.feed(Data([0, 1, 0, 0, 50])).isEmpty)
        #expect(FrameReassembler<LinkWire.FrameType>(maxFrameLength: .max).maxFrameLength == FrameCodec.maxFrameLength)
    }
}
