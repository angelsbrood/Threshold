import Fields
import Foundation
@testable import Local
import Testing

/// What a pick comes to, by code (milestone 9, stepping in). The domains are invented here and are no stand-in site's.
struct BoxPickerTests {
    private static let calendar = Grounding.calendar(in: TimeZone(identifier: "Europe/London")!)
    /// A Monday.
    private static let today = calendar.date(from: DateComponents(year: 2027, month: 3, day: 1, hour: 9))!
    private static let ask = "Have my loom reeded at the weavers' hall: three hundred and forty ends, on Friday or on 18 March at half past two in the afternoon. My tartan is the Old Kilbrae. My hall card is 0412, and I pay £38 an hour."
    private static let notes = ["The loom is a countermarch, 120 cm wide.", "Its next service is on 5 March 2029.", "The hall is free on 17 March and on 18 March, or on the 17th of any month."]

    private func value(_ words: String, _ kind: FormBox.Kind, note: Int? = nil, answer: Int? = nil, answers: [String] = []) -> BoxValue? {
        BoxPicks.value(BoxPick(words: words, note: note, answer: answer), for: FormBox("Anything", kind, answers: answers), FormAsk(ask: Self.ask, notes: Self.notes, today: Self.today, calendar: Self.calendar))
    }

    @Test func `Words go in as the person wrote them, wherever the copy's case or spacing differs`() {
        #expect(value("the old  kilbrae", .words) == .text("the Old Kilbrae"))
        #expect(value("countermarch", .words, note: 0) == .text("countermarch"))
    }

    @Test func `Words that aren't where the pick says they are give nothing`() {
        #expect(value("the New Kilbrae", .words) == nil)
        #expect(value("countermarch", .words) == nil, "it's the note's, not the ask's")
        #expect(value("Old Kilbrae", .words, note: 0) == nil)
        #expect(value("countermarch", .words, note: 3) == nil, "there's no such note")
        #expect(value("Kilb", .words) == nil, "part of a word")
        #expect(value("", .words) == nil)
        #expect(value("the New Kilbrae", .list, answer: 0, answers: ["Old", "New"]) == nil, "nor do they settle a list")
    }

    @Test func `A number is read from the words, and only where they say one`() {
        #expect(value("three hundred and forty ends", .number) == .text("340"))
        #expect(value("120 cm wide", .number, note: 0) == .text("120"))
        #expect(value("the Old Kilbrae", .number) == nil)
        #expect(value("£38 an hour", .number) == .text("38"))
        #expect(value("0412", .number) == .text("0412"), "a card's number goes in as it stands")
        #expect(value("My hall card is 0412", .number) == nil, "and is never a four hundred and twelve")
        #expect(value("three hundred and forty ends, on Friday or on 18 March", .number) == nil, "two numbers")
    }

    @Test func `A day is read from the words, and only where they say one`() {
        #expect(value("on 18 March", .day) == .text("2027-03-18"))
        #expect(value("Friday", .day) == .text("2027-03-05"))
        #expect(value("on Friday or on 18 March", .day) == nil)
        #expect(value("on 17 March", .day, note: 2) == .text("2027-03-17"))
        for words in ["on 17 March and on 18 March", "on the 17th"] { #expect(value(words, .day, note: 2) == nil && value(words, .words, note: 2) != nil, "two days are no answer, nor is one of any month: \(words)") }
        #expect(value("5 March 2029", .day, note: 1) == nil, "another year than the coming one")
        #expect(value("half past two", .day) == nil)
    }

    /// Asking of each day of the year took 47 seconds for eight words and a day.
    @Test func `A long stretch is read for its day in no time, and so is a list whose answers are no days`() {
        let words = "Starting the day the old loan of the loom runs out", ask = FormAsk(ask: words + ", 17 April", today: Self.today, calendar: Self.calendar), clock = ContinuousClock()
        var day: BoxValue?, none: BoxValue?, isWhen = true
        let took = clock.measure {
            day = BoxPicks.value(BoxPick(words: words + ", 17 April"), for: FormBox("From", .day), ask)
            none = BoxPicks.value(BoxPick(words: words), for: FormBox("From", .day), ask)
            isWhen = BoxPicks.isWhen(FormBox("How", .list, answers: ["Brought to the door by the hall's own carrier in the week after"]), today: Self.today, calendar: Self.calendar)
        }
        #expect(day == .text("2027-04-17") && none == nil && !isWhen)
        // Under a second on a quiet Mac, where the whole year took over two minutes; the tests run beside many others.
        #expect(took < .seconds(40), "\(took)")
    }

    /// The first two days the words say, as asking of each day of the year gives them. That comparison was made once, over these and 269
    /// stretches of the development asks: it takes some seconds a line, and the tests beside it have limits of their own. A number goes with
    /// any month beside it (`Grounding.dated`), so two dates may say a third: more than one is no answer either way.
    @Test func `The days read are those the whole year gives`() {
        let days: [(String, [String])] = [
            ("on 18 March", ["2027-03-18"]), ("18/3 or 3/18", ["2027-03-18"]), ("2027-04-17", ["2027-04-17"]), ("12/24/27", ["2027-12-24"]), ("17 4", []), ("5/6", []),
            ("April the seventeenth", ["2027-04-17"]), ("the twenty first of May", ["2027-05-21"]), ("may 5", ["2027-05-05"]), ("mayor 5", []), ("March 3rd of 3", ["2027-03-03"]),
            ("17th April, 2nd May", ["2027-04-02", "2027-04-17"]), ("the 17th", ["2027-03-17", "2027-04-17"]), ("the 1st", ["2027-03-01", "2027-04-01"]),
            ("Sept 9 2027", ["2027-09-09"]), ("9 September 2028", []), ("29 February", ["2028-02-29"]), ("1 March 2028", []), ("31 April", []), ("February", []), ("half past two", []),
            ("tomorrow", ["2027-03-02"]), ("this evening", ["2027-03-01"]), ("a week on Saturday", ["2027-03-13"]), ("not 3 June but 4 June", ["2027-06-03", "2027-06-04"]),
        ]
        for (words, its) in days {
            let found = BoxPicks.dated(in: Said(words, today: Self.today, calendar: Self.calendar).asOne, from: Self.calendar.startOfDay(for: Self.today), calendar: Self.calendar)
            #expect(found.map { String(format: "%04d-%02d-%02d", $0.year!, $0.month!, $0.day!) } == its, "\(words)")
        }
    }

    @Test func `A time is read from the words, and only where they say which half of the day`() {
        #expect(value("half past two in the afternoon", .time) == .text("14:30"))
        #expect(value("half past two", .time) == nil)
    }

    @Test func `A list takes one of its own answers, and a tick box a tick`() {
        #expect(value("three hundred and forty ends", .list, answer: 1, answers: ["Up to 200", "201 to 400"]) == .answer(1))
        #expect(value("three hundred and forty ends", .list, answer: 2, answers: ["Up to 200", "201 to 400"]) == nil)
        #expect(value("three hundred and forty ends", .list, answers: ["Up to 200", "201 to 400"]) == nil)
        #expect(value("Have my loom reeded", .tick, answer: 0) == .tick)
        #expect(value("Have my loom reeded", .tick) == nil)
    }

    @Test func `What a box holds was told where the text says it in any words, and not where it only comes near`() {
        func says(_ value: BoxValue, _ kind: FormBox.Kind, answers: [String] = []) -> Bool {
            BoxPicks.says(Self.ask, value, of: FormBox("Bring the old Kilbrae", kind, answers: answers), today: Self.today, calendar: Self.calendar)
        }
        #expect(says(.text("340"), .number) && !says(.text("341"), .number) && !says(.text("1"), .number))
        #expect(says(.text("38"), .number) && !says(.text("39"), .number))
        #expect(says(.text("0412"), .number) && !says(.text("412"), .number) && !says(.text("0413"), .number), "a card's number is told as it stands alone")
        #expect(says(.text("2027-03-18"), .day) && !says(.text("2027-03-19"), .day) && says(.text("14:30"), .time) && !says(.text("15:30"), .time))
        #expect(says(.text("weavers hall"), .words) && !says(.text("a new hall"), .words))
        #expect(says(.answer(0), .list, answers: ["Old Kilbrae", "Royal"]) && !says(.answer(1), .list, answers: ["Old Kilbrae", "Royal"]) && !says(.answer(2), .list, answers: ["Old Kilbrae"]))
        #expect(!says(.tick, .tick), "the box's own words aren't in the ask")
    }

    @Test func `A list whose every answer is a day to come or a time is the site's to choose from; one with any other answer isn't`() {
        func isWhen(_ answers: [String], _ kind: FormBox.Kind = .list) -> Bool { BoxPicks.isWhen(FormBox("Pick one", kind, answers: answers), today: Self.today, calendar: Self.calendar) }
        #expect(isWhen(["09:00", "14:30"]) && isWhen(["2 March 2027", "Thursday 4 March 2027"]) && isWhen(["Tuesday 2 March, 10:00"]))
        for answers in [["09:00", "Any time"], ["2 March 2020", "4 March 2020"], ["1", "2", "3"], []] { #expect(!isWhen(answers), "\(answers)") }
        #expect(!isWhen(["09:00"], .words))
    }

    @Test func `Two stretches go in one after the other, each from where it stands; a third, or one that stands nowhere, gives nothing`() {
        func value(_ stretches: [BoxPick.Stretch], _ kind: FormBox.Kind = .words, answers: [String] = []) -> BoxValue? {
            BoxPicks.value(BoxPick(stretches, answer: 0), for: FormBox("Anything", kind, answers: answers), FormAsk(ask: Self.ask, notes: Self.notes, today: Self.today, calendar: Self.calendar))
        }
        let loom = BoxPick.Stretch("a countermarch", note: 0), tartan = BoxPick.Stretch("the Old Kilbrae")
        #expect(value([tartan, loom]) == .text("the Old Kilbrae, a countermarch") && value([loom, tartan], .list, answers: ["Yes"]) == .answer(0))
        #expect(value([tartan, .init("the New Kilbrae")]) == nil && value([tartan, loom, tartan]) == nil && value([]) == nil)
        #expect(value([.init("three hundred and forty ends"), .init("120 cm", note: 0)], .number) == nil && value([.init("three hundred and forty ends"), tartan], .number) == .text("340"))
    }

    @Test func `A pick of an entry's name puts nothing in`() {
        #expect(BoxPicks.value(BoxPick([.init("Old Kilbrae")], entry: 0), for: FormBox("Where to", .words), FormAsk(ask: Self.ask, notes: ["Address"], today: Self.today, calendar: Self.calendar)) == nil)
    }

    @Test func `What stands in a text stands there word after word`() {
        #expect(BoxPicks.stands("Old Kilbrae", in: Self.ask))
        #expect(!BoxPicks.stands("tartan Kilbrae", in: Self.ask))
        #expect(!BoxPicks.stands("", in: Self.ask))
        #expect(!BoxPicks.stands("ends", in: ""))
    }

    @Test("What goes in keeps the marks both the copy and the person's words have at its ends, but for quotation marks and commas")
    func theMarksAtTheEnds() {
        let box = FormBox("What to say", .words), ask = FormAsk(ask: "Tell Wren \"Are you in at 6?\", then send £20, please.", today: Date(timeIntervalSince1970: 1_820_000_000))
        func value(_ words: String) -> BoxValue? { BoxPicks.value(BoxPick(words: words), for: box, ask) }
        #expect(value("Are you in at 6?") == .text("Are you in at 6?") && value("Are you in at 6") == .text("Are you in at 6"))
        #expect(value("\"Are you in at 6?\",") == .text("Are you in at 6?"))
        #expect(value("£20,") == .text("£20") && value("20") == .text("20") && value("$20") == .text("20"))
        #expect(value("please!") == .text("please") && value("please.") == .text("please."))
    }
}
