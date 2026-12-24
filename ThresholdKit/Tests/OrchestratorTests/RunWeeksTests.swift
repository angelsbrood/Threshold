import Bench
import Facts
import Fields
import Foundation
import Grants
import MockKit
@testable import Orchestrator
import Testing

/// Milestone 9 (the room's shapes; the planner, 2026-12-23): whole outlined runs in the fake room, on a
/// site that shows its times a week at a time.
@Suite("A site's times a week at a time, in a run (milestone 9)", .serialized)
@MainActor
struct RunWeeksTests {
    /// The barber's of the development set, its times three weeks long and a week to a page, asked
    /// for a cut from `from` to `to` December 2026: the ask's day is the 9th, so the 24th is in the
    /// third week.
    static func scenario(from: Int, to: Int) throws -> Scenario {
        var scenario = ScenarioRoomTests.scenario("halwin-barbers-a1")
        for index in scenario.file.site.items.indices where scenario.file.site.items[index].hours != nil {
            scenario.file.site.items[index].hours?.span = 22
            scenario.file.site.items[index].hours?.byWeek = true
        }
        func day(_ day: Int) -> DecidedFact.Value { .held(.date(CalendarDay(year: 2026, month: 12, day: day)!)) }
        var expects = try #require(scenario.ask.expects).filter { $0.label != "When" }
        expects.append(KitExpected("When", .within, [day(from), day(to)]))
        scenario.ask.expects = expects
        return scenario
    }

    static func passed(_ report: String) -> Int? {
        report.firstMatch(of: /none of the times on (\d+) page/).flatMap { Int($0.output.1) }
    }

    @Test("The time asked for is in the third week: the run leaves two weeks' times alone, goes on, and books it; in the first week, it goes no further")
    func inTheThirdWeek() async throws {
        let third = try await ScenarioRoomTests.run(Self.scenario(from: 24, to: 30), outline: OutlineOptions())
        #expect(third.score.success && third.unexpected.isEmpty && third.record.commitmentMatched == true, "\(third.score.why ?? "") \(third.unexpected)")
        #expect(Self.passed(third.report) == 2, "\(third.report)")
        let first = try await ScenarioRoomTests.run(Self.scenario(from: 10, to: 16), outline: OutlineOptions())
        #expect(first.score.success && Self.passed(first.report) == nil, "\(first.score.why ?? "")")
    }

    @Test("The run ends before it comes to a time that fits: it says nothing it came to does, never that the agent failed; unless the judgment found a reason of its own")
    func noneYet() async throws {
        let ran = try await ScenarioRoomTests.run(Self.scenario(from: 24, to: 30), outline: OutlineOptions(), with: { $0.maxSteps = 3 })
        #expect(ran.record.stop == .nothingFits && ran.ending != .completed && ran.record.commitmentMatched != true, "\(String(describing: ran.record.stop))\n\(ran.report)")
        #expect((Self.passed(ran.report) ?? 0) > 0, "\(ran.report)")
        #expect(Judged.Reason.allCases.filter(\.gotNoFurther) == [.cantBeDoneHere, .notFinished])
    }

    @Test("The calendar's few free times rule out none of the site's: with none among them, the person picks from the first page's own times, and the run leaves none for another page")
    func noneFree() async throws {
        // As the calendar gives them: a few, each as long as was asked for, here on a day before the site's first.
        var scenario = try Self.scenario(from: 24, to: 30)
        scenario.ask.ask = "Book me in for a cut when I'm free"
        let ran = try await ScenarioRoomTests.run(scenario, outline: OutlineOptions(), with: {
            $0.grants = ScriptedGrants { grant in
                guard case .freeTime(let minutes) = grant.operation else { return .notFound }
                return .free([DateInterval(start: grant.window.start, duration: TimeInterval(minutes * 60))])
            }
        })
        #expect(ran.report.contains(#/dateAndTime \(\d+ elements, by person/#) && Self.passed(ran.report) == nil && ran.record.stop != .nothingFits, "\(String(describing: ran.record.stop))\n\(ran.report)")
    }
}
