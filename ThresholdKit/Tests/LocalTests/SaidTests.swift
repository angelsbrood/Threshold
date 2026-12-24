import Foundation
import Testing
@testable import Local

/// Values that take several words to say are read whole and exactly, and their parts not at all
/// (milestone 9, D). Today is Wednesday 9 December 2026.
struct SaidTests {
    private static let today = Grounding.calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))!

    typealias Row = (type: WrittenFact.ValueType, relation: WrittenFact.Relation, value: String, ask: String)

    private static func fact(_ row: Row) -> WrittenFact { WrittenFact(label: "Label", relation: row.relation, type: row.type, value: row.value) }

    /// Whether the first of `rows`' facts is kept, the others written beside it.
    private static func isKept(_ row: Row, beside others: [Row] = []) -> Bool {
        Grounding.ground([fact(row)] + others.map(fact), ask: row.ask, notes: [], today: today).kept.contains { $0.fact.type == row.type && $0.fact.value == row.value }
    }

    private static func check(_ found: [Row], _ not: [Row]) {
        for row in found { #expect(isKept(row), "\(row.value) in \(row.ask)") }
        for row in not { #expect(!isKept(row), "\(row.value) in \(row.ask)") }
    }

    @Test("A day the words beside its name move is that day, exactly, and no longer the nearer one")
    func movedDays() {
        Self.check([
            (.date, .equal, "2026-12-19", "Our party is a week on Saturday"), (.date, .equal, "2026-12-19", "Saturday week, please"), (.date, .equal, "2026-12-26", "a fortnight on Saturday"),
            (.date, .equal, "2026-12-28", "two weeks from Monday"), (.date, .equal, "2026-12-11", "the day after tomorrow"), (.date, .equal, "2026-12-07", "It broke the day before yesterday"),
            (.date, .equal, "2026-12-17", "a week tomorrow"), (.date, .equal, "2026-12-19", "exactly ten days from today"), (.date, .atMost, "2026-12-10", "the day before Friday"),
            (.date, .equal, "2026-12-05", "last Saturday's match"), (.date, .equal, "2027-01-02", "the first Saturday of next month"), (.date, .equal, "2027-03-26", "the last Friday in March"),
            // Nothing moves it here: how often, how long from, and the last one of something.
            (.date, .equal, "2026-12-12", "once a week on Saturday"), (.date, .equal, "2026-12-12", "a van for a week from Saturday"), (.date, .equal, "2026-12-12", "on Saturday, for a week"),
            (.date, .equal, "2026-12-12", "the last Saturday before we fly"), (.date, .equal, "2026-12-12", "next Saturday"), (.date, .equal, "2026-12-19", "next Saturday"),
            (.date, .equal, "2026-12-12", "Our party is a week on Saturday, so come this Saturday"), (.date, .equal, "2026-12-19", "a table for 4 a week on Saturday"), (.date, .equal, "2026-12-12", "three times a week on Saturday"),
            (.date, .equal, "2026-12-14", "a van for a week Monday to Sunday"), (.date, .equal, "2026-12-12", "our last Saturday here"), (.date, .equal, "2026-12-14", "Monday week 3"),
        ], [
            (.date, .equal, "2026-12-12", "Our party is a week on Saturday"), (.date, .equal, "2026-12-12", "Saturday week, please"), (.date, .equal, "2026-12-19", "a fortnight on Saturday"),
            (.date, .equal, "2026-12-14", "two weeks from Monday"), (.date, .equal, "2026-12-10", "the day after tomorrow"), (.date, .equal, "2026-12-10", "a week tomorrow"),
            (.date, .atMost, "2026-12-11", "the day before Friday"), (.date, .equal, "2026-12-12", "last Saturday's match"), (.date, .equal, "2026-12-12", "the second Saturday in January"),
            (.date, .equal, "2026-12-12", "the Saturday after next"), (.date, .equal, "2026-12-19", "the Saturday after next"), (.date, .equal, "2026-12-12", "a table for 4 a week on Saturday"),
            // Six people a week on Saturday, or six a week: which day isn't settled.
            (.date, .equal, "2026-12-12", "dinner for 6 people a week on Saturday"), (.date, .equal, "2026-12-19", "dinner for 6 people a week on Saturday"), (.date, .equal, "2026-12-15", "a week yesterday"),
        ])
    }

    @Test("A number is an hour only where it says one: not beside its own noun, nor as another fact's number, unless it's said as a time")
    func countedTimes() {
        let six: Row = (.count, .equal, "6", "")
        for (clock, ask) in [("18:00", "a 7 pm table for 6"), ("18:00", "a table for six on Friday"), ("06:00", "Seat 6, please, by the window")] {
            #expect(!Self.isKept((.clock, .equal, clock, ask), beside: [six]), "\(clock) in \(ask)")
        }
        for (clock, ask) in [("19:00", "a 7 pm table for 6"), ("18:00", "a table for 6 at 6"), ("18:00", "a table for 6, 6 if you can"), ("18:00", "a table for six at 6 pm"), ("18:00", "six of us at six o'clock"), ("18:00", "6 of us after 6")] {
            #expect(Self.isKept((.clock, .equal, clock, ask), beside: [six]), "\(clock) in \(ask)")
        }
        // The number of a note's fact says nothing of the ask's own.
        let beside = Grounding.ground([WrittenFact(label: "Time", relation: .equal, type: .clock, value: "18:00"), WrittenFact(label: "Seats", relation: .equal, type: .count, value: "6", source: "note 1")],
                                      ask: "Dinner, 6 if you can", notes: ["We're 6 now"], today: Self.today)
        #expect(beside.kept.count == 2)
        Self.check([
            (.clock, .atLeast, "16:00", "any time after 4 on Friday"), (.clock, .atLeast, "16:00", "after 4 for her birthday"), (.window, .within, "09:00 to 11:00", "between 9 and 11 please"),
            (.window, .within, "09:00 to 17:00", "from 9 to 5 every day"), (.clock, .equal, "19:00", "at 7 tonight"), (.clock, .equal, "10:00", "at 10 Saturday"), (.clock, .atMost, "09:00", "arrive by 9 ready to start"),
            (.clock, .equal, "20:00", "around 8 would suit"), (.clock, .equal, "10:00", "10 or 11"), (.window, .within, "18:00 to 20:00", "6 to 8 pm"), (.clock, .equal, "18:00", "18:00 sharp"),
        ], [
            (.clock, .equal, "18:00", "6 people on Friday"), (.clock, .equal, "18:00", "6 small cakes"), (.clock, .equal, "18:00", "on 6 October"), (.clock, .equal, "18:00", "on the 6th"), (.clock, .equal, "18:00", "at 6 Hill Road"),
            (.clock, .equal, "18:00", "6 kg of flour"), (.clock, .equal, "18:00", "6kg of flour"), (.clock, .equal, "18:00", "no more than £6"), (.clock, .equal, "18:00", "on 6/12"), (.window, .equal, "14:00 to 15:00", "from 2 for 3 hours"),
            (.window, .within, "16:00 to 18:00", "between 4 and 6 people"), (.clock, .equal, "13:00", "twenty-one of us"),
        ])
    }

    @Test("A fraction or a dozen is read with its number and its unit, whole")
    func fractions() {
        Self.check([
            (.quantity, .equal, "1.25 m", "a metre and a quarter long"), (.quantity, .equal, "1.25 metres", "a metre and a quarter long"), (.quantity, .equal, "125 cm", "a metre and a quarter long"),
            (.quantity, .equal, "0.5 kg", "half a kilo of beans"), (.quantity, .equal, "500 g", "half a kilo of beans"), (.quantity, .equal, "1.5 lb", "a pound and a half of mince"), (.quantity, .equal, "24 oz", "a pound and a half of mince"),
            (.quantity, .atLeast, "500 kg", "half a tonne at least"), (.quantity, .equal, "2.5 litres", "2½ litres"), (.quantity, .equal, "0.75 miles", "three-quarters of a mile"), (.quantity, .equal, "2 m", "two metres of rope"),
            (.count, .equal, "24", "two dozen rolls"), (.count, .equal, "12", "a dozen eggs"), (.count, .equal, "6", "half a dozen eggs"), (.count, .equal, "30", "two and a half dozen eggs"), (.quantity, .equal, "24 rolls", "two dozen rolls"),
            (.count, .equal, "120", "a hundred and twenty chairs"), (.count, .equal, "2500", "two and a half thousand leaflets"), (.money, .atMost, "500000.00 GBP", "up to half a million pounds"), (.number, .equal, "2.5", "two and a half"),
            (.count, .equal, "2", "a room for two and a half-price ticket"), (.quantity, .equal, "0.25 miles", "two hours and a quarter of a mile"), (.quantity, .equal, "2 hours", "two hours and a quarter of a mile"),
        ], [
            (.quantity, .equal, "1.5 m", "a metre and a quarter long"), (.quantity, .equal, "0.25 m", "a metre and a quarter long"), (.quantity, .equal, "1 metre", "a metre and a quarter long"), (.quantity, .equal, "2 metres", "two metres and a quarter"),
            (.quantity, .equal, "1.5 kg", "a pound and a half of mince"), (.count, .equal, "2", "two dozen rolls"), (.count, .equal, "2", "two and a half litres"), (.count, .equal, "3", "three-quarters of an hour"),
            (.count, .equal, "12", "a few dozen rolls"), (.count, .equal, "36", "a few dozen rolls"), (.count, .equal, "12", "half a dozen eggs"), (.count, .equal, "100", "a hundred and twenty chairs"),
            (.money, .atMost, "2.00 GBP", "£2 million"), (.count, .equal, "1000", "two and a half thousand leaflets"), (.count, .equal, "24", "about two dozen rolls"), (.quantity, .equal, "0.5 kg", "half a kilo or so"),
        ])
    }

    @Test("A length of time is read whole: hours with their minutes, a fortnight, a year and a half; how often is no length")
    func lengths() {
        Self.check([
            (.duration, .equal, "90", "for an hour and a half"), (.duration, .equal, "90", "the hour-and-a-half one"), (.duration, .equal, "70", "one that lasts an hour and ten"), (.duration, .equal, "130", "two hours and ten minutes"),
            (.duration, .equal, "45", "three-quarters of an hour"), (.duration, .equal, "30", "half an hour"), (.duration, .atMost, "165", "two and three-quarter hours, not a minute more"), (.duration, .equal, "135", "2 hours 15"),
            (.duration, .equal, "90", "1h 30m"), (.duration, .equal, "60", "for an hour"), (.duration, .equal, "75", "1.25 hours"), (.duration, .equal, "120", "for two hours"), (.duration, .equal, "120", "two hours a week"),
            (.quantity, .equal, "2 weeks", "for a fortnight"), (.quantity, .equal, "14 days", "for a fortnight"), (.quantity, .equal, "18 months", "for a year and a half"), (.quantity, .equal, "15 months", "a year and three months"), (.quantity, .equal, "1 month", "for a month"),
            (.duration, .equal, "60", "an hour and ten people"),
        ], [
            (.duration, .equal, "110", "one that lasts an hour and ten"), (.duration, .equal, "60", "an hour and a half"), (.duration, .equal, "120", "two and a half hours"), (.duration, .equal, "10", "two hours and ten minutes"), (.duration, .equal, "60", "£15 an hour"),
            (.quantity, .equal, "1 week", "twice a week"), (.quantity, .equal, "1 week", "three lessons a week"), (.quantity, .equal, "2 fortnights", "for a fortnight"), (.quantity, .equal, "14 nights", "for a fortnight"), (.quantity, .equal, "1 year", "for a year and a half"),
            (.duration, .equal, "70", "an hour and ten people"), (.duration, .equal, "60", "for around an hour"), (.duration, .equal, "120", "a couple of hours or so"), (.duration, .equal, "60", "an hour or two"),
        ])
    }

    @Test("A clock time in words is read whole, morning or evening left open, and its hour alone isn't said")
    func clocks() {
        Self.check([
            (.clock, .equal, "10:30", "at half past ten"), (.clock, .equal, "22:30", "at half past ten"), (.clock, .equal, "22:30", "before the last bus at half past 10"), (.clock, .equal, "19:45", "a quarter to eight"), (.clock, .equal, "20:15", "quarter past eight"), (.clock, .equal, "19:45", "a quarter to 8 pm"), (.clock, .equal, "22:30", "half ten pm"),
            (.clock, .equal, "17:40", "twenty to six"), (.clock, .equal, "18:10", "ten past six"), (.clock, .equal, "17:50", "ten minutes to six"), (.clock, .equal, "10:30", "half ten"), (.clock, .equal, "19:30", "at seven thirty"),
            (.clock, .atMost, "10:29", "before half past ten"), (.clock, .equal, "12:00", "at midday"), (.clock, .atMost, "00:00", "until midnight"), (.clock, .atMost, "23:59", "before midnight"), (.clock, .equal, "23:45", "quarter to midnight"),
            (.window, .within, "10:00 to 18:00", "from ten to six"), (.window, .equal, "10:30 to 12:15", "from half past ten until quarter past twelve"), (.window, .within, "14:00 to 15:30", "between two and half past three"),
        ], [
            (.clock, .equal, "10:00", "at half past ten"), (.clock, .equal, "20:00", "a quarter to eight"), (.clock, .equal, "18:00", "twenty to six"), (.clock, .equal, "10:00", "half ten"), (.clock, .equal, "19:00", "at seven thirty"), (.clock, .equal, "07:15", "a quarter to eight"),
            (.clock, .equal, "10:30", "around half past ten"), (.clock, .equal, "10:00", "around half past ten"), (.clock, .equal, "11:45", "quarter to midnight"), (.clock, .equal, "10:30", "ten thirty-minute sessions"), (.clock, .equal, "04:45", "a quarter to 5 people"), (.clock, .equal, "10:30", "half ten pizzas"), (.clock, .atMost, "23:59", "before twelve"),
            (.count, .equal, "10", "at half past ten"),
        ])
    }

    @Test("A start with a length beside it is a window that ends when the length is over")
    func spans() {
        Self.check([
            (.window, .equal, "14:00 to 16:30", "from 2 pm for two and a half hours"), (.window, .equal, "11:30 to 13:45", "from 11:30 am for two hours and a quarter"), (.window, .equal, "2026-12-11 14:00 to 2026-12-11 16:30", "at 2 pm on Friday, for two and a half hours"),
            (.window, .equal, "15:00 to 16:10", "for an hour and ten minutes from 3 pm"), (.window, .equal, "22:00 to 07:00", "from 10 pm for nine hours"), (.window, .equal, "2026-12-11 22:00 to 2026-12-12 07:00", "from 10 pm on Friday for nine hours"),
            (.window, .equal, "15:00 to 16:00", "for an hour on Friday at 3 pm"), (.window, .equal, "09:30 to 10:15", "at 9.30 for 45 minutes"), (.window, .equal, "10:30 to 11:00", "from half past ten for half an hour"),
        ], [
            (.window, .equal, "14:00 to 16:00", "from 2 pm for two and a half hours"), (.window, .equal, "11:30 to 13:15", "from 11:30 am for two hours and a quarter"), (.window, .equal, "14:00 to 16:30", "from 2 pm, just for an hour. The longest is two and a half hours."),
            (.window, .equal, "2026-12-11 22:00 to 2026-12-11 07:00", "from 10 pm on Friday for nine hours"), (.window, .equal, "2026-12-12 14:00 to 2026-12-12 16:30", "at 2 pm on Friday, for two and a half hours"),
            (.window, .equal, "14:00 to 16:00", "a table for 2 for two hours"), (.window, .equal, "12:00 to 13:00", "between 9am and noon for an hour"), (.window, .equal, "14:00 to 15:00", "from 9 to 2 pm for an hour"), (.window, .equal, "17:00 to 21:00", "We arrive at 5 pm and have booked the hall for four hours"),
        ])
    }

    @Test("A measure said in two units, a time that a word leads to, and lengths of a unit alone are read whole")
    func inTwoParts() {
        Self.check([
            (.duration, .equal, "75", "an hour and a quarter"), (.quantity, .equal, "18 months", "a year and a half"), (.clock, .equal, "22:30", "half past ten"), (.clock, .equal, "08:40", "twenty to nine"),
            (.clock, .equal, "17:50", "at ten to six"), (.clock, .equal, "17:55", "leave by five to six"), (.window, .equal, "10:00 to 18:00", "open ten to six"),
            (.window, .equal, "10:00 to 18:00", "from ten to six"), (.count, .equal, "18", "a dozen and a half"), (.quantity, .equal, "125 miles", "a hundred and twenty-five miles"),
            (.window, .equal, "12:00 to 14:30", "noon to half past two"), (.window, .equal, "09:30 to 12:00", "from half nine till noon"), (.window, .equal, "12:00 to 13:30", "from noon for an hour and a half"),
            (.window, .equal, "10:00 to 11:30", "for ninety minutes from ten"), (.window, .equal, "09:00 to 11:00", "starting at 9, for 2 hours"), (.quantity, .equal, "3.5 m", "3 and a half metres"),
            (.quantity, .equal, "74 inches", "six foot two"), (.quantity, .equal, "74 inches", "6 ft 2"), (.quantity, .equal, "6 ft", "six foot tall"), (.quantity, .equal, "36 oz", "two pounds four ounces"),
            (.quantity, .equal, "1.2 kg", "a kilo and 200 grams"), (.quantity, .equal, "1.2 m", "one metre twenty"), (.quantity, .equal, "0.5 days", "half a day"),
            (.quantity, .equal, "6 weeks", "six weeks' holiday"), (.duration, .equal, "60", "an hour-long massage"), (.duration, .equal, "60", "hour-long massage"),
            (.duration, .equal, "150", "a 2-and-a-half-hour tour"), (.duration, .equal, "150", "a two-and-a-half-hour tour"), (.duration, .equal, "90", "1h30"), (.duration, .equal, "75", "1 hr 15"),
            (.window, .equal, "20:00 to 00:00", "from 8 till midnight"), (.quantity, .equal, "1.5 pints", "one-and-a-half pints"), (.duration, .equal, "135", "2¼ hours"), (.duration, .equal, "135", "2 ¼ hours"),
            (.quantity, .equal, "2 rooms", "2 rooms, 40 m apart"), (.quantity, .equal, "10 m", "10 metres 20 people"), (.quantity, .equal, "3 lb", "3 lb of apples and 200 g of nuts"),
            (.quantity, .equal, "6 feet", "6 feet of ribbon and 2 buttons"), (.count, .equal, "2", "6 feet of ribbon, 2 buttons"), (.window, .equal, "17:00 to 18:00", "from 5 to 6"),
            (.quantity, .equal, "5 weeks", "after five to six weeks"), (.money, .equal, "20.00 GBP", "20 pounds for ten metres"), (.quantity, .equal, "2 metres", "2 metres 6 people"),
        ], [
            (.duration, .equal, "90", "an hour and a quarter"), (.duration, .equal, "60", "an hour and a quarter"), (.duration, .equal, "15", "an hour and a quarter"),
            (.quantity, .equal, "1 year", "a year and a half"), (.quantity, .equal, "2 years", "a year and a half"), (.quantity, .equal, "2 weeks", "two and a half weeks"), (.clock, .equal, "22:00", "half past ten"),
            (.clock, .equal, "11:30", "half past ten"), (.clock, .equal, "09:20", "twenty to nine"), (.clock, .equal, "08:20", "twenty to nine"), (.clock, .equal, "18:10", "at ten to six"),
            (.clock, .equal, "18:00", "at ten to six"), (.clock, .equal, "10:00", "at ten to six"), (.count, .equal, "12", "two dozen"), (.quantity, .equal, "3 miles", "a third of a mile"),
            (.quantity, .equal, "25 miles", "a hundred and twenty-five miles"), (.window, .equal, "12:00 to 14:00", "noon to half past two"), (.window, .equal, "09:00 to 12:00", "from half nine till noon"),
            (.window, .equal, "12:00 to 13:00", "from noon for an hour and a half"), (.window, .equal, "10:00 to 11:00", "for ninety minutes from ten"),
            (.window, .equal, "09:00 to 14:00", "starting at 9, for 2 hours"), (.quantity, .equal, "3 m", "3 and a half metres"), (.quantity, .equal, "6 ft", "six foot two"),
            (.quantity, .equal, "2 pounds", "two pounds four ounces"), (.quantity, .equal, "4 oz", "two pounds four ounces"), (.quantity, .equal, "1 m", "one metre twenty"),
            (.quantity, .equal, "1 day", "half a day"), (.duration, .equal, "120", "a two-and-a-half-hour tour"), (.duration, .equal, "60", "1h30"), (.window, .equal, "20:00 to 12:00", "from 8 till midnight"),
            (.clock, .equal, "12:00", "noonish"),
        ])
    }

    @Test("A fraction in digits, money in two parts and in hundredths or thousands are read whole")
    func writtenShort() {
        Self.check([
            (.duration, .equal, "30", "1/2 hour"), (.duration, .equal, "30", "a 1/2 hour slot"), (.duration, .equal, "30", "1/2 an hour"), (.duration, .equal, "90", "1 1/2 hours"),
            (.duration, .equal, "45", "3/4 of an hour"), (.quantity, .equal, "1.5 miles", "a 1 1/2 mile walk"), (.quantity, .equal, "3 weeks", "3/4 weeks"), (.count, .equal, "2", "flat 1/2, for 2 people"),
            (.money, .equal, "2.50 USD", "two dollars fifty"), (.money, .equal, "12.99 EUR", "12 euros 99"), (.money, .equal, "20.00 GBP", "20 pounds 30 minutes"),
            (.money, .equal, "20.00 GBP", "20 pounds 12 people"), (.money, .equal, "2000000.00 GBP", "£2m"), (.number, .equal, "1080", "a 1080p screen"), (.money, .equal, "2500.00 GBP", "£2.5k"),
            (.money, .equal, "0.99 USD", "99 cents"), (.money, .equal, "30.00 GBP", "30 pounds"), (.quantity, .equal, "2 kg", "2 kg"), (.money, .equal, "15.00 GBP", "15 pounds at 10 am"),
            (.count, .equal, "5", "a 5k run"),
        ], [
            (.duration, .equal, "120", "1/2 hour"), (.duration, .equal, "60", "1 1/2 hours"), (.duration, .equal, "120", "1 1/2 hours"), (.quantity, .equal, "2 miles", "a 1 1/2 mile walk"),
            (.money, .equal, "2.00 USD", "two dollars fifty"), (.money, .equal, "2.00 GBP", "£2m"), (.money, .equal, "99.00 USD", "99 cents"), (.money, .equal, "50.00 USD", "two dollars fifty"),
        ])
    }
}
