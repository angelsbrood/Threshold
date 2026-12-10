import Foundation
@testable import Grants
import Testing

/// The broker (milestone 6 grants, item 3), on a scripted calendar. Each Always limit is tested
/// with a positive control, and each test fails on the mutation its comment names.
struct CalendarBrokerTests {
    // MARK: - A synthetic household's calendar

    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// A midnight, UTC: the window's first day.
    static let day0 = Date(timeIntervalSinceReferenceDate: 799_977_600)
    static let window = DateInterval(start: day0, duration: 14 * 86_400)

    static func at(_ day: Double, _ hour: Double, for hours: Double = 1) -> DateInterval {
        DateInterval(start: day0.addingTimeInterval(day * 86_400 + hour * 3600), duration: hours * 3600)
    }

    static let home = SourceCalendar(id: "home", title: "Home", kind: .own)
    static let work = SourceCalendar(id: "work", title: "Work", kind: .own)
    static let birthdays = SourceCalendar(id: "birthdays", title: "Birthdays", kind: .birthdays)
    static let holidays = SourceCalendar(id: "holidays", title: "Holidays", kind: .subscribed)

    static let dinner = Slot(id: "e1", title: "Dinner with Wren", interval: at(3, 19, for: 3))
    static let before = Slot(id: "e0", title: "Dinner with Wren (last month's)", interval: at(-20, 19, for: 3))
    static let after = Slot(id: "e9", title: "Dinner with Wren again", interval: at(15, 19, for: 3))
    static let standup = Slot(id: "e2", title: "Standup", interval: at(1, 9, for: 0.5))
    static let review = Slot(id: "e3", title: "Design review", interval: at(1, 10, for: 2))
    /// It starts the day before the window and runs into it: not one to find, but busy.
    static let conference = Slot(id: "e4", title: "Conference", interval: at(-1, 9, for: 30))
    static let birthday = Slot(id: "b1", title: "Wren's birthday", interval: DateInterval(start: day0.addingTimeInterval(3 * 86_400), duration: 86_400), busy: false)
    static let holiday = Slot(id: "h1", title: "Bank holiday", interval: DateInterval(start: day0.addingTimeInterval(5 * 86_400), duration: 86_400), busy: false)

    static func source(access: CalendarAccess = .full, afterRequest: CalendarAccess = .full) -> ScriptedEventSource {
        ScriptedEventSource(
            calendars: [home, work, birthdays, holidays],
            events: [
                "home": [before, dinner, after],
                "work": [conference, standup, review],
                "birthdays": [birthday],
                "holidays": [holiday],
            ],
            access: access, afterRequest: afterRequest)
    }

    struct Rig {
        let source: ScriptedEventSource
        let judge: ScriptedJudge
        let ledger: GrantLedger
        let broker: CalendarBroker
    }

    /// Home and Work switched on, as a person who has chosen them: every calendar starts off.
    static let chosen = CalendarChoices(overrides: ["home": true, "work": true])

    static func rig(_ source: ScriptedEventSource = source(), judge: ScriptedJudge = ScriptedJudge(), choices: CalendarChoices = chosen,
                    now: Date = day0) -> Rig {
        let ledger = GrantLedger()
        let broker = CalendarBroker(source: source, judge: judge, ledger: ledger, choices: { choices }, calendar: utc, now: { now })
        return Rig(source: source, judge: judge, ledger: ledger, broker: broker)
    }

    static func find(_ about: String = "dinner Wren", task: UUID = UUID(), id: UUID = UUID()) -> Grant {
        Grant.findEvent(about: about, in: window, task: task, id: id)
    }

    // MARK: - What crosses, by type

    /// Mutation caught: a `notes`, `location` or `calendar` field added to `Slot`, or anything but
    /// a number, title and dates added to what the judge is shown.
    @Test("An event crosses as an id, a title, its dates and whether it's busy; the judge sees a number, a title and dates")
    func whatCrossesIsPinned() {
        #expect(Mirror(reflecting: Self.dinner).children.map(\.label) == ["id", "title", "interval", "busy"])
        #expect(Mirror(reflecting: JudgeCandidate(number: 1, title: "", interval: Self.window)).children.map(\.label) == ["number", "title", "interval"])
    }

    // MARK: - The structural filter

    /// Mutation caught: the window filter dropped, or widened to events that only overlap it.
    @Test("An event outside the window is never handed to the judge")
    func outsideTheWindowIsNeverJudged() async {
        let rig = Self.rig()
        let outcome = await rig.broker.run(Self.find())
        #expect(outcome == .found(Self.dinner.interval), "the control: the one in the window is found")
        let shown = rig.judge.shown.flatMap { $0 }.map(\.title)
        #expect(shown == ["Standup", "Design review", "Dinner with Wren"], "\(shown)")
        #expect(!shown.contains(Self.before.title) && !shown.contains(Self.after.title) && !shown.contains(Self.conference.title))
        #expect(rig.source.handedOut == 6, "the source handed out all six of Home and Work's")
    }

    /// Mutation caught: the broker asking the source for every calendar, not the person's choices.
    @Test("A calendar the person hasn't switched on, Birthdays here, is never read")
    func anExcludedCalendarIsNeverRead() async {
        let rig = Self.rig()
        _ = await rig.broker.run(Self.find("Wren's birthday"))
        #expect(rig.source.asked == [["home", "work"]])
        #expect(!rig.judge.shown.flatMap { $0 }.contains { $0.title == Self.birthday.title })

        // The control: switched on, it's read, and the same words find it.
        let allowing = Self.rig(choices: CalendarChoices(overrides: ["home": true, "birthdays": true]))
        let outcome = await allowing.broker.run(Self.find("Wren's birthday"))
        #expect(allowing.source.asked == [["home", "birthdays"]])
        #expect(outcome == .found(Self.birthday.interval))
    }

    /// Mutation caught: a kind's default back (own calendars on), or `set` keeping an off.
    @Test("Every calendar is off until the person switches it on, and a saved off stays off")
    func calendarsStartOff() {
        var choices = CalendarChoices()
        #expect(choices.allowed(of: [Self.home, Self.work, Self.birthdays, Self.holidays]).isEmpty)
        choices.set(Self.work, on: true)
        #expect(choices.allowed(of: [Self.home, Self.work, Self.birthdays, Self.holidays]) == ["work"])
        choices.set(Self.work, on: false)
        #expect(choices == CalendarChoices(), "off is no entry, as at first")
        // Choices saved when own calendars started on: their offs and ons read the same.
        #expect(CalendarChoices(overrides: ["home": false, "holidays": true]).allowed(of: [Self.home, Self.work, Self.holidays]) == ["holidays"])
    }

    // MARK: - The answer

    /// Mutation caught: a text field added to the outcome (pinned in `GrantTests` too), or a title
    /// put in it.
    @Test("The answer holds the outcome's dates and kind, and none of the calendar's words")
    func theAnswerHasNoText() async throws {
        let rig = Self.rig()
        let grant = Self.find()
        let answer = GrantAnswer(grant: grant.id, outcome: await rig.broker.run(grant))
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(answer)) as? [String: Any]
        let outcome = try #require(json?["outcome"] as? [String: Any])
        #expect(Set(outcome.keys) == ["kind", "dates"])
        #expect(Self.leaks(try JSONEncoder().encode(answer)).isEmpty)
        // The control: the check finds a title put in.
        #expect(Self.leaks(Data(#"{"outcome":{"kind":"found","title":"Dinner with Wren"}}"#.utf8)) == ["Dinner with Wren"])
    }

    /// The titles in the household's calendar that appear in `data`.
    static func leaks(_ data: Data) -> [String] {
        let text = String(decoding: data, as: UTF8.self)
        return [before, dinner, after, standup, review, conference, birthday, holiday].map(\.title).filter { text.contains($0) }
    }

    @Test("A judge's pick out of range finds nothing")
    func outOfRange() async {
        final class Wild: AboutJudge, @unchecked Sendable {
            func availability() async -> JudgeAvailability { .available }
            func pick(about: String, among candidates: [JudgeCandidate]) async throws -> Int? { candidates.count + 1 }
        }
        let ledger = GrantLedger()
        let broker = CalendarBroker(source: Self.source(), judge: Wild(), ledger: ledger, choices: { Self.chosen }, calendar: Self.utc, now: { Self.day0 })
        let grant = Self.find()
        #expect(await broker.run(grant) == .notFound)
        #expect(await ledger.record(for: grant.id)?.counts.matched == 0)
    }

    // MARK: - Lasts: this task

    /// Mutation caught: the ledger check dropped, or the run marked only after its first wait.
    @Test("A grant runs once: a second use, for its task or another, is refused as spent")
    func aSecondUseIsSpent() async {
        let rig = Self.rig()
        let task = UUID()
        let grant = Self.find(task: task)
        #expect(await rig.broker.run(grant) == .found(Self.dinner.interval))
        #expect(await rig.broker.run(grant) == .unavailable(.spent))
        var elsewhere = grant
        elsewhere.task = UUID()
        #expect(await rig.broker.refusal(of: elsewhere) == .spent)
        #expect(await rig.broker.run(elsewhere) == .unavailable(.spent))
        #expect(await rig.broker.decline(elsewhere) == .unavailable(.spent))
        #expect(rig.source.asked.count == 1, "read once")
        let records = await rig.ledger.all
        #expect(records.count == 1 && records.first?.grant.task == task && records.first?.outcome == .found, "its first record stands")

        // The control: a grant of its own, for the other task, runs.
        #expect(await rig.broker.run(Self.find(task: elsewhere.task)) == .found(Self.dinner.interval))

    }

    /// Mutation caught: no check of the grants running, so a second use while the first waits on
    /// iOS's prompt runs too.
    @Test("A second use while the first waits on iOS's prompt is spent")
    func aSecondUseWhileTheFirstWaits() async throws {
        let gate = Gate()
        let source = GatedSource(Self.source(access: .notDetermined), gate: gate)
        let broker = CalendarBroker(source: source, judge: ScriptedJudge(), ledger: GrantLedger(), choices: { Self.chosen }, calendar: Self.utc, now: { Self.day0 })
        let grant = Self.find()
        let first = Task { await broker.run(grant) }
        // The first is at iOS's prompt.
        for _ in 0..<200 where source.requests == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(source.requests == 1)
        let second = Task { await broker.run(grant) }
        // Opens the prompt in any case, so a second run held at it can't hang the test.
        Task { try? await Task.sleep(for: .milliseconds(300)); await gate.open() }
        #expect(await second.value == .unavailable(.spent))
        await gate.open()
        #expect(await first.value == .found(Self.dinner.interval))
        #expect(source.requests == 1, "iOS was asked once")
    }

    // MARK: - The log

    /// Mutation caught: counting the events before the window's filter, or the judge's titles
    /// as the events'.
    @Test("The log's counts are what was read: events in the window, calendars, titles judged, matched, returned")
    func theCountsAreWhatWasRead() async throws {
        let rig = Self.rig()
        let grant = Self.find()
        _ = await rig.broker.run(grant)
        let counts = try #require(await rig.ledger.record(for: grant.id)).counts
        let judged = rig.judge.shown.flatMap { $0 }.count
        #expect(counts == GrantRecord.Counts(events: 3, calendars: 2, titlesRead: judged, matched: 1, returned: 1))
        #expect(rig.source.handedOut - 3 == counts.events, "the source's six, less the three that don't start in the window")

        // Free time reads no titles: the judge is never called.
        let free = Self.rig()
        let freeGrant = Grant.freeTime(atLeast: 60, in: Self.window, task: UUID())
        _ = await free.broker.run(freeGrant)
        let freeCounts = try #require(await free.ledger.record(for: freeGrant.id)).counts
        #expect(free.judge.shown.isEmpty)
        #expect(freeCounts == GrantRecord.Counts(events: 4, calendars: 2, titlesRead: 0, matched: 0, returned: 3), "the conference is busy into the window")
    }

    @Test("Don't Allow is logged with nothing read")
    func declineReadsNothing() async {
        let rig = Self.rig()
        let grant = Self.find()
        #expect(await rig.broker.decline(grant) == .declined)
        #expect(await rig.ledger.record(for: grant.id)?.counts == GrantRecord.Counts.none)
        #expect(rig.source.asked.isEmpty)
        #expect(await rig.broker.run(grant) == .unavailable(.spent), "declined is an answer")
    }

    // MARK: - When it can't run

    @Test("iOS's prompt comes on the first Allow Once; a no reads nothing")
    func iOSIsAskedJustInTime() async {
        let steps = Steps()
        let asking = Self.rig(Self.source(access: .notDetermined))
        #expect(await asking.broker.run(Self.find(), progress: { steps.add($0) }) == .found(Self.dinner.interval))
        #expect(asking.source.requests == 1)
        #expect(steps.all == [.askingIOS, .looking])
        _ = await asking.broker.run(Self.find())
        #expect(asking.source.requests == 1, "asked once")

        for access in [CalendarAccess.denied, .restricted, .writeOnly] {
            let refused = Self.rig(Self.source(access: access))
            #expect(await refused.broker.run(Self.find()) == .unavailable(.notPermitted))
            #expect(refused.source.asked.isEmpty && refused.source.requests == 0)
        }
        let saidNo = Self.rig(Self.source(access: .notDetermined, afterRequest: .denied))
        #expect(await saidNo.broker.run(Self.find()) == .unavailable(.notPermitted))
        #expect(saidNo.source.asked.isEmpty)
    }

    @Test("With no model, a find reads nothing and says so; free time needs none")
    func noModelNoFinding() async {
        let rig = Self.rig(judge: ScriptedJudge(available: .unavailable("Apple Intelligence is off")))
        let grant = Self.find()
        #expect(await rig.broker.run(grant) == .unavailable(.noModel))
        #expect(rig.source.asked.isEmpty)
        #expect(await rig.ledger.record(for: grant.id)?.unavailable == .noModel)
        #expect(await rig.broker.run(Grant.freeTime(atLeast: 30, in: Self.window, task: UUID())).kind == .free)
    }

    @Test("No calendar allowed, a grant out of its limits, or a source that fails: each reads nothing more")
    func otherReasons() async {
        // Nothing chosen yet, as every calendar starts; and every one switched off.
        for choices in [CalendarChoices(), CalendarChoices(overrides: ["home": false, "work": false])] {
            let none = Self.rig(choices: choices)
            #expect(await none.broker.run(Self.find()) == .unavailable(.noCalendars))
            #expect(none.source.asked.isEmpty)
        }

        let rig = Self.rig()
        var wide = Self.find()
        wide.window = DateInterval(start: Self.day0, duration: 40 * 86_400)
        #expect(await rig.broker.refusal(of: wide) == .outOfLimits)
        #expect(await rig.broker.run(wide) == .unavailable(.outOfLimits))
        #expect(rig.source.asked.isEmpty)

        final class Failing: EventSource, @unchecked Sendable {
            func access() async -> CalendarAccess { .full }
            func requestAccess() async -> CalendarAccess { .full }
            func calendars() async -> [SourceCalendar] { [CalendarBrokerTests.home] }
            func slots(in calendars: Set<String>, overlapping window: DateInterval) async throws -> [Slot] { throw CocoaError(.fileReadUnknown) }
        }
        let broker = CalendarBroker(source: Failing(), judge: ScriptedJudge(), ledger: GrantLedger(), choices: { Self.chosen }, calendar: Self.utc)
        #expect(await broker.run(Self.find()) == .unavailable(.unreadable))
    }

    @Test("Nothing in the window is the event: not found")
    func notFound() async {
        let rig = Self.rig()
        #expect(await rig.broker.run(Self.find("lunch with Ash")) == .notFound)
    }

    // MARK: - Free time

    @Test("Free time is the gaps between busy events, in waking hours, a quarter-hour aligned, three at most")
    func freeTimeIsArithmetic() async {
        let rig = Self.rig(now: Self.day0.addingTimeInterval(86_400 + 8 * 3600 + 7 * 60))
        let grant = Grant.freeTime(atLeast: 60, in: Self.window, task: UUID())
        // Day 1 from 8:07: 8:15 is free to 9:00 (too short), standup 9:00–9:30, then 9:30–10:00
        // (too short), review 10:00–12:00: the first hour is 12:00. Then day 2 and day 3 at 8:00,
        // before the dinner.
        #expect(await rig.broker.run(grant) == .free([Self.at(1, 12), Self.at(2, 8), Self.at(3, 8)]))
    }

    @Test("Free times: each the length asked for, inside the window and the day's waking hours")
    func freeTimesEdges() {
        let times = { (busy: [DateInterval], window: DateInterval, from: Date, minutes: Int) in
            CalendarBroker.freeTimes(busy: busy, in: window, from: from, minutes: minutes, waking: 8..<21, calendar: Self.utc)
        }
        // A day busy from 8 to 20: 20:00–21:00 is the one hour left.
        #expect(times([Self.at(0, 8, for: 12)], Self.at(0, 0, for: 24), Self.day0, 60) == [Self.at(0, 20)])
        // Not an hour left.
        #expect(times([Self.at(0, 8, for: 12.5)], Self.at(0, 0, for: 24), Self.day0, 60).isEmpty)
        // Overlapping busy events merge; three gaps in one day.
        #expect(times([Self.at(0, 9, for: 2), Self.at(0, 10, for: 2), Self.at(0, 13), Self.at(0, 15, for: 6)], Self.at(0, 0, for: 24), Self.day0, 60)
            == [Self.at(0, 8), Self.at(0, 12), Self.at(0, 14)])
        // The window's end cuts the day.
        #expect(times([], Self.at(0, 6, for: 2.5), Self.day0, 30) == [DateInterval(start: Self.at(0, 8).start, duration: 1800)])
        // From after the window: none.
        #expect(times([], Self.at(0, 8, for: 2), Self.day0.addingTimeInterval(86_400), 30).isEmpty)
        // Every one the grant admits.
        let grant = Grant.freeTime(atLeast: 45, in: Self.window, task: UUID())
        let many = times([Self.at(0, 9), Self.at(0, 11), Self.at(0, 13), Self.at(0, 15)], Self.window, Self.day0, 45)
        #expect(many.count == 3 && grant.admits(.free(many)))
    }

    // MARK: - The ledger

    @Test("The ledger keeps its records between launches, never replaces one, and keeps the latest 200")
    func theLedgerKeeps() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "grant-ledger-\(UUID().uuidString)/ledger.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let grant = Self.find()
        let ledger = GrantLedger(url: url)
        await ledger.record(GrantRecord(grant: grant, answered: Self.day0, outcome: .found(Self.dinner.interval), counts: .init(events: 3, calendars: 2, titlesRead: 3, matched: 1, returned: 1)))
        await ledger.record(GrantRecord(grant: grant, answered: Self.day0, outcome: .declined, counts: .none))
        let reopened = GrantLedger(url: url)
        #expect(await reopened.all.map(\.outcome) == [.found])
        #expect(await reopened.records(for: grant.task).count == 1)
        #expect(!String(decoding: try Data(contentsOf: url), as: UTF8.self).contains("Dinner with Wren"), "the about words are the ask's; no title")

        let capped = GrantLedger()
        for _ in 0..<(GrantLedger.kept + 5) {
            await capped.record(GrantRecord(grant: Self.find(), answered: Self.day0, outcome: .notFound, counts: .none))
        }
        #expect(await capped.all.count == GrantLedger.kept)
    }
}

/// iOS's prompt, held until the test opens it.
actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// A scripted calendar whose iOS prompt waits at a gate.
final class GatedSource: EventSource, @unchecked Sendable {
    let inner: ScriptedEventSource
    let gate: Gate
    private let lock = NSLock()
    private var _requests = 0

    init(_ inner: ScriptedEventSource, gate: Gate) {
        self.inner = inner
        self.gate = gate
    }

    var requests: Int { lock.withLock { _requests } }

    func access() async -> CalendarAccess { await inner.access() }
    func requestAccess() async -> CalendarAccess {
        lock.withLock { _requests += 1 }
        await gate.wait()
        return await inner.requestAccess()
    }
    func calendars() async -> [SourceCalendar] { await inner.calendars() }
    func slots(in calendars: Set<String>, overlapping window: DateInterval) async throws -> [Slot] {
        try await inner.slots(in: calendars, overlapping: window)
    }
}

/// Steps a run reported, in order.
final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [CalendarBroker.Step] = []
    func add(_ step: CalendarBroker.Step) { lock.withLock { steps.append(step) } }
    var all: [CalendarBroker.Step] { lock.withLock { steps } }
}
