import Foundation
import Synchronization
import Testing
@testable import Grants

@Suite("The standing Health grant: its grants, its broker, its limits (milestone 8, C4)")
struct HealthBrokerTests {
    static let calendar = HealthJournalTests.calendar
    static let now = HealthJournalTests.now
    static let task = UUID()

    /// A journal source that returns every record it holds, whatever it's asked (so the broker's
    /// own limits are what's tested), and remembers what it was asked for.
    final class FakeSource: JournalSource, Sendable {
        let records: [SyntheticJournal.Record]
        let asked = Mutex<[Set<JournalSample.Kind>]>([])
        let prompted = Mutex(false)
        let needsPrompt: Bool

        init(_ records: [SyntheticJournal.Record], needsPrompt: Bool = false) {
            self.records = records
            self.needsPrompt = needsPrompt
        }

        func needsAuthorization() async -> Bool { needsPrompt && !prompted.withLock { $0 } }
        func requestAuthorization() async throws { prompted.withLock { $0 = true } }
        func samples(_ kinds: Set<JournalSample.Kind>, in window: DateInterval) async throws -> [JournalSample] {
            asked.withLock { $0.append(kinds) }
            return records.compactMap(\.sample)
        }
    }

    static func broker(_ source: FakeSource, standing: Bool = true, ledger: GrantLedger = GrantLedger()) -> HealthBroker {
        HealthBroker(source: source, ledger: ledger, standing: { standing }, calendar: calendar, now: { now })
    }

    static var demo: [SyntheticJournal.Record] { SyntheticJournal.demo(now: now, calendar: calendar).records }

    @Test("Its grants keep the Always limits: the source, the 90 days, what's read and given back, standing")
    func grants() {
        let hours = Grant.hoursToAvoid(now: Self.now, task: Self.task)
        #expect(hours.breach == nil && hours.source == .health && hours.reads == [.headacheTime] && hours.lasts == .standing)
        #expect(Grant.summary(now: Self.now, task: Self.task).breach == nil && Grant.triggerCheck([.flashingLights], now: Self.now, task: Self.task).breach == nil)
        var wrong = hours
        wrong.source = .calendar
        #expect(wrong.breach == "its operation isn't its source's")
        wrong = hours
        wrong.window = DateInterval(start: Self.now.addingTimeInterval(-91 * 86_400), end: Self.now)
        #expect(wrong.breach == "its window is longer than the journal's 90 days")
        wrong = hours
        wrong.reads = [.headacheTime, .headacheTriggers]
        #expect(wrong.breach == "it reads more or other than its operation needs")
        wrong = hours
        wrong.lasts = .thisTask
        #expect(wrong.breach == "it isn't the standing grant's")
        var calendarGrant = Grant.firstFree(of: SiteTimes(site: "Ferrowyn Clinic", starts: [Self.now], minutes: 30), task: Self.task)
        calendarGrant.lasts = .standing
        #expect(calendarGrant.breach == "it outlasts its task", "a calendar grant never stands")
        #expect(Grant.triggerCheck(Array(repeating: .veryLoud, count: 37), now: Self.now, task: Self.task).breach != nil)
        #expect(!GrantOperation.summary.askedByMac && !GrantOperation.triggerCheck(advisories: []).askedByMac && GrantOperation.hoursToAvoid.askedByMac)
    }

    @Test("Each answer's shape: hours in a day, no wider than six; marks no more than the advisories")
    func shapes() throws {
        let hours = Grant.hoursToAvoid(now: Self.now, task: Self.task)
        #expect(hours.admits(.hours(HourRange(from: 15, to: 19))))
        #expect(!hours.admits(.hours(HourRange(from: 8, to: 20))) && !hours.admits(.hours(HourRange(from: 20, to: 25))) && !hours.admits(.free([])))
        let check = Grant.triggerCheck([.flashingLights, .threeD], now: Self.now, task: Self.task)
        #expect(check.admits(.marked(2)) && !check.admits(.marked(3)) && !check.admits(.hours(HourRange(from: 1, to: 2))))
        let none = Grant.triggerCheck([], now: Self.now, task: Self.task)
        #expect(none.admits(.marked(1)) && !none.admits(.marked(2)), "a showing with no advisory: the judged check's one mark at most")
        for outcome in [GrantOutcome.hours(HourRange(from: 15, to: 19)), .summarized, .marked(2), .unavailable(.notGranted)] {
            let body = try JSONEncoder().encode(GrantAnswer(grant: UUID(), outcome: outcome))
            #expect(try JSONDecoder().decode(GrantAnswer.self, from: body).outcome == outcome)
            #expect(try GrantAnswerShape.read(body).outside.isEmpty, "\(outcome): every string a key, an id or a fixed value")
        }
        for operation in [GrantOperation.hoursToAvoid, .summary, .triggerCheck(advisories: [.veryLoud, .threeD])] {
            let grant = Grant(task: Self.task, source: .health, operation: operation, window: hours.window, reads: Grant.reads(for: operation),
                              givesBack: Grant.givesBack(for: operation), lasts: .standing)
            #expect(try JSONDecoder().decode(Grant.self, from: JSONEncoder().encode(grant)) == grant)
        }
    }

    @Test("Hours to avoid: the demo journal's 3 pm to 7 pm, headaches alone read, Threshold's own in 90 days, logged by counts")
    func hoursToAvoid() async throws {
        let source = FakeSource(Self.demo)
        let ledger = GrantLedger()
        let grant = Grant.hoursToAvoid(now: Self.now, task: Self.task)
        let outcome = await Self.broker(source, ledger: ledger).run(grant)
        #expect(outcome == .hours(HourRange(from: 15, to: 19)))
        #expect(source.asked.withLock { $0 } == [[.headache]], "it asks for headaches alone")
        let record = try #require(await ledger.record(for: grant.id))
        #expect(record.counts.headaches == 19 && record.counts.nausea == nil && record.counts.nights == nil, "another source's three and the window's older two are never read")
        #expect(record.outcome == .hours && record.counts.returned == 1)
        let encoded = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        #expect(!encoded.contains("\"from\":15") && !encoded.contains(SyntheticJournal.canary), "the log keeps the answer's kind, not its hours")
        #expect(await Self.broker(source, ledger: ledger).run(grant) == .unavailable(.spent), "each use answers once")
    }

    @Test("The fields limit: an operation gets only what its grant reads; the summary, everything it reads")
    func fieldsLimit() {
        let samples = Self.demo.compactMap(\.sample).filter { $0.kind == .headache }
        #expect(samples.contains { $0.severity != nil } && samples.contains { !$0.triggers.isEmpty }, "the control: the journal holds both")
        let hours = HealthBroker.only(Grant.reads(for: .hoursToAvoid), of: samples)
        #expect(hours.allSatisfy { $0.severity == nil && $0.triggers.isEmpty } && hours.map(\.start) == samples.map(\.start))
        let check = HealthBroker.only(Grant.reads(for: .triggerCheck(advisories: [])), of: samples)
        #expect(check.allSatisfy { $0.severity == nil } && check.map(\.triggers) == samples.map(\.triggers))
        #expect(HealthBroker.only(Grant.reads(for: .summary), of: samples) == samples)
        #expect(HealthBroker.kinds(Grant.reads(for: .hoursToAvoid)) == [.headache] && HealthBroker.kinds(Grant.reads(for: .summary)) == [.headache, .nausea, .sleep])
    }

    @Test("The source limit, with its control: another source's samples are never read")
    func sourceLimit() async {
        let theirs = Self.demo.map { record -> SyntheticJournal.Record in
            var record = record
            record.ownSource = false
            return record
        }
        #expect(await Self.broker(FakeSource(theirs)).run(Grant.hoursToAvoid(now: Self.now, task: Self.task)) == .notFound, "nothing of another source's")
        let all = Self.demo.map { record -> SyntheticJournal.Record in
            var record = record
            record.ownSource = true
            return record
        }
        #expect(await Self.broker(FakeSource(all)).run(Grant.hoursToAvoid(now: Self.now, task: Self.task)) != .hours(HourRange(from: 15, to: 19)),
                "the control: read as Threshold's, another source's headaches change the answer")
    }

    @Test("Off, or asked for what runs on the phone alone: nothing is read")
    func refusals() async {
        let source = FakeSource(Self.demo)
        let off = Self.broker(source, standing: false)
        let hours = Grant.hoursToAvoid(now: Self.now, task: Self.task)
        #expect(await off.refusal(of: hours) == .notGranted)
        #expect(await off.run(hours) == .unavailable(.notGranted))
        let on = Self.broker(source)
        #expect(await on.run(Grant.summary(now: Self.now, task: Self.task)) == .unavailable(.outOfLimits), "the Mac can't ask for the summary")
        #expect(await on.run(Grant.triggerCheck([.veryLoud], now: Self.now, task: Self.task)) == .unavailable(.outOfLimits), "nor for a trigger check")
        let calendarGrant = Grant.firstFree(of: SiteTimes(site: "Ferrowyn Clinic", starts: [Self.now], minutes: 30), task: Self.task)
        #expect(await on.refusal(of: calendarGrant) == .outOfLimits)
        #expect(await on.run(calendarGrant) == .unavailable(.outOfLimits))
        #expect(source.asked.withLock { $0 }.isEmpty, "none of them read the journal")
    }

    @Test("On the phone alone: the summary for the release, and the trigger check, each logged")
    func phoneAlone() async throws {
        let source = FakeSource(Self.demo, needsPrompt: true)
        let ledger = GrantLedger()
        let broker = Self.broker(source, ledger: ledger)
        let (outcome, summary) = await broker.summary(task: Self.task)
        #expect(source.prompted.withLock { $0 }, "iOS's prompt first")
        #expect(outcome == .summarized && summary?.note == "Headaches on about 6 days a month, usually moderate, often with nausea; common triggers: bright or flashing light, short sleep.")
        #expect(source.asked.withLock { $0 }.last == [.headache, .nausea, .sleep])
        let checked = await broker.triggerCheck([.flashingLights, .veryLoud, .threeD], task: Self.task)
        #expect(checked.outcome == .marked(2) && checked.matches == [TriggerMatch(trigger: .light, count: 7)])
        let records = await ledger.records(for: Self.task)
        #expect(records.map(\.outcome) == [.summarized, .marked])
        #expect(records[0].counts.headaches == 19 && records[0].counts.nausea == 12 && records[0].counts.nights == 89)
        #expect(records[1].counts.nausea == nil && records[1].counts.nights == nil, "the trigger check reads headaches alone")
        #expect(records[1].counts.matched == 2 && records[1].counts.returned == 0, "its marks in the phone's log; nothing given back")
    }

    @Test("The judged check (decision 10): only for a showing with no advisory, only for the journal's showing triggers, one title read, logged")
    func judged() async throws {
        let ledger = GrantLedger()
        let broker = HealthBroker(source: FakeSource(Self.demo), ledger: ledger, standing: { true }, judge: ScriptedShowingJudge(), calendar: Self.calendar, now: { Self.now })
        let strobe = ShowingFacts(title: "Strobe Nights", format: "IMAX Laser", genre: "music documentary")
        let flagged = await broker.triggerCheck([], showing: strobe, task: Self.task)
        #expect(flagged.outcome == .marked(1) && flagged.marks == [ShowingMark(basis: .might, trigger: .light, count: 7)])
        let plain = await broker.triggerCheck([], showing: ShowingFacts(title: "Letters to Juniper", format: "Standard 2D", genre: "drama"), task: Self.task)
        #expect(plain.outcome == .marked(0) && plain.marks.isEmpty, "the control: a plain showing isn't marked")
        let typed = await broker.triggerCheck([.flashingLights], showing: strobe, task: Self.task)
        #expect(typed.marks == [ShowingMark(basis: .journal, trigger: .light, count: 7)], "with an advisory, the journal's mark alone: the judge isn't asked")
        let loud = await broker.triggerCheck([], showing: ShowingFacts(title: "Thunder Drums Live", format: "Dolby Atmos", genre: "concert film"), task: Self.task)
        #expect(loud.marks.isEmpty, "the demo journal notes no loud sound, so nothing loud is marked")
        let records = await ledger.records(for: Self.task)
        #expect(records.map(\.counts.titlesRead) == [1, 1, 0, 1], "one title read each time the judge read one")
        #expect(records.map(\.counts.matched) == [1, 0, 1, 0])
        let unjudged = HealthBroker(source: FakeSource(Self.demo), ledger: GrantLedger(), standing: { true }, calendar: Self.calendar, now: { Self.now })
        #expect(await unjudged.triggerCheck([], showing: strobe, task: Self.task).marks.isEmpty, "no judge, no Might")
        let off = HealthBroker(source: FakeSource(Self.demo), ledger: GrantLedger(), standing: { true }, judge: ScriptedShowingJudge(available: .unavailable("off")),
                               calendar: Self.calendar, now: { Self.now })
        #expect(await off.triggerCheck([], showing: strobe, task: Self.task).marks.isEmpty, "Apple Intelligence off, no Might")
    }

    @Test("The judged check's set: labelled by construction; the scripted judge marks no plain showing")
    func showingSet() async throws {
        let set = ShowingEval.development()
        #expect(set.count == 105 && Set(set.map(\.id)).count == 105)
        #expect(set.filter { $0.label == .neither }.count == 45 && set.filter { $0.label == .light }.count == 30 && set.filter { $0.label == .sound }.count == 30)
        #expect(ShowingEval.verdict(.neither, nil) == .right && ShowingEval.verdict(.neither, .light) == .falseMark
                && ShowingEval.verdict(.light, .sound) == .falseMark && ShowingEval.verdict(.sound, nil) == .missed && ShowingEval.verdict(.light, .light) == .right)
        let judge = ScriptedShowingJudge()
        var plainMarked = 0
        for item in set where item.label == .neither {
            if try await judge.might(item.showing, triggers: [.light, .sound]) != nil { plainMarked += 1 }
        }
        #expect(plainMarked == 0)
    }
}
