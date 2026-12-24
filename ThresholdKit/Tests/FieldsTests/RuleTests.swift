import Fields
import Foundation
import Testing

/// Milestone 9, B3: the rule's code half, each relation on the typed values; a held value off by
/// one step fails it.
@Suite("The rule: decided against held")
struct RuleTests {
    static let zone = "Europe/London"

    static func at(_ text: String) -> Date {
        let format = ISO8601DateFormatter()
        format.timeZone = TimeZone(identifier: zone)
        format.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withDashSeparatorInDate]
        return format.date(from: text)!
    }

    static func usd(_ cents: Int) -> Fact.Value { .money(Money(minorUnits: cents, currency: "USD")) }
    static func day(_ day: Int) -> Fact.Value { .date(CalendarDay(year: 2026, month: 12, day: day)!) }
    static func time(_ text: String) -> Fact.Value { .time(at(text), zone: zone) }

    static func check(_ relation: DecidedFact.Relation, _ values: [Fact.Value], _ held: Fact.Value) -> Rule.Outcome {
        Rule.check(DecidedFact("x", relation, values, source: .ask), against: held)
    }

    @Test("At most: the bid's $60 holds $60 and $59.99; $600 and $60.01 fail; another currency can't be compared")
    func atMost() {
        #expect(Self.check(.atMost, [Self.usd(6000)], Self.usd(6000)) == .holds)
        #expect(Self.check(.atMost, [Self.usd(6000)], Self.usd(5999)) == .holds)
        #expect(Self.check(.atMost, [Self.usd(6000)], Self.usd(60000)) == .fails)
        #expect(Self.check(.atMost, [Self.usd(6000)], Self.usd(6001)) == .fails)
        #expect(Self.check(.atMost, [Self.usd(6000)], .money(Money(minorUnits: 5000, currency: "GBP"))) == .incomparable)
        #expect(Self.check(.atMost, [Self.time("2026-12-17T09:00:00")], Self.time("2026-12-17T09:10:00")) == .fails, "a time outside the window")
        #expect(Self.check(.atMost, [Self.time("2026-12-17T09:00:00")], Self.time("2026-12-17T08:50:00")) == .holds)
    }

    @Test("At least: a start after 16:00 holds 16:00 and later, fails 15:59; a count of 2 or more fails 1")
    func atLeast() {
        #expect(Self.check(.atLeast, [Self.time("2026-12-17T16:00:00")], Self.time("2026-12-17T16:00:00")) == .holds)
        #expect(Self.check(.atLeast, [Self.time("2026-12-17T16:00:00")], Self.time("2026-12-17T15:59:00")) == .fails)
        #expect(Self.check(.atLeast, [.count(2)], .count(3)) == .holds)
        #expect(Self.check(.atLeast, [.count(2)], .count(1)) == .fails)
    }

    @Test("Equal: counts, an extra item's count, a day against a time's own day in its zone, folded text; other text is for the judgment")
    func equal() {
        #expect(Self.check(.equal, [.count(2)], .count(2)) == .holds)
        #expect(Self.check(.equal, [.count(2)], .count(3)) == .fails)
        #expect(Self.check(.equal, [Self.day(17)], Self.time("2026-12-17T23:30:00")) == .holds, "its day in its own zone")
        #expect(Self.check(.equal, [Self.day(17)], Self.time("2026-12-18T00:30:00")) == .fails)
        #expect(Self.check(.equal, [.party("Juno  Marsh")], .party("juno marsh")) == .holds)
        #expect(Self.check(.equal, [.party("Juno")], .party("Juno Marsh")) == .textDiffers, "the pairing's text judgment decides")
        #expect(Self.check(.equal, [.text("walnut desk")], .count(1)) == .textDiffers, "a decided text is judged by meaning against any held value")
        #expect(Self.check(.equal, [.text("after work")], .window(from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 3600), zone: "UTC")) == .textDiffers)
        #expect(Self.check(.equal, [.option("Large")], .count(1)) == .incomparable, "an option against a value that isn't words: by code, none")
        #expect(Self.check(.equal, [.option("Large")], .text("Small")) == .fails, "an option against a text: by code")
        // A typed value the code can't compare with a held text is judged by meaning there, when the
        // pairing offers it that text (the planner's fix to (2)); by type alone it has no place.
        let sailing = Fact.Value.text("Monday 08:15, Harbour to Isle")
        #expect(Self.check(.equal, [Self.day(14)], sailing) == .textDiffers)
        #expect(Rule.byType(DecidedFact("x", .equal, [Self.day(14)], source: .ask), against: sailing) == .incomparable)
        #expect(Self.check(.equal, [Self.day(14)], .party("Harbour Ferries")) == .incomparable, "a held text only")
        #expect(Self.check(.equal, [.yesNo(true)], .yesNo(false)) == .fails)
    }

    @Test("Spans are quantities (milestone 9): units that convert exactly compare (14 days, 2 weeks; 12 months, a year); weeks against months, nights against days, or a unit on one side only fail closed; each beside its mutation")
    func spans() {
        func q(_ amount: Decimal, _ unit: String) -> Fact.Value { .quantity(amount, unit: unit) }
        // 2 weeks against 2 months: no exact conversion, so incomparable, whatever the amounts.
        #expect(Self.check(.equal, [q(2, "weeks")], q(2, "months")) == .incomparable)
        #expect(Self.check(.equal, [q(2, "weeks")], q(2, "weeks")) == .holds, "the mutation: the same unit compares")
        // 2 months against 2 months holds; 3 months doesn't.
        #expect(Self.check(.equal, [q(2, "months")], q(2, "months")) == .holds)
        #expect(Self.check(.equal, [q(2, "months")], q(3, "months")) == .fails, "the mutation: another amount")
        #expect(Self.check(.equal, [q(1, "month")], q(1, "Months")) == .holds, "a unit's words folded")
        // 14 days against 2 weeks holds; 15 days doesn't; a year is 12 months.
        #expect(Self.check(.equal, [q(2, "weeks")], q(14, "days")) == .holds)
        #expect(Self.check(.equal, [q(2, "weeks")], q(15, "days")) == .fails, "the mutation: a day more")
        #expect(Self.check(.atMost, [q(2, "weeks")], q(10, "days")) == .holds)
        #expect(Self.check(.equal, [q(1, "year")], q(12, "months")) == .holds)
        #expect(Self.check(.equal, [q(3, "nights")], q(3, "days")) == .incomparable, "a stay's nights aren't its days")
        // A bare count against a decided quantity, either way round: a unit on one side only.
        #expect(Self.check(.equal, [q(2, "weeks")], .count(2)) == .incomparable)
        #expect(Self.check(.equal, [q(2, "months")], .count(2)) == .incomparable)
        #expect(Self.check(.equal, [.count(2)], q(2, "months")) == .incomparable)
        #expect(Self.check(.equal, [q(2, "months")], q(2, "months")) == .holds, "the mutation: the held span as a quantity")
        #expect(Rule.converted(1, from: "year", to: "months") == 12 && Rule.converted(2, from: "weeks", to: "months") == nil)
    }

    @Test("Lengths on the clock convert exactly (the planner's 20:50 of 2026-12-18): minutes, hours, days and weeks, as quantities or against a written duration; a night, a month or a unit on one side only fail closed")
    func lengths() {
        func q(_ amount: Decimal, _ unit: String) -> Fact.Value { .quantity(amount, unit: unit) }
        // A site's length in minutes against a decided length in hours, or days in hours.
        #expect(Self.check(.equal, [q(1, "hour")], q(60, "minutes")) == .holds)
        #expect(Self.check(.equal, [q(1, "hour")], q(61, "minutes")) == .fails, "the mutation: a minute more")
        #expect(Self.check(.equal, [q(1.5, "hours")], q(90, "Minutes")) == .holds)
        #expect(Self.check(.atMost, [q(2, "hours")], q(90, "minutes")) == .holds)
        #expect(Self.check(.atLeast, [q(2, "hours")], q(90, "minutes")) == .fails)
        #expect(Self.check(.equal, [q(1, "day")], q(24, "hours")) == .holds)
        #expect(Self.check(.equal, [q(2, "weeks")], q(14, "days")) == .holds, "spans of days still convert")
        // A written duration (seconds) against the site's quantity of minutes, either way round.
        #expect(Self.check(.equal, [.duration(seconds: 5400)], q(90, "minutes")) == .holds)
        #expect(Self.check(.equal, [.duration(seconds: 5400)], q(1.5, "hours")) == .holds)
        #expect(Self.check(.equal, [.duration(seconds: 5400)], q(91, "minutes")) == .fails, "the mutation: a minute more")
        #expect(Self.check(.atMost, [.duration(seconds: 3600)], q(45, "minutes")) == .holds)
        #expect(Self.check(.equal, [q(90, "minutes")], .duration(seconds: 5400)) == .holds)
        // No exact conversion: a night, a month, a unit the table doesn't hold, a bare number.
        #expect(Self.check(.equal, [.duration(seconds: 86400)], q(1, "night")) == .incomparable)
        #expect(Self.check(.equal, [.duration(seconds: 86400)], q(1, "month")) == .incomparable)
        #expect(Self.check(.equal, [q(1, "hour")], q(1, "night")) == .incomparable)
        #expect(Self.check(.equal, [.duration(seconds: 600)], q(10, "kg")) == .incomparable)
        #expect(Self.check(.equal, [.duration(seconds: 600)], .number(10)) == .incomparable)
        #expect(Self.check(.equal, [q(60, "minutes")], .count(60)) == .incomparable)
        #expect(Rule.converted(90, from: "minutes", to: "hours") == 1.5 && Rule.converted(1, from: "hour", to: "nights") == nil)
    }

    @Test("Lengths and weights convert by the system's own names and sizes (the planner's of 2026-12-24): one length in two units is one, a different one isn't; a name with two sizes, two measures or a unit on one side only fail closed")
    func measures() {
        func q(_ amount: Decimal, _ unit: String) -> Fact.Value { .quantity(amount, unit: unit) }
        #expect(Self.check(.equal, [q(3.65, "metres")], q(365, "cm")) == .holds)
        #expect(Self.check(.equal, [q(3.65, "metres")], q(366, "cm")) == .fails, "the mutation: a centimetre more")
        #expect(Self.check(.equal, [q(8000, "kilos")], q(8000, "Kilograms")) == .holds)
        #expect(Self.check(.equal, [q(8000, "kilos")], q(8, "kg")) == .fails)
        #expect(Self.check(.atMost, [q(2, "meters")], q(1999, "millimetres")) == .holds)
        #expect(Self.check(.atMost, [q(2, "meters")], q(2001, "mm")) == .fails)
        #expect(Self.check(.equal, [q(1, "foot")], q(12, "inches")) == .holds && Self.check(.equal, [q(1, "yard")], q(3, "feet")) == .holds)
        #expect(Self.check(.equal, [q(1, "mile")], q(1760, "yards")) == .holds && Self.check(.equal, [q(1, "mile")], q(1761, "yards")) == .fails)
        // The system rounds a pound's size and a stone's: 14 pounds are still one stone, both ways round a limit.
        for relation in [DecidedFact.Relation.equal, .atMost, .atLeast] {
            #expect(Self.check(relation, [q(1, "stone")], q(14, "pounds")) == .holds)
            #expect(Self.check(relation, [q(14, "lb")], q(1, "stone")) == .holds)
        }
        #expect(Self.check(.atMost, [q(1, "stone")], q(Decimal(string: "14.1")!, "pounds")) == .fails, "the mutation: a tenth of a pound more")
        #expect(Self.check(.equal, [q(1, "pound")], q(16, "ounces")) == .holds)
        // A ton is two weights, so it's only itself; a length is no weight; a sign and a bare number say no unit.
        #expect(Self.check(.equal, [q(2, "tons")], q(2, "tons")) == .holds && Self.check(.equal, [q(1, "ton")], q(907.185, "kg")) == .incomparable)
        #expect(Self.check(.equal, [q(2, "metres")], q(2, "kg")) == .incomparable && Self.check(.equal, [q(2, "metres")], q(2, "hours")) == .incomparable)
        #expect(Self.check(.equal, [q(3, "feet")], q(36, "″")) == .incomparable && Self.check(.equal, [q(3, "feet")], .number(3)) == .incomparable)
        // Two of one measure are alike, whatever they say; two measures code tells apart by nothing but their names may not be.
        func likeness(_ decided: Fact.Value, _ held: Fact.Value) -> Rule.Likeness { Rule.likeness(DecidedFact("x", .equal, [decided], source: .ask), to: held) }
        #expect(likeness(q(2, "metres"), q(9, "feet")) == .same && likeness(q(2, "metres"), q(2, "kg")) == .perhaps && likeness(q(2, "weeks"), q(2, "metres")) == .perhaps)
        #expect(Rule.converted(3.65, from: "metres", to: "cm") == 365 && Rule.converted(8000, from: "kilos", to: "kg") == 8000 && Rule.converted(1, from: "metre", to: "kg") == nil)
    }

    @Test("Within: a window holds a time or a window that starts in it; two days hold a time on either; a held window by its start")
    func within() {
        let window = Fact.Value.window(from: Self.at("2026-12-17T09:00:00"), to: Self.at("2026-12-17T11:00:00"), zone: Self.zone)
        #expect(Self.check(.within, [window], Self.time("2026-12-17T10:30:00")) == .holds)
        #expect(Self.check(.within, [window], Self.time("2026-12-17T11:30:00")) == .fails)
        #expect(Self.check(.within, [window], .window(from: Self.at("2026-12-17T09:30:00"), to: Self.at("2026-12-17T10:30:00"), zone: Self.zone)) == .holds)
        #expect(Self.check(.within, [window], .window(from: Self.at("2026-12-17T10:30:00"), to: Self.at("2026-12-17T11:30:00"), zone: Self.zone)) == .holds, "a held window by its start")
        #expect(Self.check(.within, [window], .window(from: Self.at("2026-12-17T08:30:00"), to: Self.at("2026-12-17T09:30:00"), zone: Self.zone)) == .fails, "a start outside")
        #expect(Self.check(.atLeast, [Self.time("2026-12-17T09:00:00")], .window(from: Self.at("2026-12-17T08:30:00"), to: Self.at("2026-12-17T09:30:00"), zone: Self.zone)) == .fails, "at least, by the start")
        #expect(Self.check(.within, [Self.day(14), Self.day(20)], Self.time("2026-12-20T15:00:00")) == .holds)
        #expect(Self.check(.within, [Self.day(14), Self.day(20)], Self.time("2026-12-21T09:00:00")) == .fails)
        #expect(Self.check(.within, [Self.day(17)], Self.day(17)) == .holds)
        #expect(Self.check(.within, [Self.usd(1000), Self.usd(2000)], Self.usd(2500)) == .fails)
    }

    @Test("A period's end is held to a booked window's end, on the day its last moment falls; an offered time says no end; a day or a time is itself")
    func anEnd() {
        func window(_ from: String, _ to: String) -> Fact.Value { .window(from: Self.at(from), to: Self.at(to), zone: Self.zone) }
        func ends(_ value: DecidedFact.Value, _ held: Fact.Value) -> Rule.Outcome { Rule.check(DecidedFact("Stay, to", .equal, values: [value], source: .ask, isEnd: true), against: held) }
        let day = DecidedFact.Value.held(Self.day(17)), ten = DecidedFact.Value.clock(ClockTime("22:00")!), instant = DecidedFact.Value.held(Self.time("2026-12-17T22:00:00"))
        for value in [day, ten, instant] {
            #expect(ends(value, window("2026-12-15T18:00:00", "2026-12-17T22:00:00")) == .holds)
            #expect(ends(value, window("2026-12-17T22:00:00", "2026-12-18T09:00:00")) == .fails, "its start isn't its end")
            #expect(ends(value, window("2026-12-17T22:00:00", "2026-12-17T22:00:00")) == .incomparable, "a start alone")
        }
        // To midnight: the 17th, whole, or a stay that leaves on the 18th. No day is met or missed, and a time still is.
        for to in ["2026-12-17T00:00:00", "2026-12-18T00:00:00"] { #expect(ends(day, window("2026-12-15T00:00:00", to)) == .incomparable) }
        #expect(ends(.clock(ClockTime("00:00")!), window("2026-12-17T18:00:00", "2026-12-18T00:00:00")) == .holds && ends(ten, window("2026-12-17T18:00:00", "2026-12-18T00:00:00")) == .fails)
        #expect(ends(day, Self.day(17)) == .holds && ends(day, Self.day(18)) == .fails && ends(ten, Self.time("2026-12-17T22:00:00")) == .holds)
        // A limit that isn't a period's end goes by the start, as before: an arrival "before nine" meets a slot of 08:00 to 11:00.
        #expect(Rule.check(DecidedFact("Arrival", .atMost, values: [.clock(ClockTime("09:00")!)], source: .ask), against: window("2026-12-17T08:00:00", "2026-12-17T11:00:00")) == .holds)
        // Its day isn't told, but the page does say when it ends: it's no page without a place for that, which would go on without a word.
        let end = DecidedFact("Stay, to", .equal, values: [day], source: .ask, isEnd: true)
        #expect(Rule.likeness(end, to: window("2026-12-15T00:00:00", "2026-12-18T00:00:00")) == .same && Rule.likeness(end, to: window("2026-12-17T22:00:00", "2026-12-17T22:00:00")) == .none)
        #expect(DecidedFact("Seats", .equal, values: [.held(.count(2))], source: .ask, isEnd: true).problem != nil && DecidedFact("Stay, to", .atMost, values: [day], source: .ask, isEnd: true).problem != nil)
    }

    @Test("A length decided against a booked window is held to the window's own length; an offered time, a start alone, has none")
    func lengthOfAWindow() {
        func q(_ amount: Decimal, _ unit: String) -> Fact.Value { .quantity(amount, unit: unit) }
        func window(_ minutes: Double) -> Fact.Value { .window(from: Self.at("2026-12-17T09:00:00"), to: Self.at("2026-12-17T09:00:00").addingTimeInterval(minutes * 60), zone: Self.zone) }
        #expect(Self.check(.equal, [.duration(seconds: 7200)], window(120)) == .holds)
        #expect(Self.check(.equal, [.duration(seconds: 7200)], window(60)) == .fails)
        #expect(Self.check(.atLeast, [q(1, "hour")], window(45)) == .fails)
        #expect(Self.check(.within, [.duration(seconds: 3600), .duration(seconds: 7200)], window(90)) == .holds)
        #expect(Self.check(.equal, [.duration(seconds: 7200)], window(0)) == .incomparable)
        // A stay's nights are the midnights in it, whatever its hours; a time on one day has none.
        #expect(Self.check(.equal, [q(2, "nights")], window(2880)) == .holds && Self.check(.equal, [q(3, "nights")], window(2880)) == .fails)
        #expect(Self.check(.equal, [q(1, "night")], window(12 * 60 + 60 * 9)) == .holds && Self.check(.atLeast, [q(1, "night")], window(120)) == .incomparable)
        #expect(Self.check(.atMost, [q(2, "nights")], window(3 * 1440)) == .fails)
        // By the days where the booking is, whatever day it is where this runs.
        let far = Fact.Value.window(from: Self.at("2026-12-17T10:00:00"), to: Self.at("2026-12-17T21:00:00"), zone: "Pacific/Auckland")
        #expect(Self.check(.equal, [q(1, "night")], far) == .holds)
        // Held as whole days, to a midnight: two nights, or three that leave on the 20th.
        let days = Fact.Value.window(from: Self.at("2026-12-17T00:00:00"), to: Self.at("2026-12-20T00:00:00"), zone: Self.zone)
        #expect(Self.check(.equal, [q(2, "nights")], days) == .incomparable && Self.check(.equal, [q(3, "nights")], days) == .incomparable)
        // It has nights all the same, so it's no page without a place for them, which would go on without a word.
        #expect(Rule.likeness(DecidedFact("x", .equal, [q(5, "nights")], source: .ask), to: days) == .same && Rule.likeness(DecidedFact("x", .equal, [q(5, "nights")], source: .ask), to: window(0)) == .none)
    }

    @Test("Values code can't compare may still be one measure: two currencies and two units of time are, a bare number beside a unit may be, a count and a day aren't (review 1, 2026-12-23)")
    func likeness() {
        func like(_ decided: Fact.Value, _ held: Fact.Value) -> Rule.Likeness { Rule.likeness(DecidedFact("x", .equal, [decided], source: .ask), to: held) }
        func q(_ amount: Decimal, _ unit: String) -> Fact.Value { .quantity(amount, unit: unit) }
        #expect(like(Self.usd(6000), .money(Money(minorUnits: 6000, currency: "GBP"))) == .same)
        for (decided, held) in [(q(6, "weeks"), q(6, "months")), (q(4, "nights"), q(4, "days")), (.duration(seconds: 600), q(1, "month")), (q(1, "night"), .duration(seconds: 86400)), (q(2, "kg"), q(3, "KG"))] {
            #expect(like(decided, held) == .same, "\(decided.shown), \(held.shown)")
        }
        for (decided, held) in [(q(2, "weeks"), Fact.Value.count(2)), (.count(2), q(2, "months")), (.number(2), q(2, "kg")), (q(30, "miles"), q(3, "pairs")), (q(30, "miles"), q(3, "days")), (.duration(seconds: 600), q(10, "kg"))] {
            #expect(like(decided, held) == .perhaps, "\(decided.shown), \(held.shown)")
        }
        for (decided, held) in [(Fact.Value.count(2), Self.day(17)), (Self.usd(200), .count(2)), (.text("two"), .count(2)), (.duration(seconds: 600), .number(10)), (.yesNo(true), .count(1))] {
            #expect(like(decided, held) == .none, "\(decided.shown), \(held.shown)")
        }
        // Several values are as like as the nearest of them; a time of day is like no number.
        #expect(Rule.likeness(DecidedFact("x", .within, [Self.usd(1000), Self.usd(2000)], source: .ask), to: .money(Money(minorUnits: 1500, currency: "EUR"))) == .same)
        #expect(Rule.likeness(DecidedFact("x", .equal, values: [.clock(ClockTime(hour: 9, minute: 0)!)], source: .ask), to: .count(9)) == .none)
    }

    @Test("A time of day decided with no day: the held time's own time of day in its zone, at least, at most, within")
    func clock() {
        let four = ClockTime(hour: 16, minute: 0)!, nine = ClockTime(hour: 9, minute: 0)!, eleven = ClockTime(hour: 11, minute: 0)!
        func check(_ relation: DecidedFact.Relation, _ values: [ClockTime], _ held: Fact.Value) -> Rule.Outcome {
            Rule.check(DecidedFact("Time", relation, values: values.map(DecidedFact.Value.clock), source: .ask), against: held)
        }
        #expect(check(.atLeast, [four], Self.time("2026-12-18T16:30:00")) == .holds)
        #expect(check(.atLeast, [four], Self.time("2026-12-18T15:59:00")) == .fails)
        #expect(check(.atMost, [four], Self.time("2026-12-18T15:59:00")) == .holds)
        #expect(check(.within, [nine, eleven], Self.time("2026-12-19T10:00:00")) == .holds)
        #expect(check(.within, [nine, eleven], Self.time("2026-12-19T11:30:00")) == .fails)
        #expect(check(.equal, [four], .count(16)) == .incomparable, "a time of day against anything but a time")
        #expect(check(.atLeast, [four], .text("Late afternoon")) == .textDiffers, "or a held text, by meaning")
    }

    @Test("One of: any value that holds; none, fails; a text off by more than folding goes to the judgment of meaning, an option doesn't")
    func oneOf() {
        #expect(Self.check(.oneOf, [.option("41"), .option("42")], .option("42")) == .holds)
        #expect(Self.check(.oneOf, [.option("41"), .option("42")], .option("43")) == .fails, "an option is checked by code")
        #expect(Self.check(.oneOf, [.text("a window seat"), .text("an aisle seat")], .option("Seat 14A, window")) == .textDiffers)
        #expect(Self.check(.equal, [.option("Large")], .option("Small")) == .fails)
        #expect(Self.check(.equal, [.text("large")], .option("Large, 500 ml")) == .textDiffers, "a decided text against a held option: by meaning")
        #expect(Self.check(.oneOf, [.count(1), .count(2)], .count(3)) == .fails)
        #expect(Self.check(.oneOf, [Self.day(17), Self.day(18)], Self.time("2026-12-18T10:00:00")) == .holds)
    }

    @Test("None of, one of's mirror: a held value equal to any value fails, one that is none of them holds; a text off by more than folding goes to the judgment of meaning; one it can't compare fails closed")
    func noneOf() {
        #expect(Self.check(.noneOf, [.option("rose")], .option("Rose")) == .fails, "the excluded option, by code, folded")
        #expect(Self.check(.noneOf, [.option("rose")], .option("Lavender")) == .holds)
        #expect(Self.check(.noneOf, [.option("rose"), .option("jasmine")], .option("Jasmine")) == .fails)
        #expect(Self.check(.noneOf, [.count(2)], .count(3)) == .holds)
        #expect(Self.check(.noneOf, [Self.day(18)], Self.time("2026-12-18T10:00:00")) == .fails, "a day against a time's own day")
        #expect(Self.check(.noneOf, [.text("rose")], .text("Rose-scented hand cream")) == .textDiffers)
        #expect(Self.check(.noneOf, [.count(2)], Self.day(18)) == .incomparable)
        #expect(Self.check(.noneOf, [.count(2), Self.day(18)], .count(3)) == .incomparable, "values of two types aren't well formed")
        #expect(DecidedFact("x", .noneOf, [], source: .ask).problem == "none of takes one value or more")
        #expect(DecidedFact.Relation.noneOf.symbol == "none of")
    }

    @Test("A day of the week ruled out by its name is every such day, in the held time's own zone; the name says nothing of a value with no day")
    func noneOfADay() {
        // Friday the 18th, and the Friday after it.
        for held in [Self.day(18), Self.day(25), Self.time("2026-12-18T10:00:00")] { #expect(Self.check(.noneOf, [.text("Friday")], held) == .fails) }
        for held in [Self.day(17), Self.time("2026-12-19T10:00:00")] { #expect(Self.check(.noneOf, [.text("friday")], held) == .holds) }
        #expect(Self.check(.noneOf, [.text("Monday"), .text("Friday")], Self.day(25)) == .fails && Self.check(.noneOf, [.text("Monday"), .text("Friday")], Self.day(24)) == .holds)
        // Other words, a value with no day, and any other relation are read as before.
        #expect(Self.check(.noneOf, [.text("Fridays")], Self.day(18)) == .textDiffers && Self.check(.noneOf, [.text("Friday")], .text("Friday club")) == .textDiffers)
        #expect(Self.check(.equal, [.text("Friday")], Self.day(18)) == .textDiffers)
    }

    @Test("A decided fact or held value that isn't well formed can't be checked")
    func malformed() {
        #expect(Rule.check(DecidedFact("x", .atMost, [.text("cheap")], source: .ask), against: .text("cheap")) == .incomparable)
        #expect(Self.check(.equal, [.count(1)], .count(-1)) == .incomparable)
    }
}
