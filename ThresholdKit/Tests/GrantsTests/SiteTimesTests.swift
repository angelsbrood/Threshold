import Foundation
@testable import Grants
import Testing

/// "At a time I'm free" on the iPhone (milestone 9; the person, 2026-12-24): which of a site's times
/// the person is free for first, on planted calendars, and nothing beyond that in the answer or in
/// what's kept.
struct SiteTimesTests {
    /// The person's own zone, and the site's: the same instants either way.
    static func zoned(_ name: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: name)!
        return calendar
    }

    static let london = zoned("Europe/London")

    /// A Monday, 14 December 2026, by `calendar`'s clock.
    static func at(_ day: Int, _ hour: Int, _ minute: Int = 0, in calendar: Calendar = london) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 14 + day, hour: hour, minute: minute))!
    }

    static func event(_ from: Date, _ to: Date) -> DateInterval { DateInterval(start: from, end: to) }

    /// Monday to Wednesday, at 9:00, 9:30, 10:00 and 14:00.
    static let offered = (0..<3).flatMap { day in [at(day, 9), at(day, 9, 30), at(day, 10), at(day, 14)] }

    static func times(_ minutes: Int = 30, _ starts: [Date] = offered) -> SiteTimes {
        SiteTimes(site: "Ferrowyn Clinic", starts: starts, minutes: minutes)
    }

    /// One planted calendar: what's on it, how long the site's times are, and which is the first free.
    struct Planted: Sendable, CustomTestStringConvertible {
        var name: String
        var busy: [DateInterval]
        var minutes = 30
        var starts = SiteTimesTests.offered
        var first: Date?
        var testDescription: String { name }
    }

    static let planted: [Planted] = [
        Planted(name: "nothing on: the first", busy: [], first: at(0, 9)),
        Planted(name: "the first clashes", busy: [event(at(0, 9), at(0, 9, 30))], first: at(0, 9, 30)),
        Planted(name: "a clash that begins a minute before the time ends", busy: [event(at(0, 9, 29), at(0, 9, 35))], first: at(0, 10)),
        Planted(name: "an event that ends as the time begins isn't one", busy: [event(at(0, 8), at(0, 9))], first: at(0, 9)),
        Planted(name: "nor one that begins as it ends", busy: [event(at(0, 9, 30), at(0, 10, 30))], first: at(0, 9)),
        Planted(name: "a short event in the middle of a time", busy: [event(at(0, 9, 10), at(0, 9, 15))], first: at(0, 9, 30)),
        Planted(name: "an hour's appointment runs into the next event", busy: [event(at(0, 9, 30), at(0, 11))], minutes: 60, first: at(0, 14)),
        Planted(name: "the same calendar, half an hour's fits before it", busy: [event(at(0, 9, 30), at(0, 11))], minutes: 30, first: at(0, 9)),
        Planted(name: "ninety minutes run past two events an hour apart", busy: [event(at(0, 10), at(0, 10, 15)), event(at(0, 15), at(0, 16))], minutes: 90, first: at(1, 9)),
        Planted(name: "an all-day event, midnight to midnight", busy: [event(at(0, 0), at(1, 0))], first: at(1, 9)),
        Planted(name: "a trip over three days", busy: [event(at(-1, 0), at(2, 12))], first: at(2, 14)),
        Planted(name: "all of them clash, one by one", busy: offered.map { event($0, $0.addingTimeInterval(600)) }, first: nil),
        Planted(name: "all of them clash with one event", busy: [event(at(0, 0), at(3, 0))], first: nil),
        Planted(name: "a reminder with no length, on the hour", busy: [event(at(0, 9), at(0, 9))], first: at(0, 9, 30)),
        Planted(name: "one of the site's times in New York, by the person's London clock",
                busy: [event(at(0, 14), at(0, 15))], starts: [at(0, 9, in: zoned("America/New_York")), at(0, 11, in: zoned("America/New_York"))], first: at(0, 16)),
        Planted(name: "and in Tokyo, where Tuesday morning is the person's Tuesday night",
                busy: [event(at(1, 0), at(1, 1))], starts: [at(1, 9, in: zoned("Asia/Tokyo")), at(1, 11, in: zoned("Asia/Tokyo"))], first: at(1, 2)),
    ]

    @Test("Planted calendars: the first time that meets no event, whole, or none", arguments: planted)
    func theFirstFree(_ planted: Planted) async throws {
        let times = Self.times(planted.minutes, planted.starts)
        let first = CalendarBroker.firstFree(of: times, busy: planted.busy, from: Self.at(-5, 0))
        #expect(first?.start == planted.first)
        #expect(first.map { $0.duration == Double(planted.minutes * 60) } ?? true)

        // The same through the broker, whose answer the Mac takes, with the events' titles a canary.
        let rig = Self.rig(planted.busy)
        let grant = Grant.firstFree(of: times, task: UUID(), id: UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!)
        let outcome = await rig.broker.run(grant)
        #expect(outcome == planted.first.map { .free([times.slot(at: $0)]) } ?? .notFound)
        #expect(grant.admits(outcome) && rig.judge.shown.isEmpty)
        // The frame's body says that time and no other, no title and no event's hours.
        let answer = String(decoding: try JSONEncoder().encode(GrantAnswer(grant: grant.id, outcome: outcome)), as: UTF8.self)
        #expect(!answer.contains(Self.canary))
        let numbers = Set(answer.matches(of: /[0-9]{9}/).map { String($0.output) })
        #expect(numbers == Set(planted.first.map { [$0, $0.addingTimeInterval(Double(planted.minutes * 60))].map { "\(Int($0.timeIntervalSinceReferenceDate))" } } ?? []))
        // The phone's own log counts the site's times and never lists them: beside the answer they'd say
        // when the person was busy. Its window is the first's start and the last's end, as the sheet says.
        let record = try #require(await rig.ledger.record(for: grant.id))
        #expect(record.counts.times == planted.starts.count && record.counts.returned == (planted.first == nil ? 0 : 1) && record.counts.titlesRead == 0)
        let kept = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        #expect(!kept.contains(Self.canary) && kept.contains(#""starts":[]"#))
        for start in planted.starts.dropFirst().dropLast() where start != planted.first && start != planted.first?.addingTimeInterval(Double(planted.minutes * 60)) {
            #expect(!kept.contains("\(Int(start.timeIntervalSinceReferenceDate))"))
        }
    }

    /// The control: read as the old question was, by a gap somewhere in the day and not the whole of the
    /// site's time, ten of the calendars above would have come out wrong. By starts alone, these do.
    @Test("The planted calendars tell a check of the start alone from one of the whole time")
    func theCalendarsTell() {
        let wrong = Self.planted.filter { planted in
            let first = planted.starts.first { start in !planted.busy.contains { $0.start <= start && start < $0.end } }
            return first != planted.first
        }
        #expect(wrong.map(\.name).count >= 4, "\(wrong.map(\.name))")
    }

    @Test("A time that has begun isn't one, and an event marked free doesn't count")
    func pastAndFree() async {
        #expect(CalendarBroker.firstFree(of: Self.times(), busy: [], from: Self.at(0, 9, 10))?.start == Self.at(0, 9, 30))
        #expect(CalendarBroker.firstFree(of: Self.times(), busy: [], from: Self.at(5, 0)) == nil)
        let source = ScriptedEventSource(calendars: [Self.home], events: ["home": [Slot(id: "e", title: "Bank holiday", interval: Self.event(Self.at(0, 0), Self.at(1, 0)), busy: false)]])
        let broker = CalendarBroker(source: source, judge: ScriptedJudge(), ledger: GrantLedger(), choices: { CalendarChoices(overrides: ["home": true]) }, now: { Self.at(-5, 0) })
        #expect(await broker.run(Grant.firstFree(of: Self.times(), task: UUID())) == .free([Self.times().slot(at: Self.at(0, 9))]))
    }

    @Test("At most three a task, whatever came of them: a fourth is answered with nothing read, and another task has its own")
    func threeATask() async {
        let rig = Self.rig([Self.event(Self.at(0, 0), Self.at(3, 0))]), task = UUID()
        let grants = (0..<4).map { _ in Grant.firstFree(of: Self.times(), task: task) }
        #expect(await rig.broker.run(grants[0]) == .notFound)
        #expect(await rig.broker.decline(grants[1]) == .declined, "a Don't Allow counts")
        #expect(await rig.broker.refusal(of: grants[2]) == nil)
        #expect(await rig.broker.run(grants[2]) == .notFound)
        let read = rig.source.asked.count
        #expect(await rig.broker.refusal(of: grants[3]) == .outOfLimits)
        #expect(await rig.broker.run(grants[3]) == .unavailable(.outOfLimits))
        #expect(rig.source.asked.count == read, "nothing more was read")
        // An event's date is another question, and so is another task's.
        #expect(await rig.broker.refusal(of: Grant.findEvent(about: "the dinner", in: Self.event(Self.at(0, 0), Self.at(3, 0)), task: task)) == nil)
        #expect(await rig.broker.refusal(of: Grant.firstFree(of: Self.times(), task: UUID())) == nil)
    }

    @Test("One out of its limits, or the old question, is refused before any sheet and reads nothing")
    func overAsking() async {
        let rig = Self.rig([])
        let every = (0..<201).map { Self.at(0, 9).addingTimeInterval(Double($0) * 1800) }
        let old = Grant(task: UUID(), operation: .freeTime(minutes: 60), window: Self.event(Self.at(0, 0), Self.at(7, 0)), reads: [.time], givesBack: .freeTimes)
        for grant in [Grant.firstFree(of: Self.times(30, every), task: UUID()), Grant.firstFree(of: Self.times(1441), task: UUID()),
                      Grant.firstFree(of: Self.times(30, Self.offered.reversed()), task: UUID()), old] {
            #expect(await rig.broker.refusal(of: grant) == .outOfLimits)
            #expect(await rig.broker.run(grant) == .unavailable(.outOfLimits))
        }
        #expect(rig.source.asked.isEmpty)
        #expect(await rig.broker.refusal(of: Grant.firstFree(of: Self.times(30, Array(every.prefix(200))), task: UUID())) == nil, "the control: 200 are asked about")
    }

    // MARK: - The rig

    static let canary = "Oncology with Dr. Wren"
    static let home = SourceCalendar(id: "home", title: canary, kind: .own)

    struct Rig {
        let source: ScriptedEventSource
        let judge: ScriptedJudge
        let ledger: GrantLedger
        let broker: CalendarBroker
    }

    static func rig(_ busy: [DateInterval]) -> Rig {
        let source = ScriptedEventSource(calendars: [home], events: ["home": busy.enumerated().map { Slot(id: "e\($0)", title: canary, interval: $1) }])
        let judge = ScriptedJudge(), ledger = GrantLedger()
        return Rig(source: source, judge: judge, ledger: ledger,
                   broker: CalendarBroker(source: source, judge: judge, ledger: ledger, choices: { CalendarChoices(overrides: ["home": true]) }, now: { at(-5, 0) }))
    }
}
