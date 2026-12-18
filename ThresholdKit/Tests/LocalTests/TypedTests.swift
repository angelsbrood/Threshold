import Fields
import Foundation
@testable import Local
import Testing

/// Milestone 9, B1: grounded facts become A1's `DecidedFact`, each value in its type, with the
/// ask or the note's entry as its source; a time of day with no single day is held apart.
@Suite("Decided facts, typed")
struct TypedTests {
    static let zone = TimeZone(identifier: "Europe/London")!
    static let entry = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!

    static func kept(_ type: WrittenFact.ValueType, _ value: String, _ relation: WrittenFact.Relation = .equal, label: String = "Thing", note: Int? = nil) -> Grounding.Kept {
        Grounding.Kept(fact: WrittenFact(label: label, relation: relation, type: type, value: value, source: note.map { "note \($0 + 1)" } ?? "ask"), note: note)
    }

    static func instant(_ text: String) -> Date {
        let format = ISO8601DateFormatter()
        format.timeZone = zone
        format.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withDashSeparatorInDate]
        return format.date(from: text)!
    }

    @Test("Each type's value in A1's, the relation mapped, the source the ask or the note's entry")
    func values() {
        let kept = [Self.kept(.money, "60.00 USD", .atMost, label: "Maximum bid"), Self.kept(.count, "2"), Self.kept(.option, "S | M", .oneOf),
                    Self.kept(.duration, "90"), Self.kept(.yesNo, "no"), Self.kept(.quantity, "2.5 kg"), Self.kept(.text, "walnut desk", note: 0),
                    Self.kept(.window, "2026-12-14 to 2026-12-20", .within), Self.kept(.money, "1500.00 JPY")]
        let typed = Typed.decided(kept, entries: [Self.entry], zone: Self.zone)
        #expect(typed.unplaced.isEmpty)
        #expect(typed.decided.allSatisfy { $0.problem == nil })
        let held: [[Fact.Value]] = [
            [.money(Money(minorUnits: 6000, currency: "USD"))], [.count(2)], [.option("S"), .option("M")], [.duration(seconds: 5400)], [.yesNo(false)],
            [.quantity(Decimal(string: "2.5")!, unit: "kg")], [.text("walnut desk")],
            [.date(CalendarDay(year: 2026, month: 12, day: 14)!), .date(CalendarDay(year: 2026, month: 12, day: 20)!)],
            [.money(Money(minorUnits: 1500, currency: "JPY"))],
        ]
        #expect(typed.decided.map(\.values) == held.map { $0.map(DecidedFact.Value.held) })
        #expect(typed.decided.map(\.relation) == [.atMost, .equal, .oneOf, .equal, .equal, .equal, .equal, .within, .equal])
        #expect(typed.decided[6].source == .entry(Self.entry) && typed.decided[0].source == .ask)
    }

    @Test("A time of day is read on the one day decided, in the site's zone; with none, or two, it's a decided clock time")
    func times() {
        let day = Self.kept(.date, "2026-12-17", label: "Day")
        let start = Self.kept(.clock, "16:00", .atLeast, label: "Start time")
        let window = Self.kept(.window, "09:00 to 11:30", .within, label: "Time")
        let typed = Typed.decided([day, start, window], entries: [], zone: Self.zone)
        #expect(typed.unplaced.isEmpty)
        #expect(typed.decided[1].values == [.held(.time(Self.instant("2026-12-17T16:00:00"), zone: "Europe/London"))])
        #expect(typed.decided[2].values == [.held(.window(from: Self.instant("2026-12-17T09:00:00"), to: Self.instant("2026-12-17T11:30:00"), zone: "Europe/London"))])
        // A date and a time in one window's end needs no day fact.
        let ends = Typed.decided([Self.kept(.window, "2026-12-17 09:00 to 2026-12-17 11:00", .within)], entries: [], zone: Self.zone)
        #expect(ends.decided.count == 1 && ends.unplaced.isEmpty)
        // No day, or two: a time of day, A1's clock time, and a window of them two clock times.
        let alone = Typed.decided([start, window], entries: [], zone: Self.zone)
        #expect(alone.unplaced.isEmpty && alone.decided.map(\.values) == [[.clock(ClockTime(hour: 16, minute: 0)!)], [.clock(ClockTime(hour: 9, minute: 0)!), .clock(ClockTime(hour: 11, minute: 30)!)]])
        #expect(alone.decided.allSatisfy { $0.problem == nil })
        let two = Typed.decided([day, Self.kept(.date, "2026-12-18"), start], entries: [], zone: Self.zone)
        #expect(two.decided.count == 3 && two.unplaced.isEmpty && two.decided[2].values == [.clock(ClockTime(hour: 16, minute: 0)!)])
        // A note with no entry behind it can't be a source.
        #expect(Typed.decided([Self.kept(.text, "x", note: 3)], entries: [Self.entry], zone: Self.zone).unplaced.count == 1)
    }

    @Test("A morning on the decided day, read in the person's zone, holds against a 09:00 slot the site states in it; read in UTC it reads 8 hours off (P4b)")
    func theZone() throws {
        let person = TimeZone(identifier: "America/Los_Angeles")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = person
        let nine = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 9)))
        let slot = Fact.Value.window(from: nine, to: nine.addingTimeInterval(1800), zone: person.identifier)
        let facts = [Self.kept(.date, "2026-12-15", label: "Day"), Self.kept(.clock, "11:59", .atMost, label: "Time")]
        #expect(Rule.check(try #require(Typed.decided(facts, entries: [], zone: person).decided.last), against: slot) == .holds)
        #expect(Rule.check(try #require(Typed.decided(facts, entries: [], zone: Grounding.calendar.timeZone).decided.last), against: slot) == .fails)
        // The writer's today and the grounding's days are the person's: late evening is still that day.
        let evening = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 20)))
        #expect(Spec.decidedPrompt(ask: "x", notes: [], today: evening, site: nil, calendar: Grounding.calendar(in: person)).hasPrefix("Today: Wednesday 9 December 2026."))
        #expect(Spec.decidedPrompt(ask: "x", notes: [], today: evening, site: nil).hasPrefix("Today: Thursday 10 December 2026."))
        let thursday = Self.kept(.date, "2026-12-10", label: "Day").fact
        #expect(Grounding.grounded(thursday, in: "tomorrow", label: "Day", today: evening, calendar: Grounding.calendar(in: person)))
        #expect(!Grounding.grounded(thursday, in: "tomorrow", label: "Day", today: evening))
    }

    /// An option is a value from the routed site's own list (the planner, 2026-12-17): a written
    /// option with a value that is none of the site's option words is typed as text, the person's
    /// words, and counted; one in the site's words (folded) stays an option; a one-of stays one
    /// only when every value is the site's; with no site known, options stay options.
    @Test func aWrittenOptionOutsideTheSitesWordsIsText() {
        let site = ["30 miles", "60 miles", "Stalls", "Circle"]
        let kept = [Self.kept(.option, "30-mile", label: "Route"), Self.kept(.option, "stalls", label: "Seat"), Self.kept(.option, "downstairs", label: "Area"),
                    Self.kept(.option, "Stalls | Circle", .oneOf, label: "Seat"), Self.kept(.option, "Stalls | balcony", .oneOf, label: "Seat")]
        let typed = Typed.decided(kept, entries: [], zone: Self.zone, options: site)
        #expect(typed.unplaced.isEmpty && typed.optionsAsText == 3)
        #expect(typed.decided.map(\.values) == [[.held(.text("30-mile"))], [.held(.option("stalls"))], [.held(.text("downstairs"))],
                                                [.held(.option("Stalls")), .held(.option("Circle"))], [.held(.text("Stalls")), .held(.text("balcony"))]])
        let unknown = Typed.decided(kept, entries: [], zone: Self.zone)
        #expect(unknown.optionsAsText == 0 && unknown.decided.allSatisfy { $0.values.allSatisfy { if case .held(.option) = $0 { true } else { false } } })
        #expect(Typed.decided([Self.kept(.option, "Large")], entries: [], zone: Self.zone, options: []).decided.first?.values == [.held(.text("Large"))],
                "a site with no options of its own")
    }

    /// What the person rules out (milestone 9; the planner, 2026-12-17): a written "none of" is a
    /// decided `noneOf`, its values split as one of's, typed by the same rules (an option outside
    /// the site's words is the person's words), and never folded into another relation.
    @Test func aWrittenNoneOfIsDecidedNoneOf() {
        let kept = [Self.kept(.option, "rose", .noneOf, label: "Fragrance"), Self.kept(.option, "rose | jasmine", .noneOf, label: "Fragrance"),
                    Self.kept(.option, "musk", .noneOf, label: "Fragrance"), Self.kept(.count, "2", .noneOf, label: "Seats")]
        let typed = Typed.decided(kept, entries: [], zone: Self.zone, options: ["Rose", "Jasmine", "Lavender"])
        #expect(typed.unplaced.isEmpty && typed.decided.allSatisfy { $0.relation == .noneOf && $0.problem == nil })
        #expect(typed.decided.map(\.values) == [[.held(.option("rose"))], [.held(.option("rose")), .held(.option("jasmine"))], [.held(.text("musk"))], [.held(.count(2))]])
        #expect(typed.optionsAsText == 1)
        #expect(WrittenFact.Relation(rawValue: "none of") == .noneOf && WrittenFact.Relation.allCases.contains(.noneOf), "in the writer's closed set")
    }
}
