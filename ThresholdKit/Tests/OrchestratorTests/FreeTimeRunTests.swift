import Bench
import Facts
import Foundation
import Grants
import Household
import Link
import Local
import MockKit
@testable import Orchestrator
import Outlined
import Testing

/// "At a time I'm free" in whole outlined runs in the fake room (milestone 9; the person, 2026-12-24):
/// a barber's whose times are three weeks long, a week to a page, and a planted calendar. The iPhone
/// is asked midway, for the site's own times; nothing is asked before the site is open, and nothing
/// about the calendar but the one time is anywhere the Mac keeps.
@Suite("At a time I'm free, in a run (milestone 9)", .serialized)
@MainActor
struct FreeTimeRunTests {
    static let ask = "Book me in for a haircut at Halwin & Sons when I'm free"

    static func scenario(_ ask: String = ask) throws -> Scenario {
        var scenario = try RunWeeksTests.scenario(from: 10, to: 30)
        scenario.ask.ask = ask
        scenario.ask.expects = try #require(scenario.ask.expects).filter { $0.label != "When" }
        return scenario
    }

    static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    static func busy(_ from: Date, _ to: Date) -> DateInterval { DateInterval(start: from, end: to) }

    /// A run with a phone whose calendar is `busy`, and what the phone was asked.
    static func run(_ scenario: Scenario? = nil, busy: [DateInterval], older: Bool = false, facts: FactsLayer? = nil, _ answer: (@Sendable (Grant) throws -> GrantOutcome)? = nil) async throws
        -> (ran: ScenarioRoomTests.Ran, asked: [SiteTimes], phone: ScriptedGrants) {
        let now = at(9, 12)
        let phone = ScriptedGrants(checksSiteTimes: !older, answer: answer ?? { ScriptedCalendar.free($0, busy: busy, now: now) })
        let ran = try await ScenarioRoomTests.run(try scenario ?? Self.scenario(), facts: facts, with: { $0.grants = phone })
        return (ran, phone.asked.compactMap { if case .firstFree(let times) = $0.operation { times } else { nil } }, phone)
    }

    static func text(_ ran: ScenarioRoomTests.Ran) throws -> String {
        ran.report + String(decoding: try JSONEncoder().encode(ran.record.footprint), as: UTF8.self) + (ran.record.brief ?? "") + ran.record.decided.joined() + ran.record.carried.joined()
    }

    @Test("The first of the site's times that meets nothing on the calendar is booked: asked once, midway, for as long as the site says a cut takes")
    func booked() async throws {
        let (ran, asked, _) = try await Self.run(busy: [Self.busy(Self.at(9, 0), Self.at(11, 13))])
        #expect(ran.score.success && ran.unexpected.isEmpty && ran.record.commitmentMatched == true, "\(ran.score.why ?? "") \(ran.unexpected)\n\(ran.report)")
        let times = try #require(asked.first)
        #expect(asked.count == 1 && times.site == "Fleetwick Barbers" && times.minutes == 30 && times.saysLength)
        #expect(ran.report.contains("PASS the time is the one the person's calendar gave, whole"))
        #expect(ran.record.footprint?.grants == [Footprint.GrantAsked(operation: "first", outcome: "free")])
        #expect(ran.report.contains("code: first free") && !ran.report.contains("by person"), "\(ran.report)")
        #expect(ran.questions.isEmpty, "nothing is asked before the site is open")
        // Nothing beyond the answer in the brief, the report, the card or what was decided.
        #expect(ran.record.brief?.contains("[calendar]") != true)
        let kept = try Self.text(ran)
        for start in times.starts { #expect(!kept.contains("\(Int(start.timeIntervalSinceReferenceDate))")) }
    }

    @Test("None free on the first week's page or the second: asked again on each, within three questions, and the third week's first free one is booked")
    func thirdWeek() async throws {
        let (ran, asked, _) = try await Self.run(busy: [Self.busy(Self.at(9, 0), Self.at(25, 0))])
        #expect(ran.score.success && ran.unexpected.isEmpty, "\(ran.score.why ?? "") \(ran.unexpected)\n\(ran.report)")
        #expect(asked.count == 3 && ran.record.footprint?.grants?.map(\.outcome) == ["not-found", "not-found", "free"], "\(asked.count)")
        #expect(Set(asked.flatMap(\.starts)).count == asked.map(\.starts.count).reduce(0, +), "no time is asked about twice")
        #expect(ran.report.contains("PASS the time is the one the person's calendar gave, whole"))
    }

    @Test("None free on any page: the run doesn't end there; the person picks from the last page's times, and it's booked")
    func noneAtAll() async throws {
        let (ran, asked, _) = try await Self.run(busy: [Self.busy(Self.at(9, 0), Self.at(31, 23))])
        #expect(asked.count == 3 && ran.record.stop != .nothingFits, "\(String(describing: ran.record.stop))\n\(ran.report)")
        #expect(ran.report.contains(#/dateAndTime \(\d+ elements, by person/#) && ran.score.success, "\(ran.score.why ?? "")\n\(ran.report)")
        #expect(!ran.report.contains("the person's calendar gave"), "nothing says it was free")
    }

    @Test("Don't Allow, or an iPhone that couldn't look: asked once, and the person picks from the first page")
    func declined() async throws {
        for outcome in [GrantOutcome.declined, .unavailable(.noCalendars)] {
            let (ran, asked, _) = try await Self.run(busy: []) { _ in outcome }
            #expect(asked.count == 1 && ran.score.success && RunWeeksTests.passed(ran.report) == nil, "\(outcome) \(ran.score.why ?? "")\n\(ran.report)")
            #expect(ran.report.contains(#/dateAndTime \(\d+ elements, by person/#) && !ran.report.contains("the person's calendar gave"))
        }
    }

    @Test("An older iPhone, which can't check a site's times, is asked nothing; nothing about the calendar is on the card, and the person picks")
    func olderPhone() async throws {
        let (ran, asked, phone) = try await Self.run(busy: [], older: true)
        #expect(asked.isEmpty && phone.asked.isEmpty && ran.record.footprint?.grants == nil, "\(phone.asked)")
        #expect(ran.report.contains(#/dateAndTime \(\d+ elements, by person/#) && ran.score.success, "\(ran.score.why ?? "")\n\(ran.report)")
        #expect(!ran.report.contains("the person's calendar gave") && ran.report.contains("the calendar wasn't asked"))
        // The control: the same phone once it can, whose card says what its calendar gave.
        let able = try await Self.run(busy: [])
        #expect(able.asked.count == 1)
        func card(_ ran: ScenarioRoomTests.Ran) throws -> String { String(decoding: try JSONEncoder().encode(ran.record.footprint), as: UTF8.self) }
        #expect(try !card(ran).contains("calendar") && card(able.ran).contains("calendar"))
    }

    @Test("Sites whose appointments take 45 minutes and an hour, on three calendars: empty, one with half an hour before the next event at the site's first time, and full",
          arguments: [("corriemoss-physio-a1", 45), ("fixit-home-a1", 60)])
    func longerAppointments(_ id: String, _ minutes: Int) async throws {
        var scenario = ScenarioRoomTests.scenario(id)
        scenario.ask.ask += " At a time I'm free."
        let booked = "PASS the time is the one the person's calendar gave, whole"
        let empty = try await Self.run(scenario, busy: [])
        let times = try #require(empty.asked.first), first = try #require(times.starts.first)
        #expect(empty.asked.count == 1 && times.minutes == minutes && empty.ran.report.contains(booked) && empty.ran.score.success, "\(empty.ran.score.why ?? "")\n\(empty.ran.report)")
        // Half an hour is free at the first time: enough for the old check of thirty minutes, not for this.
        let next = Self.busy(first.addingTimeInterval(1800), first.addingTimeInterval(5400))
        let gap = try await Self.run(scenario, busy: [next])
        #expect(CalendarBroker.firstFree(of: times, busy: [next], from: Self.at(9, 12))?.start != first)
        #expect(gap.asked == [times] && gap.ran.report.contains(booked) && gap.ran.score.success, "\(gap.ran.score.why ?? "")\n\(gap.ran.report)")
        let full = try await Self.run(scenario, busy: [Self.busy(Self.at(1, 0), Self.at(31, 23))])
        #expect(full.ran.record.stop != .nothingFits && full.ran.report.contains(#/dateAndTime \(\d+ elements, by person/#) && full.ran.score.success,
                "\(full.ran.score.why ?? "")\n\(full.ran.report)")
    }

    @Test("The development set's one ask for a free time, at the clinic it's of: its appointments' own length, and the first the calendar has free is on the last page")
    func theDevelopmentAsk() async throws {
        let scenario = try #require(try ScenarioFolder.load(ScenarioRoomTests.eval.appending(path: "outlined")).flatMap(\.scenarios).first { $0.id == "ferrowyn-clinic-a2" })
        let busy = [Self.busy(Self.at(9, 0), Self.at(11, 13))]
        let (ran, asked, _) = try await Self.run(scenario, busy: busy)
        let times = try #require(asked.first)
        #expect(asked.count == 1 && times.site == "Ferrowyn Clinic" && times.saysLength, "\(times.minutes)")
        // The fake room types no note of the person's, so the run ends at the clinic's own form.
        #expect(ran.report.contains("the signal: Reason: New concern or symptom") && ran.report.contains("When: 2026-12-11 13:00–13:30"), "\(ran.report)")
        #expect(ran.record.footprint?.grants == [Footprint.GrantAsked(operation: "first", outcome: "free")])
    }

    @Test("No answer in five minutes ends the run, and says no answer came and how far it got")
    func noAnswer() async throws {
        let (ran, asked, _) = try await Self.run(busy: []) { _ in throw ContextError.expired }
        #expect(asked.count == 1 && ran.record.stop == .noAnswer && ran.record.commitmentMatched != true, "\(String(describing: ran.record.stop))\n\(ran.report)")
        // The card adds how far it got: the site's pages were read, and it was sent nothing.
        #expect(ran.record.footprint?.releases.isEmpty == true && ran.record.footprint?.reached == .pages)
    }

    @Test("A run with a rule: what the person asked of their time was answered by their iPhone, so the page's time isn't read against their words, and the rest of what they decided is")
    func theRule() async throws {
        let written = DecidedTask(action: "book a haircut", facts: [WrittenFact(label: "Service", relation: .equal, type: .text, value: "haircut"),
                                                                    WrittenFact(label: "Where", relation: .equal, type: .text, value: "Halwin & Sons"),
                                                                    WrittenFact(label: "When", relation: .equal, type: .text, value: "when I'm free")])
        let facts = FactsLayer(decided: ScriptedDecidedWriter(fixtures: [Self.ask: written]), needs: ScriptedFactNeeds(), pairer: RunFreeTimeTests.NeverSame())
        let (ran, asked, _) = try await Self.run(busy: [Self.busy(Self.at(9, 0), Self.at(11, 13))], facts: facts)
        #expect(ran.record.decided.contains { $0.hasPrefix("When") } && asked.count == 1, "\(ran.record.decided)\n\(ran.report)")
        #expect(ran.score.success && ran.record.commitmentMatched == true && ran.record.stop == nil, "\(ran.score.why ?? "")\n\(ran.report)")
        #expect(ran.report.contains("PASS the time is the one the person's calendar gave, whole"))
    }

    @Test("An ask that names no free time asks the calendar nothing, whatever the phone offers")
    func notAsked() async throws {
        let ask = "Get me in at my barber's next week, a haircut."
        try #require(GrantNeedRule.detect(ask) == nil)
        let (ran, asked, phone) = try await Self.run(Self.scenario(ask), busy: [])
        #expect(asked.isEmpty && phone.asked.isEmpty && ran.record.footprint?.grants == nil && ran.score.success, "\(ran.score.why ?? "")\n\(ran.report)")
    }
}
