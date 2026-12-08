import Envelope
import Fields
import Foundation
import Household
@testable import Link
import Synchronization
import Testing

/// The context's requests on both desks (milestone 5, item 2): the ask for the context, which
/// the phone answers with no prompt, and the draw question, which the person answers.
struct ContextDeskTests {
    static let home = LinkFramesTests.three
    static let studio = UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!
    static let sensitive = LinkFramesTests.four
    static let compartment = Compartment(
        entries: LinkFramesTests.compartment.entries,
        profiles: LinkFramesTests.compartment.profiles + [Compartment.Profile(id: studio, label: "Studio", fields: [.name, .streetAddress])],
        defaultProfile: home, heldBack: 1)
    static let question = DrawQuestion(profiles: [home, studio], sensitive: [sensitive])

    static func submit(_ text: String = "buy the thing") -> LinkWire.TaskSubmit {
        LinkWire.TaskSubmit(id: UUID(), text: text, source: .typed)
    }

    /// A runner that reads the context once and records how the read ended.
    static func reading(into outcomes: Collected<String>) -> LinkDesk.Runner {
        { run in
            do {
                let compartment = try await run.context()
                outcomes.add("granted \(compartment)")
                await run.update(.completed, result: "1000")
            } catch {
                outcomes.add("\(error)")
            }
        }
    }

    /// A runner that asks `question` once and records the answer, or how the ask ended.
    static func questioning(_ question: DrawQuestion = question, into outcomes: Collected<String>) -> LinkDesk.Runner {
        { run in
            do {
                let answer = try await run.question(question, labels: ["Home", "Studio"])
                outcomes.add("answered \(answer.profile == studio ? "Studio" : "\(String(describing: answer.profile))"), \(answer.allowed.count) allowed")
                await run.update(.completed, result: "1000")
            } catch {
                outcomes.add("\(error)")
            }
        }
    }

    static func grant(_ request: UUID, _ compartment: Compartment = compartment) -> LinkWire.ContextGrant {
        LinkWire.ContextGrant(request: request, compartment: compartment)
    }

    static func answer(_ request: UUID, profile: UUID? = studio, allowed: [UUID] = []) -> LinkWire.DrawAnswer {
        LinkWire.DrawAnswer(request: request, answer: DrawAnswer(profile: profile, allowed: allowed))
    }

    // MARK: - The Mac's desk: the context

    /// The phone grants the context with no prompt, so the card never waits for the person.
    @Test func aContextReadNeverWaitsForThePerson() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.reading(into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        let submit = Self.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await until { !wire.of(LinkWire.ContextAsk.self).isEmpty })
        let ask = try #require(wire.of(LinkWire.ContextAsk.self).first)
        #expect(ask.task == submit.id)
        #expect(ask.expires.timeIntervalSinceNow > 25 && ask.expires.timeIntervalSinceNow <= 30)
        #expect(await desk.card(submit.id)?.state == .accepted)
        #expect(await desk.openAsks.isEmpty)
        #expect(await desk.openRequests == 1)

        #expect(await desk.receive(try raw(Self.grant(ask.request))) == .handled)
        #expect(await until { outcomes.all == ["granted \(Self.compartment)"] })
        #expect(await until { await desk.card(submit.id)?.state == .completed })
        #expect(wire.of(LinkWire.Card.self).map(\.state) == [.accepted, .completed], "never waiting for you")
    }

    @Test(arguments: Unavailability.allCases)
    func aGrantWithNoCompartmentStopsTheReadWithItsReason(reason: Unavailability) async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.reading(into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        _ = await desk.receive(try raw(Self.submit()))
        #expect(await until { !wire.of(LinkWire.ContextAsk.self).isEmpty })
        let request = try #require(wire.of(LinkWire.ContextAsk.self).first?.request)
        #expect(await desk.receive(try raw(LinkWire.ContextGrant(request: request, unavailable: reason))) == .handled)
        #expect(await until { outcomes.all == ["\(ContextError.unavailable(reason))"] })
    }

    @Test func aMalformedGrantStopsTheRead() async throws {
        var noDefault = Self.compartment
        noDefault.defaultProfile = UUID()
        var twice = Self.compartment
        twice.profiles.append(twice.profiles[0])
        let both = RawFrame<LinkWire.FrameType>(type: .contextGrant, body: try JSONEncoder().encode(
            ["request": AnyEncodable(UUID()), "compartment": AnyEncodable(Self.compartment), "unavailable": AnyEncodable(Unavailability.label)]))
        for (body, expected) in [
            (try raw(Self.grant(UUID(), noDefault)).body, "the context can't be used (its default profile isn't among its profiles)"),
            (try raw(Self.grant(UUID(), twice)).body, "the context can't be used (a profile's id repeats)"),
            (both.body, "the context can't be used (the grant holds both a compartment and a reason, or neither)"),
        ] {
            let outcomes = Collected<String>()
            let desk = LinkDesk(runner: Self.reading(into: outcomes))
            let wire = Wire()
            _ = await desk.attach(wire.send, fields: [])
            _ = await desk.receive(try raw(Self.submit()))
            #expect(await until { !wire.of(LinkWire.ContextAsk.self).isEmpty })
            let request = try #require(wire.of(LinkWire.ContextAsk.self).first?.request)
            // The same body, for the open request.
            var object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            object["request"] = request.uuidString
            let frame = RawFrame<LinkWire.FrameType>(type: .contextGrant, body: try JSONSerialization.data(withJSONObject: object))
            #expect(await desk.receive(frame) == .handled)
            #expect(await until { outcomes.all == [expected] })
        }
    }

    /// The ask for the context has its own window, shorter than an ask's: the phone answers
    /// it without the person. A grant after it closed is dropped, and the stream goes on.
    @Test func aContextAskExpiresInItsOwnWindowAndALateGrantIsDropped() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(contextWindow: .milliseconds(200), runner: Self.reading(into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        _ = await desk.receive(try raw(Self.submit()))
        #expect(await until { !wire.of(LinkWire.ContextAsk.self).isEmpty })
        let request = try #require(wire.of(LinkWire.ContextAsk.self).first?.request)
        #expect(await until { outcomes.all == ["the iPhone didn't answer in time"] })
        #expect(wire.of(LinkWire.AuthorizationWithdrawn.self) == [.init(request: request, because: .expired)])
        #expect(await desk.receive(try raw(Self.grant(request))) == .handled)
        try await Task.sleep(for: .milliseconds(50))
        #expect(outcomes.all.count == 1)
    }

    /// A grant or answer for a request that isn't open is dropped, not refused: the phone may
    /// have answered a request the Mac sent again. Its entries are never decoded.
    @Test func aGrantOrAnswerForARequestThatIsntOpenIsDroppedUnread() async throws {
        let desk = LinkDesk { _ in }
        _ = await desk.attach(Wire().send, fields: [])
        let unreadable = RawFrame<LinkWire.FrameType>(type: .contextGrant, body: Data(#"{"request":"\#(UUID().uuidString)","compartment":"not a compartment"}"#.utf8))
        #expect(await desk.receive(unreadable) == .handled)
        #expect(await desk.receive(try raw(Self.grant(UUID()))) == .handled)
        #expect(await desk.receive(try raw(Self.answer(UUID()))) == .handled)
        let headless = RawFrame<LinkWire.FrameType>(type: .contextGrant, body: Data(#"{"compartment":{}}"#.utf8))
        #expect(await desk.receive(headless) == .refuse(code: "unexpected-frame", message: "a contextGrant frame didn't decode"))
        let mangled = RawFrame<LinkWire.FrameType>(type: .drawAnswer, body: Data(#"{"request":"\#(UUID().uuidString)","allowed":"no"}"#.utf8))
        #expect(await desk.receive(mangled) == .refuse(code: "unexpected-frame", message: "a drawAnswer frame didn't decode"))
    }

    /// The phone may grant a request the Mac sent again: the first grant answers it, and the
    /// second is dropped.
    @Test func aGrantSentTwiceAnswersOnce() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.reading(into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        _ = await desk.receive(try raw(Self.submit()))
        #expect(await until { !wire.of(LinkWire.ContextAsk.self).isEmpty })
        let request = try #require(wire.of(LinkWire.ContextAsk.self).first?.request)
        #expect(await desk.receive(try raw(Self.grant(request))) == .handled)
        #expect(await desk.receive(try raw(LinkWire.ContextGrant(request: request, unavailable: .tripwire))) == .handled)
        #expect(await until { outcomes.all.count == 1 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(outcomes.all == ["granted \(Self.compartment)"])
    }

    // MARK: - The Mac's desk: the question

    @Test func aQuestionWaitsForThePersonAndIsNoticedByItsLabels() async throws {
        let outcomes = Collected<String>()
        let notices = Collected<LinkDesk.Notice>()
        let desk = LinkDesk(notify: { notices.add($0) }, runner: Self.questioning(into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        let submit = Self.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await until { !wire.of(LinkWire.DrawQuestion.self).isEmpty })
        let question = try #require(wire.of(LinkWire.DrawQuestion.self).first)
        #expect(question.task == submit.id && question.question == Self.question)
        #expect(question.expires.timeIntervalSinceNow > 290 && question.expires.timeIntervalSinceNow <= 300)
        #expect(await desk.card(submit.id)?.state == .waitingForYou)
        #expect(notices.all.contains(.questioned(question, labels: ["Home", "Studio"])))

        #expect(await desk.receive(try raw(Self.answer(question.request, allowed: [Self.sensitive]))) == .handled)
        #expect(await until { outcomes.all == ["answered Studio, 1 allowed"] })
        #expect(await until { await desk.card(submit.id)?.state == .completed })
        #expect(wire.of(LinkWire.Card.self).map(\.state) == [.accepted, .waitingForYou, .working, .completed])
    }

    /// An answer the question doesn't admit stops the run: a profile it didn't offer, an
    /// entry it didn't ask about, an entry twice, or a profile when it offered none.
    @Test(arguments: [
        (DrawQuestion(profiles: [ContextDeskTests.home], sensitive: [ContextDeskTests.sensitive]), DrawAnswer(profile: ContextDeskTests.studio)),
        (DrawQuestion(profiles: [ContextDeskTests.home], sensitive: [ContextDeskTests.sensitive]), DrawAnswer(profile: ContextDeskTests.home, allowed: [UUID()])),
        (DrawQuestion(profiles: [ContextDeskTests.home], sensitive: [ContextDeskTests.sensitive]),
         DrawAnswer(profile: ContextDeskTests.home, allowed: [ContextDeskTests.sensitive, ContextDeskTests.sensitive])),
        (DrawQuestion(sensitive: [ContextDeskTests.sensitive]), DrawAnswer(profile: ContextDeskTests.home)),
        (DrawQuestion(profiles: [ContextDeskTests.home]), DrawAnswer()),
    ])
    func anAnswerTheQuestionDoesntAdmitStopsTheRun(question: DrawQuestion, answer: DrawAnswer) async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.questioning(question, into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        _ = await desk.receive(try raw(Self.submit()))
        #expect(await until { !wire.of(LinkWire.DrawQuestion.self).isEmpty })
        let request = try #require(wire.of(LinkWire.DrawQuestion.self).first?.request)
        #expect(await desk.receive(try raw(LinkWire.DrawAnswer(request: request, answer: answer))) == .handled)
        #expect(await until { outcomes.all == ["the answer wasn't one the question offered"] })
    }

    @Test func aDeclinedQuestionOrContextAskStopsTheRunWithItsReason() async throws {
        for reading in [false, true] {
            let outcomes = Collected<String>()
            let desk = LinkDesk(runner: reading ? Self.reading(into: outcomes) : Self.questioning(into: outcomes))
            let wire = Wire()
            _ = await desk.attach(wire.send, fields: [])
            _ = await desk.receive(try raw(Self.submit()))
            #expect(await until { await desk.openRequests == 1 })
            let request = try #require(reading ? wire.of(LinkWire.ContextAsk.self).first?.request : wire.of(LinkWire.DrawQuestion.self).first?.request)
            #expect(await desk.receive(try raw(LinkWire.AuthorizationDecline(request: request, reason: "not now"))) == .handled)
            #expect(await until { outcomes.all == ["the iPhone declined (not now)"] })
            #expect(wire.of(LinkWire.AuthorizationWithdrawn.self).isEmpty)
        }
    }

    // MARK: - The Mac's desk: every request

    @Test func openRequestsAreSentAgainOnEveryNewSessionUntilAnswered() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk { run in
            async let context = Self.reading(into: outcomes)(run)
            async let question = Self.questioning(into: outcomes)(run)
            _ = await (context, question)
        }
        let first = Wire()
        let session = await desk.attach(first.send, fields: [])
        _ = await desk.receive(try raw(Self.submit()))
        #expect(await until { await desk.openRequests == 2 })
        let ask = try #require(first.of(LinkWire.ContextAsk.self).first)
        let question = try #require(first.of(LinkWire.DrawQuestion.self).first)

        await desk.detach(session)
        let second = Wire()
        _ = await desk.attach(second.send, fields: [])
        #expect(second.of(LinkWire.ContextAsk.self) == [ask] && second.of(LinkWire.DrawQuestion.self) == [question])
        #expect(second.types.first == .contextAsk, "soonest to expire first")

        _ = await desk.receive(try raw(Self.grant(ask.request)))
        _ = await desk.receive(try raw(Self.answer(question.request)))
        #expect(await until { Set(outcomes.all) == ["granted \(Self.compartment)", "answered Studio, 0 allowed"] })
        let third = Wire()
        _ = await desk.attach(third.send, fields: [])
        #expect(third.of(LinkWire.ContextAsk.self).isEmpty && third.of(LinkWire.DrawQuestion.self).isEmpty)
    }

    @Test func requestsOpenWhenTheTaskIsCancelledAreWithdrawn() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk { run in
            async let context = Self.reading(into: outcomes)(run)
            async let question = Self.questioning(into: outcomes)(run)
            _ = await (context, question)
        }
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        let submit = Self.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await until { await desk.openRequests == 2 })
        _ = await desk.receive(try raw(LinkWire.TaskCancel(id: submit.id)))
        #expect(await until { outcomes.all == ["CancellationError()", "CancellationError()"] })
        #expect(Set(wire.of(LinkWire.AuthorizationWithdrawn.self).map(\.because)) == [.cancelled])
        #expect(wire.of(LinkWire.AuthorizationWithdrawn.self).count == 2)
        #expect(await until { await desk.card(submit.id)?.state == .cancelled })
        #expect(await desk.openRequests == 0)
    }

    @Test func requestsOpenWhenTheTaskEndsAreWithdrawn() async throws {
        let outcomes = Collected<String>()
        let wire = Wire()
        let desk = LinkDesk { run in
            Task { await Self.reading(into: outcomes)(run) }
            Task { await Self.questioning(into: outcomes)(run) }
            _ = await until { wire.of(LinkWire.ContextAsk.self).count == 1 && wire.of(LinkWire.DrawQuestion.self).count == 1 }
            await run.update(.completed, result: "1000")
        }
        _ = await desk.attach(wire.send, fields: [])
        _ = await desk.receive(try raw(Self.submit()))
        #expect(await until { outcomes.all == ["the request was withdrawn", "the request was withdrawn"] })
        #expect(wire.of(LinkWire.AuthorizationWithdrawn.self).map(\.because) == [.taskEnded, .taskEnded])
        #expect(await desk.openRequests == 0)
    }

    /// The card's draw line is ids and counts; when anything on the card trips the tripwire,
    /// it's withheld with the rest.
    @Test func theDrawLineGoesOnTheCardAndIsWithheldWithTheRest() async throws {
        let line = DrawLine(drawn: [Self.sensitive], profile: Self.studio, stayed: 11, heldBack: 1)
        let desk = LinkDesk { run in
            await run.update(draw: line)
            await run.update(.completed, result: run.task.text == "trip" ? Desks.canary : "1000")
        }
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        let clean = Self.submit(), tripped = Self.submit("trip")
        _ = await desk.receive(try raw(clean))
        _ = await desk.receive(try raw(tripped))
        #expect(await until { await desk.card(clean.id)?.state == .completed })
        #expect(await until { await desk.card(tripped.id)?.state == .completed })
        #expect(await desk.card(clean.id)?.draw == line)
        #expect(wire.of(LinkWire.Card.self).filter { $0.id == tripped.id }.map(\.draw) == [nil, line, nil])
        #expect(await desk.card(tripped.id)?.detail == LinkDesk.withheld)
    }

    @Test func eachDeskRefusesTheOthersContextFrames() async throws {
        let desk = LinkDesk { _ in }
        let ask = LinkWire.ContextAsk(request: UUID(), task: UUID(), expires: .distantFuture)
        let question = LinkWire.DrawQuestion(request: UUID(), task: UUID(), question: Self.question, expires: .distantFuture)
        #expect(await desk.receive(try raw(ask)) == .refuse(code: "unexpected-frame", message: "the Mac's desk doesn't take contextAsk"))
        #expect(await desk.receive(try raw(question)) == .refuse(code: "unexpected-frame", message: "the Mac's desk doesn't take drawQuestion"))
        let phone = PhoneDesk()
        #expect(await phone.receive(try raw(Self.grant(UUID()))) == .refuse(code: "unexpected-frame", message: "the phone's desk doesn't take contextGrant"))
        #expect(await phone.receive(try raw(Self.answer(UUID()))) == .refuse(code: "unexpected-frame", message: "the phone's desk doesn't take drawAnswer"))
    }

    // MARK: - The phone's desk

    static func contextAsk(_ request: UUID = UUID(), expires: Date) -> LinkWire.ContextAsk {
        LinkWire.ContextAsk(request: request, task: UUID(), expires: expires)
    }

    static func drawQuestion(_ request: UUID = UUID(), expires: Date) -> LinkWire.DrawQuestion {
        LinkWire.DrawQuestion(request: request, task: UUID(), question: question, expires: expires)
    }

    @Test func thePhoneHoldsAContextAskOnceAndGrantsItOnce() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(now: { clock.now })
        let events = Next(phone.events)
        let wire = Wire()
        _ = await phone.attach(wire.send)
        let ask = Self.contextAsk(expires: clock.now.addingTimeInterval(30))
        #expect(await phone.receive(try raw(ask)) == .handled)
        #expect(await events() == .contextAsk(ask))
        _ = await phone.receive(try raw(ask))
        #expect(await events(0.2) == nil, "sent again while open: the same request")

        #expect(try await phone.grant(ask.request, compartment: Self.compartment) == nil)
        #expect(wire.of(LinkWire.ContextGrant.self) == [Self.grant(ask.request)])
        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.grant(ask.request, compartment: Self.compartment) }
        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.grant(ask.request, unavailable: .vaultUnreadable) }
    }

    /// A request sent again after the phone answered it is held again, since the answer may
    /// never have arrived: the Mac drops a second one (`aGrantSentTwiceAnswersOnce`).
    @Test func aRequestSentAgainAfterItWasAnsweredIsHeldAgain() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(now: { clock.now })
        let events = Next(phone.events)
        let wire = Wire()
        _ = await phone.attach(wire.send)
        let ask = Self.contextAsk(expires: clock.now.addingTimeInterval(30))
        _ = await phone.receive(try raw(ask))
        #expect(await events() == .contextAsk(ask))
        try await phone.grant(ask.request, unavailable: .vaultUnreadable)
        _ = await phone.receive(try raw(ask))
        #expect(await events() == .contextAsk(ask))
        #expect(try await phone.grant(ask.request, compartment: Self.compartment) == nil)
        #expect(wire.of(LinkWire.ContextGrant.self).map(\.unavailable) == [.vaultUnreadable, nil])
    }

    /// A grant the tripwire refuses isn't sent, and nothing goes missing: the Mac gets the
    /// reason. The control: the same grant, clean, goes as it is.
    @Test func aGrantTheTripwireRefusesGoesAsItsReason() async throws {
        for (text, label) in [("leave it with \(Desks.canary)", "Home"), ("No wool.", "at \(Desks.canary)")] {
            let clock = HandClock()
            let phone = PhoneDesk(now: { clock.now })
            let wire = Wire()
            _ = await phone.attach(wire.send)
            let ask = Self.contextAsk(expires: clock.now.addingTimeInterval(30))
            _ = await phone.receive(try raw(ask))
            var tripped = Self.compartment
            tripped.entries[0].text = text
            tripped.profiles[0].label = label
            #expect(try await phone.grant(ask.request, compartment: tripped) == .tripwire)
            #expect(wire.of(LinkWire.ContextGrant.self) == [LinkWire.ContextGrant(request: ask.request, unavailable: .tripwire)])
            #expect(wire.all.allSatisfy { LinkTripwire.profile.admits($0) })
        }
    }

    /// Probe 6: 40 entries of 280 four-byte characters fit in a frame, with profiles beside
    /// them; a grant too large for one goes as its reason.
    @Test func theLargestGrantFitsAndALargerOneGoesAsTooLarge() async throws {
        func compartment(entries: Int) -> Compartment {
            let text = String(repeating: "𝄞", count: 280)
            #expect(text.utf8.count == 1120)
            return Compartment(entries: (0..<entries).map { _ in
                Compartment.Entry(id: UUID(), text: text, kind: .note, sensitive: false, written: Date(timeIntervalSince1970: 1_796_601_600), profile: Self.studio)
            }, profiles: Self.compartment.profiles + [Compartment.Profile(id: UUID(), label: "Gran's", fields: Array(SyntheticHousehold.gransValues.keys))],
                defaultProfile: Self.home, heldBack: 3)
        }
        let largest = compartment(entries: 40), larger = compartment(entries: 60)
        let length = { (c: Compartment) in try FrameCodec.encode(LinkWire.ContextGrant(request: UUID(), compartment: c)).count - 4 }
        #expect(try length(largest) < Int(LinkWire.maxFrameLength) && length(larger) > Int(LinkWire.maxFrameLength))
        for (compartment, expected) in [(largest, nil), (larger, Unavailability.tooLarge)] as [(Compartment, Unavailability?)] {
            let clock = HandClock()
            let phone = PhoneDesk(now: { clock.now })
            let wire = Wire()
            _ = await phone.attach(wire.send)
            let ask = Self.contextAsk(expires: clock.now.addingTimeInterval(30))
            _ = await phone.receive(try raw(ask))
            #expect(try await phone.grant(ask.request, compartment: compartment) == expected)
            #expect(wire.of(LinkWire.ContextGrant.self).map(\.unavailable) == [expected])
        }
    }

    @Test func thePhoneHoldsAQuestionUntilItsAnsweredWithdrawnOrExpired() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(now: { clock.now })
        let events = Next(phone.events)
        let wire = Wire()
        _ = await phone.attach(wire.send)
        let answered = Self.drawQuestion(expires: clock.now.addingTimeInterval(300))
        let withdrawn = Self.drawQuestion(expires: clock.now.addingTimeInterval(301))
        let expiring = Self.drawQuestion(expires: clock.now.addingTimeInterval(302))
        for question in [answered, withdrawn, expiring] {
            _ = await phone.receive(try raw(question))
            #expect(await events() == .question(question))
        }
        #expect(await phone.openQuestions == [answered, withdrawn, expiring])
        #expect(await phone.openAsks.isEmpty)

        try await phone.answer(answered.request, DrawAnswer(profile: Self.studio))
        #expect(wire.of(LinkWire.DrawAnswer.self) == [Self.answer(answered.request)])
        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.answer(answered.request, DrawAnswer(profile: Self.studio)) }

        _ = await phone.receive(try raw(LinkWire.AuthorizationWithdrawn(request: withdrawn.request, because: .cancelled)))
        #expect(await events() == .withdrawn(withdrawn.request, .cancelled))
        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.decline(withdrawn.request, reason: "not now") }

        clock.advance(303)
        #expect(await phone.openQuestions.isEmpty)
        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.answer(expiring.request, DrawAnswer(profile: Self.studio)) }
        #expect(wire.of(LinkWire.DrawAnswer.self).count == 1)
    }

    @Test func aQuestionCanBeDeclinedAndNothingGoesWithoutASession() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(now: { clock.now })
        let question = Self.drawQuestion(expires: clock.now.addingTimeInterval(300))
        _ = await phone.receive(try raw(question))
        await #expect(throws: PhoneDesk.DeskError.notConnected) { try await phone.answer(question.request, DrawAnswer(profile: Self.studio)) }
        #expect(await phone.openQuestions == [question])
        let wire = Wire()
        _ = await phone.attach(wire.send)
        try await phone.decline(question.request, reason: "not now")
        #expect(wire.of(LinkWire.AuthorizationDecline.self) == [.init(request: question.request, reason: "not now")])
        #expect(await phone.openQuestions.isEmpty)
    }
}

/// Encodes whatever it holds: a test's way to build a frame body no type would.
struct AnyEncodable: Encodable {
    let encode: (Encoder) throws -> Void
    init(_ value: some Encodable) { encode = value.encode }
    func encode(to encoder: Encoder) throws { try encode(encoder) }
}
