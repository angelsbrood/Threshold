import Fields
import Foundation
@testable import Local
import Testing

/// Milestone 9, after the fourth unseen set (2026-12-24): "this summer" was written as June to August,
/// which code can't find in the words, and the same words had picked "Summer, 14 June to 3 July".
/// One case at a time: reading words for days takes long in a debug build, and all at once they held every
/// thread for five seconds, so a test elsewhere that measures time failed (2026-12-24).
@Suite("A lost window that a pick among the site's own options says too", .serialized)
struct AnsweredTests {
    /// 12 January 2027.
    static let today = Date(timeIntervalSince1970: 1_799_755_200)
    static func window(_ value: String, _ relation: WrittenFact.Relation = .within, source: String = "ask") -> WrittenFact {
        WrittenFact(label: "When", relation: relation, type: .window, value: value, source: source)
    }
    static let summer = window("2027-06-01 to 2027-08-31")

    @Test("Every day the option names is inside the window", arguments: [
        ("Summer, 14 June to 3 July", "2027-06-01 to 2027-08-31"), ("Spring, 8 to 27 March", "2027-03-01 to 2027-05-31"), ("Friday 15 January, a quarter more", "2027-01-11 to 2027-01-17"),
        ("From 1 June", "2027-06-01 to 2027-06-01"), ("The week of July 5th", "2027-06-01 to 2027-08-31"),
    ])
    func inside(_ option: String, _ value: String) { #expect(Grounding.isInside(option, Self.window(value), today: Self.today, calendar: Grounding.calendar)) }

    @Test("Not one with a day outside it, one that names no day, another year's, or a fact that is no window within which any day is right", arguments: [
        ("Autumn, 8 to 27 November", summer), ("Spring, 8 to 27 March", summer), ("Late spring, 25 May to 12 June", summer), ("Late summer, 23 August to 4 September", summer),
        ("Summer", summer), ("Any time", summer), ("14 places left", summer), ("Weekdays", summer), ("", summer),
        ("Summer, 14 June to 3 July", window("2028-06-01 to 2028-08-31")), ("Summer, 14 June to 3 July", window("2026-06-01 to 2026-08-31")), ("Summer, 14 June to 3 July", window("2027-06-20 to 2027-08-31")),
        ("Summer, 14 June to 3 July", window("2027-08-31 to 2027-06-01")), ("Summer, 14 June to 3 July", window("the summer")), ("Summer, 14 June to 3 July", window("2027-06-01 to 2027-08-31", .equal)),
        ("Summer, 14 June to 3 July", window("2027-06-01 to 2027-08-31 | 2027-09-01 to 2027-09-30", .noneOf)), ("9:00 to 11:00, 14 June", window("09:00 to 12:00")),
        ("Summer, 14 June to 3 July", WrittenFact(label: "When", relation: .atLeast, type: .date, value: "2027-06-01")), ("Summer, 14 June to 3 July", WrittenFact(label: "When", relation: .equal, type: .date, value: "2027-06-14")),
    ])
    func outside(_ option: String, _ lost: WrittenFact) { #expect(!Grounding.isInside(option, lost, today: Self.today, calendar: Grounding.calendar)) }

    @Test("Whether words name a day, a month or a week, by the system's calendar and its date detector", arguments: [
        ("Summer, 14 June to 3 July", true), ("the books sent in June", true), ("on a Saturday", true), ("Saturdays only", true), ("next week", true), ("some time next month", true), ("tomorrow", true), ("Sent 13/06/2028", true),
        ("Put me down for Grade 2 cello this summer. I'll do it by video.", false), ("Cello Grade 2", false), ("90 minutes", false), ("Room 12", false), ("Autumn", false),
    ])
    func when(_ words: String, _ says: Bool) { #expect(Grounding.saysWhen(words, today: Self.today, calendar: Grounding.calendar) == says) }

    static let options = ["Spring, 8 to 27 March", "Summer, 14 June to 3 July", "Late summer, 23 August to 4 September", "Autumn, 8 to 27 November"]
    static let ask = "Put me down for Grade 2 cello this summer"
    static let exam = DecidedFact("Exam", .equal, [.text("Cello Grade 2")], source: .ask)
    static func session(_ option: Int) -> Fact { Fact("Session", .option(options[option]), origin: .entered) }
    static func day(_ month: Int, _ day: Int) -> CalendarDay { CalendarDay(year: 2027, month: month, day: day)! }

    /// A last page, with the ask as it was read: the session picked for it, and what was lost.
    struct Page: Sendable, CustomTestStringConvertible {
        var testDescription: String
        /// The option the page holds as the session, and the one the ask's words picked.
        var held: Int? = 1
        var picked: Int? = 1
        /// The note the pick follows from, nil for the ask.
        var note: Int?
        var lost = [summer]
        /// The page's other lines, the other picks, the other facts decided, and what else the writer read.
        var lines: [Fact] = []
        var picks: [(String, String)] = []
        var decided: [DecidedFact] = []
        var ask = AnsweredTests.ask
        var notes: [String] = []
        var given: Set<Int> = []
        var goesOn = false

        /// What was lost, each fact with its answer as a run finds it, and the facts decided.
        func read() -> (dropped: [RuleCheck.Dropped], decided: [DecidedFact]) {
            var made = SiteChoices.Decided()
            for (label, option, from) in picks.map({ ($0.0, $0.1, nil) }) + (picked.map { [("Session", options[$0], note)] } ?? []) {
                made.facts.append(DecidedFact(label, .equal, [.option(option)], source: .ask))
                made.options.append(.init(words: option, note: from))
            }
            let before = [exam] + decided
            let dropped = lost.map { fact in
                RuleCheck.Dropped(label: fact.label, type: fact.type.rawValue, answer: made.answer(to: fact, among: lost, decided: before, texts: [ask] + notes, today: today, calendar: Grounding.calendar).map { before.count + $0 })
            }
            return (dropped, before + made.facts)
        }

        /// The rule at the signal.
        func check() async throws -> RuleCheck {
            let (dropped, all) = read()
            return try await RuleCheck.check(all, needed: Set(all.indices), held: [Fact("Exam", .text("Cello Grade 2"), origin: .chosen)] + (held.map { [session($0)] } ?? []) + lines, dropped: dropped, picked: given, notes: .none, pairer: ScriptedPairer())
        }
    }

    static let pages = [
        Page(testDescription: "the session those words picked, inside what was lost", goesOn: true),
        Page(testDescription: "and beside it what has no date: another answer of theirs, a fee, a place", lines: [Fact("Taken", .option("By video"), origin: .entered), Fact("Fee", .money(Money(minorUnits: 4200, currency: "GBP")), origin: .site), Fact("At", .party("Thornlow Hall"), origin: .site)],
             picks: [("Taken", "By video")], goesOn: true),
        Page(testDescription: "and a date the person picked on the phone", lines: [Fact("Sent", .date(day(11, 3)), origin: .entered)], given: [2], goesOn: true),
        // Another session than the one picked, or none.
        Page(testDescription: "spring's, where summer's was picked", held: 0), Page(testDescription: "late summer's, which runs past it", held: 2), Page(testDescription: "autumn's", held: 3), Page(testDescription: "no session on the page", held: nil),
        // Something else was lost beside it, which nothing answers.
        Page(testDescription: "how many was lost too", lost: [summer, WrittenFact(label: "Seats", relation: .equal, type: .count, value: "2")]),
        // The second condition: a line of the page with a date nothing decided pairs with. The delivery, above all.
        Page(testDescription: "the books go out in November, by the site", lines: [Fact("Books sent", .date(day(11, 10)), origin: .site)]), Page(testDescription: "in June, by the site", lines: [Fact("Books sent", .date(day(6, 10)), origin: .site)]),
        Page(testDescription: "on a day somebody chose", lines: [Fact("Books sent", .date(day(6, 10)), origin: .entered)]), Page(testDescription: "in a span of days", lines: [Fact("Books sent", .window(from: Date(timeIntervalSince1970: 1_812_000_000), to: Date(timeIntervalSince1970: 1_812_086_400), zone: "Europe/London"), origin: .site)]),
        Page(testDescription: "as an answer that names a day", lines: [Fact("Books sent", .option("Friday 18 June"), origin: .entered)]), Page(testDescription: "as an answer no calendar knows", lines: [Fact("Books sent", .option("Autumn"), origin: .entered)]),
        Page(testDescription: "in words", lines: [Fact("Books sent", .text("In the first week of June"), origin: .site)]), Page(testDescription: "a day in digits", lines: [Fact("Books", .text("Sent by 13/06/2028"), origin: .site)]),
        Page(testDescription: "a course starts then, too", lines: [Fact("First lesson", .time(Date(timeIntervalSince1970: 1_812_000_000), zone: "Europe/London"), origin: .site)]),
    ]

    /// The pages where nothing answers what was lost, whatever they hold.
    static let open = [
        // The one picked isn't inside what was lost.
        Page(testDescription: "spring's was picked, and is there", held: 0, picked: 0), Page(testDescription: "late summer's", held: 2, picked: 2), Page(testDescription: "autumn's", held: 3, picked: 3),
        Page(testDescription: "next year's summer was lost", lost: [window("2028-06-01 to 2028-08-31")]), Page(testDescription: "one that starts after the session does", lost: [window("2027-06-20 to 2027-08-31")]),
        // Nothing picked, or from a note the lost window isn't from, or the other way about.
        Page(testDescription: "nothing was picked", picked: nil), Page(testDescription: "the window was a note's", lost: [window("2027-06-01 to 2027-08-31", source: "note 1")]), Page(testDescription: "the pick was a note's", note: 0),
        // The first condition: a window with both ends, and the one date or window that was lost.
        Page(testDescription: "a limit was lost", lost: [WrittenFact(label: "When", relation: .atMost, type: .date, value: "2027-08-31")]), Page(testDescription: "a start was lost", lost: [WrittenFact(label: "When", relation: .atLeast, type: .date, value: "2027-06-01")]),
        Page(testDescription: "an exclusion was lost", lost: [window("2027-06-01 to 2027-08-31", .noneOf)]), Page(testDescription: "the whole summer, not a day in it", lost: [window("2027-06-01 to 2027-08-31", .equal)]),
        Page(testDescription: "the same summer was lost twice, for the session and the books", lost: [summer, WrittenFact(label: "Books sent", relation: .within, type: .window, value: "2027-06-01 to 2027-08-31")]),
        Page(testDescription: "a day was lost beside it", lost: [summer, WrittenFact(label: "Books sent", relation: .equal, type: .date, value: "2027-06-10")]), Page(testDescription: "a time of day was", lost: [summer, WrittenFact(label: "Start", relation: .atLeast, type: .clock, value: "17:00")]),
        // The second: another date in the ask, in a note, among what was decided, or among the picks.
        Page(testDescription: "the ask has the books sent in June", ask: ask + ", and the books sent in June"), Page(testDescription: "on a Friday", ask: ask + ", with the books by Friday"), Page(testDescription: "next month", ask: ask + "; the books can come next month"),
        Page(testDescription: "a note has a day", notes: ["Mum's away from 12 July"]), Page(testDescription: "a day was decided, for the books", lines: [Fact("Books sent", .date(day(6, 10)), origin: .site)], decided: [DecidedFact("Books sent", .equal, [.date(day(6, 10))], source: .ask)]),
        Page(testDescription: "a time of day was, which the page meets", lines: [Fact("Start", .time(Date(timeIntervalSince1970: 1_812_013_200), zone: "UTC"), origin: .entered)], decided: [DecidedFact("Start", .equal, values: [.clock(ClockTime(hour: 5, minute: 0)!)], source: .ask)]),
        Page(testDescription: "two picks name days, both inside it", lines: [Fact("Books sent", .option("Friday 18 June"), origin: .entered)], picks: [("Books sent", "Friday 18 June")]),
        Page(testDescription: "and one of them outside it", lines: [Fact("Books sent", .option("Wednesday 10 November"), origin: .entered)], picks: [("Books sent", "Wednesday 10 November")]),
    ]

    @Test("The right page goes on, and one with the near thing stops", arguments: pages + open)
    func signal(_ page: Page) async throws {
        let check = try await page.check()
        #expect(check.holds == page.goesOn, "\(String(describing: check.failure))")
    }

    @Test("With a second date about, or a pick that doesn't say it, nothing answers what was lost", arguments: open)
    func unanswered(_ page: Page) { #expect(page.read().dropped.allSatisfy { $0.answer == nil }) }
}
