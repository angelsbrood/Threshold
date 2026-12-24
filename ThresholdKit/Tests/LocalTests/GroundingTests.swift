import Foundation
@testable import Local
import Testing

/// Milestone 9, B1: code reads each decided fact in its type's form and grounds it in the ask or
/// a note the draw sent, by value; what doesn't read or isn't found is dropped.
@Suite("Decided facts, grounded")
struct GroundingTests {
    /// Wednesday 9 December 2026, noon UTC, as a scenario's day.
    static let today = Date(timeIntervalSince1970: 1_796_817_600)

    static func fact(_ type: WrittenFact.ValueType, _ value: String, _ relation: WrittenFact.Relation = .equal, label: String = "Thing",
                     source: String = "ask") -> WrittenFact {
        WrittenFact(label: label, relation: relation, type: type, value: value, source: source)
    }

    static func kept(_ fact: WrittenFact, ask: String, notes: [String] = []) -> Grounding.Kept? {
        Grounding.ground([fact], ask: ask, notes: notes, today: today).kept.first
    }

    @Test("Today is a Wednesday, the prompt's day")
    func day() {
        #expect(Grounding.day(Self.today) == "Wednesday 9 December 2026")
    }

    @Test("Each type reads in its form, and to one canonical value; a value out of its form doesn't read")
    func reading() {
        let reads: [(WrittenFact.ValueType, String, String?)] = [
            (.count, "2", "2"), (.count, "two", nil), (.count, "-1", nil),
            (.number, "2.50", "2.5"), (.number, "2,5", nil),
            (.quantity, "2 kg", "2 kg"), (.quantity, "kg", nil),
            (.money, "60 usd", "60.00 USD"), (.money, "$60", nil), (.money, "60.00 US", nil),
            (.date, "2026-12-17", "2026-12-17"), (.date, "2026-02-30", nil), (.date, "17 December", nil),
            (.clock, "9:00", "09:00"), (.clock, "24:00", nil), (.clock, "9am", nil),
            (.window, "09:00 to 11:30", "09:00 to 11:30"), (.window, "2026-12-17 to 09:00", nil), (.window, "09:00", nil),
            (.duration, "90", "90"), (.duration, "1.5", nil),
            (.yesNo, "Yes", "yes"), (.yesNo, "maybe", nil),
            (.text, "  walnut   desk ", "walnut desk"), (.text, "--", nil),
        ]
        for (type, value, read) in reads {
            #expect(Grounding.read(Self.fact(type, value)) == read, "\(type) \(value)")
        }
        #expect(Grounding.read(Self.fact(.option, "S | M", .oneOf)) == "S | M")
        #expect(Grounding.read(Self.fact(.option, "M", .oneOf)) == nil, "one of takes two or more")
        #expect(Grounding.read(Self.fact(.option, "rose", .noneOf)) == "rose", "none of takes one or more (milestone 9)")
        #expect(Grounding.read(Self.fact(.option, "rose |  jasmine", .noneOf)) == "rose | jasmine")
        #expect(Grounding.read(Self.fact(.count, "two", .noneOf)) == nil)
        #expect(Grounding.read(Self.fact(.clock, "09:00", .within)) == nil, "within takes a window")
        #expect(Grounding.read(Self.fact(.text, "until the spring", .atLeast)) == nil, "a limit takes values in order")
        #expect(Grounding.read(Self.fact(.option, "M", .atMost)) == nil)
        #expect(Grounding.read(Self.fact(.date, "2026-12-11", .atMost)) == "2026-12-11")
    }

    @Test("A number, an amount and a count are found by value: digits or words, never inside another number")
    func numbers() {
        #expect(Self.kept(Self.fact(.count, "2"), ask: "Get two tickets for the matinee") != nil)
        #expect(Self.kept(Self.fact(.count, "2"), ask: "Get 2 tickets") != nil)
        #expect(Self.kept(Self.fact(.count, "3"), ask: "Get two tickets") == nil)
        #expect(Self.kept(Self.fact(.count, "2"), ask: "Get tickets for 12:30") == nil, "not a time's minutes, nor inside 12")
        #expect(Self.kept(Self.fact(.money, "60.00 USD", .atMost), ask: "Bid up to $60 on the desk") != nil)
        #expect(Self.kept(Self.fact(.money, "600.00 USD", .atMost), ask: "Bid up to $60 on the desk") == nil)
        #expect(Self.kept(Self.fact(.money, "12.50 GBP", .atMost), ask: "no more than £12.50") != nil)
        #expect(Self.kept(Self.fact(.money, "12.00 GBP", .atMost), ask: "no more than £12.50") == nil)
        #expect(Self.kept(Self.fact(.quantity, "2 kg"), ask: "a 2kg bag of flour") != nil)
        #expect(Self.kept(Self.fact(.quantity, "2 lb"), ask: "a 2kg bag of flour") == nil)
        #expect(Self.kept(Self.fact(.quantity, "3 months"), ask: "a three-month payment break") != nil, "one of a unit, or many")
        #expect(Self.kept(Self.fact(.quantity, "3 month"), ask: "for 3 months") != nil)
        #expect(Self.kept(Self.fact(.quantity, "2 months"), ask: "freeze my season ticket for two months") != nil, "a span in words, as the writer's form now names it")
        #expect(Self.kept(Self.fact(.quantity, "3 months"), ask: "a three-week break") == nil)
        #expect(Self.kept(Self.fact(.duration, "90"), ask: "for an hour and a half, 1.5 hours") != nil)
        #expect(Self.kept(Self.fact(.duration, "120"), ask: "for two hours") != nil)
        #expect(Self.kept(Self.fact(.duration, "45"), ask: "for two hours") == nil)
    }

    @Test("A thousand or more is found in the groups the locale writes it in, exactly, and nothing else is read into a comma")
    func thousands() {
        let found: [(WrittenFact.ValueType, String, String)] = [
            (.money, "1350.00 GBP", "The piano was £1,350 new, in 2019."), (.money, "1350.00 GBP", "£1,350.00 at most"), (.money, "1350.50 GBP", "It was £1,350.50"),
            (.money, "1350.00 GBP", "The piano was £1350"), (.count, "1350", "Print 1,350 leaflets"), (.quantity, "2500 words", "Cut it to 2,500 words"),
            (.number, "12345678", "Number 12,345,678"), (.count, "1350", "1,350 or 2"), (.count, "2", "1,350 or 2"),
        ]
        for (type, value, ask) in found { #expect(Self.kept(Self.fact(type, value), ask: ask) != nil, "\(value) in \(ask)") }
        let not: [(WrittenFact.ValueType, String, String)] = [
            (.money, "135.00 GBP", "£1,35 each"), (.money, "1350.00 GBP", "£13,50 each"), (.money, "13.50 GBP", "£13,50 each"),
            (.count, "1", "1,350 or 2"), (.count, "350", "1,350 or 2"), (.count, "13502", "1,350 or 2"),
            (.count, "1350", "11,350 of them"), (.count, "1350", "1,350,000 of them"), (.count, "1350", "1,3500 of them"), (.count, "1350", "13,50 of them"),
            (.count, "350000", "3,50,000 of them"), (.money, "1350.00 GBP", "It was £1,350.50"), (.money, "1350.50 GBP", "It was £1,350"), (.money, "1350.00 GBP", "£1.350 each"),
        ]
        for (type, value, ask) in not { #expect(Self.kept(Self.fact(type, value), ask: ask) == nil, "\(value) in \(ask)") }
        // Where the comma is the decimal mark, the point groups.
        let german = Locale(identifier: "de_DE")
        #expect(Grounding.digits("1350", in: "1.350 euros", locale: german) && Grounding.digits("1350.50", in: "1.350,50 euros", locale: german))
        #expect(!Grounding.digits("1350", in: "1,350 kilos", locale: german) && !Grounding.digits("135", in: "1,35 euros", locale: german))
    }

    @Test("A clock time is found by its hour on either clock, in digits or words, and by its minutes when it has them")
    func clocks() {
        #expect(Self.kept(Self.fact(.clock, "13:00", .atLeast), ask: "any time after one") != nil)
        #expect(Self.kept(Self.fact(.clock, "13:00", .atLeast), ask: "any time after 1pm") != nil)
        #expect(Self.kept(Self.fact(.clock, "10:00", .atMost), ask: "arriving before 10.") != nil)
        #expect(Self.kept(Self.fact(.clock, "10:00", .atMost), ask: "at 10:30") == nil, "10:30 isn't 10 o'clock")
        #expect(Self.kept(Self.fact(.clock, "10:30"), ask: "at 10:30") != nil)
        #expect(Self.kept(Self.fact(.clock, "09:10", .atMost), ask: "arriving before 10") == nil, "a time the ask doesn't say")
        #expect(Self.kept(Self.fact(.clock, "09:00", .atMost), ask: "first thing in the morning") == nil)
        #expect(Self.kept(Self.fact(.window, "09:00 to 11:00", .within), ask: "between 9 and 11") != nil)
        #expect(Self.kept(Self.fact(.window, "09:00 to 12:00", .within), ask: "between 9 and 11") == nil)
    }

    @Test("A part of the day is a clock-time limit at its edge, by the formatter's day period (P4)")
    func partsOfTheDay() {
        #expect(Self.kept(Self.fact(.clock, "11:59", .atMost), ask: "on Saturday morning") != nil)
        #expect(Self.kept(Self.fact(.clock, "12:00", .atLeast), ask: "to Friday afternoon") != nil)
        #expect(Self.kept(Self.fact(.clock, "18:00", .atLeast), ask: "in the evening") != nil)
        #expect(Self.kept(Self.fact(.clock, "11:59", .atLeast), ask: "on Saturday morning") == nil, "the limit keeps the afternoon")
        #expect(Self.kept(Self.fact(.clock, "12:00", .atLeast), ask: "on Saturday morning") == nil)
        #expect(Self.kept(Self.fact(.clock, "11:59", .atMost), ask: "to Friday afternoon") == nil)
        #expect(Self.kept(Self.fact(.clock, "14:00", .atLeast), ask: "to Friday afternoon") == nil, "inside the afternoon, no edge")
        #expect(Self.kept(Self.fact(.clock, "12:00", .atLeast), ask: "in the evening") == nil, "the evening isn't the part next to noon")
        #expect(Self.kept(Self.fact(.clock, "11:59"), ask: "on Saturday morning") == nil, "a part of the day is a limit, never a time")
    }

    @Test("A day beside the task's is found by its name, and one that's here or gone by a part of it",
          arguments: [("2026-12-08", "Log what I saw yesterday"), ("2026-12-08", "The fox was back LAST NIGHT."), ("2026-12-08", "It was in our garden late last night"), ("2026-12-08", "Yesterday’s delivery never came"),
                      ("2026-12-09", "The heron was on the pond again this morning"), ("2026-12-09", "Can somebody come this evening?"), ("2026-12-10", "Book it for tomorrow")])
    func besideToday(_ date: String, _ ask: String) {
        #expect(Self.kept(Self.fact(.date, date), ask: ask) != nil)
    }

    @Test("And by nobody else's name: not the day next to it, a week, a part of an unnamed day or a name inside a word",
          arguments: [("2026-12-09", "The fox was back last night"), ("2026-12-07", "The fox was back last night"), ("2026-12-07", "Log what I saw yesterday"), ("2026-12-08", "The heron came this morning"),
                      ("2026-12-10", "The heron came this morning"), ("2026-12-10", "The next morning works"), ("2026-12-08", "Anything from last week"), ("2026-12-08", "Every night at last"),
                      ("2026-12-09", "In the morning, please"), ("2026-12-08", "At last nightfall comes")])
    func notBesideToday(_ date: String, _ ask: String) {
        #expect(Self.kept(Self.fact(.date, date), ask: ask) == nil)
    }

    @Test("A date is found as itself, as tomorrow from the task's day, by its weekday in the past week or the next fortnight, or by its day and month")
    func dates() {
        #expect(Self.kept(Self.fact(.date, "2026-12-10"), ask: "Book it for tomorrow") != nil)
        #expect(Self.kept(Self.fact(.date, "2026-12-11"), ask: "Book it for tomorrow") == nil, "tomorrow is the task's, not the clock's")
        #expect(Self.kept(Self.fact(.date, "2026-12-09"), ask: "today, please") != nil)
        #expect(Self.kept(Self.fact(.date, "2026-12-11"), ask: "on Friday") != nil)
        #expect(Self.kept(Self.fact(.date, "2026-12-11"), ask: "on Thursday") == nil)
        #expect(Self.kept(Self.fact(.date, "2027-01-15"), ask: "on Friday") == nil, "a Friday beyond the fortnight")
        #expect(Self.kept(Self.fact(.date, "2026-12-07"), ask: "Monday's sailing was cancelled") != nil, "a weekday in the past week")
        #expect(Self.kept(Self.fact(.date, "2026-11-30"), ask: "Monday's sailing was cancelled") == nil, "a Monday before the past week")
        #expect(Self.kept(Self.fact(.date, "2026-12-17"), ask: "on 17 December") != nil)
        #expect(Self.kept(Self.fact(.date, "2026-12-17"), ask: "on the 17th") != nil)
        #expect(Self.kept(Self.fact(.date, "2026-12-17"), ask: "on 17 January") == nil)
    }

    @Test("A number, a time or a day said another way is found where the system's own formatters read it, and only as what it says")
    func otherWays() {
        let found: [(WrittenFact.ValueType, WrittenFact.Relation, String, String)] = [
            (.money, .atMost, "250.00 GBP", "up to two hundred and fifty pounds"), (.count, .equal, "1500", "fifteen hundred flyers"), (.count, .equal, "31", "thirty-one places"),
            (.count, .atLeast, "2", "two or three bags"), (.count, .atMost, "3", "two or three bags"), (.count, .oneOf, "2 | 3", "two or three bags"), (.count, .equal, "21", "twenty one bags"), (.count, .equal, "3", "a table for two, three chairs"), (.quantity, .equal, "250 grams", "two hundred and fifty grams of flour"),
            (.clock, .equal, "12:00", "at noon"), (.clock, .atMost, "12:00", "no later than noon"), (.clock, .atMost, "11:59", "before noon"),
            (.date, .equal, "2026-12-24", "on 24/12"), (.date, .equal, "2026-12-24", "12/24, please"), (.date, .equal, "2026-12-24", "24/12/2026"), (.date, .equal, "2026-12-24", "24/12/26"),
            (.date, .equal, "2026-12-15", "on Tues"), (.date, .equal, "2027-09-05", "5 Sept"), (.date, .equal, "2027-02-01", "from the first of February"), (.date, .equal, "2027-02-01", "February the first"),
            (.date, .equal, "2027-01-31", "on the thirty-first of January"),
        ]
        for (type, relation, value, ask) in found { #expect(Self.kept(Self.fact(type, value, relation), ask: ask) != nil, "\(value) in \(ask)") }
        let not: [(WrittenFact.ValueType, WrittenFact.Relation, String, String)] = [
            (.count, .equal, "2", "two or three bags"), (.count, .equal, "3", "two or three bags"), (.count, .equal, "1", "first thing on Friday"), (.count, .equal, "2", "a second bag"), (.count, .equal, "200", "two hundred and fifty flyers"), (.count, .equal, "6", "six hundred"), (.count, .equal, "50", "two hundred and fifty flyers"), (.count, .equal, "203", "a table for two, three chairs"),
            (.money, .atMost, "150.00 GBP", "up to two hundred and fifty pounds"), (.clock, .equal, "12:00", "in the afternoon"), (.clock, .atMost, "13:00", "before noon"), (.clock, .equal, "00:00", "at noon"),
            (.date, .equal, "2027-05-09", "on 5/9"), (.date, .equal, "2026-09-05", "on 5/9"), (.date, .equal, "2026-12-24", "on 24/12/2027"), (.date, .equal, "2026-12-24", "24/11"),
            (.date, .equal, "2027-02-01", "a first aid course in February"), (.date, .equal, "2027-02-01", "the first of March, or February"), (.date, .equal, "2026-12-17", "on Tues"), (.date, .equal, "2027-02-02", "a table for two in February"),
        ]
        for (type, relation, value, ask) in not { #expect(Self.kept(Self.fact(type, value, relation), ask: ask) == nil, "\(value) in \(ask)") }
        // A part of the day that lasts for hours says no time, not even its first.
        for part in ["in the morning", "in the afternoon", "in the evening", "at night"] {
            let said = Said(part, today: Self.today, calendar: Grounding.calendar)
            #expect(!(0..<24 * 60).contains { Grounding.time(($0 / 60, $0 % 60), in: said) }, "\(part)")
        }
    }

    @Test("A limit a minute inside a time the words say is found by that time, on its own side of it")
    func besideATime() {
        for (value, relation, ask) in [("09:59", WrittenFact.Relation.atMost, "finishing before 10."), ("09:59", .atMost, "before ten in the morning"), ("10:01", .atLeast, "any time after 10"),
                                       ("10:29", .atMost, "back before 10:30"), ("11:59", .atMost, "before noon"), ("12:01", .atLeast, "after noon")] {
            #expect(Self.kept(Self.fact(.clock, value, relation), ask: ask) != nil, "\(value) in \(ask)")
        }
        for (value, relation, ask) in [("09:59", WrittenFact.Relation.equal, "before 10"), ("09:59", .atLeast, "before 10"), ("10:01", .atMost, "after 10"), ("09:58", .atMost, "before 10"),
                                       ("09:59", .atMost, "before 10:30"), ("23:59", .atMost, "before 10"), ("00:00", .atLeast, "after 10"), ("10:01", .equal, "after 10"), ("23:59", .atMost, "before 12")] {
            #expect(Self.kept(Self.fact(.clock, value, relation), ask: ask) == nil, "\(value) in \(ask)")
        }
    }

    @Test("An amount beside another currency's sign isn't found; beside its own, or none, it is")
    func signs() {
        for (value, ask) in [("50.00 GBP", "no more than £50"), ("50.00 USD", "no more than 50"), ("50.00 CAD", "under $50"), ("50.00 EUR", "50 € at most"), ("1350.00 GBP", "£1,350"),
                             ("50.00 USD", "£50 for one, $50 for the other")] {
            #expect(Self.kept(Self.fact(.money, value, .atMost), ask: ask) != nil, "\(value) in \(ask)")
        }
        for (value, ask) in [("50.00 USD", "no more than £50"), ("50.00 GBP", "under $50"), ("50.00 GBP", "50 € at most"), ("50.00 USD", "£50.00"), ("1350.00 USD", "£1,350")] {
            #expect(Self.kept(Self.fact(.money, value, .atMost), ask: ask) == nil, "\(value) in \(ask)")
        }
    }

    @Test("A limit's day with no year said is the next one so called, or the last where that's nearer; an ordinal beside another month isn't this one's")
    func years() {
        let ask = "any day from 3 January"
        #expect(Self.kept(Self.fact(.date, "2027-01-03", .atLeast), ask: ask) != nil)
        #expect(Self.kept(Self.fact(.date, "2026-01-03", .atLeast), ask: ask) == nil, "every day is after last January's")
        #expect(Self.kept(Self.fact(.date, "2028-01-03", .atLeast), ask: ask) == nil)
        #expect(Self.kept(Self.fact(.date, "2028-01-03", .atMost), ask: "by 3 January 2028") != nil, "a year said")
        #expect(Self.kept(Self.fact(.date, "2026-11-20", .atLeast), ask: "anything since 20 November") != nil, "the last one, nearer")
        #expect(Self.kept(Self.fact(.date, "2027-11-20", .atMost), ask: "by 20 November") != nil, "the next one, always")
        #expect(Self.kept(Self.fact(.date, "2026-12-09", .atLeast), ask: "from 9 December") != nil, "today counts")
        #expect(Self.kept(Self.fact(.date, "2026-01-03", .noneOf), ask: "not 3 January") == nil && Self.kept(Self.fact(.date, "2027-01-03", .noneOf), ask: "not 3 January") != nil)
        #expect(Self.kept(Self.fact(.date, "2026-02-02"), ask: "the coat I bought on 2 February") != nil, "the day itself: in another year it meets nothing")
        for (value, words) in [("2026-12-17", "the 17th of January"), ("2026-12-17", "January 17th")] { #expect(Self.kept(Self.fact(.date, value), ask: words) == nil, "\(words)") }
        for words in ["the 17th", "the 17th of December", "after a trip in January, the 17th"] { #expect(Self.kept(Self.fact(.date, "2026-12-17"), ask: words) != nil, "\(words)") }
    }

    @Test("A window of whole days is found by its name from the task's day: this or next week, Monday to Sunday; this or next month; never a part of one")
    func namedWindows() {
        // Today is Wednesday 9 December: this week is the 7th to the 13th, next week the 14th to the 20th.
        #expect(Self.kept(Self.fact(.window, "2026-12-14 to 2026-12-20", .within), ask: "a check-up next week") != nil)
        #expect(Self.kept(Self.fact(.window, "2026-12-07 to 2026-12-13", .within), ask: "sometime this week") != nil)
        #expect(Self.kept(Self.fact(.window, "2026-12-09 to 2026-12-13", .within), ask: "sometime this week") != nil, "this week from today")
        #expect(Self.kept(Self.fact(.window, "2026-12-01 to 2026-12-31", .within), ask: "this month's bill") != nil)
        #expect(Self.kept(Self.fact(.window, "2027-01-01 to 2027-01-31", .within), ask: "next month, please") != nil)
        // Not the week named, or a part of it: not found.
        #expect(Self.kept(Self.fact(.window, "2026-12-14 to 2026-12-20", .within), ask: "sometime this week") == nil)
        #expect(Self.kept(Self.fact(.window, "2026-12-14 to 2026-12-16", .within), ask: "a check-up next week") == nil)
        #expect(Self.kept(Self.fact(.window, "2026-12-01 to 2026-12-31", .within), ask: "next month, please") == nil)
        #expect(Self.kept(Self.fact(.window, "2026-12-15 to 2026-12-21", .within), ask: "a check-up next week") == nil, "weeks start on Monday")
    }

    @Test("Words are found when every one is in the source, case and accents folded, as one or many of it; a yes or no by its label")
    func words() {
        #expect(Self.kept(Self.fact(.text, "Walnut Writing Desk"), ask: "bid on the walnut writing desk") != nil)
        #expect(Self.kept(Self.fact(.text, "walnut side table"), ask: "bid on the walnut writing desk") == nil)
        #expect(Self.kept(Self.fact(.party, "Zoë"), ask: "send it to Zoe") != nil)
        #expect(Self.kept(Self.fact(.option, "S | M", .oneOf), ask: "a small or medium, size S or M") != nil)
        #expect(Self.kept(Self.fact(.option, "S | L", .oneOf), ask: "size S or M") == nil, "every value of one of")
        #expect(Self.kept(Self.fact(.yesNo, "yes", label: "Gift wrap"), ask: "and gift-wrap it") != nil)
        #expect(Self.kept(Self.fact(.yesNo, "yes", label: "Insurance"), ask: "and gift-wrap it") == nil)
        // A word as one or many of it: "hoodie" in "hoodies", "boots" for "boot"; never another word's start.
        #expect(Self.kept(Self.fact(.text, "grey hoodie"), ask: "three grey hoodies in size M") != nil)
        #expect(Self.kept(Self.fact(.text, "trail boots"), ask: "the trail boot in 41") != nil)
        #expect(Self.kept(Self.fact(.text, "card"), ask: "a car charger") == nil)
        #expect(Self.kept(Self.fact(.option, "age 7–8"), ask: "pyjamas for age 7–8") != nil)
    }

    @Test("Where it's found is kept: the stated note first, then the ask and every note; nowhere is dropped, as is what doesn't read")
    func sources() {
        let notes = ["[sizes] wears a medium, size M", "[preference] no wool"]
        let found = Grounding.ground([Self.fact(.option, "M", source: "note 1"), Self.fact(.option, "M", source: "ask"), Self.fact(.text, "wool", source: "note 9"),
                                      Self.fact(.text, "linen"), Self.fact(.count, "two")],
                                     ask: "Order the jumper", notes: notes, today: Self.today)
        #expect(found.kept.map(\.note) == [0, 0, 1])
        #expect(found.kept.map(\.fact.source) == ["note 1", "note 1", "note 2"])
        #expect(found.dropped.map(\.why) == [.ungrounded, .unread])
        // The control: nothing to ground in, nothing kept.
        #expect(Grounding.ground([Self.fact(.option, "M")], ask: "", notes: [], today: Self.today).kept.isEmpty)
    }

    @Test("The writer's prompt: today, the site, the ask, then the notes numbered; the stand-in writes a fixture's facts or none")
    func prompt() async throws {
        let prompt = Spec.decidedPrompt(ask: "Bid on the desk", notes: ["first", "second"], today: Self.today, site: "Auction: lots")
        #expect(prompt == "Today: Wednesday 9 December 2026.\nThe site: Auction: lots\n\nAsk: Bid on the desk\n\nNotes:\n1. first\n2. second")
        #expect(Spec.decidedPrompt(ask: "x", notes: [], today: Self.today, site: nil) == "Today: Wednesday 9 December 2026.\n\nAsk: x")
        let fixture = DecidedTask(action: "bid", facts: [Self.fact(.count, "2")])
        let writer = ScriptedDecidedWriter(fixtures: ["x": fixture])
        #expect(try await writer.decide(ask: "x", notes: [], today: Self.today, site: nil, commits: true) == fixture)
        #expect(try await writer.decide(ask: "y", notes: [], today: Self.today, site: nil, commits: true) == DecidedTask())
        for commits in [true, false] { _ = try OMLXDecidedWriter.schema(commits: commits) }
    }

    @Test("The action stands when every word but an article is the ask's, in any of its forms, and there are at most five; else there's none")
    func action() {
        let ask = "Book Juno a haircut on Friday after 4 for her birthday"
        #expect(Grounding.action("book  a haircut", ask: ask) == "book a haircut")
        #expect(Grounding.action("Book a HAIRCUT", ask: ask) == "Book a HAIRCUT")
        #expect(Grounding.action("book the haircut", ask: ask) == "book the haircut", "an article needn't be the ask's")
        #expect(Grounding.action("book a trim", ask: ask) == nil, "a word the ask doesn't say")
        #expect(Grounding.action("book Juno a haircut for her birthday", ask: ask) == nil, "more than five words, the article not counted")
        #expect(Grounding.action("cancel a mock test", ask: "Cancel my mock test, DL-3342.") == "cancel a mock test")
        #expect(Grounding.action("settle this month's broadband bill", ask: "Settle this month’s broadband bill, please.") != nil, "a possessive is its word")
        #expect(Grounding.action("get a window cleaning quote", ask: "Can you get a quote for having our windows cleaned?") != nil, "a plural or -ed form is its word")
        #expect(Grounding.action("buy a warm base layer", ask: "I need something warm to wear under my coat on cold mornings.") == nil, "an item the ask doesn't name")
        #expect(Grounding.action("", ask: ask) == nil)
        #expect(Grounding.action(nil, ask: ask) == nil)
    }
}
