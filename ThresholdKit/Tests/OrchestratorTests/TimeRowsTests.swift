import Bench
import Fields
import Foundation
import Link
import MockKit
import Outlined
import Testing
@testable import Orchestrator

/// Milestone 9, C2 (the planner, 2026-12-18): times the local layer can't pick go to the person on
/// the phone, each row the facts the time puts in the site's record, typed as the record types
/// them, so the phone says the day and time in its own words; past twelve, the days first, then
/// the times of the day picked; on one day, runs of times first. The phone's stand-in picks the
/// first row the scenario's expectations hold, counted as its own, never the product's.
@MainActor
struct TimeRowsTests {
    static func site() throws -> (file: ScenarioFile, site: KitSite, folder: URL) {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = try ScenarioFile.read(Data(contentsOf: root.appending(path: "Eval/scenarios/brightlane-optics.json")))
        let folder = FileManager.default.temporaryDirectory.appending(path: "TimeRowsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let site = try KitInProcess.start(spec: file.site, log: folder.appending(path: "optics.jsonl"),
                                          options: KitSite.Options(today: file.calendar.today, timeZone: file.calendar.timeZone)).site
        return (file, site, folder)
    }

    /// Times on the site's calendar as its page states them, `(day offset, "HH:mm")` each.
    static func times(_ times: [(Int, String)], on site: KitSite) -> OutlineHandlers.Choice {
        let whens = times.map { site.calendar.stated(KitCalendar.Time(dayOffset: $0.0, time: $0.1)) }
        return OutlineHandlers.Choice(kind: .dateAndTime, options: times.map(\.1), whens: whens, heading: "")
    }

    /// Half-hour times on `day` from 09:00.
    static func halfHours(_ count: Int, day: Int) -> [(Int, String)] {
        (0..<count).map { (day, String(format: "%02d:%02d", 9 + $0 / 2, $0 % 2 * 30)) }
    }

    /// The scenario's expectation that the time starts at the `at`th option's start, give or take a minute.
    static func at(_ at: Int, of choice: OutlineHandlers.Choice, on site: KitSite, label: String) -> KitExpected {
        let start = site.calendar.start(site.calendar.time(stated: choice.whens[at]!)!)
        return KitExpected(label, .within, [.held(.window(from: start.addingTimeInterval(-60), to: start.addingTimeInterval(60), zone: site.calendar.timeZone.identifier))])
    }

    @Test("A choice of times the site's calendar types is rows of the facts each time puts in the record; anything else isn't")
    func rowsFromRecords() throws {
        let (file, site, folder) = try Self.site()
        defer { try? FileManager.default.removeItem(at: folder) }
        let choice = Self.times(Self.halfHours(3, day: 1), on: site)
        let times = try #require(RunShowtimes.timeRows(choice, site: site))
        #expect(times.rows.map(\.id) == choice.whens.compactMap(\.self))
        #expect(times.rows.map(\.facts) == choice.whens.map { file.site.offered(.time(site.calendar.time(stated: $0!)!), calendar: site.calendar) })
        #expect(times.rows.allSatisfy { row in row.facts.contains { $0.label == times.label && [.time, .window].contains($0.value.type) } })
        #expect(times.starts == choice.whens.map { site.calendar.start(site.calendar.time(stated: $0!)!) })
        // Mutations: a choice that isn't of times, a time the calendar can't type, the same time twice.
        var options = choice
        options.kind = .choice
        #expect(RunShowtimes.timeRows(options, site: site) == nil)
        var untyped = choice
        untyped.whens[1] = "Thursday morning"
        #expect(RunShowtimes.timeRows(untyped, site: site) == nil)
        var twice = choice
        twice.whens[2] = twice.whens[0]
        #expect(RunShowtimes.timeRows(twice, site: site) == nil)
    }

    @Test("Times that fit one ask go to the person as they are, after the local layer picks none; the stand-in picks the one the scenario expects, counted as its own")
    func timesThatFit() async throws {
        let (_, site, folder) = try Self.site()
        defer { try? FileManager.default.removeItem(at: folder) }
        let choice = Self.times(Self.halfHours(3, day: 1), on: site)
        let label = try #require(RunShowtimes.timeRows(choice, site: site)).label
        let phone = ScriptedPhoneChooser(picks: [], now: site.calendar.today, expects: [Self.at(1, of: choice, on: site, label: label)])
        let made = RunShowtimes(chooser: phone, site: site, task: "")
        var local = 0
        let picked = try await made.wrapping { _ in local += 1; return nil }(choice)
        #expect(picked == OutlineHandlers.Pick(index: 1, by: .person) && local == 1)
        #expect(made.others.map(\.count) == [3] && made.otherPicks == [choice.whens[1]!] && made.narrowedFirst == 0)
        #expect(phone.byExpectations == 1 && phone.sent?.pick == choice.whens[1])
        // The local layer's pick stands: nobody is asked.
        let byLocal = RunShowtimes(chooser: phone, site: site, task: "")
        #expect(try await byLocal.wrapping { _ in OutlineHandlers.Pick(index: 2, by: .localLayer) }(choice) == OutlineHandlers.Pick(index: 2, by: .localLayer))
        #expect(byLocal.others.isEmpty)
        // No expectation holds a row: the stand-in picks the first (milestone 9, C3), counted as
        // its own, never by expectations.
        let firstPicker = ScriptedPhoneChooser(picks: [], now: site.calendar.today)
        let none = RunShowtimes(chooser: firstPicker, site: site, task: "")
        #expect(try await none.wrapping { _ in nil }(choice) == OutlineHandlers.Pick(index: 0, by: .person) && none.others.count == 1)
        #expect(firstPicker.byFirst == 1 && firstPicker.byExpectations == 0)
    }

    @Test("Past twelve times, the person picks the day first, each row the day as a date, then among that day's times")
    func dayFirst() async throws {
        let (_, site, folder) = try Self.site()
        defer { try? FileManager.default.removeItem(at: folder) }
        let choice = Self.times(Self.halfHours(12, day: 1) + Self.halfHours(2, day: 2), on: site)
        let label = try #require(RunShowtimes.timeRows(choice, site: site)).label
        let phone = ScriptedPhoneChooser(picks: [], now: site.calendar.today, expects: [Self.at(13, of: choice, on: site, label: label)])
        let made = RunShowtimes(chooser: phone, site: site, task: "")
        let picked = try await made.wrapping { _ in nil }(choice)
        #expect(picked == OutlineHandlers.Pick(index: 13, by: .person))
        #expect(made.others.map(\.count) == [2, 2] && made.narrowedFirst == 1)
        let days = made.others[0]
        #expect(days.allSatisfy { $0.facts.count == 1 && $0.facts[0].label == label && $0.facts[0].value.type == .date })
        #expect(made.otherPicks == [days[1].id, choice.whens[13]!] && phone.byExpectations == 2)
        // Mutation: the time expected on the first day: its twelve times are the second ask.
        let first = ScriptedPhoneChooser(picks: [], now: site.calendar.today, expects: [Self.at(4, of: choice, on: site, label: label)])
        let onFirst = RunShowtimes(chooser: first, site: site, task: "")
        #expect(try await onFirst.wrapping { _ in nil }(choice) == OutlineHandlers.Pick(index: 4, by: .person))
        #expect(onFirst.others.map(\.count) == [2, 12] && onFirst.otherPicks[0] == days[0].id)
    }

    @Test("More times on one day than one ask holds go by runs of them first, each a window from its first start to its last, then the times of the run picked")
    func runsOnOneDay() async throws {
        let (_, site, folder) = try Self.site()
        defer { try? FileManager.default.removeItem(at: folder) }
        let choice = Self.times(Self.halfHours(14, day: 1), on: site)
        let times = try #require(RunShowtimes.timeRows(choice, site: site))
        // The stand-in by id here: a run's window starts at its first time, so the scenario's
        // time inside it isn't the window's start.
        let phone = ScriptedPhoneChooser(picks: ["run=1", choice.whens[10]!], now: site.calendar.today)
        let made = RunShowtimes(chooser: phone, site: site, task: "")
        #expect(try await made.wrapping { _ in nil }(choice) == OutlineHandlers.Pick(index: 10, by: .person))
        #expect(made.others.map(\.count) == [2, 7] && made.narrowedFirst == 1)
        let zone = site.calendar.timeZone.identifier
        #expect(made.others[0].map(\.facts) == [[Fact(times.label, .window(from: times.starts[0], to: times.starts[6], zone: zone), origin: .site)],
                                                  [Fact(times.label, .window(from: times.starts[7], to: times.starts[13], zone: zone), origin: .site)]])
        #expect(made.others[1].map(\.id) == Array(choice.whens[7...13].compactMap(\.self)))
    }

    @Test("The stand-in holds a row when an expectation the rule can compare holds and none fails; text and incomparable ones are passed over")
    func standInHolds() throws {
        let start = Date(timeIntervalSince1970: 1_797_000_000)
        let row = ChoiceOption(id: "t", host: "h", facts: [Fact("When", .time(start, zone: "UTC"), origin: .site), Fact("Name", .text("Ten"), origin: .site)])
        let around = KitExpected("When", .within, [.held(.window(from: start.addingTimeInterval(-60), to: start.addingTimeInterval(60), zone: "UTC"))])
        let before = KitExpected("When", .within, [.held(.window(from: start.addingTimeInterval(-7200), to: start.addingTimeInterval(-3600), zone: "UTC"))])
        #expect(ScriptedPhoneChooser.holds(row, [around]))
        #expect(!ScriptedPhoneChooser.holds(row, [before]), "a failing expectation keeps the row")
        #expect(!ScriptedPhoneChooser.holds(row, [around, before]))
        #expect(!ScriptedPhoneChooser.holds(row, []), "nothing expected holds nothing")
        #expect(!ScriptedPhoneChooser.holds(row, [KitExpected("Elsewhere", .within, around.values)]), "another label's expectation is no reason")
        #expect(ScriptedPhoneChooser.holds(row, [around, KitExpected("When", .count(3))]), "an expectation the rule can't compare is passed over")
        #expect(!ScriptedPhoneChooser.holds(row, [KitExpected("When", .count(3))]))
    }
}
