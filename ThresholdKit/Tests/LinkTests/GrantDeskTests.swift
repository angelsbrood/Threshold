import Envelope
import Foundation
import Grants
import Household
@testable import Link
import Testing

/// Grants on both desks (milestone 6, grants item 2): frames 70–71, on the pattern of the context
/// frames. The Mac asks, the card waits for the person, the phone holds the grant until it's
/// answered, withdrawn or past its expiry, and the Mac takes only an outcome the grant admits.
struct GrantDeskTests {
    static let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    static let window = DateInterval(start: start, duration: 14 * 86_400)
    /// Wren's birthday dinner: Friday, 19:00 to 22:00, inside the window.
    static let dinner = DateInterval(start: start.addingTimeInterval(3 * 86_400 + 19 * 3600), duration: 3 * 3600)

    static func find(task: UUID, id: UUID = UUID(), about: String = "the dinner with Wren") -> Grant {
        Grant.findEvent(about: about, in: window, task: task, id: id)
    }

    /// Three of a clinic's times, an hour each, a day apart.
    static let times = SiteTimes(site: "Ferrowyn Clinic", starts: [1, 2, 3].map { start.addingTimeInterval($0 * 86_400) }, minutes: 60)

    static func free(task: UUID, id: UUID = UUID()) -> Grant { Grant.firstFree(of: times, task: task, id: id) }

    /// A runner that asks for the grant `make` makes for its task, and records the outcome, or
    /// how the ask ended.
    static func granting(into outcomes: Collected<String>, _ make: @escaping @Sendable (UUID) -> Grant = { find(task: $0) }) -> LinkDesk.Runner {
        { run in
            do {
                let reply = try await run.grant(make(run.task.id))
                outcomes.add("\(reply.outcome.kind.rawValue), \(reply.outcome.returned) date(s)")
                await run.update(.completed, result: "1000")
            } catch {
                outcomes.add("\(error)")
            }
        }
    }

    // MARK: - On the wire

    @Test("The ask carries the grant and its expiry; the answer, the request and an outcome with no text")
    func onTheWire() throws {
        let one = LinkFramesTests.one, two = LinkFramesTests.two
        let ask = LinkWire.GrantAsk(grant: Self.find(task: two, id: one), expires: Date(timeIntervalSinceReferenceDate: 300))
        #expect(ask.request == one && ask.task == two)
        #expect(String(decoding: try FrameCodec.encode(ask).dropFirst(5), as: UTF8.self)
            == #"{"expires":300,"grant":{"givesBack":"one-date","id":"00000000-0000-0000-0000-000000000001","lasts":"this-task","operation":{"find":{"about":"the dinner with Wren"}},"reads":["title","time"],"source":"calendar","task":"00000000-0000-0000-0000-000000000002","window":{"duration":1209600,"start":800000000}}}"#)
        #expect(try FrameCodec.encode(ask)[4] == 70)
        let answer = LinkWire.GrantAnswer(request: one, outcome: .found(Self.dinner))
        #expect(String(decoding: try FrameCodec.encode(answer).dropFirst(5), as: UTF8.self)
            == #"{"outcome":{"dates":[{"end":800338400,"start":800327600}],"kind":"found"},"request":"00000000-0000-0000-0000-000000000001"}"#)
        #expect(try FrameCodec.encode(answer)[4] == 71)
        #expect(LinkWire.FrameType.grantAsk.sender == .mac && LinkWire.FrameType.grantAnswer.sender == .phone)
        #expect(LinkWire.FrameType.grantAsk.channels == [.session] && LinkWire.FrameType.grantAnswer.channels == [.session])
    }

    /// The largest grant: an "about" of 120 four-byte characters, well under the link's cap.
    @Test("The largest grant fits a frame")
    func theLargestGrantFits() throws {
        let about = String(repeating: "𝄞", count: Grant.longestAbout)
        let grant = Self.find(task: UUID(), about: about)
        #expect(grant.breach == nil)
        let length = try FrameCodec.encode(LinkWire.GrantAsk(grant: grant, expires: .distantFuture)).count - 4
        #expect(length < Int(LinkWire.maxFrameLength) / 64, "\(length) bytes")
        // The most of a site's times, two hundred, under the longest name, and its answer.
        let times = SiteTimes(site: String(repeating: "𝄞", count: Grant.longestSite), starts: (0..<Grant.mostTimes).map { Self.start.addingTimeInterval(Double($0) * 900) }, minutes: 45, saysLength: false)
        let many = Grant.firstFree(of: times, task: UUID())
        #expect(many.breach == nil)
        let large = try FrameCodec.encode(LinkWire.GrantAsk(grant: many, expires: .distantFuture)).count - 4
        #expect(large < Int(LinkWire.maxFrameLength) / 8, "\(large) bytes")
        #expect(try FrameCodec.encode(LinkWire.GrantAnswer(request: UUID(), outcome: .free([times.slot(at: times.starts[7])]))).count - 4 < 1024)
    }

    @Test("Each desk refuses the other's grant frame")
    func eachDeskRefusesTheOthers() async throws {
        let desk = LinkDesk { _ in }
        let ask = LinkWire.GrantAsk(grant: Self.find(task: UUID()), expires: .distantFuture)
        #expect(await desk.receive(try raw(ask)) == .refuse(code: "unexpected-frame", message: "the Mac's desk doesn't take grantAsk"))
        let phone = PhoneDesk()
        #expect(await phone.receive(try raw(LinkWire.GrantAnswer(request: UUID(), outcome: .notFound)))
            == .refuse(code: "unexpected-frame", message: "the phone's desk doesn't take grantAnswer"))
    }

    // MARK: - The Mac's desk

    @Test("A grant waits for the person: the card waits, the answer comes back as the outcome, and the card works on")
    func aGrantWaitsForThePerson() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.granting(into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [], sources: [.calendar])
        let submit = ContextDeskTests.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await until { !wire.of(LinkWire.GrantAsk.self).isEmpty })
        let ask = try #require(wire.of(LinkWire.GrantAsk.self).first)
        #expect(ask.task == submit.id && ask.grant.task == submit.id)
        #expect(ask.expires.timeIntervalSinceNow > 295 && ask.expires.timeIntervalSinceNow <= 300, "5 minutes, as a question")
        #expect(await desk.card(submit.id)?.state == .waitingForYou)
        #expect(await desk.openRequests == 1)

        #expect(await desk.receive(try raw(LinkWire.GrantAnswer(request: ask.request, outcome: .found(Self.dinner)))) == .handled)
        #expect(await until { outcomes.all == ["found, 1 date(s)"] })
        #expect(await until { await desk.card(submit.id)?.state == .completed })
        #expect(wire.of(LinkWire.Card.self).map(\.state) == [.accepted, .waitingForYou, .working, .completed])
        #expect(await desk.openRequests == 0)
    }

    @Test("The desk knows the sources from the latest hello")
    func theSourcesComeFromTheHello() async throws {
        let desk = LinkDesk { _ in }
        #expect(desk.grantSources.isEmpty)
        let first = await desk.attach(Wire().send, fields: [], sources: [.calendar])
        #expect(desk.grantSources == [.calendar])
        await desk.detach(first)
        _ = await desk.attach(Wire().send, fields: [])
        #expect(desk.grantSources.isEmpty, "a phone that stopped offering it")
    }

    @Test("A phone that can check a site's times says so in its hello; one that only offers its calendar can't be asked about them")
    func whoChecksSiteTimes() async throws {
        let said = Collected<String>()
        let desk = LinkDesk { run in
            said.add("\(run.sources.map(\.rawValue)) \(run.checksSiteTimes)")
            await run.update(.completed, result: "")
        }
        #expect(!desk.checksSiteTimes)
        let older = await desk.attach(Wire().send, fields: [], sources: [.calendar])
        #expect(!desk.checksSiteTimes && desk.grantSources == [.calendar])
        _ = await desk.receive(try raw(ContextDeskTests.submit()))
        #expect(await until { said.all == ["[\"calendar\"] false"] })
        await desk.detach(older)
        _ = await desk.attach(Wire().send, fields: [], sources: [.calendar], siteTimes: true)
        #expect(desk.checksSiteTimes)
        _ = await desk.receive(try raw(ContextDeskTests.submit()))
        #expect(await until { said.all.last == "[\"calendar\"] true" })
    }

    @Test("A question about more than the design allows never leaves the Mac, whichever limit it breaks; nor does the old one")
    func overAskingIsNeverSent() async throws {
        let starts = (0..<201).map { Self.start.addingTimeInterval(Double($0) * 1800) }
        func grant(_ times: SiteTimes) -> @Sendable (UUID) -> Grant { { Grant.firstFree(of: times, task: $0) } }
        let cases: [(@Sendable (UUID) -> Grant, String?)] = [
            (grant(SiteTimes(site: "Ferrowyn Clinic", starts: starts, minutes: 30)), "it asks about 201 times, not 1 to 200"),
            (grant(SiteTimes(site: "Ferrowyn Clinic", starts: [Self.start, Self.start.addingTimeInterval(32 * 86_400)], minutes: 30)), "its window is longer than 31 days"),
            ({ Grant(task: $0, operation: .freeTime(minutes: 60), window: Self.window, reads: [.time], givesBack: .freeTimes) }, "it asks for free times without a site's own"),
            ({ var grant = Grant.firstFree(of: Self.times, task: $0); grant.reads = [.title, .time]; return grant }, "it reads more or other than its operation needs"),
            (grant(SiteTimes(site: "Ferrowyn Clinic", starts: Array(starts.prefix(200)), minutes: 30)), nil),
        ]
        for (make, breach) in cases {
            let outcomes = Collected<String>()
            let desk = LinkDesk(runner: Self.granting(into: outcomes, make))
            let wire = Wire()
            _ = await desk.attach(wire.send, fields: [], sources: [.calendar], siteTimes: true)
            _ = await desk.receive(try raw(ContextDeskTests.submit()))
            if let breach {
                #expect(await until { outcomes.all == ["\(ContextError.malformed("the grant \(breach)"))"] }, "\(outcomes.all)")
                #expect(wire.of(LinkWire.GrantAsk.self).isEmpty)
            } else {
                #expect(await until { wire.of(LinkWire.GrantAsk.self).count == 1 }, "the control: 200 are asked about")
            }
        }
    }

    /// The Mac checks the outcome whatever the phone did: free times for a find, a date outside
    /// the window, or two of a site's times, one it doesn't offer or one at another length, fail the
    /// wait. The control: the same grant, answered within its limits, is taken.
    @Test("An outcome the grant doesn't admit fails the wait")
    func anOutcomeOutOfRangeFails() async throws {
        let outside = DateInterval(start: Self.window.end.addingTimeInterval(86_400), duration: 3600)
        let slots = Self.times.starts.map(Self.times.slot)
        let cases: [(Grant.Type, @Sendable (UUID) -> Grant, GrantOutcome, String)] = [
            (Grant.self, { Self.find(task: $0) }, .free([Self.dinner]), "\(ContextError.answerOutOfRange)"),
            (Grant.self, { Self.find(task: $0) }, .found(outside), "\(ContextError.answerOutOfRange)"),
            (Grant.self, { Self.free(task: $0) }, .free([slots[0], slots[1]]), "\(ContextError.answerOutOfRange)"),
            (Grant.self, { Self.free(task: $0) }, .free([DateInterval(start: slots[0].start.addingTimeInterval(900), duration: 3600)]), "\(ContextError.answerOutOfRange)"),
            (Grant.self, { Self.free(task: $0) }, .free([DateInterval(start: slots[0].start, duration: 7200)]), "\(ContextError.answerOutOfRange)"),
            (Grant.self, { Self.free(task: $0) }, .free([slots[1]]), "free, 1 date(s)"),
            (Grant.self, { Self.free(task: $0) }, .notFound, "not-found, 0 date(s)"),
            (Grant.self, { Self.find(task: $0) }, .notFound, "not-found, 0 date(s)"),
        ]
        for (_, make, outcome, expected) in cases {
            let outcomes = Collected<String>()
            let desk = LinkDesk(runner: Self.granting(into: outcomes, make))
            let wire = Wire()
            _ = await desk.attach(wire.send, fields: [])
            _ = await desk.receive(try raw(ContextDeskTests.submit()))
            #expect(await until { !wire.of(LinkWire.GrantAsk.self).isEmpty })
            let ask = try #require(wire.of(LinkWire.GrantAsk.self).first)
            #expect(await desk.receive(try raw(LinkWire.GrantAnswer(request: ask.request, outcome: outcome))) == .handled)
            #expect(await until { outcomes.all == [expected] }, "\(outcome): \(outcomes.all)")
        }
    }

    @Test("An answer for a grant that isn't open is dropped, and its outcome is never taken")
    func anAnswerForAGrantNotOpenIsDropped() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.granting(into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        #expect(await desk.receive(try raw(LinkWire.GrantAnswer(request: UUID(), outcome: .found(Self.dinner)))) == .handled)
        _ = await desk.receive(try raw(ContextDeskTests.submit()))
        #expect(await until { !wire.of(LinkWire.GrantAsk.self).isEmpty })
        let ask = try #require(wire.of(LinkWire.GrantAsk.self).first)
        _ = await desk.receive(try raw(LinkWire.GrantAnswer(request: ask.request, outcome: .declined)))
        _ = await desk.receive(try raw(LinkWire.GrantAnswer(request: ask.request, outcome: .found(Self.dinner))))
        #expect(await until { outcomes.all == ["declined, 0 date(s)"] })
        try await Task.sleep(for: .milliseconds(100))
        #expect(outcomes.all == ["declined, 0 date(s)"], "the second answer was dropped")
        // A body that isn't an answer is refused, as any frame that doesn't decode.
        #expect(await desk.receive(RawFrame(type: .grantAnswer, body: Data("{}".utf8)))
            == .refuse(code: "unexpected-frame", message: "a grantAnswer frame didn't decode"))
    }

    @Test("A grant is sent again on a new session, expires, and is withdrawn when its task ends")
    func sentAgainExpiredAndWithdrawn() async throws {
        // Sent again on each new session while it's open.
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.granting(into: outcomes))
        let first = Wire()
        let session = await desk.attach(first.send, fields: [])
        let submit = ContextDeskTests.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await until { !first.of(LinkWire.GrantAsk.self).isEmpty })
        await desk.detach(session)
        let second = Wire()
        _ = await desk.attach(second.send, fields: [])
        #expect(second.of(LinkWire.GrantAsk.self) == first.of(LinkWire.GrantAsk.self))

        // Expired: the wait fails, and the phone is told.
        let expiring = Collected<String>()
        let short = LinkDesk(window: .milliseconds(200), runner: Self.granting(into: expiring))
        let wire = Wire()
        _ = await short.attach(wire.send, fields: [])
        _ = await short.receive(try raw(ContextDeskTests.submit()))
        #expect(await until { expiring.all == ["\(ContextError.expired)"] })
        #expect(wire.of(LinkWire.AuthorizationWithdrawn.self).map(\.because) == [.expired])

        // Withdrawn when the runner returns with it open.
        let leaving = LinkDesk { run in
            Task { _ = try? await run.grant(Self.find(task: run.task.id)) }
            try? await Task.sleep(for: .milliseconds(200))
        }
        let left = Wire()
        _ = await leaving.attach(left.send, fields: [])
        _ = await leaving.receive(try raw(ContextDeskTests.submit()))
        #expect(await until { left.of(LinkWire.AuthorizationWithdrawn.self).map(\.because) == [.taskEnded] })
        #expect(await leaving.openRequests == 0)
    }

    @Test("A grant for another task, or one that breaks a limit, is never asked")
    func aGrantOutsideItsLimitsIsNeverAsked() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.granting(into: outcomes) { _ in Self.find(task: UUID()) })
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        _ = await desk.receive(try raw(ContextDeskTests.submit()))
        #expect(await until { outcomes.all == ["\(ContextError.malformed("the grant is for another task"))"] })
        let wide = Collected<String>()
        let widening = LinkDesk(runner: Self.granting(into: wide) { task in
            var grant = Self.find(task: task)
            grant.window = DateInterval(start: Self.start, duration: 40 * 86_400)
            return grant
        })
        let other = Wire()
        _ = await widening.attach(other.send, fields: [])
        _ = await widening.receive(try raw(ContextDeskTests.submit()))
        #expect(await until { wide.all == ["\(ContextError.malformed("the grant its window is longer than 31 days"))"] })
        #expect(wire.of(LinkWire.GrantAsk.self).isEmpty && other.of(LinkWire.GrantAsk.self).isEmpty)
    }

    /// Away from the Mac, a grant's notice goes as a question's does, after the grace; linked, the
    /// iPhone shows the sheet itself.
    @Test("A grant waiting while the phone is away is noticed")
    func aGrantWaitingWhileAwayIsNoticed() async throws {
        let notices = Collected<LinkDesk.Notice>()
        let desk = LinkDesk(awayGrace: .zero, notify: { notices.add($0) }, runner: Self.granting(into: Collected<String>()))
        let wire = Wire()
        let session = await desk.attach(wire.send, fields: [])
        _ = await desk.receive(try raw(ContextDeskTests.submit()))
        #expect(await until { !wire.of(LinkWire.GrantAsk.self).isEmpty })
        let ask = try #require(wire.of(LinkWire.GrantAsk.self).first)
        #expect(!notices.all.contains(.granting(ask)), "linked: the iPhone shows it itself")
        await desk.detach(session)
        #expect(await until { notices.all.contains(.granting(ask)) })
        let payload = try #require(PushSummary.payload(for: ask))
        let info = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        #expect(PushSummary.request(in: info) == ask.request)
        #expect(!String(decoding: payload, as: UTF8.self).contains("Wren"), "the push holds no word of the grant's")
    }

    // MARK: - The phone's desk

    @Test("The phone holds a grant once, drops one past its expiry, and answers it once")
    func thePhoneHoldsAGrantOnce() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(now: { clock.now })
        let events = Next(phone.events)
        let wire = Wire()
        _ = await phone.attach(wire.send)
        let ask = LinkWire.GrantAsk(grant: Self.find(task: UUID()), expires: clock.now.addingTimeInterval(300))
        #expect(await phone.receive(try raw(ask)) == .handled)
        #expect(await events() == .grant(ask))
        _ = await phone.receive(try raw(ask))
        #expect(await events(0.2) == nil, "sent again while open: the same request")
        #expect(await phone.openGrants == [ask])
        #expect(await phone.isOpen(ask.request))

        let stale = LinkWire.GrantAsk(grant: Self.find(task: UUID()), expires: clock.now.addingTimeInterval(-1))
        _ = await phone.receive(try raw(stale))
        #expect(await events(0.2) == nil, "past its expiry")

        try await phone.answer(ask.request, grant: .found(Self.dinner))
        #expect(wire.of(LinkWire.GrantAnswer.self) == [LinkWire.GrantAnswer(request: ask.request, outcome: .found(Self.dinner))])
        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.answer(ask.request, grant: .notFound) }
        #expect(await !phone.isOpen(ask.request))
    }

    @Test("Answering re-checks: past its expiry, or withdrawn, a grant can't be answered")
    func answeringReChecks() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(now: { clock.now })
        let events = Next(phone.events)
        _ = await phone.attach(Wire().send)
        let ask = LinkWire.GrantAsk(grant: Self.find(task: UUID()), expires: clock.now.addingTimeInterval(300))
        _ = await phone.receive(try raw(ask))
        _ = await events()
        clock.advance(301)
        #expect(await phone.openGrants.isEmpty)
        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.answer(ask.request, grant: .declined) }

        let withdrawn = LinkWire.GrantAsk(grant: Self.find(task: UUID()), expires: clock.now.addingTimeInterval(300))
        _ = await phone.receive(try raw(withdrawn))
        _ = await events()
        _ = await phone.receive(try raw(LinkWire.AuthorizationWithdrawn(request: withdrawn.request, because: .taskEnded)))
        #expect(await events() == .withdrawn(withdrawn.request, .taskEnded))
        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.answer(withdrawn.request, grant: .declined) }
    }

    // MARK: - Over loopback

    /// Both desks, through `LinkHost` and `LinkSession`: the phone's hello offers Calendar, the
    /// Mac's run asks a grant, the phone answers, and the frames go in order.
    @Test("A grant over loopback, in order")
    func overLoopback() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk { run in
            guard run.sources == [.calendar] else {
                outcomes.add("no calendar offered")
                return
            }
            do {
                let reply = try await run.grant(Self.find(task: run.task.id))
                let wire = try #require(reply.wire)
                outcomes.add("\(reply.outcome.kind.rawValue); the wire's body: \(String(decoding: wire, as: UTF8.self))")
                await run.update(.completed, result: "1000")
            } catch {
                outcomes.add("\(error)")
            }
        }
        let fixture = try await LinkFixture(desk: desk)
        let session = try await fixture.open(sources: [.calendar])
        let phone = PhoneDesk()
        let events = Next(phone.events)
        let serving = Task { await phone.serve(session) }
        _ = try await phone.submit("buy a card for Wren's birthday dinner", source: .typed)
        let ask = try #require(await events.first(5) { if case .grant(let ask) = $0 { ask } else { nil } })
        #expect(ask.grant.operation == .findEvent(about: "the dinner with Wren"))
        try await phone.answer(ask.request, grant: .found(Self.dinner))
        #expect(await until { await phone.heldCards.first?.state == .completed })
        #expect(outcomes.all == [#"found; the wire's body: {"outcome":{"dates":[{"end":800338400,"start":800327600}],"kind":"found"},"request":"\#(ask.request.uuidString)"}"#])
        session.close()
        #expect(await bounded(serving) != nil)
        let inbound = fixture.log.entries.filter { $0.direction == .in }.compactMap(\.type)
        #expect(inbound == ["hello", "cardsSubscribe", "taskSubmit", "grantAnswer"])
        let outbound = fixture.log.entries.filter { $0.direction == .out }.compactMap(\.type)
        #expect(outbound.contains("grantAsk"))
    }
}
