import Envelope
import Fields
import Foundation
import Grants
import Household
@testable import Link
import Phases
import Testing

/// The choice mid-task on the link (milestone 7, A5): frames 72–73 in dialect 3, each row
/// screened by each end's tripwire, the Mac's desk waiting for the pick and the phone's holding
/// the choice. Nothing here writes into Threshold's folder.
struct ChoiceFramesTests {
    static let options = [
        ChoiceOption(id: "linen-shirt-sand", name: "Linen shirt, sand", priceCents: 6400, host: "shop.threshold.test", detail: "sizes S, M, L"),
        ChoiceOption(id: "linen-shirt-white", name: "Linen shirt, white", priceCents: 7200, host: "shop.threshold.test", detail: "sizes M, L"),
        ChoiceOption(id: "oxford-shirt-blue", name: "Oxford shirt, blue", priceCents: 5800, host: "shop.threshold.test"),
    ]
    /// A value only the phone's digest knows: the canaries don't.
    static let written = "7/9 Pemberwick Lane"

    static func body(_ frame: some WireFrame<LinkWire.FrameType>) throws -> String {
        String(decoding: try FrameCodec.encode(frame).dropFirst(5), as: UTF8.self)
    }

    static func phoneTripwire() -> LinkTripwire {
        var digest = CheckDigest(key: CheckDigest.newKey())
        digest.set([.streetAddress: .text(written)], for: UUID())
        return .phone(CheckDigestBox(digest))
    }

    /// A runner that asks the person to choose once and records how it ended.
    static func choosing(_ options: [ChoiceOption] = options, into outcomes: Collected<String>, expired: Collected<Bool>? = nil) -> LinkDesk.Runner {
        { run in
            do {
                let reply = try await run.choose(options)
                expired?.add(reply.expired)
                outcomes.add("picked \(reply.pick ?? "none"), \(reply.ask.options.count) shown, \(reply.dropped) dropped")
                await run.update(.completed, result: "1000")
            } catch {
                outcomes.add("\(error)")
            }
        }
    }

    // MARK: - On the wire

    @Test("A choice and its answer read and write; a count of dropped rows and a pick are written only when there are some")
    func onTheWire() throws {
        let ask = LinkWire.ChoiceAsk(task: UUID(), options: Self.options, expires: Date(timeIntervalSinceReferenceDate: 800_000_000))
        #expect(try JSONDecoder().decode(LinkWire.ChoiceAsk.self, from: Data(Self.body(ask).utf8)) == ask)
        #expect(try !Self.body(ask).contains(#""dropped""#))
        var dropped = ask
        dropped.dropped = 2
        #expect(try JSONDecoder().decode(LinkWire.ChoiceAsk.self, from: Data(Self.body(dropped).utf8)) == dropped)
        #expect(try Self.body(dropped).contains(#""dropped":2"#))
        let picked = LinkWire.ChoiceAnswer(request: ask.request, pick: Self.options[1].id)
        let notNow = LinkWire.ChoiceAnswer(request: ask.request, pick: nil, dropped: 1)
        for answer in [picked, notNow] {
            #expect(try JSONDecoder().decode(LinkWire.ChoiceAnswer.self, from: Data(Self.body(answer).utf8)) == answer)
        }
        #expect(try !Self.body(notNow).contains(#""pick""#) && !Self.body(picked).contains(#""dropped""#))
    }

    @Test("An option is its id, host, facts and advisories (milestone 9, A1): its old fields read back, and a key it doesn't know or a fact not the site's is refused")
    func anOptionsFacts() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(String(decoding: try encoder.encode(Self.options[0]), as: UTF8.self)
            == #"{"facts":[{"label":"Name","origin":"site","text":"Linen shirt, sand"},{"label":"Price","money":{"currency":"USD","minorUnits":6400},"origin":"site"},{"label":"Detail","origin":"site","text":"sizes S, M, L"}],"host":"shop.threshold.test","id":"linen-shirt-sand"}"#)
        #expect(Self.options[0].name == "Linen shirt, sand" && Self.options[0].priceCents == 6400 && Self.options[0].detail == "sizes S, M, L")
        #expect(Self.options[0].price == "$64.00" && Self.options[0].words == ["Linen shirt, sand"] && Self.options[2].detail == nil)
        // Any site's row may carry typed advisories.
        let film = ChoiceOption(id: "frost-fair-1700", host: "ostlemere.threshold.test", facts: [
            Fact("Name", .text("The Frost Fair"), origin: .site), Fact("Starts", .time(Date(timeIntervalSince1970: 1_797_613_200), zone: "Europe/London"), origin: .site),
        ], advisories: [.flashingLights])
        #expect(try JSONDecoder().decode(ChoiceOption.self, from: encoder.encode(film)) == film)
        // Facts alone, under the site's own labels.
        let lot = ChoiceOption(id: "lot-14", host: "quillmoor.threshold.test", facts: [
            Fact("Lot", .text("Walnut writing desk"), origin: .site), Fact("Current bid", .money(Money(minorUnits: 4800, currency: "GBP")), origin: .site),
        ])
        #expect(lot.words == ["Walnut writing desk"] && lot.price == "£48.00" && lot.advisories.isEmpty)
        #expect(try JSONDecoder().decode(ChoiceOption.self, from: encoder.encode(lot)) == lot)
        for broken in [
            #"{"id":"a","name":"Linen shirt, sand","host":"h","facts":[]}"#,
            #"{"id":"a","host":"h","facts":[{"label":"Name","origin":"picked","text":"x"}]}"#,
            #"{"id":"a","host":"h"}"#,
        ] {
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(ChoiceOption.self, from: Data(broken.utf8)) }
        }
    }

    @Test("A choice keeps twelve options (milestone 8, C6), each text cut to its limit; thirteen, one twice, or a negative count doesn't decode")
    func itsLimits() throws {
        let thirteen = (0..<13).map { ChoiceOption(id: "tee-\($0)", name: "Plain tee", host: "shop.threshold.test") }
        #expect(LinkWire.ChoiceAsk(task: UUID(), options: thirteen, expires: .distantFuture).options == Array(thirteen.prefix(12)))
        let long = String(repeating: "é", count: ChoiceOption.textLimit)
        let cut = ChoiceOption(id: long, name: long, host: long, detail: long)
        #expect([cut.id, cut.name, cut.host, cut.detail ?? ""].allSatisfy { (ChoiceOption.textLimit - 1...ChoiceOption.textLimit).contains($0.utf8.count) })

        let base = try JSONSerialization.jsonObject(with: Data(Self.body(LinkWire.ChoiceAsk(task: UUID(), options: Self.options, expires: .distantFuture)).utf8)) as! [String: Any]
        let encoder = JSONEncoder()
        for (options, dropped) in [(thirteen, 0), ([Self.options[0], Self.options[0]], 0), (Self.options, -1)] {
            var object = base
            object["options"] = try options.map { try JSONSerialization.jsonObject(with: encoder.encode($0)) }
            object["dropped"] = dropped
            let data = try JSONSerialization.data(withJSONObject: object)
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(LinkWire.ChoiceAsk.self, from: data) }
        }
    }

    @Test("Frames 72–73 are dialect 3's, each sent one way, on the session alone")
    func theWiresRules() {
        #expect(LinkWire.FrameType.choiceAsk.rawValue == 72 && LinkWire.FrameType.choiceAnswer.rawValue == 73)
        for (type, side, other) in [(LinkWire.FrameType.choiceAsk, LinkWire.Side.mac, LinkWire.Side.phone), (.choiceAnswer, .phone, .mac)] {
            #expect(type.introducedIn == 3)
            #expect(LinkWire.refusal(of: type, from: side, on: .session, dialect: 3) == nil)
            #expect(LinkWire.refusal(of: type, from: side, on: .session, dialect: 2) == LinkWire.Code.wireVersion)
            #expect(LinkWire.refusal(of: type, from: other, on: .session, dialect: 3) == LinkWire.Code.unexpectedFrame)
            #expect(LinkWire.refusal(of: type, from: side, on: .ceremony, dialect: 3) == LinkWire.Code.unexpectedFrame)
        }
    }

    @Test("The largest choice and its answer fit the frame cap: every text at its limit in characters the wire escapes")
    func theLargestFits() throws {
        let control = String(repeating: "\u{01}", count: ChoiceOption.textLimit)
        // Twelve rows, each with a cinema's facts at their limits (milestone 8, C6).
        let said = [Fact("Name", .text(control), origin: .site), Fact("Price", .money(Money(minorUnits: Int.max, currency: "USD")), origin: .site),
                    Fact("Detail", .text(control), origin: .site), Fact("Cinema", .text(control), origin: .site),
                    Fact("Starts", .time(.distantFuture, zone: "UTC"), origin: .site), Fact("Format", .text(control), origin: .site), Fact("Genre", .text(control), origin: .site)]
        let options = (0..<LinkWire.ChoiceAsk.most).map { index in
            ChoiceOption(id: "\(index)" + control, host: control, facts: said, advisories: ShowingAdvisory.allCases)
        }
        let ask = LinkWire.ChoiceAsk(task: UUID(), options: options, dropped: Int.max, expires: .distantFuture, question: control,
                                      marks: options.prefix(LinkWire.ChoiceAsk.mostMarks).map { LinkWire.ChoiceAsk.NoteMark(option: $0.id, note: UUID()) })
        #expect(ask.options.count == LinkWire.ChoiceAsk.most)
        #expect(try FrameCodec.encode(ask).count - 4 <= Int(LinkWire.maxFrameLength))
        #expect(try JSONDecoder().decode(LinkWire.ChoiceAsk.self, from: Data(Self.body(ask).utf8)) == ask)
        let answer = LinkWire.ChoiceAnswer(request: UUID(), pick: options[0].id, dropped: Int.max)
        #expect(try FrameCodec.encode(answer).count - 4 <= Int(LinkWire.maxFrameLength))
    }

    @Test("One part of a longer choice says how many others there are; only then does the answer name them, and no option may take their name (the planner, 2026-12-23)")
    func oneOfSeveralParts() throws {
        let others = LinkWire.ChoiceAsk.others
        let part = LinkWire.ChoiceAsk(task: UUID(), options: Self.options, expires: Date(timeIntervalSinceReferenceDate: 800_000_000), more: 9)
        #expect(try JSONDecoder().decode(LinkWire.ChoiceAsk.self, from: Data(Self.body(part).utf8)) == part && Self.body(part).contains(#""more":9"#))
        #expect(part.admits(LinkWire.ChoiceAnswer(request: part.request, pick: others)))
        #expect(part.admits(LinkWire.ChoiceAnswer(request: part.request, pick: Self.options[0].id)) && !part.admits(LinkWire.ChoiceAnswer(request: part.request, pick: "another")))
        var whole = part
        whole.more = 0
        #expect(try !Self.body(whole).contains("more"), "with none the frame is as before")
        #expect(!whole.admits(LinkWire.ChoiceAnswer(request: whole.request, pick: others)))
        var posing = part
        posing.options[1] = ChoiceOption(id: others, name: "Linen shirt", host: "shop.threshold.test")
        // Fewer than none is never written, so it's planted in the frame's own text.
        for bad in [try Self.body(part).replacing(#""more":9"#, with: #""more":-1"#), try Self.body(posing)] {
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(LinkWire.ChoiceAsk.self, from: Data(bad.utf8)) }
        }
    }

    @Test("A note's mark crosses by ids, only on an option shown, two at most; with none the frame is as before")
    func notesMarks() throws {
        typealias Mark = LinkWire.ChoiceAsk.NoteMark
        let expires = Date(timeIntervalSinceReferenceDate: 800_000_000), note = UUID()
        let marks = [Mark(option: Self.options[0].id, note: note), Mark(option: Self.options[2].id, note: UUID())]
        let ask = LinkWire.ChoiceAsk(task: UUID(), options: Self.options, expires: expires, question: "Size", marks: marks)
        #expect(try JSONDecoder().decode(LinkWire.ChoiceAsk.self, from: Data(Self.body(ask).utf8)) == ask)
        var bare = ask
        bare.marks = []
        #expect(try !Self.body(bare).contains("marks"))
        for bad in [[Mark(option: "another", note: note)], marks + [Mark(option: Self.options[1].id, note: note)]] {
            var planted = ask
            planted.marks = bad
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(LinkWire.ChoiceAsk.self, from: Data(Self.body(planted).utf8)) }
        }
        // A row a tripwire stops takes its mark with it.
        var tripped = Self.options
        tripped[0].detail = "ships to \(Desks.canary)"
        let screened = LinkTripwire.profile.screened(LinkWire.ChoiceAsk(task: UUID(), options: tripped, expires: expires, marks: marks))
        #expect(screened.dropped == 1 && screened.marks == [marks[1]])
    }

    @Test("Each end's tripwire drops a row holding a value and counts it; the rest go on")
    func theTripwireScreensEachRow() throws {
        var tripped = Self.options
        tripped[1].detail = "ships to \(Desks.canary)"
        let ask = LinkWire.ChoiceAsk(task: UUID(), options: tripped, expires: .distantFuture)
        #expect(!LinkTripwire.profile.admits(ask), "the control: the whole frame trips")
        let screened = LinkTripwire.profile.screened(ask)
        #expect(screened.options == [Self.options[0], Self.options[2]] && screened.dropped == 1)
        #expect(LinkTripwire.profile.admits(screened))
        #expect(LinkTripwire.profile.screened(screened) == screened, "screened again, nothing more goes")

        var named = Self.options
        named[0].name = "Gift wrap to \(Self.written)"
        let sent = LinkWire.ChoiceAsk(task: UUID(), options: named, dropped: 1, expires: .distantFuture)
        #expect(LinkTripwire.profile.screened(sent) == sent, "the canaries alone don't know it")
        let onThePhone = Self.phoneTripwire().screened(sent)
        #expect(onThePhone.options == Array(Self.options[1...]) && onThePhone.dropped == 2)
    }

    // MARK: - The Mac's desk

    @Test("A choice waits for the person: the options go, the card waits for you, and the pick comes back")
    func aChoiceWaitsForThePerson() async throws {
        let outcomes = Collected<String>()
        let notices = Collected<LinkDesk.Notice>()
        let desk = LinkDesk(awayGrace: .zero, notify: { notices.add($0) }, runner: Self.choosing(into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        let submit = ContextDeskTests.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await until { !wire.of(LinkWire.ChoiceAsk.self).isEmpty })
        let ask = try #require(wire.of(LinkWire.ChoiceAsk.self).first)
        #expect(ask.task == submit.id && ask.options == Self.options && ask.dropped == 0)
        #expect(ask.expires.timeIntervalSinceNow > 290 && ask.expires.timeIntervalSinceNow <= 300)
        #expect(await desk.card(submit.id)?.state == .waitingForYou)
        #expect(!notices.all.contains(.choosing(ask)), "linked: the iPhone shows it itself")

        #expect(await desk.receive(try raw(LinkWire.ChoiceAnswer(request: ask.request, pick: Self.options[1].id))) == .handled)
        #expect(await until { outcomes.all == ["picked linen-shirt-white, 3 shown, 0 dropped"] })
        #expect(await until { await desk.card(submit.id)?.state == .completed })
        #expect(wire.of(LinkWire.Card.self).map(\.state) == [.accepted, .waitingForYou, .working, .completed])
    }

    @Test("Not Now, a decline and the choice's expiry each end it with no pick, and the task goes on")
    func noPick() async throws {
        for ending in ["not now", "declined", "expired"] {
            let outcomes = Collected<String>(), expired = Collected<Bool>()
            let desk = LinkDesk(window: ending == "expired" ? .milliseconds(300) : .seconds(300), runner: Self.choosing(into: outcomes, expired: expired))
            let wire = Wire()
            _ = await desk.attach(wire.send, fields: [])
            _ = await desk.receive(try raw(ContextDeskTests.submit()))
            #expect(await until { !wire.of(LinkWire.ChoiceAsk.self).isEmpty })
            let request = try #require(wire.of(LinkWire.ChoiceAsk.self).first?.request)
            switch ending {
            case "not now": _ = await desk.receive(try raw(LinkWire.ChoiceAnswer(request: request, pick: nil, dropped: 1)))
            case "declined": _ = await desk.receive(try raw(LinkWire.AuthorizationDecline(request: request, reason: "not now")))
            default: break
            }
            #expect(await until { outcomes.all == ["picked none, 3 shown, \(ending == "not now" ? 1 : 0) dropped"] }, "\(ending): \(outcomes.all)")
            #expect(expired.all == [ending == "expired"], "only that one is nobody's no")
        }
    }

    @Test("An answer the choice doesn't admit stops the task: an option it didn't show, or more dropped than it sent")
    func anAnswerOutOfRange() async throws {
        for (pick, dropped) in [("plain-tee", 0), (Self.options[0].id, 4)] {
            let outcomes = Collected<String>()
            let desk = LinkDesk(runner: Self.choosing(into: outcomes))
            let wire = Wire()
            _ = await desk.attach(wire.send, fields: [])
            _ = await desk.receive(try raw(ContextDeskTests.submit()))
            #expect(await until { !wire.of(LinkWire.ChoiceAsk.self).isEmpty })
            let request = try #require(wire.of(LinkWire.ChoiceAsk.self).first?.request)
            #expect(await desk.receive(try raw(LinkWire.ChoiceAnswer(request: request, pick: pick, dropped: dropped))) == .handled)
            #expect(await until { outcomes.all == ["\(ContextError.answerOutOfRange)"] })
        }
    }

    @Test("A row the Mac's tripwire refuses is dropped and counted, can't be picked, and the session goes on; with every row refused, nothing is asked")
    func aTrippedRowIsDropped() async throws {
        var tripped = Self.options
        tripped[0].name = "Linen shirt for \(Desks.canary)"
        for pick in [tripped[0].id, Self.options[2].id] {
            let outcomes = Collected<String>()
            let desk = LinkDesk(runner: Self.choosing(tripped, into: outcomes))
            let wire = Wire()
            _ = await desk.attach(wire.send, fields: [])
            _ = await desk.receive(try raw(ContextDeskTests.submit()))
            #expect(await until { !wire.of(LinkWire.ChoiceAsk.self).isEmpty })
            let ask = try #require(wire.of(LinkWire.ChoiceAsk.self).first)
            #expect(ask.options == Array(Self.options[1...]) && ask.dropped == 1)
            #expect(wire.all.allSatisfy { LinkTripwire.profile.admits($0) })
            _ = await desk.receive(try raw(LinkWire.ChoiceAnswer(request: ask.request, pick: pick, dropped: 1)))
            let expected = pick == tripped[0].id ? "\(ContextError.answerOutOfRange)" : "picked oxford-shirt-blue, 2 shown, 2 dropped"
            #expect(await until { outcomes.all == [expected] }, "\(outcomes.all)")
        }

        let outcomes = Collected<String>()
        let everyRow = Self.options.map { option in
            var option = option
            option.detail = "for \(Desks.canary)"
            return option
        }
        let desk = LinkDesk(runner: Self.choosing(everyRow, into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        _ = await desk.receive(try raw(ContextDeskTests.submit()))
        #expect(await until { outcomes.all == ["picked none, 0 shown, 3 dropped"] })
        #expect(wire.of(LinkWire.ChoiceAsk.self).isEmpty)
    }

    @Test("A choice while the iPhone is away is noticed for the notification: a question's words, its request, and no option's words")
    func awayItIsNoticed() async throws {
        let notices = Collected<LinkDesk.Notice>()
        let desk = LinkDesk(awayGrace: .zero, notify: { notices.add($0) }, runner: Self.choosing(into: Collected<String>()))
        let wire = Wire()
        let session = await desk.attach(wire.send, fields: [])
        _ = await desk.receive(try raw(ContextDeskTests.submit()))
        #expect(await until { !wire.of(LinkWire.ChoiceAsk.self).isEmpty })
        let ask = try #require(wire.of(LinkWire.ChoiceAsk.self).first)
        await desk.detach(session)
        #expect(await until { notices.all.contains(.choosing(ask)) })

        let payload = try #require(PushSummary.payload(for: ask))
        let text = String(decoding: payload, as: UTF8.self)
        #expect(text.contains(PushSummary.questionTitle) && text.contains(#""choice":"\#(ask.request.uuidString)""#) && text.contains("time-sensitive"))
        #expect(!Self.options.contains { text.contains($0.name) || text.contains($0.id) })
        let info = try #require(try JSONSerialization.jsonObject(with: payload) as? [AnyHashable: Any])
        #expect(PushSummary.request(in: info) == ask.request)
    }

    @Test("While a choice is open, the Live Activity shows the question's phase, never Face ID's")
    func itsPhaseIsAQuestions() async throws {
        let notices = Collected<LinkDesk.Notice>()
        let desk = LinkDesk(awayGrace: .zero, notify: { notices.add($0) }, runner: Self.choosing(into: Collected<String>()))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        let submit = ContextDeskTests.submit()
        _ = await desk.receive(try raw(submit))
        _ = await desk.receive(try raw(LinkWire.ActivityToken(task: submit.id, token: Data([1]))))
        #expect(await until { !wire.of(LinkWire.ChoiceAsk.self).isEmpty })
        let ask = try #require(wire.of(LinkWire.ChoiceAsk.self).first)
        #expect(await until {
            notices.all.contains { notice in if case .phase(_, _, let state) = notice { state.phase == .question } else { false } }
        })
        _ = await desk.receive(try raw(LinkWire.ChoiceAnswer(request: ask.request, pick: Self.options[0].id)))
        #expect(await until { await desk.card(submit.id)?.state == .completed })
        let phases = notices.all.compactMap { notice -> TaskPhase? in if case .phase(_, _, let state) = notice { state.phase } else { nil } }
        #expect(!phases.contains(.faceID) && phases.last == .done, "\(phases)")
    }

    // MARK: - The phone's desk

    @Test("The phone holds a choice once, screened by its own tripwire, and answers it once, with what it dropped")
    func thePhoneHoldsAChoice() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(tripwire: Self.phoneTripwire(), now: { clock.now })
        let events = Next(phone.events)
        let wire = Wire()
        _ = await phone.attach(wire.send)
        var named = Self.options
        named[2].detail = "engraved for \(Self.written)"
        let sent = LinkWire.ChoiceAsk(task: UUID(), options: named, dropped: 1, expires: clock.now.addingTimeInterval(300))
        #expect(await phone.receive(try raw(sent)) == .handled)
        let held = LinkWire.ChoiceAsk(request: sent.request, task: sent.task, options: Array(Self.options[..<2]), dropped: 2, expires: sent.expires)
        #expect(await events() == .choice(held))
        _ = await phone.receive(try raw(sent))
        #expect(await events(0.2) == nil, "sent again while open: the same request")
        #expect(await phone.openChoices == [held])

        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.choose(sent.request, pick: named[2].id) }
        #expect(wire.of(LinkWire.ChoiceAnswer.self).isEmpty, "a pick it didn't show isn't sent")
        try await phone.choose(sent.request, pick: Self.options[1].id)
        #expect(wire.of(LinkWire.ChoiceAnswer.self) == [LinkWire.ChoiceAnswer(request: sent.request, pick: Self.options[1].id, dropped: 1)])
        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.choose(sent.request, pick: nil) }
        #expect(await phone.openChoices.isEmpty)
    }

    @Test("Not Now on the phone is an answer with no pick; a choice with no row left is answered so at once, unseen")
    func thePhonesNotNow() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(tripwire: Self.phoneTripwire(), now: { clock.now })
        let events = Next(phone.events)
        let wire = Wire()
        _ = await phone.attach(wire.send)
        let ask = LinkWire.ChoiceAsk(task: UUID(), options: Self.options, expires: clock.now.addingTimeInterval(300))
        _ = await phone.receive(try raw(ask))
        #expect(await events() == .choice(ask))
        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.choose(ask.request, pick: LinkWire.ChoiceAsk.others) }
        try await phone.choose(ask.request, pick: nil)
        #expect(wire.of(LinkWire.ChoiceAnswer.self) == [LinkWire.ChoiceAnswer(request: ask.request, pick: nil)])
        // One part of a longer choice, a row of it stopped here: the others may be asked for.
        var tripped = Self.options
        tripped[0].detail = "to \(Self.written)"
        let part = LinkWire.ChoiceAsk(task: UUID(), options: tripped, expires: clock.now.addingTimeInterval(300), more: 4)
        _ = await phone.receive(try raw(part))
        guard case .choice(let shown)? = await events() else { Issue.record("the part wasn't shown"); return }
        #expect(shown.options.count == 2 && shown.more == 4)
        try await phone.choose(part.request, pick: LinkWire.ChoiceAsk.others)
        #expect(wire.of(LinkWire.ChoiceAnswer.self).last == LinkWire.ChoiceAnswer(request: part.request, pick: LinkWire.ChoiceAsk.others, dropped: 1))

        let everyRow = Self.options.map { option in
            var option = option
            option.detail = "to \(Self.written)"
            return option
        }
        let empty = LinkWire.ChoiceAsk(task: UUID(), options: everyRow, expires: clock.now.addingTimeInterval(300))
        _ = await phone.receive(try raw(empty))
        #expect(await events(0.2) == nil, "nothing to show")
        #expect(wire.of(LinkWire.ChoiceAnswer.self).last == LinkWire.ChoiceAnswer(request: empty.request, pick: nil, dropped: 3))
        #expect(await phone.openChoices.isEmpty)
    }
}
