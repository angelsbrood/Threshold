import Envelope
import Fields
import Foundation
@testable import Link
import Testing

/// Item 5's frames: their bytes, who may send each and where, the tripwire, and the cap.
struct LinkFramesTests {
    static let one = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let two = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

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
        #expect(LinkWire.CardState.allCases.map(\.rawValue) == ["accepted", "working", "waiting-for-you", "completed", "refused", "failed", "cancelled"])
        #expect(LinkWire.CardState.allCases.filter(\.isFinal) == [.completed, .refused, .failed, .cancelled])
    }

    @Test func authorizationOnTheWire() throws {
        let ask = LinkWire.AuthorizationAsk(request: Self.one, task: Self.two, endpoint: "http://shop.threshold.test", fields: [.name],
                                            nonce: Data([1, 2, 3]), expires: Date(timeIntervalSinceReferenceDate: 0))
        #expect(try Self.body(ask)
            == #"{"endpoint":"http:\/\/shop.threshold.test","expires":0,"fields":["name"],"nonce":"AQID","request":"00000000-0000-0000-0000-000000000001","task":"00000000-0000-0000-0000-000000000002"}"#)
        #expect(try Self.body(LinkWire.AuthorizationDecline(request: Self.one, reason: "not now"))
            == #"{"reason":"not now","request":"00000000-0000-0000-0000-000000000001"}"#)
        let release = LinkWire.Release(request: Self.one, approvedAt: Date(timeIntervalSinceReferenceDate: 1), signature: Data([9]),
                                       values: [.init(field: .name, value: .text("x")), .init(field: .ccExp, value: .month(year: 2030, month: 4))])
        #expect(try Self.body(release)
            == #"{"approvedAt":1,"request":"00000000-0000-0000-0000-000000000001","signature":"CQ==","values":[{"field":"name","value":{"text":{"_0":"x"}}},{"field":"cc-exp","value":{"month":{"month":4,"year":2030}}}]}"#)
        #expect(try Self.body(LinkWire.ReleaseCleared(request: Self.one, heldMilliseconds: 840))
            == #"{"heldMilliseconds":840,"request":"00000000-0000-0000-0000-000000000001"}"#)
        #expect(try Self.body(LinkWire.AuthorizationWithdrawn(request: Self.one, because: .taskEnded))
            == #"{"because":"task-ended","request":"00000000-0000-0000-0000-000000000001"}"#)
        #expect([LinkWire.WithdrawnBecause.expired, .cancelled].map(\.rawValue) == ["expired", "cancelled"])
    }

    @Test func eachFrameDecodesToItself() throws {
        let frames: [any WireFrame<LinkWire.FrameType>] = [
            LinkWire.TaskSubmit(id: Self.one, text: "buy", source: .typed),
            LinkWire.Card(id: Self.one, revision: 2, state: .refused, detail: "no form"),
            LinkWire.Release(request: Self.one, approvedAt: Date(timeIntervalSinceReferenceDate: 1), signature: Data([9]),
                             values: [.init(field: .bday, value: .date(year: 1990, month: 1, day: 2)), .init(field: .country, value: .country(code: "NZ", name: "New Zealand"))]),
        ]
        for frame in frames {
            func roundTrip<T: WireFrame<LinkWire.FrameType> & Equatable>(_ frame: T) throws -> Bool {
                try raw(frame).decode(T.self) == frame
            }
            switch frame {
            case let frame as LinkWire.TaskSubmit: #expect(try roundTrip(frame))
            case let frame as LinkWire.Card: #expect(try roundTrip(frame))
            case let frame as LinkWire.Release: #expect(try roundTrip(frame))
            default: Issue.record("no case for \(frame)")
            }
        }
    }

    // MARK: - Who sends what, where

    static let fromPhone: Set<LinkWire.FrameType> = [.hello, .enrollBegin, .enrollCertRequest, .enrollComplete, .taskSubmit, .taskCancel, .cardsSubscribe, .authorizationDecline, .release]
    static let fromMac: Set<LinkWire.FrameType> = [.helloAck, .enrollChallenge, .enrollGrant, .enrollConfirmed, .taskAccepted, .card, .authorizationAsk, .releaseCleared, .authorizationWithdrawn]
    static let ceremony: Set<LinkWire.FrameType> = [.enrollBegin, .enrollChallenge, .enrollCertRequest, .enrollGrant, .enrollComplete, .enrollConfirmed]

    @Test(arguments: LinkWire.FrameType.allCases)
    func eachTypeNamesItsSenderAndChannel(type: LinkWire.FrameType) {
        let either = !Self.fromPhone.contains(type) && !Self.fromMac.contains(type)
        #expect(type.sender == (either ? .either : Self.fromPhone.contains(type) ? .phone : .mac))
        #expect(type.channels == (type == .errorFrame ? [.session, .ceremony] : Self.ceremony.contains(type) ? [.ceremony] : [.session]))
        #expect(type.introducedIn == 1)
    }

    @Test(arguments: LinkWire.FrameType.allCases)
    func theWiresRulesRefuseTheWrongSideTheWrongChannelAndAnUnspokenDialect(type: LinkWire.FrameType) {
        for side in [LinkWire.Side.phone, .mac] {
            for channel in [LinkWire.Channel.session, .ceremony] {
                let senderOK = side == .phone ? !Self.fromMac.contains(type) : !Self.fromPhone.contains(type)
                let channelOK = type == .errorFrame || Self.ceremony.contains(type) == (channel == .ceremony)
                let expected = senderOK && channelOK ? nil : LinkWire.Code.unexpectedFrame
                #expect(LinkWire.refusal(of: type, from: side, on: channel, dialect: 1) == expected, "\(type) from \(side) on \(channel)")
                #expect(LinkWire.refusal(of: type, from: side, on: channel, dialect: 0) == expected ?? LinkWire.Code.wireVersion)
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
        #expect(tripwire.admits(LinkWire.Release(request: Self.one, approvedAt: Date(), signature: Data(), values: Desks.released(Desks.fields))))
        #expect(throws: LinkTripwire.Tripped(type: .card)) {
            try tripwire.check(LinkWire.Card(id: Self.one, revision: 1, state: .failed, result: Desks.canary))
        }
        #expect(LinkTripwire.Tripped(type: .card).description == "a card frame held a value the vault could release, so it was refused")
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
        #expect(phone.admits(LinkWire.Release(request: Self.one, approvedAt: Date(), signature: Data(),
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
