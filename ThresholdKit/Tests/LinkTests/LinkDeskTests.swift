import Envelope
import Fields
import Foundation
@testable import Link
import Synchronization
import Testing

/// The Mac's desk in memory, against a fake phone (`Wire`, and frames handed to `receive`).
struct LinkDeskTests {
    /// A runner that asks once for `fields` and records how the ask ended.
    static func asking(_ fields: [AutofillField] = [.name], into outcomes: Collected<String>) -> LinkDesk.Runner {
        { run in
            do {
                let answer = try await run.ask(endpoint: Desks.endpoint, fields: fields)
                outcomes.add("released \(answer.values.map(\.field.rawValue).joined(separator: ","))")
                await run.update(.completed, result: "1000")
            } catch {
                outcomes.add("\(error)")
            }
        }
    }

    static func submit(_ text: String = "buy the thing", id: UUID = UUID()) -> LinkWire.TaskSubmit {
        LinkWire.TaskSubmit(id: id, text: text, source: .typed)
    }

    // MARK: - Tasks

    @Test func aTaskSubmittedTwiceRunsOnce() async throws {
        let runs = Collected<UUID>()
        let desk = LinkDesk { run in
            runs.add(run.task.id)
            await run.update(.completed, result: "1000")
        }
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        let submit = Self.submit()
        #expect(await desk.receive(try raw(submit)) == .handled)
        #expect(await desk.receive(try raw(submit)) == .handled)
        #expect(await until { await desk.card(submit.id)?.state == .completed })
        #expect(runs.all == [submit.id])
        #expect(wire.of(LinkWire.TaskAccepted.self).map(\.id) == [submit.id, submit.id])
        #expect(wire.of(LinkWire.Card.self).map(\.revision) == [1, 2])
    }

    /// A reply (milestone 7, A7) is a new task on the first one's thread: the phone's frame
    /// carries the thread, and the Mac's run has it. A first turn's frame has no thread at all.
    @Test func aReplyCarriesItsThreadToTheMacsRun() async throws {
        let runs = Collected<LinkWire.TaskSubmit>()
        let desk = LinkDesk { run in
            runs.add(run.task)
            await run.update(.completed)
        }
        _ = await desk.attach(Wire().send, fields: [])
        let phone = PhoneDesk()
        let wire = Wire()
        _ = await phone.attach(wire.send)
        let first = try await phone.submit("message Ash", source: .typed)
        let reply = try await phone.submit("tell Ash thanks", source: .typed, thread: first)
        let frames = wire.of(LinkWire.TaskSubmit.self)
        #expect(frames.map(\.thread) == [nil, first])
        #expect(!String(decoding: try FrameCodec.encode(frames[0]), as: UTF8.self).contains("thread"))
        for frame in frames {
            #expect(await desk.receive(try raw(frame)) == .handled)
        }
        #expect(await until { runs.all.count == 2 })
        #expect(runs.all.first { $0.id == reply }?.thread == first)
        #expect(runs.all.first { $0.id == first }?.thread == nil)
    }

    /// Only the Mac starts a task of its own: a phone's `TaskSubmit` that says the Mac did is
    /// refused, and runs nothing (work item 7).
    @Test func aPhonesTaskClaimingTheMacStartedItIsRefused() async throws {
        let runs = Collected<UUID>()
        let desk = LinkDesk { run in runs.add(run.task.id) }
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        let claimed = LinkWire.TaskSubmit(id: UUID(), text: "buy the thing", source: .mac)
        #expect(await desk.receive(try raw(claimed)) == .refuse(code: "unexpected-frame", message: "a task from the phone can't say the Mac started it"))
        #expect(await desk.card(claimed.id) == nil)
        #expect(wire.all.isEmpty && runs.all.isEmpty)
    }

    @Test func aTaskSubmittedAgainOnANewSessionRunsOnce() async throws {
        let runs = Collected<UUID>()
        let desk = LinkDesk { run in
            runs.add(run.task.id)
            try? await Task.sleep(for: .seconds(30))
        }
        let first = Wire(), second = Wire()
        let session = await desk.attach(first.send, fields: [])
        let submit = Self.submit()
        _ = await desk.receive(try raw(submit))
        await desk.detach(session)
        _ = await desk.attach(second.send, fields: [])
        _ = await desk.receive(try raw(submit))
        #expect(await until { runs.all.count == 1 })
        try await Task.sleep(for: .milliseconds(100))
        #expect(runs.all == [submit.id])
        #expect(second.types == [.taskAccepted])
    }

    @Test func aRunThatEndsWithoutAnEndStateFails() async throws {
        let desk = LinkDesk { _ in }
        _ = await desk.attach(Wire().send, fields: [])
        let submit = Self.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await until { await desk.card(submit.id)?.state == .failed })
        #expect(await desk.card(submit.id)?.detail == "the run ended without an end state")
    }

    @Test func aCancelledTaskEndsCancelled() async throws {
        let desk = LinkDesk { _ in try? await Task.sleep(for: .seconds(30)) }
        _ = await desk.attach(Wire().send, fields: [])
        let submit = Self.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await desk.receive(try raw(LinkWire.TaskCancel(id: submit.id))) == .handled)
        #expect(await until { await desk.card(submit.id)?.state == .cancelled })
    }

    // MARK: - Cards

    @Test func aNewSessionGetsOnlyTheCardsNewerThanThePhoneHolds() async throws {
        let desk = LinkDesk { run in
            if run.task.text == "done" {
                await run.update(.completed, result: "1000")
            } else {
                try? await Task.sleep(for: .seconds(30))
            }
        }
        _ = await desk.attach(Wire().send, fields: [])
        let done = Self.submit("done"), waiting = Self.submit("waiting")
        _ = await desk.receive(try raw(done))
        _ = await desk.receive(try raw(waiting))
        #expect(await until { await desk.card(done.id)?.revision == 2 })

        let behind = Wire()
        _ = await desk.attach(behind.send, fields: [])
        _ = await desk.receive(try raw(LinkWire.CardsSubscribe(held: [.init(id: done.id, revision: 1)])))
        #expect(behind.of(LinkWire.Card.self).map { [$0.id, $0.revision] as [AnyHashable] } == [[done.id, 2], [waiting.id, 1]])

        let current = Wire()
        _ = await desk.attach(current.send, fields: [])
        _ = await desk.receive(try raw(LinkWire.CardsSubscribe(held: [.init(id: done.id, revision: 2), .init(id: waiting.id, revision: 1)])))
        #expect(current.all.isEmpty)
    }

    @Test func aCardThatHoldsAValueGoesOutWithItsTextWithheld() async throws {
        let desk = LinkDesk { run in await run.update(.completed, provider: "scripted", result: Desks.canary) }
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        let submit = Self.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await until { await desk.card(submit.id)?.state == .completed })
        let card = try #require(wire.of(LinkWire.Card.self).last)
        #expect(card.state == .completed && card.result == nil && card.provider == nil)
        #expect(card.detail == "withheld: the card's text held a value the vault could release")
        #expect(wire.of(LinkWire.Card.self).allSatisfy { LinkTripwire.profile.admits($0) })
    }

    /// Milestone 6, item 5: a value in a footprint's brief drops the brief and keeps the card;
    /// a value elsewhere in the footprint withholds the card's text, the footprint with it.
    @Test func aFootprintsBriefHoldingAValueIsDroppedAndTheRestKept() async throws {
        let agent = { @Sendable (brief: String, provider: String) in
            Footprint.Agent(provider: provider, brief: brief, wroteBrief: true, sawNoValue: true, steps: 3, seconds: 9)
        }
        let desk = LinkDesk { run in
            if run.task.text == "brief" {
                await run.update(footprint: Footprint(agents: [agent("Ship to \(Desks.canary).", "scripted")], roomErased: true, checksPassed: true))
            } else {
                await run.update(footprint: Footprint(agents: [agent("Buy a shirt.", Desks.canary)], roomErased: true, checksPassed: true))
            }
            await run.update(.completed, provider: "scripted", result: "1000")
        }
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [])
        let brief = Self.submit("brief")
        let elsewhere = Self.submit("elsewhere")
        _ = await desk.receive(try raw(brief))
        _ = await desk.receive(try raw(elsewhere))
        #expect(await until {
            let ended = [await desk.card(brief.id)?.state, await desk.card(elsewhere.id)?.state]
            return ended == [.completed, .completed]
        })
        let kept = try #require(wire.of(LinkWire.Card.self).last { $0.id == brief.id })
        #expect(kept.footprint?.agents == [Footprint.Agent(provider: "scripted", brief: nil, wroteBrief: true, briefWithheld: true, sawNoValue: true,
                                                           steps: 3, seconds: 9)])
        #expect(kept.result == "1000" && kept.detail == nil, "the rest of the card is kept")
        // The footprint's revision went out withheld; the result, clean, came after it.
        let sent = wire.of(LinkWire.Card.self).filter { $0.id == elsewhere.id }
        #expect(sent.allSatisfy { $0.footprint == nil })
        #expect(sent.last?.detail == LinkDesk.withheld && sent.last?.result == "1000")
        #expect(wire.of(LinkWire.Card.self).allSatisfy { LinkTripwire.profile.admits($0) })
    }

    // MARK: - Sessions

    /// The phone races its routes, so two sessions open at once, and the one it drops ends
    /// first. The desk once attached the dropped one last, and when it ended had no session at
    /// all, so a task's `TaskAccepted` went nowhere (2026-12-05, on the iPhone).
    @Test func whenTheDroppedSessionEndsTheKeptOneIsAnswered() async throws {
        let desk = LinkDesk { run in await run.update(.completed, provider: "scripted", result: "1000") }
        let kept = Wire()
        let dropped = Wire()
        let keptSession = await desk.attach(kept.send, fields: [])
        let droppedSession = await desk.attach(dropped.send, fields: [])
        await desk.detach(droppedSession)
        #expect(await desk.receive(try raw(LinkWire.CardsSubscribe(held: [])), session: keptSession) == .handled)
        let submit = Self.submit()
        #expect(await desk.receive(try raw(submit), session: keptSession) == .handled)
        #expect(kept.of(LinkWire.TaskAccepted.self).map(\.id) == [submit.id])
        #expect(await until { kept.of(LinkWire.Card.self).map(\.state) == [.accepted, .completed] })
        #expect(dropped.all.isEmpty)
    }

    @Test func theSessionThePhoneSpeaksOnIsAnsweredWhileTheOtherIsStillOpen() async throws {
        let desk = LinkDesk { run in await run.update(.completed, provider: "scripted", result: "1000") }
        let kept = Wire()
        let dropped = Wire()
        let keptSession = await desk.attach(kept.send, fields: [])
        let droppedSession = await desk.attach(dropped.send, fields: [])
        #expect(await desk.receive(try raw(LinkWire.CardsSubscribe(held: [])), session: keptSession) == .handled)
        let submit = Self.submit()
        #expect(await desk.receive(try raw(submit), session: keptSession) == .handled)
        #expect(kept.of(LinkWire.TaskAccepted.self).map(\.id) == [submit.id])
        #expect(await until { kept.of(LinkWire.Card.self).map(\.state) == [.accepted, .completed] })
        #expect(dropped.all.isEmpty, "nothing goes to the session the phone dropped")

        await desk.detach(droppedSession)
        #expect(kept.of(LinkWire.Card.self).count == 2, "the kept session was current, so nothing is sent again")
    }

    /// A session that becomes current after frames went to another gets the open asks and the
    /// cards again; the phone keeps only what's newer.
    @Test func aSessionThatTakesOverGetsWhatItMissed() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.asking(into: outcomes))
        let older = Wire()
        let newer = Wire()
        let olderSession = await desk.attach(older.send, fields: Desks.fields)
        let newerSession = await desk.attach(newer.send, fields: Desks.fields)
        let submit = Self.submit()
        #expect(await desk.receive(try raw(submit), session: newerSession) == .handled)
        #expect(await until { !newer.of(LinkWire.AuthorizationAsk.self).isEmpty })
        let ask = try #require(newer.of(LinkWire.AuthorizationAsk.self).first)
        #expect(older.all.isEmpty)

        await desk.detach(newerSession)
        #expect(older.of(LinkWire.AuthorizationAsk.self) == [ask], "the open ask, again")
        #expect(older.of(LinkWire.Card.self).last == (await desk.card(submit.id)), "the card as it stands")

        #expect(await desk.receive(try raw(Desks.release(ask.request)), session: olderSession) == .handled)
        #expect(await until { outcomes.all == ["released name"] })
        #expect(await until { older.of(LinkWire.Card.self).last?.state == .completed })
    }

    // MARK: - Asks

    @Test func anOpenAskIsSentAgainOnEveryNewSessionUntilItsAnswered() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.asking(into: outcomes))
        let first = Wire()
        let session = await desk.attach(first.send, fields: Desks.fields)
        let submit = Self.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await until { !first.of(LinkWire.AuthorizationAsk.self).isEmpty })
        let ask = try #require(first.of(LinkWire.AuthorizationAsk.self).first)
        #expect(ask.task == submit.id && ask.endpoint == Desks.endpoint && ask.fields == [.name] && ask.nonce.count == 32)
        #expect(ask.expires.timeIntervalSinceNow > 290 && ask.expires.timeIntervalSinceNow <= 300)
        #expect(await desk.card(submit.id)?.state == .waitingForYou)

        await desk.detach(session)
        let second = Wire()
        _ = await desk.attach(second.send, fields: Desks.fields)
        #expect(second.of(LinkWire.AuthorizationAsk.self) == [ask])

        #expect(await desk.receive(try raw(Desks.release(ask.request))) == .handled)
        #expect(await until { outcomes.all == ["released name"] })
        #expect(await until { await desk.card(submit.id)?.state == .completed })
        #expect(second.of(LinkWire.Card.self).map(\.state) == [.working, .completed])

        let third = Wire()
        _ = await desk.attach(third.send, fields: Desks.fields)
        #expect(third.all.isEmpty)
    }

    @Test func aReleaseAnswersItsAskOnce() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.asking(into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: Desks.fields)
        _ = await desk.receive(try raw(Self.submit()))
        #expect(await until { await !desk.openAsks.isEmpty })
        let request = try #require(await desk.openAsks.first?.request)
        #expect(await desk.receive(try raw(Desks.release(request))) == .handled)
        #expect(await desk.receive(try raw(Desks.release(request))) == .refuse(code: "release-not-open", message: "no open ask has the release's request id, so its values weren't read"))
        #expect(await until { outcomes.all.count == 1 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(outcomes.all == ["released name"])
    }

    @Test func aReleaseForARequestThatIsntOpenIsRefusedUnread() async throws {
        let desk = LinkDesk { _ in }
        _ = await desk.attach(Wire().send, fields: [])
        // A header the desk can read, and values it couldn't: refused for the request, so the
        // values were never decoded.
        let unreadable = RawFrame<LinkWire.FrameType>(type: .release, body: Data(#"{"request":"\#(UUID().uuidString)","values":"not values"}"#.utf8))
        #expect(await desk.receive(unreadable) == .refuse(code: "release-not-open", message: "no open ask has the release's request id, so its values weren't read"))
        #expect(await desk.receive(try raw(Desks.release(UUID()))) == .refuse(code: "release-not-open", message: "no open ask has the release's request id, so its values weren't read"))
        let headless = RawFrame<LinkWire.FrameType>(type: .release, body: Data(#"{"values":[]}"#.utf8))
        #expect(await desk.receive(headless) == .refuse(code: "unexpected-frame", message: "a release frame didn't decode"))
    }

    @Test func aReleaseForAnUnknownRequestLeavesTheOpenAskAlone() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.asking(into: outcomes))
        _ = await desk.attach(Wire().send, fields: Desks.fields)
        _ = await desk.receive(try raw(Self.submit()))
        #expect(await until { await desk.openAsks.count == 1 })
        let open = await desk.openAsks
        #expect(await desk.receive(try raw(Desks.release(UUID()))).isRefusal("release-not-open"))
        try await Task.sleep(for: .milliseconds(50))
        #expect(outcomes.all.isEmpty)
        #expect(await desk.openAsks == open)
    }

    @Test func aReleaseAfterTheAskExpiredIsRefused() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(window: .milliseconds(200), runner: Self.asking(into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: Desks.fields)
        let submit = Self.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await until { !wire.of(LinkWire.AuthorizationAsk.self).isEmpty })
        let request = try #require(wire.of(LinkWire.AuthorizationAsk.self).first?.request)
        #expect(await until { outcomes.all == ["no answer came from the iPhone before the ask expired"] })
        #expect(wire.of(LinkWire.AuthorizationWithdrawn.self) == [.init(request: request, because: .expired)])
        #expect(await desk.receive(try raw(Desks.release(request))).isRefusal("release-not-open"))
        try await Task.sleep(for: .milliseconds(50))
        #expect(outcomes.all.count == 1)
    }

    @Test func aReleaseAfterTheTaskWasCancelledIsRefused() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.asking(into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: Desks.fields)
        let submit = Self.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await until { !wire.of(LinkWire.AuthorizationAsk.self).isEmpty })
        let request = try #require(wire.of(LinkWire.AuthorizationAsk.self).first?.request)
        _ = await desk.receive(try raw(LinkWire.TaskCancel(id: submit.id)))
        #expect(await until { await desk.card(submit.id)?.state == .cancelled })
        #expect(wire.of(LinkWire.AuthorizationWithdrawn.self) == [.init(request: request, because: .cancelled)])
        #expect(outcomes.all == ["CancellationError()"])
        #expect(await desk.receive(try raw(Desks.release(request))).isRefusal("release-not-open"))
    }

    @Test func anAskLeftOpenWhenItsTaskEndsIsWithdrawn() async throws {
        let outcomes = Collected<String>()
        let wire = Wire()
        let desk = LinkDesk { run in
            Task {
                do { _ = try await run.ask(endpoint: Desks.endpoint, fields: [.name]) } catch { outcomes.add("\(error)") }
            }
            _ = await until { !wire.of(LinkWire.AuthorizationAsk.self).isEmpty }
            await run.update(.completed, result: "1000")
        }
        _ = await desk.attach(wire.send, fields: Desks.fields)
        let submit = Self.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await until { outcomes.all == ["the ask was withdrawn (task-ended)"] })
        let request = try #require(wire.of(LinkWire.AuthorizationAsk.self).first?.request)
        #expect(wire.of(LinkWire.AuthorizationWithdrawn.self) == [.init(request: request, because: .taskEnded)])
        #expect(await desk.card(submit.id)?.state == .completed)
        #expect(await desk.receive(try raw(Desks.release(request))).isRefusal("release-not-open"))
    }

    @Test func aDeclineThrowsToTheRunnerAndReleasesNothing() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk(runner: Self.asking(into: outcomes))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: Desks.fields)
        _ = await desk.receive(try raw(Self.submit()))
        #expect(await until { !wire.of(LinkWire.AuthorizationAsk.self).isEmpty })
        let request = try #require(wire.of(LinkWire.AuthorizationAsk.self).first?.request)
        #expect(await desk.receive(try raw(LinkWire.AuthorizationDecline(request: request, reason: "not now"))) == .handled)
        #expect(await until { outcomes.all == ["the person declined on the iPhone (not now)"] })
        #expect(wire.of(LinkWire.AuthorizationWithdrawn.self).isEmpty)
        #expect(await desk.receive(try raw(Desks.release(request))).isRefusal("release-not-open"))
    }

    @Test func clearingAReleaseTellsThePhoneHowLongItWasHeld() async throws {
        let desk = LinkDesk { run in
            guard let answer = try? await run.ask(endpoint: Desks.endpoint, fields: [.name]) else { return }
            await run.cleared(answer.ask.request, held: .milliseconds(1500))
        }
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: Desks.fields)
        _ = await desk.receive(try raw(Self.submit()))
        #expect(await until { !wire.of(LinkWire.AuthorizationAsk.self).isEmpty })
        let request = try #require(wire.of(LinkWire.AuthorizationAsk.self).first?.request)
        _ = await desk.receive(try raw(Desks.release(request)))
        #expect(await until { wire.of(LinkWire.ReleaseCleared.self) == [.init(request: request, heldMilliseconds: 1500)] })
    }

    @Test func aRunSeesTheFieldsItsSessionsPhoneAnswers() async throws {
        let seen = Collected<[AutofillField]>()
        let desk = LinkDesk { run in seen.add(run.answerable) }
        _ = await desk.attach(Wire().send, fields: [.email, .name])
        _ = await desk.receive(try raw(Self.submit()))
        #expect(await until { seen.all == [[.email, .name]] })
    }

    // MARK: - What the desk refuses

    @Test func theVaultsFieldsOutliveTheSessionThatSentThem() async throws {
        let desk = LinkDesk(fields: [.name]) { _ in }
        #expect(desk.vaultFields == [.name])
        let session = await desk.attach(Wire().send, fields: [.email, .name])
        await desk.detach(session)
        #expect(desk.vaultFields == [.email, .name])
    }

    /// Each `Hello` is noticed. An ask is noticed for the notification only once the iPhone has
    /// no session to show it on (milestone 6, item 10): when the last session ends with it open.
    @Test func eachHelloIsNoticedAndAnAskOnceTheIPhoneIsAway() async throws {
        let notices = Collected<LinkDesk.Notice>()
        let desk = LinkDesk(awayGrace: .zero, notify: { notices.add($0) }, runner: Self.asking(into: Collected<String>()))
        let push = Data([1, 2, 3])
        let session = await desk.attach(Wire().send, fields: [.name], push: push)
        _ = await desk.receive(try raw(Self.submit("buy oat milk")))
        #expect(await until { await desk.openAsks.count == 1 })
        let ask = try #require(await desk.openAsks.first)
        #expect(notices.all == [.greeted(fields: [.name], push: push)])
        await desk.detach(session)
        #expect(notices.all == [.greeted(fields: [.name], push: push), .asked(ask)])
    }

    /// Answered while the iPhone is linked, an ask is never noticed, even once the session ends.
    @Test func anAskAnsweredWhileLinkedIsNeverNoticed() async throws {
        let notices = Collected<LinkDesk.Notice>()
        let outcomes = Collected<String>()
        let desk = LinkDesk(awayGrace: .zero, notify: { notices.add($0) }, runner: Self.asking(into: outcomes))
        let session = await desk.attach(Wire().send, fields: [.name])
        _ = await desk.receive(try raw(Self.submit("buy oat milk")), session: session)
        #expect(await until { await desk.openAsks.count == 1 })
        let ask = try #require(await desk.openAsks.first)
        _ = await desk.receive(try raw(Desks.release(ask.request)), session: session)
        #expect(await until { outcomes.all == ["released name"] })
        await desk.detach(session)
        #expect(!notices.all.contains { if case .asked = $0 { true } else { false } })
    }

    /// With two sessions up (the phone races its routes), the notice waits for the last to end,
    /// and goes once: a session that comes and goes after doesn't send it again.
    @Test func theNoticeWaitsForTheLastSessionAndGoesOnce() async throws {
        let notices = Collected<LinkDesk.Notice>()
        let desk = LinkDesk(awayGrace: .zero, notify: { notices.add($0) }, runner: Self.asking(into: Collected<String>()))
        let first = await desk.attach(Wire().send, fields: [.name])
        let second = await desk.attach(Wire().send, fields: [.name])
        _ = await desk.receive(try raw(Self.submit("buy oat milk")), session: second)
        #expect(await until { await desk.openAsks.count == 1 })
        let asked = { notices.all.filter { if case .asked = $0 { true } else { false } }.count }
        await desk.detach(first)
        #expect(asked() == 0)
        await desk.detach(second)
        #expect(asked() == 1)
        await desk.detach(await desk.attach(Wire().send, fields: [.name]))
        #expect(asked() == 1)
    }

    /// A phone that only connects again, as Siri's answer does, is back within the grace, and
    /// its ask isn't noticed. One that stays away is noticed once the grace has passed, not before.
    @Test func theNoticeWaitsOutAShortAbsence() async throws {
        let notices = Collected<LinkDesk.Notice>()
        let desk = LinkDesk(awayGrace: .milliseconds(300), notify: { notices.add($0) }, runner: Self.asking(into: Collected<String>()))
        let first = await desk.attach(Wire().send, fields: [.name])
        _ = await desk.receive(try raw(Self.submit("buy oat milk")), session: first)
        #expect(await until { await desk.openAsks.count == 1 })
        let asked = { notices.all.filter { if case .asked = $0 { true } else { false } }.count }
        await desk.detach(first)
        let second = await desk.attach(Wire().send, fields: [.name])
        try await Task.sleep(for: .milliseconds(500))
        #expect(asked() == 0, "connected again within the grace")
        await desk.detach(second)
        try await Task.sleep(for: .milliseconds(100))
        #expect(asked() == 0, "away, but not yet for the grace")
        #expect(await until { asked() == 1 })
    }

    // MARK: - A task the Mac started

    @Test func aTaskTheMacStartsHasACardWithItsTextAndAsksAsAnyOther() async throws {
        let outcomes = Collected<String>()
        let desk = LinkDesk { _ in Issue.record("the phone submitted nothing") }
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [.name])
        let id = UUID()
        let performing = Task { await desk.perform("buy oat milk", id: id, Self.asking(into: outcomes)) }
        #expect(await until { wire.of(LinkWire.AuthorizationAsk.self).count == 1 })
        let ask = try #require(wire.of(LinkWire.AuthorizationAsk.self).first)
        #expect(ask.task == id)
        _ = await desk.receive(try raw(Desks.release(ask.request)))
        await performing.value
        #expect(outcomes.all == ["released name"])
        let cards = wire.of(LinkWire.Card.self)
        #expect(cards.first?.text == "buy oat milk" && cards.first?.state == .accepted)
        #expect(cards.map(\.state) == [.accepted, .waitingForYou, .working, .completed])
        #expect(cards.allSatisfy { $0.text == "buy oat milk" })
        #expect(wire.of(LinkWire.TaskAccepted.self).isEmpty)
    }

    @Test func thePhoneCanCancelATaskTheMacStarted() async throws {
        let desk = LinkDesk { _ in }
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [.name])
        let id = UUID()
        let outcomes = Collected<String>()
        let performing = Task { await desk.perform("buy oat milk", id: id, Self.asking(into: outcomes)) }
        #expect(await until { wire.of(LinkWire.AuthorizationAsk.self).count == 1 })
        _ = await desk.receive(try raw(LinkWire.TaskCancel(id: id)))
        await performing.value
        #expect(outcomes.all == ["CancellationError()"])
        #expect(await desk.card(id)?.state == .cancelled)
        #expect(wire.of(LinkWire.AuthorizationWithdrawn.self).map(\.because) == [.cancelled])
    }

    @Test func cancellingTheCallerCancelsTheTaskTheMacStarted() async throws {
        let desk = LinkDesk { _ in }
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [.name])
        let id = UUID()
        let outcomes = Collected<String>()
        let performing = Task { await desk.perform("buy oat milk", id: id, Self.asking(into: outcomes)) }
        #expect(await until { wire.of(LinkWire.AuthorizationAsk.self).count == 1 })
        performing.cancel()
        await performing.value
        #expect(outcomes.all == ["CancellationError()"])
        #expect(await desk.openAsks.isEmpty)
        #expect(await desk.card(id)?.state == .failed)
    }

    @Test func aTaskTheMacStartsWithAValueInItsTextKeepsItOffTheCard() async throws {
        let desk = LinkDesk { _ in }
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [.name])
        await desk.perform("ship to \(Desks.canary)") { run in await run.update(.completed, result: "1000") }
        let cards = wire.of(LinkWire.Card.self)
        #expect(cards.count == 2 && cards.allSatisfy { $0.text == nil })
        #expect(cards.first?.detail == LinkDesk.withheld)
    }

    @Test func theDeskRefusesWhatItDoesntTake() async throws {
        let desk = LinkDesk { _ in }
        #expect(await desk.receive(try raw(LinkWire.Card(id: UUID(), revision: 1, state: .accepted))) == .refuse(code: "unexpected-frame", message: "the Mac's desk doesn't take card"))
        #expect(await desk.receive(RawFrame(type: .taskSubmit, body: Data("{}".utf8))) == .refuse(code: "unexpected-frame", message: "a taskSubmit frame didn't decode"))
    }
}

extension LinkDeskOutcome {
    func isRefusal(_ code: String) -> Bool {
        if case .refuse(code, _) = self { true } else { false }
    }
}
