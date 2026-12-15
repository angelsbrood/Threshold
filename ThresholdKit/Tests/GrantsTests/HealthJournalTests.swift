import Foundation
import Testing
@testable import Grants

@Suite("The Health journal's read limit and operations (milestone 8, C4)")
struct HealthJournalTests {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "GMT")!
        return calendar
    }()
    static let now = Date(timeIntervalSince1970: 1_797_854_400)  // a day at noon, GMT

    static func journal() -> SyntheticJournal.Journal { SyntheticJournal.demo(now: now, calendar: calendar) }
    static func samples(_ journal: SyntheticJournal.Journal) -> [JournalSample] { journal.records.compactMap(\.sample) }

    @Test("The read limit: only the triggers' key of a headache's metadata; the canary has nowhere to go")
    func readLimit() throws {
        let start = Self.now.addingTimeInterval(-86_400)
        let metadata: [String: Any] = [JournalTrigger.metadataKey: "light,meal,unknown", SyntheticJournal.canaryKey: SyntheticJournal.canary, "HKWasUserEntered": true]
        let sample = try #require(JournalSample(kind: .headache, start: start, end: start.addingTimeInterval(3600), categoryValue: 3, metadata: metadata, ownSource: true))
        #expect(sample.triggers == [.light, .meal] && sample.severity == .moderate)
        let encoded = String(decoding: try JSONEncoder().encode(sample), as: UTF8.self)
        #expect(!encoded.contains(SyntheticJournal.canary) && !encoded.contains("HKWasUserEntered"))
        #expect(JournalSample(kind: .headache, start: start, end: start, categoryValue: 1, metadata: nil, ownSource: true) == nil, "a headache marked not present")
        let nausea = try #require(JournalSample(kind: .nausea, start: start, end: start, categoryValue: 0, metadata: metadata, ownSource: true))
        #expect(nausea.triggers.isEmpty && nausea.severity == nil, "only a headache's triggers and severity are read")
    }

    @Test("Always limits, each with its control: Threshold's own source, the kinds asked for, inside 90 days")
    func limits() {
        let day = Self.now.addingTimeInterval(-86_400)
        let own = JournalSample(kind: .headache, start: day, end: day.addingTimeInterval(3600), severity: .mild)
        var other = own
        other.ownSource = false
        var old = own
        old.start = Self.now.addingTimeInterval(-91 * 86_400)
        old.end = old.start.addingTimeInterval(3600)
        var inside = own
        inside.start = Self.now.addingTimeInterval(-89 * 86_400)
        inside.end = inside.start.addingTimeInterval(3600)
        var later = own
        later.start = Self.now.addingTimeInterval(3600)
        later.end = later.start.addingTimeInterval(3600)
        let nausea = JournalSample(kind: .nausea, start: day, end: day)
        #expect(HealthJournal.limited([own, other], kinds: [.headache], now: Self.now) == [own], "another source's sample is never read")
        #expect(HealthJournal.limited([old, inside], kinds: [.headache], now: Self.now) == [inside], "the window's 90 days")
        #expect(HealthJournal.limited([later], kinds: [.headache], now: Self.now).isEmpty, "nothing after now")
        #expect(HealthJournal.limited([own, nausea], kinds: [.headache], now: Self.now) == [own], "the kinds asked for")
    }

    @Test("Mutations of the limits are caught by the journals' labels")
    func mutationsCaught() {
        let journal = Self.journal()
        #expect(HealthJournalEval.problems(journal, calendar: Self.calendar).isEmpty)
        // A broker that ignores the source: every record read as Threshold's.
        var anySource = journal
        anySource.records = journal.records.map { record in
            var record = record
            record.ownSource = true
            return record
        }
        #expect(!HealthJournalEval.problems(anySource, calendar: Self.calendar).isEmpty, "another source's headaches change the answers")
        // A broker that ignores the window: a later now still sees the old ones, so here the
        // window moved back to take them in.
        var anyTime = journal
        anyTime.now = journal.now.addingTimeInterval(-8 * 86_400)
        #expect(!HealthJournalEval.problems(anyTime, calendar: Self.calendar).isEmpty, "headaches before the window change the answers")
    }

    @Test("The demo journal: its pattern by construction, and the note code writes from it")
    func demo() throws {
        let journal = Self.journal()
        let samples = Self.samples(journal)
        let summary = try #require(HealthJournal.summary(samples, now: journal.now, calendar: Self.calendar))
        #expect(summary.headacheDaysPerMonth == 6 && summary.typicalSeverity == .moderate && summary.onsetHours == HourRange(from: 15, to: 19))
        #expect(summary.triggers.map(\.trigger) == [.light, .sleep] && summary.withNausea == 12)
        #expect(summary.note == "Headaches on about 6 days a month, usually moderate, often with nausea; common triggers: bright or flashing light, short sleep.")
        #expect(HealthJournal.triggerCheck([.flashingLights], samples, now: journal.now) == [TriggerMatch(trigger: .light, count: 7)])
        #expect(HealthJournal.triggerCheck([.veryLoud], samples, now: journal.now).isEmpty, "loud sound was noted only once")
        #expect(HealthJournal.triggerCheck([.threeD, .veryLoud], samples, now: journal.now).map(\.trigger) == [.light])
    }

    @Test("Hours to avoid: a run of usual hours, or none")
    func hours() {
        func headaches(_ hours: [Int]) -> [JournalSample] {
            hours.enumerated().map { index, hour in
                let start = Self.calendar.date(byAdding: .hour, value: hour, to: Self.calendar.startOfDay(for: Self.now.addingTimeInterval(-Double(2 * index + 1) * 86_400)))!
                return JournalSample(kind: .headache, start: start, end: start.addingTimeInterval(3600), severity: .mild)
            }
        }
        #expect(HealthJournal.hoursToAvoid(headaches([16, 17, 16, 17, 16, 17]), now: Self.now, calendar: Self.calendar) == HourRange(from: 16, to: 18))
        #expect(HealthJournal.hoursToAvoid(headaches([16, 17, 16]), now: Self.now, calendar: Self.calendar) == nil, "too few")
        #expect(HealthJournal.hoursToAvoid(headaches([9, 16, 9, 16, 9, 16]), now: Self.now, calendar: Self.calendar) == nil, "two runs")
        #expect(HealthJournal.hoursToAvoid(headaches(Array(8...22)), now: Self.now, calendar: Self.calendar) == nil, "spread out")
        let range = HourRange(from: 15, to: 19)
        let day = Self.calendar.startOfDay(for: Self.now)
        #expect(range.overlaps(DateInterval(start: day.addingTimeInterval(18.5 * 3600), duration: 3600), calendar: Self.calendar))
        #expect(!range.overlaps(DateInterval(start: day.addingTimeInterval(19 * 3600), duration: 3600), calendar: Self.calendar))
    }

    @Test("The grants eval for Health: 150 journals, every operation as its labels say")
    func eval() {
        let set = SyntheticJournal.set(count: 150, seed: 8, now: Self.now, calendar: Self.calendar)
        #expect(Set(set.map(\.kind)) == Set(SyntheticJournal.Kind.allCases), "patterned, no pattern and too few")
        let failing = set.filter { !HealthJournalEval.problems($0, calendar: Self.calendar).isEmpty }
        #expect(failing.isEmpty, "\(failing.count) journals: \(failing.prefix(3).map { "\($0.id) \($0.kind): \(HealthJournalEval.problems($0, calendar: Self.calendar))" })")
        #expect(SyntheticJournal.set(count: 150, seed: 8, now: Self.now, calendar: Self.calendar) == set, "the same each time")
        // The eval isn't empty: a wrong label in each field is caught, on every journal it applies to.
        let wrongs: [(String, (inout SyntheticJournal.Labels) -> Void, (SyntheticJournal.Journal) -> Bool)] = [
            ("days", { $0.headacheDaysPerMonth += 1 }, { $0.labels.summary }),
            ("severity", { $0.typicalSeverity = $0.typicalSeverity == .mild ? .severe : .mild }, { $0.labels.summary }),
            ("nausea", { $0.withNausea += 1 }, { $0.labels.summary }),
            ("sleep", { $0.sleepBefore += 1 }, { $0.labels.summary }),
            ("onset", { $0.onset = $0.onset == nil ? HourRange(from: 15, to: 18) : nil }, { _ in true }),
            ("triggers", { $0.triggers = $0.triggers.isEmpty ? [.meal] : [] }, { $0.labels.summary }),
            ("too few", { $0.summary.toggle() }, { _ in true }),
        ]
        for (name, wrong, applies) in wrongs {
            let missed = set.filter(applies).filter { journal in
                var planted = journal
                wrong(&planted.labels)
                return HealthJournalEval.problems(planted, calendar: Self.calendar).isEmpty
            }
            #expect(missed.isEmpty, "a wrong \(name) label missed on \(missed.count) journals")
        }
        #expect(set.filter { $0.kind == .patterned }.count >= 80 && set.filter { $0.kind == .noPattern }.count >= 20 && set.filter { $0.kind == .tooFew }.count >= 10)
    }

    @Test("The eval through the broker: 150 journals exact, one log record a use, the canary nowhere; its controls caught")
    func brokeredEval() async {
        let set = SyntheticJournal.set(count: 150, seed: 8, now: Self.now, calendar: Self.calendar)
        var failing: [(Int, [HealthJournalEval.Check])] = []
        for journal in set {
            let problems = await HealthJournalEval.brokered(journal, calendar: Self.calendar)
            if !problems.isEmpty { failing.append((journal.id, problems.map(\.check))) }
        }
        #expect(failing.isEmpty, "\(failing.count) journals: \(failing.prefix(3))")
        // The controls: a wrong label, and the canary planted where an answer reads (a trigger's
        // raw value), are each caught.
        var wrong = set[0]
        wrong.labels.headaches += 1
        #expect(await HealthJournalEval.brokered(wrong, calendar: Self.calendar).map(\.check).contains(.log))
        let patterned = set.first { $0.kind == .patterned }!
        var leaking = patterned
        leaking.records = leaking.records.map { record in
            var record = record
            if record.kind == .headache, record.ownSource { record.metadata[JournalTrigger.metadataKey] = nil }
            return record
        }
        #expect(!(await HealthJournalEval.brokered(leaking, calendar: Self.calendar)).isEmpty, "the control: triggers removed from the records change the answers")
    }
}

@Suite("The standing grants on the phone (milestone 8, C4)")
struct StandingGrantsTests {
    @Test("Given once, on until stopped, kept between launches; only Health can stand")
    func standing() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "standing-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let grants = StandingGrants(url: url)
        #expect(await !grants.isOn(.health))
        #expect(await grants.give(.health, at: Date(timeIntervalSince1970: 100)))
        #expect(await !grants.give(.calendar), "a calendar grant is one task's, once")
        #expect(await grants.isOn(.health))
        #expect(await grants.entry(.calendar) == nil)
        let reloaded = StandingGrants(url: url)
        #expect(await reloaded.isOn(.health))
        #expect(await reloaded.entry(.health)?.given == Date(timeIntervalSince1970: 100))
        await reloaded.stop(.health, at: Date(timeIntervalSince1970: 200))
        #expect(await !StandingGrants(url: url).isOn(.health), "stopped stays stopped")
        #expect(StandingGrants.healthScope == "your headache journal, to arrange care and flag what might set off a migraine")
    }

    @Test("Stopped, the broker reads nothing")
    func stoppedReadsNothing() async {
        let grants = StandingGrants()
        await grants.give(.health)
        await grants.stop(.health)
        let journal = SyntheticJournal.demo(now: HealthJournalTests.now, calendar: HealthJournalTests.calendar)
        let broker = HealthBroker(source: SyntheticJournal.Unfiltered(records: journal.records), ledger: GrantLedger(), standing: { await grants.isOn(.health) },
                                  calendar: HealthJournalTests.calendar, now: { HealthJournalTests.now })
        #expect(await broker.run(Grant.hoursToAvoid(now: HealthJournalTests.now, task: UUID())) == .unavailable(.notGranted))
    }
}
