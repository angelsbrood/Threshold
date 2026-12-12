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
