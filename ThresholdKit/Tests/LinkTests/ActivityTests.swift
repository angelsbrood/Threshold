import CryptoKit
import Envelope
import Fields
import Foundation
import Household
@testable import Link
@testable import LinkCA
import Phases
import Synchronization
import Testing

/// A task's Live Activity (milestone 6, item 7): its phase from a card, the Mac's notice on each
/// change once the phone gave the activity's token, the phone's token on each session, and the
/// push: its payload, which Apple sees, and its request.
struct ActivityTests {
    // MARK: - The phase

    @Test func aCardsPhaseFollowsItsStateAndAnOpenQuestion() {
        #expect(TaskPhase(.accepted, asking: false) == .reading)
        #expect(TaskPhase(.working, asking: false) == .working)
        #expect(TaskPhase(.waitingForYou, asking: true) == .question)
        #expect(TaskPhase(.waitingForYou, asking: false) == .faceID)
        #expect(TaskPhase(.completed, asking: false) == .done)
        #expect(TaskPhase(.refused, asking: false) == .stopped)
        #expect(TaskPhase(.cancelled, asking: false) == .stopped)
        #expect(TaskPhase(.failed, asking: false) == .failed)
        for state in LinkWire.CardState.allCases {
            #expect(TaskPhase(state, asking: false).isFinal == state.isFinal, "\(state)")
        }
    }

    @Test func eachPhasesStepAndWhetherItNeedsThePerson() {
        #expect(TaskPhase.allCases.map(\.rawValue) == ["reading", "question", "working", "face-id", "done", "stopped", "failed"])
        #expect(TaskPhase.allCases.map(\.step) == [1, 1, 2, 3, 4, nil, nil])
        #expect(TaskPhase.allCases.filter(\.needsYou) == [.question, .faceID])
        #expect(TaskPhase.allCases.filter(\.isFinal) == [.done, .stopped, .failed])
    }

    /// A task split between agents (milestone 7, A5) counts its own five steps: the researcher,
    /// the choice, the buyer (its notes and its question too), Face ID, done. A shop task's are
    /// as they were.
    /// Milestone 8, B3: an answer releases nothing, so it never reaches Face ID's step; it goes
    /// from working to done, and done is the last of the four, so the bar shows step 3 passed,
    /// not skipped, and the activity never names the kind.
    @Test func anAnswerPassesStepThreeOnItsWayToDone() {
        let answer: [TaskPhase] = [.reading, .working, .done]
        let steps = answer.map { TaskActivityState(phase: $0).step }
        #expect(steps == [1, 2, 4])
        #expect(TaskActivityState(phase: .done).step == TaskActivityState(phase: .done).steps, "done fills the bar: every step before it counts as passed")
        #expect(zip(steps, steps.dropFirst()).allSatisfy { ($0 ?? 0) < ($1 ?? 0) }, "never back a step")
    }

    @Test func aSplitTaskCountsItsOwnSteps() {
        #expect(TaskActivityState(phase: .working).steps == 4)
        #expect(TaskActivityState(phase: .working, split: .researching).steps == 5)
        #expect(TaskActivityState(phase: .working, split: .buying).steps == 5)
        #expect(TaskPhase.allCases.map { TaskActivityState(phase: $0).step } == TaskPhase.allCases.map(\.step))
        #expect(TaskPhase.allCases.map { TaskActivityState(phase: $0, split: .researching).step } == [1, 2, 1, 1, 5, nil, nil])
        #expect(TaskPhase.allCases.map { TaskActivityState(phase: $0, split: .buying).step } == [3, 3, 3, 4, 5, nil, nil])
    }

    // MARK: - The Mac's desk

    /// A gate a test lifts.
    final class Gate: Sendable {
        private let lifted = Mutex(false)
        var isLifted: Bool { lifted.withLock { $0 } }
        func lift() { lifted.withLock { $0 = true } }
    }

    /// A runner that waits for `gate`, asks a question, works, then asks for a release, which
    /// the test declines.
    static func asking(after gate: Gate) -> LinkDesk.Runner {
        { run in
            _ = await until { gate.isLifted }
            _ = try? await run.question(ContextDeskTests.question)
            await run.update(.working, provider: "scripted")
            do {
                _ = try await run.ask(endpoint: Desks.endpoint, fields: [.name])
                await run.update(.completed, result: "1000")
            } catch {
                await run.update(.refused, detail: "declined", reason: .declined)
            }
        }
    }

    /// Once the phone gave the task's token, each change of its phase is noticed once, the
    /// question and Face ID apart; the provider's working update, the same phase, isn't.
    @Test func eachPhaseIsNoticedOnceTheActivityHasAToken() async throws {
        let notices = Collected<LinkDesk.Notice>()
        let gate = Gate()
        let desk = LinkDesk(awayGrace: .zero, notify: { notices.add($0) }, runner: Self.asking(after: gate))
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [.name])
        let submit = LinkDeskTests.submit()
        _ = await desk.receive(try raw(submit))
        let token = Data([1, 2, 3])
        #expect(await desk.receive(try raw(LinkWire.ActivityToken(task: submit.id, token: token))) == .handled)
        gate.lift()

        #expect(await until { !wire.of(LinkWire.DrawQuestion.self).isEmpty })
        let question = try #require(wire.of(LinkWire.DrawQuestion.self).first)
        _ = await desk.receive(try raw(ContextDeskTests.answer(question.request)))
        #expect(await until { !wire.of(LinkWire.AuthorizationAsk.self).isEmpty })
        let ask = try #require(wire.of(LinkWire.AuthorizationAsk.self).first)
        _ = await desk.receive(try raw(LinkWire.AuthorizationDecline(request: ask.request, reason: "the person tapped Don't Send")))
        #expect(await until { await desk.card(submit.id)?.state == .refused })

        let phases = notices.all.compactMap { notice -> TaskPhase? in
            guard case .phase(let task, let pushed, let state) = notice else { return nil }
            #expect(task == submit.id && pushed == token)
            return state.phase
        }
        #expect(phases == [.reading, .question, .working, .faceID, .stopped])
        // One alert: the activity's. The question and the ask raise no notification's notice.
        #expect(!notices.all.contains { notice in
            switch notice {
            case .asked, .questioned: true
            default: false
            }
        })
    }

    /// A split task's card says which part runs, and each change of it is noticed for the
    /// activity with its phase (milestone 7, A5). A card from before decodes with none.
    @Test func aSplitTasksPartGoesToItsActivity() async throws {
        let notices = Collected<LinkDesk.Notice>()
        let gate = Gate()
        let desk = LinkDesk(awayGrace: .zero, notify: { notices.add($0) }, runner: { run in
            _ = await until { gate.isLifted }
            await run.update(split: .researching)
            await run.update(.working, provider: "scripted")
            await run.update(split: .buying)
            await run.update(.completed, result: "1000")
        })
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [.name])
        let submit = LinkDeskTests.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await desk.receive(try raw(LinkWire.ActivityToken(task: submit.id, token: Data([1, 2, 3])))) == .handled)
        gate.lift()
        #expect(await until { await desk.card(submit.id)?.state == .completed })

        let states = notices.all.compactMap { notice -> TaskActivityState? in
            guard case .phase(_, _, let state) = notice else { return nil }
            return state
        }
        #expect(states == [TaskActivityState(phase: .reading), TaskActivityState(phase: .reading, split: .researching),
                           TaskActivityState(phase: .working, split: .researching), TaskActivityState(phase: .working, split: .buying),
                           TaskActivityState(phase: .done, split: .buying)])
        #expect(states.map(\.step) == [1, 1, 1, 3, 5])
        let card = try #require(await desk.card(submit.id))
        #expect(card.split == .buying)
        #expect(try JSONDecoder().decode(LinkWire.Card.self, from: JSONEncoder().encode(card)) == card)
        var older = card
        older.split = nil
        let encoded = try JSONEncoder().encode(older)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("split"))
        #expect(try JSONDecoder().decode(LinkWire.Card.self, from: encoded).split == nil)
    }

    /// A task waiting its turn behind another run says so on its card and its activity while it's
    /// accepted (milestone 8, B1). Its run starting leaves it behind, a word that comes late changes
    /// nothing, and a card or a state that isn't waiting is written as before.
    @Test func aQueuedTaskSaysSoUntilItsRunStarts() async throws {
        let notices = Collected<LinkDesk.Notice>()
        let gate = Gate()
        let desk = LinkDesk(awayGrace: .zero, notify: { notices.add($0) }, runner: { run in
            _ = await until { gate.isLifted }
            await run.update(queued: true)
            await run.update(.working, provider: "scripted")
            await run.update(queued: true)
            await run.update(.completed, result: "1000")
        })
        let wire = Wire()
        _ = await desk.attach(wire.send, fields: [.name])
        let submit = LinkDeskTests.submit()
        _ = await desk.receive(try raw(submit))
        #expect(await desk.receive(try raw(LinkWire.ActivityToken(task: submit.id, token: Data([1, 2, 3])))) == .handled)
        gate.lift()
        #expect(await until { await desk.card(submit.id)?.state == .completed })

        let states = notices.all.compactMap { notice -> TaskActivityState? in
            guard case .phase(_, _, let state) = notice else { return nil }
            return state
        }
        #expect(states == [TaskActivityState(phase: .reading), TaskActivityState(phase: .reading, queued: true),
                           TaskActivityState(phase: .working), TaskActivityState(phase: .done)])
        #expect(states.map(\.step) == [1, 1, 2, 4], "waiting its turn is the notes' step")
        let cards = wire.of(LinkWire.Card.self).filter { $0.id == submit.id }
        #expect(cards.map(\.queued) == [nil, true, nil, nil], "queued while accepted only; the late word changed nothing")
        // Written only when true: every other card's bytes and every other state's are as they were.
        for card in cards where card.queued == nil {
            #expect(!String(decoding: try JSONEncoder().encode(card), as: UTF8.self).contains("queued"))
        }
        #expect(!String(decoding: try JSONEncoder().encode(TaskActivityState(phase: .reading)), as: UTF8.self).contains("queued"))
        // Only the notes' step waits its turn.
        #expect(TaskActivityState(phase: .working, queued: true).queued == nil)
        #expect(TaskActivityState(phase: .reading, queued: false).queued == nil)
        let queued = try #require(cards.first { $0.queued == true })
        #expect(try JSONDecoder().decode(LinkWire.Card.self, from: JSONEncoder().encode(queued)) == queued)
    }

    /// A task with no activity (Siri's, Live Activities off, or the token not yet come) gets the
    /// notification's notice for its question and its ask, and no phase: the question's once
    /// the iPhone's session ends with it still open (item 10), the ask's at once, since it opens
    /// with no session up.
    @Test func aTaskWithoutAnActivityGetsTheNotification() async throws {
        let notices = Collected<LinkDesk.Notice>()
        let gate = Gate()
        let desk = LinkDesk(awayGrace: .zero, notify: { notices.add($0) }, runner: Self.asking(after: gate))
        let wire = Wire()
        let session = await desk.attach(wire.send, fields: [.name])
        let submit = LinkDeskTests.submit()
        _ = await desk.receive(try raw(submit))
        gate.lift()

        #expect(await until { !wire.of(LinkWire.DrawQuestion.self).isEmpty })
        let question = try #require(wire.of(LinkWire.DrawQuestion.self).first)
        #expect(kinds(notices, question: question.request).isEmpty, "linked: the iPhone shows the question itself")
        await desk.detach(session)
        #expect(kinds(notices, question: question.request) == ["question"])
        _ = await desk.receive(try raw(ContextDeskTests.answer(question.request)))
        #expect(await until { await !desk.openAsks.isEmpty })
        let ask = try #require(await desk.openAsks.first)
        _ = await desk.receive(try raw(LinkWire.AuthorizationDecline(request: ask.request, reason: "the person tapped Don't Send")))
        #expect(await until { await desk.card(submit.id)?.state == .refused })
        #expect(kinds(notices, question: question.request, ask: ask.request) == ["question", "ask"])
    }

    private func kinds(_ notices: Collected<LinkDesk.Notice>, question: UUID, ask: UUID? = nil) -> [String] {
        notices.all.compactMap { notice -> String? in
            switch notice {
            case .questioned(let asked): asked.request == question ? "question" : "another question"
            case .asked(let asked): asked.request == ask ? "ask" : "another ask"
            case .granting: "grant"
            case .choosing: "choice"
            case .boxes: "boxes"
            case .phase: "phase"
            case .greeted: nil
            }
        }
    }

    /// A new token gets the phase again; the same token twice doesn't, nor a token for a task
    /// the desk doesn't hold; and a task with no token is never noticed.
    @Test func aPhaseGoesOnlyToATokenTheDeskHolds() async throws {
        let notices = Collected<LinkDesk.Notice>()
        let desk = LinkDesk(awayGrace: .zero, notify: { notices.add($0) }) { run in
            await run.update(.working, provider: "scripted")
        }
        _ = await desk.attach(Wire().send, fields: [])
        let untracked = LinkDeskTests.submit()
        _ = await desk.receive(try raw(untracked))
        let tracked = LinkDeskTests.submit()
        _ = await desk.receive(try raw(tracked))
        #expect(await until {
            let tracked = await desk.card(tracked.id)?.state, untracked = await desk.card(untracked.id)?.state
            return tracked == .failed && untracked == .failed
        })
        func phases() -> [TaskPhase] {
            notices.all.compactMap { if case .phase(_, _, let state) = $0 { state.phase } else { nil } }
        }
        #expect(phases().isEmpty)

        _ = await desk.receive(try raw(LinkWire.ActivityToken(task: tracked.id, token: Data([1]))))
        _ = await desk.receive(try raw(LinkWire.ActivityToken(task: tracked.id, token: Data([1]))))
        _ = await desk.receive(try raw(LinkWire.ActivityToken(task: UUID(), token: Data([2]))))
        #expect(phases() == [.failed])
        _ = await desk.receive(try raw(LinkWire.ActivityToken(task: tracked.id, token: Data([3]))))
        #expect(phases() == [.failed, .failed])
        #expect(notices.all.allSatisfy { if case .phase(let task, _, _) = $0 { task == tracked.id } else { true } })
    }

    // MARK: - The phone's desk

    /// The phone sends an activity's token now, and on each later session while its task runs,
    /// not after its card is final; the same token twice goes once.
    @Test func thePhoneSendsAnActivitysTokenOnEachSessionWhileItsTaskRuns() async throws {
        let desk = PhoneDesk()
        let first = Wire()
        _ = await desk.attach(first.send)
        let task = UUID()
        await desk.activity(task, token: Data([1]))
        await desk.activity(task, token: Data([1]))
        #expect(first.of(LinkWire.ActivityToken.self) == [LinkWire.ActivityToken(task: task, token: Data([1]))])

        let second = Wire()
        _ = await desk.attach(second.send)
        #expect(second.of(LinkWire.ActivityToken.self) == [LinkWire.ActivityToken(task: task, token: Data([1]))])
        #expect(second.types.first == .cardsSubscribe)

        _ = await desk.receive(try raw(LinkWire.Card(id: task, revision: 1, state: .completed, result: "1000")))
        let third = Wire()
        _ = await desk.attach(third.send)
        #expect(third.of(LinkWire.ActivityToken.self).isEmpty)
    }

    // MARK: - The push

    /// What Apple sees: the phase, the time, and the end's dismissal 15 minutes on. Nothing of
    /// the task, since the payload is made from the phase alone.
    @Test func theActivitysPushCarriesThePhaseAlone() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let update = try #require(ActivityPush.payload(TaskActivityState(phase: .working), now: now))
        #expect(String(decoding: update, as: UTF8.self)
            == #"{"aps":{"content-state":{"phase":"working"},"event":"update","timestamp":1800000000}}"#)
        let end = try #require(ActivityPush.payload(TaskActivityState(phase: .done), now: now))
        #expect(String(decoding: end, as: UTF8.self)
            == #"{"aps":{"content-state":{"phase":"done"},"dismissal-date":1800000900,"event":"end","timestamp":1800000000}}"#)
    }

    /// A split task's push carries its part beside its phase; a shop task's content is as it
    /// was, and a state from before decodes with none (milestone 7, A5).
    @Test func aSplitTasksPushCarriesItsPart() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let update = try #require(ActivityPush.payload(TaskActivityState(phase: .working, split: .buying), now: now))
        #expect(String(decoding: update, as: UTF8.self)
            == #"{"aps":{"content-state":{"phase":"working","split":"buying"},"event":"update","timestamp":1800000000}}"#)
        #expect(try JSONDecoder().decode(TaskActivityState.self, from: Data(#"{"phase":"working","split":"researching"}"#.utf8))
            == TaskActivityState(phase: .working, split: .researching))
        #expect(try JSONDecoder().decode(TaskActivityState.self, from: Data(#"{"phase":"working"}"#.utf8)) == TaskActivityState(phase: .working))
    }

    /// When the person is needed, the update carries the alert in the push's fixed words, by
    /// loc-key, with sound; no other phase alerts. Still nothing of the task.
    @Test func theNeedsYouPhasesCarryThePushsAlert() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let faceID = try #require(ActivityPush.payload(TaskActivityState(phase: .faceID), now: now))
        #expect(String(decoding: faceID, as: UTF8.self)
            == #"{"aps":{"alert":{"body":{"loc-key":"Open Threshold to check it and send with Face ID."},"sound":"default","title":{"loc-key":"Ready for your approval"}},"content-state":{"phase":"face-id"},"event":"update","timestamp":1800000000}}"#)
        let question = try #require(ActivityPush.payload(TaskActivityState(phase: .question), now: now))
        #expect(String(decoding: question, as: UTF8.self)
            == #"{"aps":{"alert":{"body":{"loc-key":"Open Threshold to answer. The task waits up to 5 minutes."},"sound":"default","title":{"loc-key":"Threshold has a question"}},"content-state":{"phase":"question"},"event":"update","timestamp":1800000000}}"#)
        for phase in TaskPhase.allCases {
            let payload = try #require(ActivityPush.payload(TaskActivityState(phase: phase), now: now))
            let aps = try #require((try JSONSerialization.jsonObject(with: payload) as? [String: Any])?["aps"] as? [String: Any])
            #expect((aps["alert"] != nil) == phase.needsYou, "\(phase)")
        }
    }

    /// The system decodes the content state into the activity's type: each phase's does.
    @Test(arguments: TaskPhase.allCases)
    func eachPhasesContentStateDecodesAsTheActivitysState(phase: TaskPhase) throws {
        let payload = try #require(ActivityPush.payload(TaskActivityState(phase: phase)))
        let aps = try #require((try JSONSerialization.jsonObject(with: payload) as? [String: Any])?["aps"] as? [String: Any])
        let content = try JSONSerialization.data(withJSONObject: try #require(aps["content-state"]))
        #expect(try JSONDecoder().decode(TaskActivityState.self, from: content) == TaskActivityState(phase: phase))
        #expect(aps["event"] as? String == (phase.isFinal ? "end" : "update"))
        #expect((aps["dismissal-date"] != nil) == phase.isFinal)
    }

    /// An alert goes to the app's topic at once, with its collapse id; an activity's update to
    /// the activity topic, at once only when urgent, with none.
    @Test func eachKindOfPushGoesToItsTopicWithItsTypeAndPriority() async throws {
        let client = APNsClient(key: P256.Signing.PrivateKey(), keyID: "ABC123DEFG", teamID: "TEAM123456", topic: "moon.Threshold")
        let expires = Date(timeIntervalSince1970: 1_800_000_300)
        let alert = try await client.request(Data("{}".utf8), to: Data([0xab, 0x01]), as: .alert, collapse: "one", expires: expires)
        #expect(alert.url?.absoluteString == "https://api.sandbox.push.apple.com/3/device/ab01")
        #expect(alert.value(forHTTPHeaderField: "apns-topic") == "moon.Threshold")
        #expect(alert.value(forHTTPHeaderField: "apns-push-type") == "alert")
        #expect(alert.value(forHTTPHeaderField: "apns-priority") == "10")
        #expect(alert.value(forHTTPHeaderField: "apns-collapse-id") == "one")
        #expect(alert.value(forHTTPHeaderField: "apns-expiration") == "1800000300")
        for (urgent, priority) in [(true, "10"), (false, "5")] {
            let update = try await client.request(Data("{}".utf8), to: Data([0xcd]), as: .liveActivity(urgent: urgent), collapse: nil, expires: expires)
            #expect(update.url?.absoluteString == "https://api.sandbox.push.apple.com/3/device/cd")
            #expect(update.value(forHTTPHeaderField: "apns-topic") == "moon.Threshold.push-type.liveactivity")
            #expect(update.value(forHTTPHeaderField: "apns-push-type") == "liveactivity")
            #expect(update.value(forHTTPHeaderField: "apns-priority") == priority)
            #expect(update.value(forHTTPHeaderField: "apns-collapse-id") == nil)
        }
    }
}
