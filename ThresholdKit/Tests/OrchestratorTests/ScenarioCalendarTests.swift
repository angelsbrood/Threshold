@testable import Bench
import CleanRoom
import Facts
import Foundation
import Grants
import Invariants
import Local
import MockKit
@testable import Orchestrator
import Providers
import Testing

/// The calendar in a scenario's run (milestone 9, B2; the planner, 2026-12-23): a pass has it off,
/// which has to be what a person who says "not now" gets, and the asks that need one run once more
/// with a scripted one that answers as their labels expect.
@MainActor
struct ScenarioCalendarTests {
    /// What a run did, for two to be compared: all but its times, its ids and the grant's own lines.
    struct Did: Equatable {
        var summary: ScenarioRoomTests.Summary
        var questions: [String]
        var brief: String?
        var end: String?
        var steps: Int
        var requests: Int
        var decided: [String]
        var carried: [String]
        var draw: [String]
        var report: [String]
    }

    static func did(_ ran: ScenarioRoomTests.Ran) -> Did {
        let record = ran.record
        let report = ran.report.split(separator: "\n").map(String.init).filter { !$0.contains("grant") }.map(folded)
        return Did(summary: ran.summary, questions: ran.questions, brief: record.brief, end: record.endState?.description, steps: record.steps, requests: record.claude.count,
                   decided: record.decided, carried: record.carried, draw: (record.draw ?? record.footprint?.draw).map { [$0.brief, $0.lastMile].map { ids in ids.map(\.uuidString).sorted().joined(separator: " ") } } ?? [],
                   report: report)
    }

    /// A report's line without what no two runs share: ids, the fake room's among them, then times and
    /// sizes in either unit, then every other number. A size is how much of Threshold's own folder
    /// changed meanwhile, so another run on this Mac turns "512 bytes" into "1 MB".
    nonisolated static func folded(_ line: String) -> String {
        line.replacing(/[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}|fake-[0-9a-f]+/, with: "ID")
            .replacing(/\d+([.,]\d+)? m?s\b/, with: "TIME").replacing(/\d+ (bytes|MB)\b/, with: "SIZE").replacing(/\d+([.,]\d+)?/, with: "N")
    }

    @Test("Two runs' lines are the same whatever another run on this Mac wrote meanwhile, and not where one of them found something")
    func foldsWhatNoTwoShare() {
        func line(_ found: String, _ size: Int, _ time: String) -> String {
            Self.folded("\(found) no released values in the run's folder (\(Checks.describe(bytes: size)) scanned) (\(time))")
        }
        #expect(line("PASS", 512, "6.18 s") == line("PASS", 1_234_567, "84 ms"))
        #expect(line("PASS", 512, "6.18 s") != line("FAIL", 512, "6.18 s"))
    }

    @Test("A run whose calendar question is answered not now is the run with no calendar: its brief, facts, steps, end, score and checks; one the calendar answers isn't",
          arguments: ["gatepost-a1", "halwin-barbers-a1"])
    func notNowIsNoCalendar(_ id: String) async throws {
        let scenario = ScenarioRoomTests.scenario(id), channel = ScriptedGrants { _ in .declined }
        let off = Self.did(try await ScenarioRoomTests.run(scenario))
        let ran = try await ScenarioRoomTests.run(scenario, with: { $0.grants = channel })
        #expect(channel.asked.count == 1 && ran.record.footprint?.grants?.map(\.outcome) == ["declined"], "asked, once, and told not now")
        #expect(Self.did(ran) == off)
        #expect(!off.report.isEmpty && off.brief != nil)
        // The control: a date the calendar gives reaches the brief, and the comparison sees it.
        let found = try await ScenarioRoomTests.run(scenario, with: { $0.grants = ScriptedCalendar.channel(expects: nil, now: $0.today!) })
        #expect(found.record.footprint?.grants?.map(\.outcome) == ["found"])
        #expect(Self.did(found) != off)
    }

    static let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()
    static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))!

    static func at(_ day: Int, _ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
    static func day(_ day: Int) -> DecidedFact.Value { .held(.date(CalendarDay(year: 2026, month: 12, day: day)!)) }

    /// What the scripted calendar answers `ask` with, expecting `facts`.
    static func answer(_ ask: String, _ facts: [KitExpected]?) async throws -> GrantOutcome {
        let channel = ScriptedCalendar.channel(expects: facts, now: now, calendar: calendar)
        return try await channel.ask(try #require(GrantNeedRule.detect(ask)?.grant(task: channel.task, from: now))).outcome
    }

    @Test("The scripted event is when the labels say: an exact day or a limit; none by that name for a range, which is the ask's own; with no day expected, the made-up dinner's")
    func event() async throws {
        let dinner = "Book a haircut before the dinner with Wren"
        #expect(try await Self.answer(dinner, [KitExpected("When", .atMost, [Self.day(12)])]) == .found(DateInterval(start: Self.at(12, 19), duration: 3600)))
        #expect(try await Self.answer(dinner, [KitExpected("When", .equal, [Self.day(11)])]) == .found(DateInterval(start: Self.at(11, 19), duration: 3600)))
        #expect(try await Self.answer(dinner, [KitExpected("When", .within, [Self.day(10), Self.day(12)])]) == .notFound)
        for none in [nil, [], [KitExpected("Guests", .equal, [.held(.count(30))])], [KitExpected("When", .noneOf, [Self.day(11)])]] {
            #expect(try await Self.answer(dinner, none) == .found(DateInterval(start: Self.at(12, 19), duration: 3600)))
        }
        // A time keeps the hour on the site's clock: 6 pm in Oslo is 5 pm in London, and reads as 6.
        #expect(try await Self.answer(dinner, [KitExpected("When", .equal, [.held(.time(Self.at(11, 17), zone: "Europe/Oslo"))])])
                == .found(DateInterval(start: Self.at(11, 18), duration: 3600)))
        // A day the grant's window doesn't reach is one the phone never reads.
        #expect(try await Self.answer(dinner, [KitExpected("When", .equal, [.held(.date(CalendarDay(year: 2027, month: 6, day: 1)!))])]) == .notFound)
    }

    @Test("Of a site's times, the first from the expected day or time on is free, everything before it busy; with none expected, the first to come is")
    func free() async throws {
        let starts = (9...16).flatMap { day in [9, 15].map { Self.at(day, $0) } }
        func first(_ facts: [KitExpected]?) async throws -> Date? {
            let channel = ScriptedCalendar.channel(expects: facts, now: Self.now, calendar: Self.calendar)
            let grant = Grant.firstFree(of: SiteTimes(site: "Halwin Barbers", starts: starts, minutes: 30), task: channel.task)
            let outcome = try await channel.ask(grant).outcome
            #expect(grant.admits(outcome))
            guard case .free(let times) = outcome else { return nil }
            return times.first?.start
        }
        #expect(try await first([KitExpected("When", .within, [Self.day(11), Self.day(14)])]) == Self.at(11, 9))
        #expect(try await first([KitExpected("When", .equal, [.held(.time(Self.at(11, 15), zone: "Europe/London"))])]) == Self.at(11, 15))
        #expect(try await first(nil) == Self.at(9, 15), "noon has passed nine")
        #expect(try await first([KitExpected("When", .atMost, [Self.day(9)])]) == Self.at(9, 15), "a day begun already is free from now")
        #expect(try await first([KitExpected("When", .within, [Self.day(20), Self.day(24)])]) == nil, "none of them")
    }

    @Test("A scenario's run has no calendar but where its site carries what the phone makes, or when a pass asks for the scripted one")
    func offByDefault() throws {
        let scenario = ScenarioRoomTests.scenario("gatepost-a1")
        var setup = try ScenarioRoomTests.setup(scenario).setup
        let out = FileManager.default.temporaryDirectory, room = RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere"))
        let seats = RunSeats(local: .scripted, arrangement: Arrangement(orchestration: Engine.localStandIns, execution: .scripted))
        #expect(try setup.options(out: out, room: room, seats: seats).grants == nil)
        setup.calendar = true
        #expect(try setup.options(out: out, room: room, seats: seats).grants != nil)
    }
}
