import Envelope
import Fields
import Foundation
import Household
@testable import Link
import Testing

/// What a site's form needs and nobody said (milestone 9, stepping in): frames 74–75, what a card can ask at all, the Mac's desk
/// waiting for the answers and the iPhone's holding the questions.
struct BoxFramesTests {
    typealias Box = LinkWire.BoxAsk.Box
    static let boxes = [Box("How many people are coming?", .number), Box("Start", .list, answers: ["09:00", "14:00"])]
    static let expires = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func ask(_ boxes: [Box] = boxes, site: String = "loom.threshold.test") -> LinkWire.BoxAsk { LinkWire.BoxAsk(task: UUID(), site: site, boxes: boxes, expires: expires) }

    static func asking(_ boxes: [Box] = boxes, into outcomes: Collected<String>) -> LinkDesk.Runner {
        { run in
            do {
                let reply = try await run.answers(to: boxes, of: "loom.threshold.test")
                outcomes.add("\(reply.answers.map { "\($0)" } ?? "none"), \(reply.tooLong) too long")
                await run.update(.completed, result: "1000")
            } catch { outcomes.add("\(error)") }
        }
    }

    // MARK: On the wire

    @Test("The questions and the answers read and write; frames 74–75 are dialect 5's, each sent one way, on the session alone")
    func onTheWire() throws {
        let ask = Self.ask()
        #expect(try JSONDecoder().decode(LinkWire.BoxAsk.self, from: Data(ChoiceFramesTests.body(ask).utf8)) == ask)
        for answer in [LinkWire.BoxAnswer(request: ask.request, answers: [4, 1]), .init(request: ask.request, answers: nil, tooLong: 1)] {
            #expect(try JSONDecoder().decode(LinkWire.BoxAnswer.self, from: Data(ChoiceFramesTests.body(answer).utf8)) == answer)
        }
        #expect(LinkWire.FrameType.boxAsk.rawValue == 74 && LinkWire.FrameType.boxAnswer.rawValue == 75)
        for (type, side, other) in [(LinkWire.FrameType.boxAsk, LinkWire.Side.mac, LinkWire.Side.phone), (.boxAnswer, .phone, .mac)] {
            #expect(LinkWire.refusal(of: type, from: side, on: .session, dialect: 5) == nil)
            #expect(LinkWire.refusal(of: type, from: side, on: .session, dialect: 4) == LinkWire.Code.wireVersion)
            #expect(LinkWire.refusal(of: type, from: other, on: .session, dialect: 5) == LinkWire.Code.unexpectedFrame)
            #expect(LinkWire.refusal(of: type, from: side, on: .ceremony, dialect: 5) == LinkWire.Code.unexpectedFrame)
        }
    }

    @Test("A card asks a list to pick from or a short number, by a question it can show whole, and nothing else a form may hold")
    func whatACardAsks() {
        #expect(Box(FormBox("Start", .list, answers: ["09:00"])) == Box("Start", .list, answers: ["09:00"]) && Box(FormBox(" How\n many ", .number))?.question == "How many")
        for kind in [FormBox.Kind.words, .day, .time, .tick] { #expect(Box(FormBox("Q", kind)) == nil, "\(kind)") }
        let long = String(repeating: "a", count: LinkWire.BoxAsk.longest + 1)
        for box in [FormBox("", .number), FormBox(long, .number), FormBox("Q", .list), FormBox("Q", .list, answers: ["a", "a"]), FormBox("Q", .list, answers: ["a", ""]), FormBox("Q", .list, answers: [long]),
                    FormBox("Q", .list, answers: (0...LinkWire.BoxAsk.mostAnswers).map { "\($0)" })] { #expect(Box(box) == nil, "\(box.question.prefix(3)) \(box.answers.count)") }
        #expect(Self.ask().isShowable)
        for bad in [Self.ask([]), Self.ask(site: ""), Self.ask([Self.boxes[0], Self.boxes[0]]), Self.ask((0..<4).map { Box("Q\($0)", .number) })] { #expect(!bad.isShowable) }
        var reordered = Self.ask()
        reordered.boxes[0].question = "How many\u{202E}"
        #expect(!reordered.isShowable, "a mark that would reorder what's read")
    }

    @Test("What can be answered: a place in the list, and a number of three digits, so no code, PIN, card number or year")
    func answers() {
        let ask = Self.ask()
        for (answers, admitted) in [([4, 1], true), ([0, 0], true), ([999, 1], true), ([1_000, 1], false), ([-1, 1], false), ([4, 2], false), ([4], false), ([4, 1, 1], false), ([], false)] {
            #expect(ask.admits(answers) == admitted, "\(answers)")
        }
        typealias Typed = LinkWire.BoxAsk.Typed
        for (text, typed) in [("", Typed.nothing), (" ", .nothing), ("4", .number(4)), (" 12 ", .number(12)), ("999", .number(999)), ("007", .number(7)), ("٤", .number(4)), ("1000", .tooLong), ("0004", .tooLong), ("1987", .tooLong),
                              ("4111111111111111", .tooLong), ("-4", .other), ("1.5", .other), ("1,5", .other), ("four", .other), ("½", .other), ("四", .number(4))] { #expect(Typed(text) == typed, "\(text)") }
    }

    // MARK: The Mac's desk

    @Test("The questions wait for the person as a question does, and the answers come back")
    func aRunWaits() async throws {
        let outcomes = Collected<String>(), notices = Collected<LinkDesk.Notice>(), desk = LinkDesk(awayGrace: .zero, notify: { notices.add($0) }, runner: Self.asking(into: outcomes)), wire = Wire()
        _ = await desk.attach(wire.send, fields: [], boxes: true)
        let submit = ContextDeskTests.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await until { !wire.of(LinkWire.BoxAsk.self).isEmpty })
        let ask = try #require(wire.of(LinkWire.BoxAsk.self).first)
        #expect(ask.task == submit.id && ask.boxes == Self.boxes && ask.site == "loom.threshold.test")
        #expect(await desk.card(submit.id)?.state == .waitingForYou)
        #expect(await desk.receive(try raw(LinkWire.BoxAnswer(request: ask.request, answers: [4, 1]))) == .handled)
        #expect(await until { outcomes.all == ["[4, 1], 0 too long"] })
        #expect(await until { await desk.card(submit.id)?.state == .completed })
        #expect(wire.of(LinkWire.Card.self).map(\.state) == [.accepted, .waitingForYou, .working, .completed])
    }

    @Test("A stop, a decline and the expiry each end it with no answer; one the ask doesn't admit stops the task")
    func noAnswer() async throws {
        for (ending, said) in [("stopped", "none, 1 too long"), ("declined", "none, 0 too long"), ("expired", "none, 0 too long"), ("wrong", "\(ContextError.answerOutOfRange)"), ("too many", "\(ContextError.answerOutOfRange)")] {
            let outcomes = Collected<String>(), desk = LinkDesk(window: ending == "expired" ? .milliseconds(300) : .seconds(300), runner: Self.asking(into: outcomes)), wire = Wire()
            _ = await desk.attach(wire.send, fields: [], boxes: true)
            _ = await desk.receive(try raw(ContextDeskTests.submit()))
            #expect(await until { !wire.of(LinkWire.BoxAsk.self).isEmpty })
            let request = try #require(wire.of(LinkWire.BoxAsk.self).first?.request)
            switch ending {
            case "stopped": _ = await desk.receive(try raw(LinkWire.BoxAnswer(request: request, answers: nil, tooLong: 1)))
            case "declined": _ = await desk.receive(try raw(LinkWire.AuthorizationDecline(request: request, reason: "not now")))
            case "wrong": _ = await desk.receive(try raw(LinkWire.BoxAnswer(request: request, answers: [1_000, 1])))
            case "too many": _ = await desk.receive(try raw(LinkWire.BoxAnswer(request: request, answers: nil, tooLong: 3)))
            default: break
            }
            #expect(await until { outcomes.all == [said] }, "\(ending): \(outcomes.all)")
        }
    }

    @Test("An iPhone that doesn't say it shows them is never asked, nor is anything a card can't show, nor a question that holds one of the person's details")
    func neverAsked() async throws {
        for (boxes, shows) in [(Self.boxes, false), ([], true), ([Self.boxes[0], Self.boxes[0]], true), ([Box("Is it \(Desks.canary)?", .number)], true)] {
            let outcomes = Collected<String>(), desk = LinkDesk(runner: Self.asking(boxes, into: outcomes)), wire = Wire()
            _ = await desk.attach(wire.send, fields: [], boxes: shows)
            #expect(desk.asksBoxes == shows)
            _ = await desk.receive(try raw(ContextDeskTests.submit()))
            #expect(await until { outcomes.all == ["none, 0 too long"] })
            #expect(wire.of(LinkWire.BoxAsk.self).isEmpty)
        }
    }

    // MARK: The iPhone's desk

    @Test("The iPhone shows them once, answers once, and never with what they don't admit; one it couldn't show whole gets no answer at once")
    func thePhone() async throws {
        let clock = HandClock(), phone = PhoneDesk(now: { clock.now }), events = Next(phone.events), wire = Wire()
        _ = await phone.attach(wire.send)
        var ask = Self.ask()
        ask.expires = clock.now.addingTimeInterval(300)
        for _ in 0..<2 { _ = await phone.receive(try raw(ask)) }
        #expect(await events() == .boxes(ask))
        #expect(await events(0.2) == nil)
        #expect(await phone.openBoxes == [ask])
        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.answer(ask.request, boxes: [4, 2]) }
        try await phone.answer(ask.request, boxes: [4, 1])
        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.answer(ask.request, boxes: [4, 1]) }
        #expect(wire.of(LinkWire.BoxAnswer.self) == [.init(request: ask.request, answers: [4, 1])])
        #expect(await phone.openBoxes.isEmpty)
        var bad = Self.ask([Self.boxes[0], Self.boxes[0]])
        bad.expires = clock.now.addingTimeInterval(300)
        _ = await phone.receive(try raw(bad))
        #expect(await events(0.2) == nil)
        #expect(wire.of(LinkWire.BoxAnswer.self).last == .init(request: bad.request, answers: nil))
    }

    @Test("The push for them has a question's words and the request, and none of the site's")
    func push() throws {
        let ask = Self.ask(), payload = try #require(PushSummary.payload(for: ask)), text = String(decoding: payload, as: UTF8.self)
        #expect(!text.contains("How many") && !text.contains("loom"))
        let info = try #require(JSONSerialization.jsonObject(with: payload) as? [AnyHashable: Any])
        #expect(PushSummary.request(in: info) == ask.request)
    }
}
