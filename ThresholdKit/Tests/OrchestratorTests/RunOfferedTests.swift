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
    static func clinic(_ name: String = "fernhollow-physio", in folder: String = "scenarios") throws -> ScenarioFile {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try ScenarioFile.read(Data(contentsOf: root.appending(path: "Eval/\(folder)/\(name).json")))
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

    /// Reads one page, whose options a click chooses, as a browser's; nothing else changes it.
    final class StillSite: OutlineSite {
        private var page: PageRead
        init(_ page: PageRead) { self.page = page }
        func read() async throws -> PageRead { page }
        func click(_ element: Int) async throws {
            let group = page.elements[element].structure.group
            for index in page.elements.indices where page.elements[index].kind == .option && (index == element || (group != nil && page.elements[index].structure.group == group)) {
                page.elements[index].value = .selected(index == element)
            }
        }
        func focus(_ element: Int) async throws {}
        func insert(_ text: String) async throws {}
        func set(_ value: String, in element: Int) async throws -> Bool { false }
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

    /// Pairs every decided fact with the group's first label, and judges a text pair the same only
    /// at the places in `same`, in the order asked: ardvane's misreading, on purpose.
    struct Misreads: Pairer {
        var same: Set<Int> = []
        var name: String { "misreads" }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { _ in held.indices.map { $0 == 0 ? 0.9 : 0.0 } + [0.1] }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] {
            pairs.indices.map { same.contains($0) ? 0.9 : 0.1 }
        }
    }

    static func forms(_ rail: ScenarioFile) -> OutlineHandlers.Choice {
        OutlineHandlers.Choice(kind: .choice, options: rail.site.items.map(\.name), whens: rail.site.items.map { _ in nil }, heading: "",
                               targets: rail.site.items.map { rail.site.path(.item, item: $0.id) })
    }

    @Test("Ardvane's shape: a decided fact of words paired with a form it isn't about, ruled out by the judgment of meaning alone, leaves the group to the pick and says so; decided as an option, code rules it out and the run stops")
    func meaningAloneGoesOn() async throws {
        let rail = try Self.clinic("ardvane-coast-rail")
        try #require(rail.site.items.count == 2)
        let words = [DecidedFact("Duration", .equal, [.text("two months")], source: .ask)]
        let check = OfferedCheck(decided: words, pairer: Misreads(), spec: rail.site, calendar: rail.calendar)
        #expect(try await check.check(Self.forms(rail)) == .narrowed([0, 1]))
        #expect(check.left == 1 && check.checked == 1 && check.asked == 2)
        // The group's label, as the site's records give an item's option.
        let form = try #require(rail.site.offered(.item(rail.site.items[0]), calendar: rail.calendar).first?.label)
        #expect(check.note == "offered options checked against the decided facts (milestone 9, C3): 1 group, 2 requests of the pairing; 1 not settled by code: left to the chooser (2 of 2 options); outcomes 0 hold, 0 fail by code, 2 not the same, 0 not comparable; paired Duration → \(form) by meaning")
        // Mutation: the same fact decided as an option the form doesn't offer, which code rules
        // out with no judgment of meaning: the run stops naming it.
        let option = [DecidedFact("Duration", .equal, [.option("two months")], source: .ask)]
        let stopped = OfferedCheck(decided: option, pairer: Misreads(), spec: rail.site, calendar: rail.calendar)
        #expect(try await stopped.check(Self.forms(rail)) == .none("Duration =") && stopped.left == 0 && stopped.asked == 1)
        #expect(!stopped.note.contains("left to the chooser") && stopped.note.hasSuffix("outcomes 0 hold, 2 fail by code, 0 not the same, 0 not comparable; paired Duration → \(form) by code"))
    }

    @Test("A decided week the code can't compare with a slot's time (its bounds as words) leaves the slots to the pick, counted as not comparable; the same week as dates holds")
    func incomparableGoesOn() async throws {
        let file = try Self.clinic("brightlane-optics")
        let item = file.site.items[file.site.items.startIndex]
        let service = try #require(item.services?.first)
        let times = file.calendar.times(try #require(item.hours), minutes: service.minutes)
        let slots = OutlineHandlers.Choice(kind: .dateAndTime, options: times.map(\.time), whens: times.map { file.calendar.stated($0) }, heading: "")
        // The pairing takes a fact only where the first option's value compares; a verdict on
        // the rest of the options that code can't compare goes on.
        let outcomes: [[Rule.Outcome?]] = times.indices.map { $0 == 0 ? [.fails] : [.incomparable] }
        let byMeaning = times.indices.map { _ in [false] }
        let week = [DecidedFact("Day", .within, [.date(CalendarDay("2026-12-14")!), .date(CalendarDay("2026-12-20")!)], source: .ask)]
        #expect(OfferedCheck.verdict(outcomes, byMeaning: byMeaning, pairs: week) == .narrowed(Array(1..<times.count)))
        // Code ruled out none of them: every one the chooser's, never code's earliest.
        #expect(OfferedCheck.verdict(times.indices.map { _ in [.incomparable] }, byMeaning: byMeaning, pairs: week) == .narrowed(Array(times.indices)))
        // Mutation: every option a typed failure stops, naming the week.
        #expect(OfferedCheck.verdict(times.indices.map { _ in [.fails] }, byMeaning: byMeaning, pairs: week) == OutlineHandlers.Offered.none("Day within"))
        // And the same week, as dates, holds on the site's own slots.
        let typed = try await OfferedCheck(decided: week, pairer: Misreads(), spec: file.site, calendar: file.calendar).check(slots)
        switch typed {
        case .one, .several: break
        default: Issue.record("the week as dates holds no slot: \(typed)")
        }
    }

    @Test("C7's two window stops: a week, a clock limit and a fact of words all paired with the slots' \"When\", no slot holding all three; the pick goes among the slots code didn't rule out, and when code rules out every slot by facts that each hold somewhere, the stop names them all")
    func combinedStops() {
        let facts = [DecidedFact("Day", .within, [.date(CalendarDay("2026-12-14")!), .date(CalendarDay("2026-12-20")!)], source: .ask),
                     DecidedFact("Time", .atMost, values: [.clock(ClockTime("12:00")!)], source: .ask),
                     DecidedFact("Time", .equal, [.text("morning")], source: .ask)]
        // Four slots: the week holds for the last two, the clock limit for the first and third,
        // and the judgment of meaning finds the words the same for none.
        let outcomes: [[Rule.Outcome?]] = [[.fails, .holds, .fails], [.fails, .fails, .fails], [.holds, .holds, .fails], [.holds, .fails, .fails]]
        let byMeaning = outcomes.map { _ in [false, false, true] }
        #expect(OfferedCheck.verdict(outcomes, byMeaning: byMeaning, pairs: facts) == .narrowed([2]))
        // Mutation: the third ruled by code too, each fact holding somewhere but never together:
        // the stop names every fact code ruled on, never the first alone.
        let typed: [[Rule.Outcome?]] = [[.fails, .holds, .holds], [.fails, .fails, .holds], [.holds, .holds, .fails], [.holds, .fails, .fails]]
        #expect(OfferedCheck.verdict(typed, byMeaning: outcomes.map { _ in [false, false, false] }, pairs: facts)
                == OutlineHandlers.Offered.none("Day within with Time ≤ with Time ="))
        // A fact no slot meets by code is named alone.
        let unmet: [[Rule.Outcome?]] = outcomes.map { [$0[0], $0[1], .fails] }
        #expect(OfferedCheck.verdict(unmet, byMeaning: outcomes.map { _ in [false, false, false] }, pairs: facts) == OutlineHandlers.Offered.none("Time ="))
    }

    @Test("The run's deciders: a narrowed group of times goes to the chooser, each time in its day's words, never to code; no sourced pick is none, never the earliest; times nothing narrowed keep code's earliest")
    @MainActor
    func narrowedGoesToChooser() async throws {
        let calendar = try Self.clinic().calendar
        let slots = Self.slots(["09:30", "14:00"], day: 1, on: calendar)
        var narrowed = slots
        narrowed.narrowed = true
        final class Seen { var options: [[String]] = [] }
        let seen = Seen()
        let unsourced = OutlineHandlers.Deciders.forRun(free: nil, avoid: nil, choose: { choice in
            seen.options.append(choice.options)
            return nil
        })
        #expect(try await unsourced.pick?(narrowed) == nil)
        #expect(seen.options.count == 1 && seen.options[0].count == 2 && seen.options[0].allSatisfy { $0.contains(", ") && ($0.hasSuffix("09:30") || $0.hasSuffix("14:00")) })
        #expect(seen.options[0] != slots.options)
        // Mutation: the same times, not narrowed: code's earliest, and no chooser asked.
        #expect(try await unsourced.pick?(slots) == OutlineHandlers.Pick(index: 0, by: .code, rule: .earliest))
        #expect(seen.options.count == 1)
        // A sourced pick is the chooser's, as it names it.
        let sourced = OutlineHandlers.Deciders.forRun(free: nil, avoid: nil, choose: { _ in OutlineHandlers.Pick(index: 1, by: .localLayer) })
        #expect(try await sourced.pick?(narrowed) == OutlineHandlers.Pick(index: 1, by: .localLayer))
    }

    @Test("A typed mismatch by code still stops: every service's price over the decided limit, and the run stops naming it; with a limit one price meets, that service is chosen")
    func typedStops() async throws {
        let file = try Self.clinic()
        let item = file.site.items[file.site.items.startIndex]
        let services = try #require(item.services)
        try #require(services.count == 2 && services.allSatisfy { ($0.priceMinor ?? 0) > 5000 })
        let offered = OutlineHandlers.Choice(kind: .choice, options: services.map(\.name), whens: services.map { _ in nil }, heading: "",
                                             targets: services.map { file.site.path(.slots, item: item.id, service: $0.id) })
        func limit(_ minor: Int) -> [DecidedFact] { [DecidedFact("Total", .atMost, [.money(Money(minorUnits: minor, currency: file.site.currency))], source: .ask)] }
        let over = OfferedCheck(decided: limit(5000), pairer: ScriptedPairer(), spec: file.site, calendar: file.calendar)
        #expect(try await over.check(offered) == .none("Total ≤") && over.left == 0)
        // Mutation: a limit between the two prices, and the one it meets is chosen.
        let cheaper = services.indices.min { (services[$0].priceMinor ?? 0) < (services[$1].priceMinor ?? 0) }!
        let between = ((services.map { $0.priceMinor ?? 0 }.min()!) + (services.map { $0.priceMinor ?? 0 }.max()!)) / 2
        #expect(try await OfferedCheck(decided: limit(between), pairer: ScriptedPairer(), spec: file.site, calendar: file.calendar).check(offered) == .one(cheaper))
    }

    @Test("Code marks only what code proved: one option the judgment of meaning finds the same goes to the chooser with the rest code didn't rule out, never marked by code; the same option held by code is marked; none found the same never stops")
    func meaningOneHolds() async throws {
        let rail = try Self.clinic("ardvane-coast-rail")
        let words = [DecidedFact("Form", .equal, [.text("pause my season ticket")], source: .ask)]
        let one = OfferedCheck(decided: words, pairer: Misreads(same: [0]), spec: rail.site, calendar: rail.calendar)
        #expect(try await one.check(Self.forms(rail)) == .narrowed([0, 1], fits: [0]) && one.left == 1, "what fits is only shown first to the person who keeps the pick")
        // Mutation: the first form decided by its own name, which code compares: marked.
        let named = [DecidedFact("Form", .equal, [.option(rail.site.items[rail.site.items.startIndex].name)], source: .ask)]
        let proven = OfferedCheck(decided: named, pairer: Misreads(), spec: rail.site, calendar: rail.calendar)
        #expect(try await proven.check(Self.forms(rail)) == .one(0) && proven.left == 0)
        // Neither judged the same: still the chooser's, never a stop.
        let none = OfferedCheck(decided: words, pairer: Misreads(), spec: rail.site, calendar: rail.calendar)
        #expect(try await none.check(Self.forms(rail)) == .narrowed([0, 1]) && none.left == 1)
    }

    @Test("The week each ask expects holds on its site's own slots, typed as the check types them (dimblefen this week, brightlane next week); a week the site doesn't offer stops by code")
    func expectedWeekHolds() async throws {
        for (name, from, to) in [("dimblefen-clinics", "2026-12-09", "2026-12-13"), ("brightlane-optics", "2026-12-14", "2026-12-20")] {
            let file = try Self.clinic(name)
            let item = file.site.items[file.site.items.startIndex]
            let service = try #require(item.services?.first)
            let times = file.calendar.times(try #require(item.hours), minutes: service.minutes)
            try #require(!times.isEmpty)
            let slots = OutlineHandlers.Choice(kind: .dateAndTime, options: times.map(\.time), whens: times.map { file.calendar.stated($0) }, heading: "")
            func week(_ a: String, _ b: String) -> [DecidedFact] {
                [DecidedFact("When", .within, [.date(CalendarDay(a)!), .date(CalendarDay(b)!)], source: .ask)]
            }
            let expected = try await OfferedCheck(decided: week(from, to), pairer: ScriptedPairer(), spec: file.site, calendar: file.calendar).check(slots)
            switch expected {
            case .one, .several: break
            default: Issue.record("\(name): the expected week holds no slot: \(expected)")
            }
            // Mutation: a week the site's calendar doesn't reach, ruled out by code.
            #expect(try await OfferedCheck(decided: week("2027-01-11", "2027-01-17"), pairer: ScriptedPairer(), spec: file.site, calendar: file.calendar).check(slots)
                    == .none("When within"), "\(name)")
        }
    }

    @Test("The run's path on the live kit: the times page as the eval's kit serves it (the Mac's zone), its stated times as the reader takes them, the decided week paired with \"When\"; the week each ask expects holds")
    func liveKitWeekHolds() async throws {
        for (name, label, from, to) in [("brightlane-optics", "Day", "2026-12-14", "2026-12-20"), ("dimblefen-clinics", "Week", "2026-12-07", "2026-12-13")] {
            let file = try Self.clinic(name)
            let folder = FileManager.default.temporaryDirectory.appending(path: "LiveKitWeek-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let spec = file.site
            let site = try await KitSite.start(spec: spec, log: folder.appending(path: "kit.jsonl"), options: KitSite.Options(today: try #require(ScenarioCheck.today(file))))
            let item = spec.items[spec.items.startIndex]
            let service = try #require(item.services?.first)
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(site.port)\(spec.path(.slots, item: item.id, service: service.id))")!)
            request.setValue("close", forHTTPHeaderField: "Connection")
            let html = String(decoding: try await URLSession(configuration: .ephemeral).data(for: request).0, as: UTF8.self)
            let links = html.matches(of: /<a class="time" id="[^"]+" href="[^"]+"><time datetime="([^"]+)">([^<]+)</).map { (when: String($0.1), text: String($0.2)) }
            try #require(links.count >= 2)
            let choice = OutlineHandlers.Choice(kind: .dateAndTime, options: links.map(\.text), whens: links.map(\.when), heading: "")
            let decided = [DecidedFact(label, .within, [.date(CalendarDay(from)!), .date(CalendarDay(to)!)], source: .ask)]
            let check = OfferedCheck(decided: decided, pairer: Misreads(same: []), spec: spec, calendar: site.calendar)
            let verdict = try await check.check(choice)
            await site.stop()
            switch verdict {
            case .one, .several: break
            default: Issue.record("\(name): \(links.count) slots, the decided week holds none: \(verdict)")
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
        // Mutation: a provider the page doesn't offer. Only the judgment of meaning rules the
        // options out, so every one goes to the chooser, never stopped; the rule at the signal
        // fails the provider there (the planner, 2026-12-17).
        let elsewhere = [DecidedFact("Where", .equal, [.party("Another clinic altogether")], source: .ask)]
        let unjudged = OfferedCheck(decided: elsewhere, pairer: ScriptedPairer(), spec: clinics.site, calendar: clinics.calendar)
        #expect(try await unjudged.check(providers) == .narrowed(Array(providers.options.indices)) && unjudged.left == 1)

        let item = spec.items[spec.items.startIndex]
        let services = try #require(item.services)
        try #require(services.count >= 2)
        let offered = OutlineHandlers.Choice(kind: .choice, options: services.map(\.name), whens: services.map { _ in nil }, heading: "",
                                             targets: services.map { spec.path(.slots, item: item.id, service: $0.id) })
        let decidedService = [DecidedFact("Service", .equal, [.text(services[1].name)], source: .ask)]
        #expect(try await OfferedCheck(decided: decidedService, pairer: ScriptedPairer(), spec: spec, calendar: calendar).check(offered) == .one(1))
    }

    @Test("A provider the person rules out: code rules out the one named, and the other, held by the judgment of meaning read the other way round, is left to the chooser; ruling out both stops, naming the exclusion")
    func ruledOut() async throws {
        let clinics = try Self.clinic("dimblefen-clinics")
        let items = Array(clinics.site.items.prefix(2))
        try #require(items.count == 2)
        let providers = OutlineHandlers.Choice(kind: .choice, options: items.map(\.name), whens: items.map { _ in nil }, heading: "",
                                               targets: items.map { clinics.site.path(.item, item: $0.id) })
        // The first fails by code (its own name); the second's words differ, and the stand-in judges it not
        // the first: it holds by meaning, which code didn't prove, so the chooser picks among it alone.
        let notFirst = [DecidedFact("Where", .noneOf, [.party(items[0].name)], source: .ask)]
        let first = OfferedCheck(decided: notFirst, pairer: ScriptedPairer(), spec: clinics.site, calendar: clinics.calendar)
        #expect(try await first.check(providers) == .narrowed([1], fits: [1]))
        #expect(first.outcomes.holds == 1 && first.outcomes.fails == 1 && first.outcomes.notSame == 0, "the second holds by meaning, the first fails by code")
        let neither = [DecidedFact("Where", .noneOf, [.party(items[0].name), .party(items[1].name)], source: .ask)]
        #expect(try await OfferedCheck(decided: neither, pairer: ScriptedPairer(), spec: clinics.site, calendar: clinics.calendar).check(providers) == .none("Where none of"))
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
        #expect(try FreeFields.value(DecidedFact("Months", .equal, [.count(3)], source: .ask), field: .number, zone: zone, measure: nil) == .fill("3"))
        #expect(try FreeFields.value(DecidedFact("Maximum bid", .equal, [.money(Money(minorUnits: 6000, currency: "USD"))], source: .ask), field: .number, zone: zone, measure: .money(currency: "USD")) == .fill("60.00"))
        #expect(try FreeFields.value(DecidedFact("Start", .equal, [.date(CalendarDay(year: 2026, month: 12, day: 18)!)], source: .ask), field: .date, zone: zone, measure: nil) == .fill("2026-12-18"))
        #expect(try FreeFields.value(DecidedFact("Time", .equal, values: [.clock(ClockTime("16:30")!)], source: .ask), field: .time, zone: zone, measure: nil) == .fill("16:30"))
        // Mutation: a count in a date field, and words in a number field, are no value it takes.
        #expect(throws: OutlineHandlers.Stop(description: "the decided Months = isn't a value Threshold fills in the date field")) {
            try FreeFields.value(DecidedFact("Months", .equal, [.count(3)], source: .ask), field: .date, zone: zone, measure: nil)
        }
        #expect(throws: OutlineHandlers.Stop(description: "the decided Reason = isn't a value Threshold fills in the number field")) {
            try FreeFields.value(DecidedFact("Reason", .equal, [.text("Off sick")], source: .ask), field: .number, zone: zone, measure: nil)
        }
    }

    @Test("A number with a unit or a currency goes only in a field the site's record measures the same: six weeks never into months as 6 (review 1's finding 2)")
    func measured() throws {
        let zone = TimeZone(identifier: "UTC")!
        func filled(_ value: Fact.Value, _ measure: FreeFields.Measure?) -> String? { FreeFields.filled(.held(value), field: .number, zone: zone, measure: measure) }
        let weeks = Fact.Value.quantity(6, unit: "weeks"), dollars = Fact.Value.money(Money(minorUnits: 6000, currency: "USD"))
        for (value, measure, words) in [
            (weeks, FreeFields.Measure.quantity(unit: "months"), nil), (weeks, .quantity(unit: "weeks"), "6"), (weeks, .quantity(unit: "days"), "42"), (weeks, .count, nil), (weeks, nil, nil),
            (.quantity(1, unit: "year"), .quantity(unit: "months"), "12"), (.quantity(10, unit: "days"), .quantity(unit: "weeks"), nil),
            (.quantity(Decimal(string: "3.65")!, unit: "metres"), .quantity(unit: "cm"), "365"), (.quantity(8000, unit: "kilos"), .quantity(unit: "kg"), "8000"),
            (.quantity(Decimal(string: "3.655")!, unit: "metres"), .quantity(unit: "cm"), nil), (.quantity(2, unit: "metres"), .quantity(unit: "kg"), nil),
            (dollars, .money(currency: "USD"), "60.00"), (dollars, .money(currency: "GBP"), nil), (dollars, .count, nil), (dollars, nil, nil),
            (.count(3), .quantity(unit: "months"), "3"), (.count(3), nil, "3"), (.count(3), .money(currency: "USD"), nil), (.number(3), .money(currency: "USD"), nil),
        ] as [(Fact.Value, FreeFields.Measure?, String?)] {
            #expect(filled(value, measure) == words, "\(value.shown) in \(String(describing: measure))")
        }
        #expect(throws: OutlineHandlers.Stop(description: "the decided Length = isn't a value Threshold fills in the number field")) {
            try FreeFields.value(DecidedFact("Length", .equal, [weeks], source: .ask), field: .number, zone: zone, measure: .quantity(unit: "months"))
        }
    }

    @Test("A bounded count goes down the choice path with its options; an open bound, or a bound on an amount, stops")
    func bounded() throws {
        let zone = TimeZone(identifier: "UTC")!
        #expect(try FreeFields.value(DecidedFact("Tickets", .atMost, [.count(4)], source: .ask), field: .number, zone: zone, measure: nil) == .choose(["1", "2", "3", "4"]))
        #expect(try FreeFields.value(DecidedFact("Tickets", .within, [.count(2), .count(4)], source: .ask), field: .number, zone: zone, measure: nil) == .choose(["2", "3", "4"]))
        #expect(try FreeFields.value(DecidedFact("Tickets", .oneOf, [.count(2), .count(3)], source: .ask), field: .number, zone: zone, measure: nil) == .choose(["2", "3"]))
        // Mutations: at least two has no end; a bound on an amount isn't a count's.
        #expect(throws: OutlineHandlers.Stop(description: "the decided Tickets ≥ isn't a value Threshold fills in the number field")) {
            try FreeFields.value(DecidedFact("Tickets", .atLeast, [.count(2)], source: .ask), field: .number, zone: zone, measure: nil)
        }
        #expect(throws: OutlineHandlers.Stop(description: "the decided Maximum bid ≤ isn't a value Threshold fills in the number field")) {
            try FreeFields.value(DecidedFact("Maximum bid", .atMost, [.money(Money(minorUnits: 6000, currency: "USD"))], source: .ask), field: .number, zone: zone, measure: nil)
        }
    }

    /// A form with one number field, then a review page: what an outlined run's site gives.
    final class NumberSite: OutlineSite {
        var calls: [String] = []
        private var typed = "", focused = false, reviewed = false
        let label: String
        init(label: String) { self.label = label }

        func read() async throws -> PageRead {
            let form = [PageElement(kind: .field(.number), text: label, value: .text(typed), focused: focused, structure: PageStructure(control: "number", required: true, form: 0)),
                        PageElement(kind: .button, text: "Continue")]
            return PageRead(origin: "http://portal.test", path: reviewed ? "/review" : "/", elements: reviewed ? [PageElement(kind: .button, text: "Confirm")] : form)
        }
        func click(_ element: Int) async throws { calls.append("click"); reviewed = true }
        func focus(_ element: Int) async throws { calls.append("focus"); focused = true }
        func insert(_ text: String) async throws { calls.append("insert"); typed = text }
        func set(_ value: String, in element: Int) async throws -> Bool { false }
        func press(_ key: OutlineKey) async throws { calls.append("press") }
        func settle() async throws -> Bool { reviewed }
        var number: String { typed }
    }

    @Test("Behind an outline the agent types a limit's number itself, from the brief, and the run goes on with it; Threshold fills nothing it can read")
    func theAgentTypesALimit() async throws {
        let decided = [DecidedFact("Tickets", .atMost, [.count(4)], source: .ask)], zone = TimeZone(identifier: "UTC")!
        let list = try WordList(id: .probe, text: "how\nmany\ncontinue\nconfirm\n")
        func screen(_ site: NumberSite, picks: @escaping () -> Void) -> OutlineScreen {
            let decide = FreeFields.decider(PageFacts(decided: decided, leftOut: [], ask: "Up to 4 tickets", chooser: RunChooser((chooser: ScriptedOptionChooser(), wire: nil))), zone: zone) { _ in .count }
            let screen = OutlineScreen(site: site, list: list, origin: "http://portal.test")
            screen.handlers = OutlineHandlers(list: list, signInOrigin: nil, deciders: .init(pick: { _ in picks(); return nil }, value: decide))
            return screen
        }
        func at(_ screen: OutlineScreen, _ index: Int) throws -> (x: Int, y: Int) {
            let outline = try #require(screen.outline)
            let row = try #require(OutlineLayout.rows(outline).first { $0.element.id == outline.elements[index].id })
            return (Int(row.target.midX), Int(row.target.midY))
        }

        var asked = 0
        let site = NumberSite(label: "How many"), agent = screen(site) { asked += 1 }
        _ = try await agent.screenshot()
        #expect(site.number.isEmpty && agent.outline?.elements[0].value != .chip(.filledByThreshold), "nothing is filled for it")
        let field = try at(agent, 0)
        try await agent.act(.click(x: field.x, y: field.y, button: .left, count: 1))
        try await agent.act(.type(text: "4"))
        #expect(site.number == "4" && agent.outline?.elements[0].value == .typed(index: 0))
        let on = try at(agent, 1)
        try await agent.act(.click(x: on.x, y: on.y, button: .left, count: 1))
        #expect(site.calls == ["focus", "insert", "click"] && agent.pagesSeen == 2 && asked == 0, "the run goes on to the next page")
        // At the signal the rule holds it to the limit, the number itself and none over it.
        for (number, holds) in [(4, true), (5, false)] {
            let held = [Fact("Tickets", .count(number), origin: .entered)]
            #expect(try await RuleCheck.check(decided, needed: [0], held: held, pairer: ScriptedPairer()).holds == holds, "\(number)")
        }

        // The control: a label the agent can't read is Threshold's to fill, by a pick among the counts.
        let unread = NumberSite(label: "Quantum"), stopped = screen(unread) { asked += 1 }
        await #expect(throws: (any Error).self) { try await stopped.screenshot() }
        #expect(unread.number.isEmpty && asked == 1)
    }

    @Test("A free field takes the decided fact of a type it takes that the chooser says its label is about, one that fits or several; none, or two close, is nil (milestone 9, C3)")
    func paired() async throws {
        let decided = [DecidedFact("Reason", .equal, [.text("Off sick")], source: .ask), DecidedFact("Months", .equal, [.count(3)], source: .ask)]
        let chooser = RunChooser((chooser: ScriptedOptionChooser(), wire: nil))
        let zone = TimeZone(identifier: "UTC")!
        func decider(_ decided: [DecidedFact], ask: String, _ measure: FreeFields.Measure = .quantity(unit: "months")) -> @MainActor (OutlineHandlers.Kind, OutlineFieldKind, String) async throws -> OutlineHandlers.FreeValue? {
            FreeFields.decider(PageFacts(decided: decided, leftOut: [], ask: ask, chooser: chooser), zone: zone) { _ in measure }
        }
        let decide = decider(decided, ask: "Freeze my pass for 3 months while I'm off sick")
        // One decided fact a number field takes, the count: its label is asked about all the same.
        #expect(try await decide(.count, .number, "For how many months?") == .fill("3"))
        #expect(chooser.asked == 1)
        // A date field takes neither: nil, nothing asked, and the page keeps the site's value or the run stops.
        #expect(try await decide(.dateAndTime, .date, "From when?") == nil)
        #expect(chooser.asked == 1)
        // Two counts fit: the chooser picks among them by the ask's words, "months" with one label.
        let two = decided + [DecidedFact("Visits", .equal, [.count(8)], source: .ask)]
        #expect(try await decider(two, ask: "Freeze my pass for 3 months while I'm off sick")(.count, .number, "For how many months?") == .fill("3"))
        #expect(chooser.asked == 2)
        // Mutation: two decided counts the ask names alike, and the chooser picks neither: nil.
        let close = [DecidedFact("Adults", .equal, [.count(2)], source: .ask), DecidedFact("Children", .equal, [.count(2)], source: .ask)]
        #expect(try await decider(close, ask: "Two adults and two children", .count)(.count, .number, "How many?") == nil)
        #expect(chooser.asked == 3)
    }

    /// Pairs a decided fact with the label it shares when that's in view, else with the nearest at
    /// hand, the first: an answer read against another question's options.
    struct Nearest: Pairer {
        let name = "nearest"
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in
                let place = held.firstIndex { $0.label == fact.label } ?? 0
                return held.indices.map { $0 == place ? 0.9 : 0 } + [0.1]
            }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 0 } }
    }

    /// Marram's return form: its two questions, each a group of options under its own words.
    static func questions(_ spec: KitSpec) -> [OutlineHandlers.Choice] {
        spec.questions.filter { $0.style == .choice }.map { question in
            let choices = question.choices ?? []
            return OutlineHandlers.Choice(kind: .choice, options: choices, whens: choices.map { _ in nil }, heading: question.label)
        }
    }

    @Test("An answer to another of the page's questions never rules this one out: with the page's other groups in view it's theirs, and each group keeps its own answer; one whose own answer isn't offered still stops, and one with none is left as it was")
    func otherQuestionsInView() async throws {
        let file = try Self.clinic("marram-returns")
        let groups = Self.questions(file.site)
        try #require(groups.count == 2)
        let why = DecidedFact(groups[0].heading, .equal, [.option("Faulty")], source: .ask)
        let what = DecidedFact(groups[1].heading, .equal, [.option("Exchange")], source: .ask)
        func check(_ place: Int, _ decided: [DecidedFact], inView: Bool, without gone: String? = nil) async throws -> OutlineHandlers.Offered {
            var choice = groups[place]
            if inView { choice.beside = [groups[1 - place]] }
            if let gone, let out = choice.options.firstIndex(of: gone) {
                choice.options.remove(at: out)
                choice.whens.remove(at: out)
                choice.targets.remove(at: out)
            }
            return try await OfferedCheck(decided: decided, pairer: Nearest(), spec: file.site, calendar: file.calendar).check(choice)
        }
        // Each question's own answer, the other's in view.
        #expect(try await check(0, [why, what], inView: true) == .one(2))
        #expect(try await check(1, [why, what], inView: true) == .one(1))
        // Out of view, the other's answer is still the other's, by the site's record.
        #expect(try await check(0, [why, what], inView: false) == .one(2))
        #expect(try await check(1, [why, what], inView: false) == .one(1))
        // A group the ask answers nothing for is left as it was, never stopped.
        #expect(try await check(1, [why], inView: true) == .unchecked)
        #expect(try await check(1, [why], inView: false) == .unchecked)
        // Control: its own answer isn't offered, and it still stops, naming it.
        #expect(try await check(0, [why, what], inView: true, without: "Faulty") == .none("\(why.label) ="))
    }

    @Test("An answer to a question a later page asks is that question's: it never refuses this page's items, though it's paired with their names, nor one named like its answer; what's decided about the items still does")
    func aQuestionOnALaterPage() async throws {
        let file = try Self.clinic("tolliver-steps", in: "rehearsal")
        let spec = file.site
        let shifts = OutlineHandlers.Choice(kind: .choice, options: spec.items.map(\.name), whens: spec.items.map { _ in nil }, heading: "Open shifts", targets: spec.items.map { spec.path(.item, item: $0.id) })
        let doing = DecidedFact("What you're doing", .equal, [.option("Take this shift")], source: .ask)
        let give = DecidedFact("You give", .equal, [.option("Sunday early")], source: .ask)
        let short = DecidedFact("Length", .atMost, [.quantity(Decimal(string: "4.5")!, unit: "hours")], source: .ask)
        func check(_ decided: [DecidedFact], _ choice: OutlineHandlers.Choice) async throws -> OutlineHandlers.Offered {
            try await OfferedCheck(decided: decided, pairer: Nearest(), spec: spec, calendar: file.calendar).check(choice)
        }
        // Each pairs with the shift's name, the nearest at hand, and holds of none or of the wrong one.
        #expect(try await check([doing], shifts) == .unchecked)
        #expect(try await check([give], shifts) == .unchecked)
        let short45 = try #require(spec.items.firstIndex { $0.id == "tue-early" })
        #expect(try await check([doing, give, short], shifts) == .one(short45))
        // Control: the same words decided of the shift itself choose it, and a length none has refuses them all.
        #expect(try await check([doing, DecidedFact("Shift", .equal, [.text("Sunday early")], source: .ask)], shifts) == .one(1))
        let none = DecidedFact("Length", .atMost, [.quantity(3, unit: "hours")], source: .ask)
        #expect(try await check([doing, none], shifts) == .none("Length ≤"))
        // Another value under the question's label isn't the site's answer to it, and is read as anything decided is.
        #expect(try await check([DecidedFact("You give", .equal, [.text("Monday close")], source: .ask)], shifts) == .one(4))
        // On its own page each still decides, by the record's label and by the page's words alone; one not offered stops.
        var asked = Self.questions(spec)[0]
        #expect(try await check([doing, give], asked) == .one(2))
        asked.options.removeLast()
        asked.whens.removeLast()
        #expect(try await check([doing], asked) == .none("What you're doing ="))
        // A menu no record types, of a question's own words, is still that question's.
        let menu = OutlineHandlers.Choice(kind: .choice, options: ["Offer a swap", "Take back the offer"], whens: [nil, nil], heading: "Your request")
        #expect(try await check([doing], menu) == .none("What you're doing ="))
    }

    @Test("The handlers put the page's other groups beside each one they have checked, and the pick never sees them")
    func besideOnThePage() async throws {
        let file = try Self.clinic("marram-returns")
        let groups = Self.questions(file.site)
        let page = PageRead(origin: "http://\(file.site.host)", path: "/return", elements: groups.enumerated().flatMap { place, group in
            group.options.map { PageElement(kind: .option, text: $0, structure: PageStructure(group: place, legend: group.heading)) }
        })
        var seen: [OutlineHandlers.Choice] = [], picked: [OutlineHandlers.Choice] = []
        var deciders = OutlineHandlers.Deciders(pick: { picked.append($0); return OutlineHandlers.Pick(index: 0, by: .person) })
        deciders.offered = { seen.append($0); return .unchecked }
        let handlers = OutlineHandlers(list: try WordList(id: .probe, text: "return\n"), signInOrigin: nil, deciders: deciders)
        _ = try await handlers.run(on: page, site: StillSite(page))
        #expect(seen.map(\.heading) == groups.map(\.heading) && seen.map { $0.beside.map(\.heading) } == [[groups[1].heading], [groups[0].heading]])
        #expect(picked.count == 2 && picked.allSatisfy(\.beside.isEmpty))
    }

    @Test("The option-group pass reads each group on an ask's way: the right option known, the withheld answer stops, and an answer to the page's other question never rules one out, in view or not")
    func optionGroups() async throws {
        let file = try Self.clinic("marram-returns")
        let scenario = try #require(file.scenarios.first)
        let expects = try #require(scenario.ask.expects)
        let labels = Self.questions(file.site).map(\.heading)
        let answers = expects.compactMap(\.decided).filter { labels.contains($0.label) }
        let reads = try await OptionGroups.read(file.site, calendar: file.calendar, target: scenario.target, decided: answers, expects: expects, pairer: Nearest())
        let questions = reads.filter { $0.kind == .question }
        #expect(questions.map(\.right) == [[0], [0]] && questions.map(\.beside) == [1, 1] && questions.allSatisfy { $0.own && $0.another })
        #expect(questions.map(\.alone.name) == ["one", "one"] && questions.map(\.inView.name) == ["one", "one"] && questions.map(\.inView.left) == [[0], [0]])
        #expect(questions.map { $0.withheld?.stopped } == [true, nil])
    }
}
