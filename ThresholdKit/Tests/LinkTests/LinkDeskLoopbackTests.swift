import CryptoKit
import Envelope
import Fields
import Foundation
import Household
@testable import Link
import Network
import Testing

/// A Mac that answers `Hello`, sends `frames` as they are (no checks), and records what the
/// phone sends back: the fake Mac the phone's checks are tested against.
final class FakeMac: Sendable {
    let server: LinkServer
    let port: UInt16
    let received = Collected<RawFrame<LinkWire.FrameType>>()

    init(_ fixture: LinkFixture, sends frames: [Data]) async throws {
        server = LinkServer(log: LinkLog(url: nil), grace: .milliseconds(300))
        let options = LinkTLS.serverOptions(identity: fixture.server, clientAnchors: [fixture.anchor], admits: { _ in true })
        let received = received
        let hash = fixture.hash
        port = try await server.start(options, port: 0, prohibitTunnels: true, advertise: nil) { stream, _ in
            var reader = stream.frames.makeAsyncIterator()
            guard case .frame(let hello) = await FrameEnding.next(from: &reader), hello.type == .hello else { return }
            _ = try? await stream.send(LinkWire.HelloAck(version: LinkWire.dialects[0], cluster: hash, roads: []))
            // After the session is open, not in the same read as HelloAck.
            try? await Task.sleep(for: .milliseconds(200))
            for frame in frames {
                _ = try? await stream.send(frame)
            }
            while case .frame(let raw) = await FrameEnding.next(from: &reader) {
                received.add(raw)
            }
        }
    }

    deinit {
        server.stop()
    }

    func open(_ fixture: LinkFixture, tripwire: LinkTripwire = .profile) async throws -> LinkSession {
        try await LinkSession.open(.hostPort(host: "127.0.0.1", port: .init(rawValue: port)!), parameters: fixture.parameters(identity: fixture.client),
                                   client: "tests", tripwire: tripwire)
    }
}

/// Both desks over loopback, through `LinkHost` and `LinkSession`, and each end's checks
/// against a peer that skips its own.
@Suite(.serialized) struct LinkDeskLoopbackTests {
    /// A raw stream past `Hello`: what it sends isn't checked here.
    func opened(_ fixture: LinkFixture) async throws -> (LinkStream, IteratorBox) {
        let stream = try await fixture.rawStream()
        try await stream.send(LinkWire.Hello(client: "tests"))
        var frames = stream.frames.makeAsyncIterator()
        guard case .frame(let ack)? = await next(&frames), ack.type == .helloAck else {
            stream.cancel()
            throw LinkSessionError.noAnswer("HelloAck")
        }
        return (stream, IteratorBox(frames))
    }

    func errorCode(_ box: IteratorBox) async -> String? {
        await errorFrame(box)?.code
    }

    func errorFrame(_ box: IteratorBox) async -> LinkWire.ErrorFrame? {
        guard case .frame(let raw)? = await next(&box.iterator), raw.type == .errorFrame else { return nil }
        return try? raw.decode(LinkWire.ErrorFrame.self)
    }

    static func asks(_ event: PhoneDesk.Event) -> LinkWire.AuthorizationAsk? {
        if case .ask(let ask) = event { ask } else { nil }
    }

    // MARK: - The two desks

    @Test func aTaskRunsEndToEndOverTheLink() async throws {
        let desk = LinkDesk { run in
            await run.update(.working, provider: "scripted")
            do {
                let answer = try await run.ask(endpoint: Desks.endpoint, fields: [.name])
                await run.cleared(answer.ask.request, held: .milliseconds(12))
                await run.update(.completed, result: "1000")
            } catch {
                await run.update(.refused, detail: "\(error)")
            }
        }
        let fixture = try await LinkFixture(desk: desk)
        let session = try await fixture.open(fields: Desks.fields)
        let phone = PhoneDesk()
        let events = Next(phone.events)
        let serving = Task { await phone.serve(session) }

        let id = try await phone.submit("buy the thing", source: .typed)
        let ask = try #require(await events.first(5, Self.asks))
        #expect(ask.task == id && ask.fields == [.name] && ask.endpoint == Desks.endpoint)
        let release = Desks.release(ask.request)
        try await phone.release(ask.request, approvedAt: release.approvedAt, signature: release.signature, values: release.values)
        let cleared = await events.first { if case .cleared(let cleared) = $0 { cleared } else { nil } }
        #expect(cleared == .init(request: ask.request, heldMilliseconds: 12))
        #expect(await until { await phone.heldCards.first?.state == .completed })
        let card = await phone.heldCards.first
        #expect(card?.result == "1000" && card?.provider == "scripted")

        session.close()
        #expect(await bounded(serving) != nil)
        let inbound = fixture.log.entries.filter { $0.direction == .in }.compactMap(\.type)
        #expect(inbound == ["hello", "cardsSubscribe", "taskSubmit", "release"])
    }

    /// Milestone 5, item 2: a task's whole exchange over the link. The phone grants the
    /// context; the person answers a question (Studio, no ask-first entry); the card shows the
    /// draw; and the ask names Studio with the email and card from the default, which the
    /// phone releases from both, signed over the profile and the split.
    @Test func theContextAQuestionAndAProfilesReleaseRunEndToEndOverTheLink() async throws {
        let key = P256.Signing.PrivateKey()
        let household = HouseholdFile.synthetic.compartment
        let studio = SyntheticHousehold.studio
        let sensitive = household.entries.filter(\.sensitive).map(\.id)
        let outcomes = Collected<String>()
        let desk = LinkDesk { run in
            do {
                let compartment = try await run.context()
                let answer = try await run.question(DrawQuestion(profiles: compartment.profiles.map(\.id), sensitive: sensitive))
                await run.update(draw: DrawLine(drawn: answer.allowed, profile: answer.profile, stayed: compartment.entries.count - answer.allowed.count,
                                                heldBack: compartment.heldBack))
                guard let choice = answer.profile.flatMap(compartment.choice), let fromDefault = choice.split(PushTests.DemoFields.asked) else {
                    outcomes.add("no choice")
                    return
                }
                let released = try await run.ask(endpoint: Desks.endpoint, fields: PushTests.DemoFields.asked, choice: choice, fromDefault: fromDefault,
                                                  commitment: .shirt, undecided: [1], noted: [0])
                func verified(_ commitment: Commitment) -> Bool {
                    ReleaseProof.verify(signature: released.signature, releaseKey: key.publicKey.x963Representation, request: released.ask.request,
                                        profile: released.profile, nonce: released.ask.nonce, endpoint: released.ask.endpoint,
                                        fields: released.ask.fields, fromDefault: released.fromDefault, commitment: commitment,
                                        undecided: [1], noted: [0], approvedAt: released.approvedAt)
                }
                let another = Commitment.shirt("L")
                outcomes.add("released \(released.values.count) from \(released.profile == studio ? "Studio" : "another"), \(released.fromDefault.count) from the default, verified: \(verified(released.ask.commitment)), over another commitment: \(verified(another))")
                await run.update(.completed, result: "1000")
            } catch {
                outcomes.add("\(error)")
            }
        }
        let fixture = try await LinkFixture(desk: desk)
        let session = try await fixture.open(fields: Desks.fields)
        let phone = PhoneDesk()
        let events = Next(phone.events)
        let serving = Task { await phone.serve(session) }

        let id = try await phone.submit("buy a white t-shirt", source: .typed)
        let contextAsk = try #require(await events.first(5) { if case .contextAsk(let ask) = $0 { ask } else { nil } })
        #expect(contextAsk.task == id)
        #expect(try await phone.grant(contextAsk.request, compartment: household) == nil)
        let question = try #require(await events.first(5) { if case .question(let question) = $0 { question } else { nil } })
        #expect(question.task == id && question.profiles == household.profiles.map(\.id) && question.sensitive == sensitive)
        try await phone.answer(question.request, DrawAnswer(profile: studio))

        let ask = try #require(await events.first(5, Self.asks))
        #expect(ask.profile == studio && ask.label == "Studio")
        #expect(ask.fromDefault == [.ccCSC, .ccExp, .ccName, .ccNumber, .email])
        #expect(ask.commitment == .shirt, "the phone receives the order the Mac asked about")
        #expect(ask.undecided == [1] && ask.noted == [0], "and what the sheet marks: what nobody decided, and who a note names")
        #expect(try #require(household.choice(studio)).admits(ask.fields, fromDefault: ask.fromDefault), "the phone's check of the split")
        let approvedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let message = ReleaseProof.message(request: ask.request, profile: ask.profile, nonce: ask.nonce, endpoint: ask.endpoint, fields: ask.fields,
                                           fromDefault: ask.fromDefault, commitment: ask.commitment,
                                           undecided: ask.undecided ?? [], noted: ask.noted ?? [], approvedAt: approvedAt)
        let values = ask.fields.compactMap { field in
            (ask.fromDefault.contains(field) ? SyntheticProfile.values : SyntheticHousehold.studioValues)[field].map { LinkWire.ReleasedValue(field: field, value: $0) }
        }
        try await phone.release(ask.request, profile: ask.profile, fromDefault: ask.fromDefault, approvedAt: approvedAt,
                                signature: try key.signature(for: message).derRepresentation, values: values)

        #expect(await until { outcomes.all == ["released 10 from Studio, 5 from the default, verified: true, over another commitment: false"] })
        #expect(await until { await phone.heldCards.first?.state == .completed })
        #expect(await phone.heldCards.first?.draw == DrawLine(drawn: [], profile: studio, stayed: 13))
        session.close()
        #expect(await bounded(serving) != nil)
        let inbound = fixture.log.entries.filter { $0.direction == .in }.compactMap(\.type)
        #expect(inbound == ["hello", "cardsSubscribe", "taskSubmit", "contextGrant", "drawAnswer", "release"])
    }

    /// Milestone 6, item 5: over the link, a footprint's brief holding a value doesn't end the
    /// session: the card arrives without it, marked withheld, and the task's last card follows.
    @Test func aBriefHoldingAValueLeavesTheSessionOpen() async throws {
        let desk = LinkDesk { run in
            let agent = Footprint.Agent(provider: "scripted", brief: "Ship to \(Desks.canary).", wroteBrief: true, sawNoValue: true, steps: 3, seconds: 9)
            await run.update(footprint: Footprint(agents: [agent], roomErased: true, checksPassed: true))
            await run.update(.completed, result: "1000")
        }
        let fixture = try await LinkFixture(desk: desk)
        let session = try await fixture.open(fields: Desks.fields)
        let phone = PhoneDesk()
        let serving = Task { await phone.serve(session) }
        _ = try await phone.submit("buy a white t-shirt", source: .typed)
        #expect(await until { await phone.heldCards.first?.state == .completed }, "the session stayed for the last card")
        let agent = try #require(await phone.heldCards.first?.footprint?.agents.first)
        #expect(agent.brief == nil && agent.briefWithheld)
        #expect(!fixture.log.entries.contains { $0.type == "error" }, "nothing was refused")
        session.close()
        #expect(await bounded(serving) != nil)
    }

    /// The choice over the link (milestone 7, A5): a row holding a value is dropped at the Mac
    /// and counted, the frame goes through the host's tripwire whole, the logs show it and its
    /// answer as types 72–73 in dialect 3, and nothing is withheld or refused.
    @Test func aChoiceRunsEndToEndOverTheLinkWithATrippedRowDropped() async throws {
        var tripped = ChoiceFramesTests.options
        tripped[1].detail = "for \(Desks.canary)"
        let options = tripped
        let outcomes = Collected<String>()
        let desk = LinkDesk { run in
            do {
                let reply = try await run.choose(options)
                outcomes.add("picked \(reply.pick ?? "none"), \(reply.dropped) dropped")
                await run.update(.completed, result: "1000")
            } catch {
                outcomes.add("\(error)")
            }
        }
        let fixture = try await LinkFixture(desk: desk)
        let session = try await fixture.open(fields: Desks.fields)
        let phone = PhoneDesk()
        let events = Next(phone.events)
        let serving = Task { await phone.serve(session) }

        let id = try await phone.submit("a linen shirt", source: .typed)
        let choice = try #require(await events.first(5) { if case .choice(let choice) = $0 { choice } else { nil } })
        #expect(choice.task == id && choice.options == [ChoiceFramesTests.options[0], ChoiceFramesTests.options[2]] && choice.dropped == 1)
        try await phone.choose(choice.request, pick: choice.options[1].id)
        #expect(await until { outcomes.all == ["picked oxford-shirt-blue, 1 dropped"] })
        #expect(await until { await phone.heldCards.first?.state == .completed })
        let entries = fixture.log.entries
        #expect(entries.contains { $0.direction == .out && $0.type == "choiceAsk" } && entries.contains { $0.direction == .in && $0.type == "choiceAnswer" })
        #expect(!entries.contains { $0.event == .withheld || $0.type == "error" }, "nothing withheld or refused")
        session.close()
        #expect(await bounded(serving) != nil)
    }

    @Test func aSessionThatDropsGetsTheLatestCardsAndTheOpenAskOnTheNext() async throws {
        let gate = Latch<Void>()
        let desk = LinkDesk { run in
            if run.task.text == "later" {
                try? await gate.value()
                await run.update(.completed, result: "1001")
            } else if (try? await run.ask(endpoint: Desks.endpoint, fields: [.name])) != nil {
                await run.update(.completed, result: "1000")
            }
        }
        let fixture = try await LinkFixture(desk: desk)
        let phone = PhoneDesk()
        let events = Next(phone.events)

        let first = try await fixture.open(fields: Desks.fields)
        let serving = Task { await phone.serve(first) }
        let later = try await phone.submit("later", source: .typed)
        let asking = try await phone.submit("ask", source: .typed)
        let ask = try #require(await events.first(5, Self.asks))
        #expect(await until { await phone.heldCards.count == 2 })
        first.close()
        #expect(await bounded(serving) != nil)

        // While the phone is away, one task ends: its card goes to no one.
        gate.settle(.success(()))
        #expect(await until { await desk.card(later)?.state == .completed })

        let second = try await fixture.open(fields: Desks.fields)
        let servingAgain = Task { await phone.serve(second) }
        #expect(await until { await phone.heldCards.first { $0.id == later }?.state == .completed })
        let session = try #require(fixture.entries(.opened).last?.session)
        let out = { (type: String) in fixture.log.entries.filter { $0.session == session && $0.direction == .out && $0.type == type }.count }
        // The ask, again; and of the cards, only the one newer than the phone held.
        #expect(await fixture.eventually { out("authorizationAsk") == 1 })
        #expect(out("card") == 1)
        #expect(await phone.openAsks.map(\.request) == [ask.request])

        let release = Desks.release(ask.request)
        try await phone.release(ask.request, approvedAt: release.approvedAt, signature: release.signature, values: release.values)
        #expect(await until { await phone.heldCards.first { $0.id == asking }?.state == .completed })
        second.close()
        #expect(await bounded(servingAgain) != nil)
    }

    @Test func aReleaseForARequestThatIsntOpenEndsTheStream() async throws {
        let fixture = try await LinkFixture(desk: LinkDesk { _ in })
        let (stream, box) = try await opened(fixture)
        defer { stream.cancel() }
        try await stream.send(Desks.release(UUID()))
        #expect(await errorCode(box) == "release-not-open")
        #expect(await fixture.eventually { fixture.entries(.refused).map(\.code) == ["release-not-open"] })
    }

    // MARK: - The tripwire

    @Test func theMacRefusesATaskHoldingAValue() async throws {
        let runs = Collected<UUID>()
        let fixture = try await LinkFixture(desk: LinkDesk { runs.add($0.task.id) })
        let (stream, box) = try await opened(fixture)
        defer { stream.cancel() }
        try await stream.send(LinkWire.TaskSubmit(id: UUID(), text: "ship it to \(Desks.canary)", source: .typed))
        #expect(await errorCode(box) == "tripwire")
        #expect(await fixture.eventually { fixture.entries(.refused).map(\.code) == ["tripwire"] })
        #expect(runs.all.isEmpty)
    }

    @Test func theMacWithholdsAFrameHoldingAValue() async throws {
        // A desk with no tripwire of its own, so only the host's stands in the way.
        let desk = LinkDesk(tripwire: LinkTripwire([])) { run in await run.update(.completed, result: Desks.canary) }
        let fixture = try await LinkFixture(desk: desk)
        let session = try await fixture.open()
        let phone = PhoneDesk()
        let serving = Task { await phone.serve(session) }
        try await phone.submit("buy the thing", source: .typed)
        #expect(await fixture.eventually { fixture.entries(.withheld).map(\.code) == ["tripwire"] })
        // The accepted card went first, and may still be on its way in when the Mac logs the
        // frame it withheld.
        #expect(await until { await phone.heldCards.map(\.state) == [.accepted] })
        #expect(session.endedNow == nil)
        session.close()
        _ = await bounded(serving)
    }

    @Test func thePhoneRefusesAFrameHoldingAValue() async throws {
        let desk = LinkDesk(tripwire: LinkTripwire([])) { run in await run.update(.completed, result: Desks.canary) }
        let fixture = try await LinkFixture(desk: desk, tripwire: LinkTripwire([]))
        let session = try await fixture.open()
        let phone = PhoneDesk()
        let serving = Task { await phone.serve(session) }
        try await phone.submit("buy the thing", source: .typed)
        #expect(await until { session.endedNow == .refusedHere(code: "tripwire") })
        #expect(await fixture.eventually { fixture.entries(.ended).contains { $0.code == "peer-refused: tripwire" } })
        #expect(await bounded(serving) != nil)
        #expect(await phone.heldCards.allSatisfy { LinkTripwire.profile.admits($0) })
    }

    // MARK: - The wire's rules, each end

    /// The host refuses these before its desk sees them: its own message says so.
    static let wrongAtTheMac: [(Data, String)] = [
        (try! FrameCodec.encode(LinkWire.Card(id: UUID(), revision: 1, state: .accepted)), "the Mac doesn't take card from the phone in a session"),
        (try! FrameCodec.encode(LinkWire.EnrollBegin(token: "t", deviceName: "an iPhone")), "the Mac doesn't take enrollBegin from the phone in a session"),
        (try! FrameCodec.encode(LinkWire.Hello(client: "again")), "a session has one Hello"),
    ]

    @Test(arguments: wrongAtTheMac)
    func theMacRefusesAFrameFromTheWrongSideOrBand(frame: Data, message: String) async throws {
        let runs = Collected<UUID>()
        let fixture = try await LinkFixture(desk: LinkDesk { runs.add($0.task.id) })
        let (stream, box) = try await opened(fixture)
        defer { stream.cancel() }
        try await stream.send(frame)
        #expect(await errorFrame(box) == LinkWire.ErrorFrame(code: "unexpected-frame", message: message))
        #expect(await fixture.eventually { fixture.entries(.refused).map(\.code) == ["unexpected-frame"] })
        #expect(runs.all.isEmpty)
    }

    /// The session refuses these before its desk sees them: its own message says so.
    static let wrongAtThePhone: [(Data, String, String)] = [
        (try! FrameCodec.encode(LinkWire.TaskSubmit(id: UUID(), text: "x", source: .typed)), "unexpected-frame", "the phone doesn't take taskSubmit from the Mac in a session"),
        (try! FrameCodec.encode(LinkWire.EnrollChallenge(nonce: Data([1]), version: 1)), "unexpected-frame", "the phone doesn't take enrollChallenge from the Mac in a session"),
        (try! FrameCodec.encode(LinkWire.HelloAck(version: 1, cluster: "c", roads: [])), "unexpected-frame", "the phone doesn't take helloAck here"),
        (try! FrameCodec.encode(LinkWire.Card(id: UUID(), revision: 1, state: .failed, detail: Desks.canary)), "tripwire", "a card frame held a value the vault could release; it was dropped"),
    ]

    @Test(arguments: wrongAtThePhone)
    func thePhoneRefusesAFrameFromTheWrongSideOrBandOrHoldingAValue(frame: Data, code: String, message: String) async throws {
        let fixture = try await LinkFixture()
        let mac = try await FakeMac(fixture, sends: [frame])
        let session = try await mac.open(fixture)
        let phone = PhoneDesk()
        let serving = Task { await phone.serve(session) }
        #expect(await until { session.endedNow == .refusedHere(code: code) })
        #expect(await until { mac.received.all.contains { (try? $0.decode(LinkWire.ErrorFrame.self)) == LinkWire.ErrorFrame(code: code, message: message) } })
        #expect(await bounded(serving) != nil)
        #expect(await phone.heldCards.isEmpty)
    }

    @Test func thePhoneWontSendWhatTheRulesOrTheTripwireRefuse() async throws {
        let fixture = try await LinkFixture(desk: LinkDesk { _ in })
        let session = try await fixture.open()
        defer { session.close() }
        await #expect(throws: LinkSessionError.wontSend(type: "card", code: "unexpected-frame")) {
            try await session.send(LinkWire.Card(id: UUID(), revision: 1, state: .accepted))
        }
        await #expect(throws: LinkSessionError.wontSend(type: "enrollBegin", code: "unexpected-frame")) {
            try await session.send(LinkWire.EnrollBegin(token: "t", deviceName: "an iPhone"))
        }
        await #expect(throws: LinkSessionError.wontSend(type: "taskSubmit", code: "tripwire")) {
            try await session.send(LinkWire.TaskSubmit(id: UUID(), text: Desks.canary, source: .typed))
        }
        try await session.ping()
        #expect(fixture.log.entries.filter { $0.direction == .in }.compactMap(\.type) == ["hello", "ping"])
    }

    /// The phone's tripwire with the vault's digest (milestone 5, item 1): a card holding a
    /// value only the digest knows is dropped. The control: with the canaries alone, it's taken.
    @Test(arguments: [true, false])
    func thePhoneDropsACardHoldingAWrittenValue(withDigest: Bool) async throws {
        let card = LinkWire.Card(id: UUID(), revision: 1, state: .failed, detail: "left at \(LinkFramesTests.writtenStreet)")
        let fixture = try await LinkFixture()
        let mac = try await FakeMac(fixture, sends: [try FrameCodec.encode(card)])
        let session = try await mac.open(fixture, tripwire: withDigest ? .phone(LinkFramesTests.writtenBox()) : .profile)
        let phone = PhoneDesk()
        let serving = Task { await phone.serve(session) }
        if withDigest {
            #expect(await until { session.endedNow == .refusedHere(code: "tripwire") })
            #expect(await until { mac.received.all.contains { (try? $0.decode(LinkWire.ErrorFrame.self))?.code == "tripwire" } })
            #expect(await bounded(serving) != nil)
            #expect(await phone.heldCards.isEmpty)
        } else {
            #expect(await until { await phone.heldCards.map(\.id) == [card.id] })
            #expect(session.endedNow == nil)
            session.close()
            _ = await bounded(serving)
        }
    }

    /// Nor does the phone send one: a task holding a written value never leaves it, and the
    /// Mac never sees it. The control: the same session sends an ordinary task.
    @Test func thePhoneWontSendAWrittenValue() async throws {
        let fixture = try await LinkFixture(desk: LinkDesk { _ in })
        let session = try await fixture.open(tripwire: .phone(LinkFramesTests.writtenBox()))
        defer { session.close() }
        await #expect(throws: LinkSessionError.wontSend(type: "taskSubmit", code: "tripwire")) {
            try await session.send(LinkWire.TaskSubmit(id: UUID(), text: "ship to \(LinkFramesTests.writtenStreet)", source: .typed))
        }
        try await session.send(LinkWire.TaskSubmit(id: UUID(), text: "buy the thing", source: .typed))
        #expect(await fixture.eventually { fixture.log.entries.filter { $0.direction == .in }.compactMap(\.type) == ["hello", "taskSubmit"] })
    }

    // MARK: - The cap

    @Test func aFrameOverTheCapEndsTheMacsStreamAtItsHeader() async throws {
        let fixture = try await LinkFixture(desk: LinkDesk { _ in })
        let (stream, box) = try await opened(fixture)
        defer { stream.cancel() }
        let empty = try FrameCodec.encode(LinkWire.TaskSubmit(id: UUID(), text: "", source: .typed)).count - 4
        let atTheCap = LinkWire.TaskSubmit(id: UUID(), text: String(repeating: "a", count: 65536 - empty), source: .typed)
        #expect(try FrameCodec.encode(atTheCap).count - 4 == 65536)
        try await stream.send(atTheCap)
        guard case .frame(let accepted)? = await next(&box.iterator) else { Issue.record("no answer at the cap"); return }
        #expect(accepted.type == .taskAccepted)
        try await stream.send(Data([0, 1, 0, 1, LinkWire.FrameType.taskSubmit.rawValue]))
        #expect(await fixture.eventually { fixture.entries(.ended).map(\.code).contains("frame-too-large") })
    }

    @Test func thePhoneWontSendAFrameOverTheCap() async throws {
        let fixture = try await LinkFixture(desk: LinkDesk { _ in })
        let session = try await fixture.open()
        defer { session.close() }
        let frame = LinkWire.TaskSubmit(id: UUID(), text: String(repeating: "a", count: 70_000), source: .typed)
        let length = UInt32(try FrameCodec.encode(frame).count - 4)
        await #expect(throws: EnvelopeError.frameTooLarge(length)) { try await session.send(frame) }
        try await session.ping()
    }

    @Test func aFrameOverTheCapEndsThePhonesSessionAtItsHeader() async throws {
        let fixture = try await LinkFixture()
        let mac = try await FakeMac(fixture, sends: [Data([0, 1, 0, 1, LinkWire.FrameType.card.rawValue])])
        let session = try await mac.open(fixture)
        #expect(await until {
            if case .broke? = session.endedNow { true } else { false }
        })
    }
}
