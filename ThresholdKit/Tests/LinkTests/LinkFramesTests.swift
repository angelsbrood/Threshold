import CryptoKit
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
        // Dialect 5 (milestone 9, A1): the commitment is its facts, with no kind since A5.
        #expect(try Self.body(ask)
            == #"{"commitment":{"facts":[{"group":1,"label":"Item","origin":"chosen","text":"Plain white t-shirt"},{"group":1,"label":"Detail","origin":"chosen","text":"M"},{"count":1,"group":1,"label":"Quantity","origin":"chosen"},{"group":1,"label":"Price each","money":{"currency":"USD","minorUnits":1800},"origin":"site"},{"label":"Total","money":{"currency":"USD","minorUnits":1800},"origin":"site"}]},"endpoint":"http:\/\/shop.threshold.test","expires":0,"fields":["email","name"],"fromDefault":["email"],"label":"Studio","nonce":"AQID","profile":"00000000-0000-0000-0000-000000000003","request":"00000000-0000-0000-0000-000000000001","task":"00000000-0000-0000-0000-000000000002"}"#)
        #expect(ask.content == nil, "an order makes nothing")
        // An older Mac's ask, without the commitment, doesn't decode: the phone then refuses the
        // frame. Dialect 1's ask, with an order, doesn't either (milestone 6 breadth). Dialect
        // 4's commitment, its kind and parts, and dialect 2's, its first kinds' fields, are read
        // only where what the phone kept is (`KeptCards`), as the same facts: off the wire each
        // is refused, as a peer of either is at `Hello`.
        var older = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(ask)) as? [String: Any])
        #expect(try JSONDecoder().decode(LinkWire.AuthorizationAsk.self, from: JSONSerialization.data(withJSONObject: older)) == ask)
        older["commitment"] = ["kind": "order", "parts": [["role": "line", "line": ["what": "Plain white t-shirt", "detail": "M", "quantity": 1, "unitMinor": 1800]],
                                                          ["role": "total", "money": ["currency": "USD", "minorUnits": 1800]]]]
        let keeping = JSONDecoder()
        keeping.userInfo[.keptCommitments] = true
        #expect(try keeping.decode(LinkWire.AuthorizationAsk.self, from: JSONSerialization.data(withJSONObject: older)) == ask)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(LinkWire.AuthorizationAsk.self, from: JSONSerialization.data(withJSONObject: older)) }
        older["commitment"] = ["kind": "order", "lines": [["what": "Plain white t-shirt", "detail": "M", "quantity": 1, "unitMinor": 1800]],
                               "total": ["currency": "USD", "minorUnits": 1800]]
        #expect(try keeping.decode(LinkWire.AuthorizationAsk.self, from: JSONSerialization.data(withJSONObject: older)) == ask)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(LinkWire.AuthorizationAsk.self, from: JSONSerialization.data(withJSONObject: older)) }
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

    /// The person's review, question 5 (2026-12-18): a choice in the site's own words carries the
    /// page's question, cut to a set length as each option's words are, and decodes as it was
    /// sent; a choice of rows from records carries none, and its bytes are what they were.
    @Test func aQuestionInTheSitesOwnWordsOnTheWire() throws {
        let row = ChoiceOption(id: "page=0", host: "pennyfold.threshold.test", facts: [Fact("Seating", .option("Inside"), origin: .site)])
        let other = ChoiceOption(id: "page=1", host: "pennyfold.threshold.test", facts: [Fact("Seating", .option("Terrace"), origin: .site)])
        let ask = LinkWire.ChoiceAsk(request: Self.one, task: Self.two, options: [row, other], expires: Date(timeIntervalSinceReferenceDate: 0),
                                     question: "Seating")
        let body = try Self.body(ask)
        #expect(body.contains(#""question":"Seating""#))
        #expect(try JSONDecoder().decode(LinkWire.ChoiceAsk.self, from: Data(body.utf8)) == ask)
        let plain = LinkWire.ChoiceAsk(request: Self.one, task: Self.two, options: [row, other], expires: Date(timeIntervalSinceReferenceDate: 0))
        #expect(plain.question == nil)
        #expect(try !Self.body(plain).contains("question"))
        // One line, single spaces, and past the limit cut, ending in an ellipsis; at the limit, kept.
        #expect(LinkWire.ChoiceAsk.cut("  Where\n would you   like to sit? ") == "Where would you like to sit?")
        #expect(LinkWire.ChoiceAsk.cut("Where \u{202E}would\u{200F} you like to sit?") == "Where would you like to sit?", "no mark reorders it")
        let long = String(repeating: "a", count: LinkWire.ChoiceAsk.siteWordsLimit + 5)
        #expect(LinkWire.ChoiceAsk.cut(long) == String(repeating: "a", count: LinkWire.ChoiceAsk.siteWordsLimit - 1) + "…")
        let exact = String(repeating: "b", count: LinkWire.ChoiceAsk.siteWordsLimit)
        #expect(LinkWire.ChoiceAsk.cut(exact) == exact)
        #expect(LinkWire.ChoiceAsk(task: Self.two, options: [row, other], expires: .distantFuture, question: long).question?.count == LinkWire.ChoiceAsk.siteWordsLimit)
        // A longer question decodes cut, as the phone shows it.
        var sent = try #require(try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        sent["question"] = long
        #expect(try JSONDecoder().decode(LinkWire.ChoiceAsk.self, from: JSONSerialization.data(withJSONObject: sent)).question?.hasSuffix("…") == true)
    }

    /// The person's review (2026-12-18): what the person decided that the site's page has no
    /// place for crosses with the ask and decodes as it was sent; an ask with none doesn't carry
    /// the key, so its bytes are what they were, and an older Mac's ask, without it, reads as none.
    @Test func whatThePageHasNoPlaceForOnTheWire() throws {
        let issue = DecidedFact("Issue", .equal, [.text("Cracked glass")], source: .ask)
        let ask = LinkWire.AuthorizationAsk(request: Self.one, task: Self.two, endpoint: "http://mendwick.threshold.test", fields: [.name],
                                            profile: Self.three, label: "Studio", fromDefault: [], commitment: .shirt, notHeld: [issue],
                                            nonce: Data([1, 2, 3]), expires: Date(timeIntervalSinceReferenceDate: 0))
        let body = try Self.body(ask)
        #expect(body.contains(#""notHeld":[{"label":"Issue","#))
        let decoded = try JSONDecoder().decode(LinkWire.AuthorizationAsk.self, from: Data(body.utf8))
        #expect(decoded == ask)
        #expect(decoded.notHeld == [issue])
        var older = try #require(try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        older["notHeld"] = nil
        #expect(try JSONDecoder().decode(LinkWire.AuthorizationAsk.self, from: JSONSerialization.data(withJSONObject: older)).notHeld == nil)
        let none = LinkWire.AuthorizationAsk(request: Self.one, task: Self.two, endpoint: "http://mendwick.threshold.test", fields: [.name],
                                             profile: Self.three, label: "Studio", fromDefault: [], commitment: .shirt, notHeld: [],
                                             nonce: Data([1, 2, 3]), expires: Date(timeIntervalSinceReferenceDate: 0))
        #expect(none.notHeld == nil)
        #expect(try !Self.body(none).contains("notHeld"))
    }

    /// The chosen facts nobody decided (milestone 9, C3) cross with the ask by their places alone;
    /// an ask with none doesn't carry the key, and an older Mac's reads as none. The phone shows
    /// only an ask whose every mark is on a chosen fact it holds, in order and once.
    @Test func whatNobodyDecidedOnTheWire() throws {
        func ask(_ undecided: [Int]) -> LinkWire.AuthorizationAsk {
            LinkWire.AuthorizationAsk(request: Self.one, task: Self.two, endpoint: "http://mendwick.threshold.test", fields: [.name],
                                      profile: Self.three, label: "Studio", fromDefault: [], commitment: .shirt, undecided: undecided,
                                      nonce: Data([1, 2, 3]), expires: Date(timeIntervalSinceReferenceDate: 0))
        }
        let body = try Self.body(ask([1, 2]))
        #expect(body.contains(#""undecided":[1,2]"#))
        let decoded = try JSONDecoder().decode(LinkWire.AuthorizationAsk.self, from: Data(body.utf8))
        #expect(decoded == ask([1, 2]) && decoded.undecided == [1, 2] && decoded.isShowable)
        #expect(ask([]).undecided == nil && ask([]).isShowable)
        #expect(try !Self.body(ask([])).contains("undecided"))
        #expect(try JSONDecoder().decode(LinkWire.AuthorizationAsk.self, from: Data(Self.body(ask([])).utf8)).undecided == nil)
        // A place the commitment doesn't have, one before the first, a fact the site set, twice, out of order.
        for places in [[5], [-1], [4], [1, 1], [2, 1]] { #expect(!ask(places).isShowable, "\(places)") }
        // Who it's with is the one the site may have set: the ask can leave it to a role (B2).
        let booking = Commitment(facts: [Fact("When", .date(CalendarDay(year: 2026, month: 12, day: 28)!), origin: .chosen), Fact("Where", .party("Linden Clinic"), origin: .site),
                                         Fact("Total", .money(Money(minorUnits: 4000, currency: "USD")), origin: .site)])
        #expect(booking.canMark([0, 1]) && booking.canMark([1]) && !booking.canMark([2]) && !booking.canMark([1, 2]))
        // Or a note names them: a place among its own, as whole and in order as the others', and
        // never marked both ways.
        #expect(booking.canMark([0], noted: [1]) && booking.canMark([], noted: [1]))
        for noted in [[0], [2], [5], [1, 1]] { #expect(!booking.canMark([0], noted: noted), "\(noted)") }
        func named(_ noted: [Int]) -> LinkWire.AuthorizationAsk {
            LinkWire.AuthorizationAsk(request: Self.one, task: Self.two, endpoint: "http://book.threshold.test", fields: [.name], profile: Self.three, label: "Studio", fromDefault: [],
                                      commitment: booking, undecided: [0], noted: noted, nonce: Data([1, 2, 3]), expires: Date(timeIntervalSinceReferenceDate: 0))
        }
        let sent = try Self.body(named([1]))
        #expect(sent.contains(#""noted":[1]"#))
        #expect(try !Self.body(named([])).contains("noted"))
        let read = try JSONDecoder().decode(LinkWire.AuthorizationAsk.self, from: Data(sent.utf8))
        #expect(read == named([1]) && read.noted == [1] && read.isShowable && !named([0]).isShowable)
    }

    /// Milestone 9, A1's proof: a commitment of facts alone, with labels no test has seen and
    /// something the phone makes, passes the Mac's tripwire, crosses the wire, decodes on the
    /// phone as it was sent, and the phone's `/7` signature over what it decoded verifies on the
    /// Mac against what it asked; a fact changed on the way doesn't.
    @Test func aCommitmentWithUnseenLabelsSignsSendsDecodesAndVerifies() throws {
        let unseen = Commitment(site: "Thistledown Kennels", action: "Reserve a run", facts: [
            Fact("Dog's name", .text("Pickle"), origin: .entered),
            Fact("Run size", .option("Large"), origin: .chosen),
            Fact("Nights", .count(3), origin: .chosen),
            Fact("Arrival window", .window(from: Date(timeIntervalSince1970: 1_797_613_200), to: Date(timeIntervalSince1970: 1_797_620_400),
                                           zone: "Europe/Dublin"), origin: .site),
            Fact("Weight limit", .quantity(Decimal(string: "40.5")!, unit: "kg"), origin: .site),
            Fact("Vaccinations current", .yesNo(true), origin: .entered),
            Fact("Deposit", .money(Money(minorUnits: 4500, currency: "EUR")), origin: .site),
        ], made: [Commitment.Made("Anything we should know?", .note)])
        let ask = LinkWire.AuthorizationAsk(request: Self.one, task: Self.two, endpoint: "http://thistledown.threshold.test", fields: [.email, .name, .tel],
                                            profile: Self.three, label: "Home", fromDefault: [], commitment: unseen, nonce: Data(repeating: 5, count: 32),
                                            expires: Date(timeIntervalSinceReferenceDate: 60))
        #expect(LinkTripwire.profile.admits(ask) && ask.content == [.note])
        var reader = FrameReassembler<LinkWire.FrameType>()
        let onThePhone = try #require(try reader.feed(FrameCodec.encode(ask)).first?.decode(LinkWire.AuthorizationAsk.self))
        #expect(onThePhone == ask)

        let key = P256.Signing.PrivateKey()
        let approvedAt = ReleaseProof.truncated(Date(timeIntervalSince1970: 1_797_000_000.25))
        func signed(_ commitment: Commitment) throws -> Data {
            try key.signature(for: ReleaseProof.message(request: onThePhone.request, profile: onThePhone.profile, nonce: onThePhone.nonce,
                                                        endpoint: onThePhone.endpoint, fields: onThePhone.fields, fromDefault: onThePhone.fromDefault,
                                                        commitment: commitment, approvedAt: approvedAt)).derRepresentation
        }
        func verifies(_ signature: Data) -> Bool {
            ReleaseProof.verify(signature: signature, releaseKey: key.publicKey.x963Representation, request: ask.request, profile: ask.profile,
                                nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields, fromDefault: ask.fromDefault, commitment: ask.commitment,
                                approvedAt: approvedAt)
        }
        #expect(try verifies(signed(onThePhone.commitment)))
        var swapped = onThePhone.commitment
        swapped.facts[2].value = .count(4)
        #expect(try !verifies(signed(swapped)), "a fact changed on the way")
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
        // Milestone 9, A1 (dialect 5; the task's kind since milestone 8, B3): the fields the
        // routed site will ask for, sorted, and its name, each written only when the Mac knows it
        // (the bytes above don't change), and read back; a frame without them reads as nil.
        let booking = LinkWire.DrawQuestion(request: Self.one, task: Self.two,
                                            question: Household.DrawQuestion(profiles: [Self.three], fields: [.tel, .name, .email], site: "Studio Fennick"),
                                            expires: Date(timeIntervalSinceReferenceDate: 300))
        #expect(try Self.body(booking)
            == #"{"expires":300,"fields":["email","name","tel"],"profiles":["00000000-0000-0000-0000-000000000003"],"request":"00000000-0000-0000-0000-000000000001","sensitive":[],"site":"Studio Fennick","task":"00000000-0000-0000-0000-000000000002"}"#)
        let read = try JSONDecoder().decode(LinkWire.DrawQuestion.self, from: JSONEncoder().encode(booking)).question
        #expect(read.fields == [.email, .name, .tel] && read.site == "Studio Fennick" && read == booking.question)
        let without = try JSONDecoder().decode(LinkWire.DrawQuestion.self, from: Data(#"{"expires":300,"profiles":[],"request":"00000000-0000-0000-0000-000000000001","sensitive":[],"task":"00000000-0000-0000-0000-000000000002"}"#.utf8))
        #expect(without.fields == nil && without.site == nil)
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
