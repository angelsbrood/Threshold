import Envelope
import Fields
import Foundation
@testable import Link
import Testing

/// The phone's desk in memory, against a fake Mac (`Wire`, and frames handed to `receive`).
struct PhoneDeskTests {
    static func ask(_ request: UUID = UUID(), expires: Date) -> LinkWire.AuthorizationAsk {
        LinkWire.AuthorizationAsk(request: request, task: UUID(), endpoint: Desks.endpoint, fields: [.name], nonce: Data(repeating: 7, count: 32), expires: expires)
    }

    // MARK: - Tasks

    @Test func aTaskIsSentAgainOnEachNewSessionUntilItsAccepted() async throws {
        let phone = PhoneDesk()
        let events = Next(phone.events)
        let first = Wire()
        let session = await phone.attach(first.send)
        let id = try await phone.submit("buy the thing", source: .typed)
        #expect(first.types == [.cardsSubscribe, .taskSubmit])
        #expect(first.of(LinkWire.TaskSubmit.self) == [.init(id: id, text: "buy the thing", source: .typed)])

        await phone.detach(session)
        let second = Wire()
        _ = await phone.attach(second.send)
        #expect(second.types == [.cardsSubscribe, .taskSubmit])
        #expect(await phone.receive(try raw(LinkWire.TaskAccepted(id: id))) == .handled)
        #expect(await events() == .accepted(id))
        #expect(await phone.pendingTasks.isEmpty)

        let third = Wire()
        _ = await phone.attach(third.send)
        #expect(third.types == [.cardsSubscribe])
    }

    @Test func aTaskSubmittedWithNoSessionGoesOnTheNext() async throws {
        let phone = PhoneDesk()
        let id = try await phone.submit("buy the thing", source: .intent)
        let wire = Wire()
        _ = await phone.attach(wire.send)
        #expect(wire.of(LinkWire.TaskSubmit.self).map(\.id) == [id])
    }

    /// A task the Mac didn't accept in time is forgotten, so it never leaves on a later
    /// session (the App Intent's "can't be reached", work item 7). An accepted one isn't waiting.
    @Test func aForgottenTaskIsntSentAgain() async throws {
        let phone = PhoneDesk()
        let first = Wire()
        let session = await phone.attach(first.send)
        let id = try await phone.submit("buy the thing", source: .intent)
        #expect(await phone.forget(id))
        #expect(await phone.pendingTasks.isEmpty)
        await phone.detach(session)
        let second = Wire()
        _ = await phone.attach(second.send)
        #expect(second.types == [.cardsSubscribe])
        let accepted = try await phone.submit("buy another", source: .typed)
        #expect(await phone.receive(try raw(LinkWire.TaskAccepted(id: accepted))) == .handled)
        #expect(await !phone.forget(accepted))
    }

    @Test func aCardForAWaitingTaskAcceptsIt() async throws {
        let phone = PhoneDesk()
        let events = Next(phone.events)
        _ = await phone.attach(Wire().send)
        let id = try await phone.submit("buy the thing", source: .typed)
        let card = LinkWire.Card(id: id, revision: 1, state: .accepted)
        _ = await phone.receive(try raw(card))
        #expect(await events() == .accepted(id))
        #expect(await events() == .card(card))
        #expect(await phone.pendingTasks.isEmpty)
    }

    @Test func aTaskHoldingAValueNeverLeavesThePhone() async throws {
        let phone = PhoneDesk()
        let wire = Wire()
        _ = await phone.attach(wire.send)
        await #expect(throws: LinkTripwire.Tripped(type: .taskSubmit)) {
            try await phone.submit("ship to \(Desks.canary)", source: .typed)
        }
        #expect(await phone.pendingTasks.isEmpty)
        #expect(wire.types == [.cardsSubscribe])
    }

    @Test func cancellingSendsTaskCancelAndDropsAWaitingTask() async throws {
        let phone = PhoneDesk()
        let id = try await phone.submit("buy the thing", source: .typed)
        await #expect(throws: PhoneDesk.DeskError.notConnected) { try await phone.cancel(id) }
        let wire = Wire()
        _ = await phone.attach(wire.send)
        try await phone.cancel(id)
        #expect(wire.types == [.cardsSubscribe, .taskSubmit, .taskCancel])
        #expect(await phone.pendingTasks.isEmpty)
    }

    // MARK: - Cards

    @Test func cardsAreHeldByRevision() async throws {
        let phone = PhoneDesk()
        let events = Next(phone.events)
        let id = UUID()
        let second = LinkWire.Card(id: id, revision: 2, state: .working, provider: "scripted")
        let third = LinkWire.Card(id: id, revision: 3, state: .completed, result: "1000")
        for card in [second, LinkWire.Card(id: id, revision: 1, state: .accepted), second, third] {
            #expect(await phone.receive(try raw(card)) == .handled)
        }
        #expect(await events() == .card(second))
        #expect(await events() == .card(third))
        #expect(await events(0.2) == nil)
        #expect(await phone.heldCards == [third])

        let wire = Wire()
        _ = await phone.attach(wire.send)
        #expect(wire.of(LinkWire.CardsSubscribe.self) == [.init(held: [.init(id: id, revision: 3)])])
    }

    /// Milestone 6, item 5: the phone screens a card's briefs itself, whatever the Mac did: a
    /// brief holding a value is dropped and marked withheld, and the card is handled, not refused.
    @Test func thePhoneDropsABriefHoldingAValue() async throws {
        let phone = PhoneDesk()
        let events = Next(phone.events)
        let agent = Footprint.Agent(provider: "claude", brief: "Ship to \(Desks.canary).", wroteBrief: true, sawNoValue: true, steps: 3, seconds: 9)
        let card = LinkWire.Card(id: UUID(), revision: 2, state: .completed, result: "1000",
                                 footprint: Footprint(agents: [agent], roomErased: true, checksPassed: true))
        #expect(await phone.receive(try raw(card)) == .handled)
        guard case .card(let held)? = await events() else { Issue.record("no card"); return }
        #expect(held.footprint?.agents.first?.brief == nil && held.footprint?.agents.first?.briefWithheld == true)
        #expect(held.result == "1000")
        #expect(await phone.heldCards == [held])
    }

    /// Milestone 6, item 5: a finished card deleted from the phone stays named as held, so the
    /// Mac doesn't send it again, at once or after a restart; one that hasn't finished can't be.
    @Test func aDeletedCardStaysGone() async throws {
        let done = LinkWire.Card(id: UUID(), revision: 3, state: .completed, result: "1000")
        let working = LinkWire.Card(id: UUID(), revision: 2, state: .working)
        let phone = PhoneDesk(cards: [done, working])
        let named = [LinkWire.Held(id: done.id, revision: 3), LinkWire.Held(id: working.id, revision: 2)].sorted { $0.id.uuidString < $1.id.uuidString }
        #expect(await !phone.delete(working.id), "a running task is cancelled, not deleted")
        #expect(await phone.delete(done.id))
        #expect(await phone.heldCards == [working])
        #expect(await phone.deletedCards == [.init(id: done.id, revision: 3)])
        let wire = Wire()
        _ = await phone.attach(wire.send)
        #expect(wire.of(LinkWire.CardsSubscribe.self).first?.held == named)
        #expect(await phone.receive(try raw(done)) == .handled)
        #expect(await phone.heldCards == [working], "the Mac's copy, sent again, isn't taken back")
        // After a restart, from what the phone kept.
        let restarted = PhoneDesk(cards: [working], deleted: await phone.deletedCards)
        let again = Wire()
        _ = await restarted.attach(again.send)
        #expect(again.of(LinkWire.CardsSubscribe.self).first?.held == named)
    }

    @Test func keptCardsAreNamedOnTheFirstSession() async throws {
        let id = UUID()
        let phone = PhoneDesk(cards: [LinkWire.Card(id: id, revision: 4, state: .completed), LinkWire.Card(id: id, revision: 2, state: .working)])
        let wire = Wire()
        _ = await phone.attach(wire.send)
        #expect(wire.of(LinkWire.CardsSubscribe.self) == [.init(held: [.init(id: id, revision: 4)])])
    }

    // MARK: - Asks

    @Test func anAskSentAgainIsTheSameAsk() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(now: { clock.now })
        let events = Next(phone.events)
        let ask = Self.ask(expires: clock.now.addingTimeInterval(300))
        _ = await phone.receive(try raw(ask))
        _ = await phone.receive(try raw(ask))
        #expect(await events() == .ask(ask))
        #expect(await events(0.2) == nil)
        #expect(await phone.openAsks == [ask])
    }

    @Test func aReleaseGoesOutOnceAndClosesItsAsk() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(now: { clock.now })
        let wire = Wire()
        _ = await phone.attach(wire.send)
        let ask = Self.ask(expires: clock.now.addingTimeInterval(300))
        _ = await phone.receive(try raw(ask))
        let release = Desks.release(ask.request)
        try await phone.release(ask.request, approvedAt: release.approvedAt, signature: release.signature, values: release.values)
        #expect(wire.of(LinkWire.Release.self) == [release])
        await #expect(throws: PhoneDesk.DeskError.notOpen) {
            try await phone.release(ask.request, approvedAt: release.approvedAt, signature: release.signature, values: release.values)
        }
        #expect(await phone.openAsks.isEmpty)
    }

    /// Siri's answer waits for a session that started after its wait (`PhoneLink.relink`):
    /// numbers grow, and the old session's late detach leaves the new one attached.
    @Test func eachSessionsNumberIsAboveTheOnesBefore() async throws {
        let phone = PhoneDesk()
        #expect(await phone.session == nil)
        let first = await phone.attach(Wire().send)
        #expect(await phone.session == first)
        let second = await phone.attach(Wire().send)
        #expect(second > first)
        await phone.detach(first)
        #expect(await phone.session == second)
        await phone.detach(second)
        #expect(await phone.session == nil)
        #expect(await phone.attach(Wire().send) > second)
    }

    @Test func noAnswerGoesWithoutASessionAndTheAskStaysOpen() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(now: { clock.now })
        let ask = Self.ask(expires: clock.now.addingTimeInterval(300))
        _ = await phone.receive(try raw(ask))
        await #expect(throws: PhoneDesk.DeskError.notConnected) {
            try await phone.release(ask.request, approvedAt: clock.now, signature: Data(), values: Desks.released([.name]))
        }
        await #expect(throws: PhoneDesk.DeskError.notConnected) { try await phone.decline(ask.request, reason: "not now") }
        #expect(await phone.openAsks == [ask])
        let wire = Wire()
        _ = await phone.attach(wire.send)
        try await phone.decline(ask.request, reason: "not now")
        #expect(wire.of(LinkWire.AuthorizationDecline.self) == [.init(request: ask.request, reason: "not now")])
        #expect(await phone.openAsks.isEmpty)
    }

    @Test func aWithdrawnAskCantBeAnswered() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(now: { clock.now })
        let events = Next(phone.events)
        _ = await phone.attach(Wire().send)
        let ask = Self.ask(expires: clock.now.addingTimeInterval(300))
        _ = await phone.receive(try raw(ask))
        _ = await phone.receive(try raw(LinkWire.AuthorizationWithdrawn(request: ask.request, because: .cancelled)))
        #expect(await events() == .ask(ask))
        #expect(await events() == .withdrawn(ask.request, .cancelled))
        await #expect(throws: PhoneDesk.DeskError.notOpen) { try await phone.decline(ask.request, reason: "not now") }
    }

    @Test func anAskPastItsExpiryIsDropped() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(now: { clock.now })
        let events = Next(phone.events)
        let wire = Wire()
        _ = await phone.attach(wire.send)
        let stale = Self.ask(expires: clock.now.addingTimeInterval(-1))
        _ = await phone.receive(try raw(stale))
        #expect(await events(0.2) == nil)
        let ask = Self.ask(expires: clock.now.addingTimeInterval(300))
        _ = await phone.receive(try raw(ask))
        clock.advance(301)
        #expect(await phone.openAsks.isEmpty)
        await #expect(throws: PhoneDesk.DeskError.notOpen) {
            try await phone.release(ask.request, approvedAt: clock.now, signature: Data(), values: Desks.released([.name]))
        }
        #expect(wire.types == [.cardsSubscribe])
    }

    @Test func aDeclineHoldingAValueNeverLeavesThePhone() async throws {
        let clock = HandClock()
        let phone = PhoneDesk(now: { clock.now })
        let wire = Wire()
        _ = await phone.attach(wire.send)
        let ask = Self.ask(expires: clock.now.addingTimeInterval(300))
        _ = await phone.receive(try raw(ask))
        await #expect(throws: LinkTripwire.Tripped(type: .authorizationDecline)) {
            try await phone.decline(ask.request, reason: Desks.canary)
        }
        #expect(await phone.openAsks == [ask])
        #expect(wire.types == [.cardsSubscribe])
    }

    @Test func aClearedReleaseIsPassedOn() async throws {
        let phone = PhoneDesk()
        let events = Next(phone.events)
        let cleared = LinkWire.ReleaseCleared(request: UUID(), heldMilliseconds: 840)
        _ = await phone.receive(try raw(cleared))
        #expect(await events() == .cleared(cleared))
    }

    // MARK: - What the desk refuses

    @Test func thePhonesDeskRefusesWhatItDoesntTake() async throws {
        let phone = PhoneDesk()
        #expect(await phone.receive(try raw(LinkWire.TaskSubmit(id: UUID(), text: "x", source: .typed))) == .refuse(code: "unexpected-frame", message: "the phone's desk doesn't take taskSubmit"))
        #expect(await phone.receive(RawFrame(type: .card, body: Data("{}".utf8))) == .refuse(code: "unexpected-frame", message: "a card frame didn't decode"))
    }

    /// An older Mac's ask, without the commitment (an order before 2026-12-08, or an order alone
    /// before milestone 6 breadth), is refused: nothing is held for the person to review or
    /// sign. The same ask with the commitment is held.
    @Test func anAskWithoutTheCommitmentIsRefused() async throws {
        let phone = PhoneDesk()
        let events = Next(phone.events)
        let ask = Self.ask(expires: Date().addingTimeInterval(300))
        var older = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(ask)) as? [String: Any])
        older["commitment"] = nil
        let frame = RawFrame<LinkWire.FrameType>(type: .authorizationAsk, body: try JSONSerialization.data(withJSONObject: older))
        #expect(await phone.receive(frame) == .refuse(code: "unexpected-frame", message: "a authorizationAsk frame didn't decode"))
        #expect(await phone.openAsks.isEmpty)
        #expect(await phone.receive(try raw(ask)) == .handled)
        #expect(await events() == .ask(ask))
    }
}
