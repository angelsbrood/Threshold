import Bench
import Fields
import Foundation
import Local
import MockKit
import Outline
import Outlined
import Testing
@testable import Orchestrator

/// Milestone 9, C3 (the planner, 2026-12-17): Threshold checks a page's offered options against
/// the person's decided facts on its side of the outline, each option typed by the site's own
/// records, and a free field takes the decided fact the local layer pairs with its label, by
/// code. Each check has its mutation caught. A clinic's development scenario is the site; the
/// pairing is B3's stand-in, by label, and the chooser C3's stand-in, by the ask's words.
@MainActor
struct RunOfferedTests {
    static func clinic(_ name: String = "fernhollow-physio") throws -> ScenarioFile {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try ScenarioFile.read(Data(contentsOf: root.appending(path: "Eval/scenarios/\(name).json")))
    }

    static func day(_ offset: Int, on calendar: KitCalendar) -> CalendarDay {
        let parts = Calendar(identifier: .gregorian).dateComponents(in: calendar.timeZone, from: calendar.day(offset))
        return CalendarDay(year: parts.year!, month: parts.month!, day: parts.day!)!
    }

    /// Slots on the site's calendar, as the page states them, each a link.
    static func slots(_ times: [String], day offset: Int, on calendar: KitCalendar) -> OutlineHandlers.Choice {
        let whens = times.map { calendar.stated(KitCalendar.Time(dayOffset: offset, time: $0)) }
        return OutlineHandlers.Choice(kind: .dateAndTime, options: times, whens: whens, heading: "")
    }

    @Test("Slots: one that holds the decided day and time of day is chosen; several go to the pick; none stops naming the fact")
    func slots() async throws {
        let file = try Self.clinic()
        let calendar = file.calendar
        let decided = [DecidedFact("When", .equal, [.date(Self.day(1, on: calendar))], source: .ask),
                       DecidedFact("When", .atLeast, values: [.clock(ClockTime("17:00")!)], source: .ask)]
        let check = OfferedCheck(decided: decided, pairer: ScriptedPairer(), spec: file.site, calendar: calendar)
        #expect(try await check.check(Self.slots(["16:00", "17:00"], day: 1, on: calendar)) == .one(1))
        #expect(try await check.check(Self.slots(["16:00", "17:00", "18:00"], day: 1, on: calendar)) == .several([1, 2]))
        // Mutation: the right times on another day, and none holds the day.
        #expect(try await check.check(Self.slots(["17:00", "18:00"], day: 2, on: calendar)) == .none("When ="))
        // Mutation: the day's times all before it, and none holds the time of day.
        #expect(try await check.check(Self.slots(["15:00", "16:00"], day: 1, on: calendar)) == .none("When ≥"))
        #expect(check.checked == 4)
    }

    /// Reads one page; clicks and keys change nothing.
    final class StillSite: OutlineSite {
        let page: PageRead
        init(_ page: PageRead) { self.page = page }
        func read() async throws -> PageRead { page }
        func click(_ element: Int) async throws {}
        func focus(_ element: Int) async throws {}
        func insert(_ text: String) async throws {}
        func press(_ key: OutlineKey) async throws {}
        func settle() async throws -> Bool { false }
    }

    @Test("Fernhollow: the time Threshold's check chose on the slots is chosen again on the time's own page, which restates it; a different time there isn't; with nothing checked, nothing is")
    func restatedTime() async throws {
        let file = try Self.clinic()
        let calendar = file.calendar
        let decided = [DecidedFact("When", .equal, [.date(Self.day(1, on: calendar))], source: .ask),
                       DecidedFact("When", .atLeast, values: [.clock(ClockTime("17:00")!)], source: .ask)]
        let origin = "http://\(file.site.host)"
        let times = ["16:00", "17:00"]
        let slots = PageRead(origin: origin, path: "/slots", elements: times.map { time in
            PageElement(kind: .link, text: time, structure: PageStructure(group: 0, when: calendar.stated(KitCalendar.Time(dayOffset: 1, time: time))))
        })
        // The time's own page, as the kit writes it: "When", the time restated in its words with
        // its `datetime`, then the button that books it.
        func timePage(_ time: String) -> PageRead {
            let stated = calendar.stated(KitCalendar.Time(dayOffset: 1, time: time))
            return PageRead(origin: origin, path: "/time/\(time)", elements: [
                PageElement(kind: .text, text: "When"), PageElement(kind: .text, text: "\(calendar.dayName(1)), \(time)", structure: PageStructure(when: stated)),
                PageElement(kind: .button, text: "Choose this time")])
        }
        for checking in [true, false] {
            let check = OfferedCheck(decided: decided, pairer: ScriptedPairer(), spec: file.site, calendar: calendar)
            var deciders = OutlineHandlers.Deciders(pick: { _ in OutlineHandlers.Pick(index: 0, by: .code, rule: .earliest) })
            if checking { deciders.offered = { try await check.check($0) } }
            let handlers = OutlineHandlers(list: try WordList(id: .probe, text: "choose\ntime\n"), signInOrigin: nil, deciders: deciders)
            let marked = try await handlers.run(on: slots, site: StillSite(slots))
            #expect(marked.elements.map(\.handled) == (checking ? [.handledElsewhere, .chosenByThreshold] : [.chosenByThreshold, .handledElsewhere]))
            let chosen = try await handlers.run(on: timePage("17:00"), site: StillSite(timePage("17:00")))
            let other = try await handlers.run(on: timePage("16:00"), site: StillSite(timePage("16:00")))
            if checking {
                #expect(chosen.elements.map(\.handled) == [nil, .chosenByThreshold, nil])
                #expect(handlers.restated == [OutlineHandlers.Restatement(value: .dateAndTime, page: 2)])
                // Mutation: another time's page restates a time Threshold didn't choose.
                #expect(other.elements.allSatisfy { $0.handled == nil })
            } else {
                // Mutation: the check off, the code's earliest is chosen but not checked, and its
                // own page gets no chip.
                #expect(other.elements.allSatisfy { $0.handled == nil } && chosen.elements.allSatisfy { $0.handled == nil } && handlers.restated.isEmpty)
            }
        }
    }

    @Test("A provider and a service, by the site's records: the decided one is chosen; words that differ are judged by meaning, and the stand-in's judgment says not the same")
    func records() async throws {
        let clinics = try Self.clinic("dimblefen-clinics")
        let items = clinics.site.items.prefix(2)
        try #require(items.count == 2)
        let file = try Self.clinic()
        let spec = file.site, calendar = file.calendar
        let providers = OutlineHandlers.Choice(kind: .choice, options: items.map(\.name), whens: items.map { _ in nil }, heading: "",
                                               targets: items.map { clinics.site.path(.item, item: $0.id) })
        let decidedWhere = [DecidedFact("Where", .equal, [.party(items[items.startIndex + 1].name)], source: .ask)]
        #expect(try await OfferedCheck(decided: decidedWhere, pairer: ScriptedPairer(), spec: clinics.site, calendar: clinics.calendar).check(providers) == .one(1))
        // Mutation: a provider the page doesn't offer, and the run stops naming it.
        let elsewhere = [DecidedFact("Where", .equal, [.party("Another clinic altogether")], source: .ask)]
        #expect(try await OfferedCheck(decided: elsewhere, pairer: ScriptedPairer(), spec: clinics.site, calendar: clinics.calendar).check(providers) == .none("Where ="))

        let item = spec.items[spec.items.startIndex]
        let services = try #require(item.services)
        try #require(services.count >= 2)
        let offered = OutlineHandlers.Choice(kind: .choice, options: services.map(\.name), whens: services.map { _ in nil }, heading: "",
                                             targets: services.map { spec.path(.slots, item: item.id, service: $0.id) })
        let decidedService = [DecidedFact("Service", .equal, [.text(services[1].name)], source: .ask)]
        #expect(try await OfferedCheck(decided: decidedService, pairer: ScriptedPairer(), spec: spec, calendar: calendar).check(offered) == .one(1))
    }

    @Test("Unchecked: options the site's records don't type, or nothing decided that pairs with them, go on as before, asking the pairing nothing when untyped")
    func unchecked() async throws {
        let file = try Self.clinic()
        let decided = [DecidedFact("When", .equal, [.date(Self.day(1, on: file.calendar))], source: .ask)]
        let check = OfferedCheck(decided: decided, pairer: ScriptedPairer(), spec: file.site, calendar: file.calendar)
        let links = OutlineHandlers.Choice(kind: .choice, options: ["Home", "Help"], whens: [nil, nil], heading: "", targets: ["/", "/help"])
        #expect(try await check.check(links) == .unchecked)
        #expect(check.asked == 0)
        // A decided fact that pairs with no label the options hold: unchecked, not none.
        let other = OfferedCheck(decided: [DecidedFact("Colour", .equal, [.text("Blue")], source: .ask)], pairer: ScriptedPairer(), spec: file.site, calendar: file.calendar)
        #expect(try await other.check(Self.slots(["16:00", "17:00"], day: 1, on: file.calendar)) == .unchecked)
    }

    // MARK: - Free fields

    @Test("A free field takes an \"=\" decided fact of a type it takes: a count, an amount, a day, a time of day")
    func filled() throws {
        let zone = TimeZone(identifier: "Europe/London")!
        #expect(try FreeFields.value(DecidedFact("Months", .equal, [.count(3)], source: .ask), field: .number, zone: zone) == .fill("3"))
        #expect(try FreeFields.value(DecidedFact("Maximum bid", .equal, [.money(Money(minorUnits: 6000, currency: "USD"))], source: .ask), field: .number, zone: zone) == .fill("60.00"))
        #expect(try FreeFields.value(DecidedFact("Start", .equal, [.date(CalendarDay(year: 2026, month: 12, day: 18)!)], source: .ask), field: .date, zone: zone) == .fill("2026-12-18"))
        #expect(try FreeFields.value(DecidedFact("Time", .equal, values: [.clock(ClockTime("16:30")!)], source: .ask), field: .time, zone: zone) == .fill("16:30"))
        // Mutation: a count in a date field, and words in a number field, are no value it takes.
        #expect(throws: OutlineHandlers.Stop(description: "the decided Months = isn't a value Threshold fills in the date field")) {
            try FreeFields.value(DecidedFact("Months", .equal, [.count(3)], source: .ask), field: .date, zone: zone)
        }
        #expect(throws: OutlineHandlers.Stop(description: "the decided Reason = isn't a value Threshold fills in the number field")) {
            try FreeFields.value(DecidedFact("Reason", .equal, [.text("Off sick")], source: .ask), field: .number, zone: zone)
        }
    }

    @Test("A bounded count goes down the choice path with its options; an open bound, or a bound on an amount, stops")
    func bounded() throws {
        let zone = TimeZone(identifier: "UTC")!
        #expect(try FreeFields.value(DecidedFact("Tickets", .atMost, [.count(4)], source: .ask), field: .number, zone: zone) == .choose(["1", "2", "3", "4"]))
        #expect(try FreeFields.value(DecidedFact("Tickets", .within, [.count(2), .count(4)], source: .ask), field: .number, zone: zone) == .choose(["2", "3", "4"]))
        #expect(try FreeFields.value(DecidedFact("Tickets", .oneOf, [.count(2), .count(3)], source: .ask), field: .number, zone: zone) == .choose(["2", "3"]))
        // Mutations: at least two has no end; a bound on an amount isn't a count's.
        #expect(throws: OutlineHandlers.Stop(description: "the decided Tickets ≥ isn't a value Threshold fills in the number field")) {
            try FreeFields.value(DecidedFact("Tickets", .atLeast, [.count(2)], source: .ask), field: .number, zone: zone)
        }
        #expect(throws: OutlineHandlers.Stop(description: "the decided Maximum bid ≤ isn't a value Threshold fills in the number field")) {
            try FreeFields.value(DecidedFact("Maximum bid", .atMost, [.money(Money(minorUnits: 6000, currency: "USD"))], source: .ask), field: .number, zone: zone)
        }
    }

    @Test("The decided fact a free field takes is the one the chooser picks among the decided labels; none, or two close, stops")
    func paired() async throws {
        let decided = [DecidedFact("Reason", .equal, [.text("Off sick")], source: .ask), DecidedFact("Months", .equal, [.count(3)], source: .ask)]
        let chooser = RunChooser((chooser: ScriptedOptionChooser(), wire: nil))
        let zone = TimeZone(identifier: "UTC")!
        let decide = FreeFields.decider(decided: decided, ask: "Freeze my pass for 3 months while I'm off sick", chooser: chooser, zone: zone)
        // The stand-in picks by the ask's words: "months" alone is shared with one label.
        #expect(try await decide(.count, .number, "For how many months?") == .fill("3"))
        #expect(chooser.asked == 1)
        // Mutation: two decided counts the ask names alike, and the chooser picks neither.
        let close = [DecidedFact("Adults", .equal, [.count(2)], source: .ask), DecidedFact("Children", .equal, [.count(2)], source: .ask)]
        let tied = FreeFields.decider(decided: close, ask: "Two adults and two children", chooser: chooser, zone: zone)
        await #expect(throws: OutlineHandlers.Stop(description: "no decided fact pairs with the number field the agent can't fill")) {
            try await tied(.count, .number, "How many?")
        }
    }
}
