import Foundation
import Testing
@testable import Local

/// Values that take several words to say are read whole and exactly, and their parts not at all
/// (milestone 9, D). Today is Wednesday 9 December 2026. One after the other: together
/// they take every core for seconds, and a test that waits for a timeout beside them runs out of time.
@Suite(.serialized)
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
            (.clock, .oneOf, "10:00 | 11:00", "10 or 11"), (.window, .within, "18:00 to 20:00", "6 to 8 pm"), (.clock, .equal, "18:00", "18:00 sharp"),
        ], [
            (.clock, .equal, "10:00", "10 or 11"), (.clock, .equal, "18:00", "6 people on Friday"), (.clock, .equal, "18:00", "6 small cakes"), (.clock, .equal, "18:00", "on 6 October"), (.clock, .equal, "18:00", "on the 6th"), (.clock, .equal, "18:00", "at 6 Hill Road"),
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
            (.count, .equal, "24", "about two dozen rolls"), (.quantity, .equal, "0.5 kg", "half a kilo or so"),
        ], [
            (.quantity, .equal, "1.5 m", "a metre and a quarter long"), (.quantity, .equal, "0.25 m", "a metre and a quarter long"), (.quantity, .equal, "1 metre", "a metre and a quarter long"), (.quantity, .equal, "2 metres", "two metres and a quarter"),
            (.quantity, .equal, "1.5 kg", "a pound and a half of mince"), (.count, .equal, "2", "two dozen rolls"), (.count, .equal, "2", "two and a half litres"), (.count, .equal, "3", "three-quarters of an hour"),
            (.count, .equal, "12", "a few dozen rolls"), (.count, .equal, "36", "a few dozen rolls"), (.count, .equal, "12", "half a dozen eggs"), (.count, .equal, "100", "a hundred and twenty chairs"),
            (.money, .atMost, "2.00 GBP", "£2 million"), (.count, .equal, "1000", "two and a half thousand leaflets"),
        ])
    }

    @Test("A length of time is read whole: hours with their minutes, a fortnight, a year and a half; how often is no length")
    func lengths() {
        Self.check([
            (.duration, .equal, "90", "for an hour and a half"), (.duration, .equal, "90", "the hour-and-a-half one"), (.duration, .equal, "70", "one that lasts an hour and ten"), (.duration, .equal, "130", "two hours and ten minutes"),
            (.duration, .equal, "45", "three-quarters of an hour"), (.duration, .equal, "30", "half an hour"), (.duration, .atMost, "165", "two and three-quarter hours, not a minute more"), (.duration, .equal, "135", "2 hours 15"),
            (.duration, .equal, "90", "1h 30m"), (.duration, .equal, "60", "for an hour"), (.duration, .equal, "75", "1.25 hours"), (.duration, .equal, "120", "for two hours"), (.duration, .equal, "120", "two hours a week"),
            (.quantity, .equal, "2 weeks", "for a fortnight"), (.quantity, .equal, "14 days", "for a fortnight"), (.quantity, .equal, "18 months", "for a year and a half"), (.quantity, .equal, "15 months", "a year and three months"), (.quantity, .equal, "1 month", "for a month"),
            (.duration, .equal, "60", "an hour and ten people"), (.duration, .equal, "60", "for around an hour"),
        ], [
            (.duration, .equal, "110", "one that lasts an hour and ten"), (.duration, .equal, "60", "an hour and a half"), (.duration, .equal, "120", "two and a half hours"), (.duration, .equal, "10", "two hours and ten minutes"), (.duration, .equal, "60", "£15 an hour"),
            (.quantity, .equal, "1 week", "twice a week"), (.quantity, .equal, "1 week", "three lessons a week"), (.quantity, .equal, "2 fortnights", "for a fortnight"), (.quantity, .equal, "14 nights", "for a fortnight"), (.quantity, .equal, "1 year", "for a year and a half"),
            (.duration, .equal, "70", "an hour and ten people"), (.duration, .equal, "120", "a couple of hours or so"), (.duration, .equal, "60", "an hour or two"),
        ])
    }

    @Test("A clock time in words is read whole, morning or evening left open, and its hour alone isn't said")
    func clocks() {
        Self.check([
            (.clock, .equal, "10:30", "at half past ten"), (.clock, .equal, "22:30", "at half past ten"), (.clock, .equal, "22:30", "before the last bus at half past 10"), (.clock, .equal, "19:45", "a quarter to eight"), (.clock, .equal, "20:15", "quarter past eight"), (.clock, .equal, "19:45", "a quarter to 8 pm"), (.clock, .equal, "22:30", "half ten pm"),
            (.clock, .equal, "17:40", "twenty to six"), (.clock, .equal, "18:10", "ten past six"), (.clock, .equal, "17:50", "ten minutes to six"), (.clock, .equal, "10:30", "half ten"), (.clock, .equal, "19:30", "at seven thirty"),
            (.clock, .atMost, "10:29", "before half past ten"), (.clock, .equal, "12:00", "at midday"), (.clock, .atMost, "00:00", "until midnight"), (.clock, .atMost, "23:59", "before midnight"), (.clock, .equal, "23:45", "quarter to midnight"),
            (.window, .within, "10:00 to 18:00", "from ten to six"), (.window, .equal, "10:30 to 12:15", "from half past ten until quarter past twelve"), (.window, .within, "14:00 to 15:30", "between two and half past three"), (.clock, .equal, "10:30", "around half past ten"),
        ], [
            (.clock, .equal, "10:00", "at half past ten"), (.clock, .equal, "20:00", "a quarter to eight"), (.clock, .equal, "18:00", "twenty to six"), (.clock, .equal, "10:00", "half ten"), (.clock, .equal, "19:00", "at seven thirty"), (.clock, .equal, "07:15", "a quarter to eight"),
            (.clock, .equal, "10:00", "around half past ten"), (.clock, .equal, "11:45", "quarter to midnight"), (.clock, .equal, "10:30", "ten thirty-minute sessions"), (.clock, .equal, "04:45", "a quarter to 5 people"), (.clock, .equal, "10:30", "half ten pizzas"), (.clock, .atMost, "23:59", "before twelve"),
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
            (.duration, .equal, "10", "sessions of 10 minutes and 2 hours"), (.duration, .equal, "120", "sessions of 10 minutes and 2 hours"), (.quantity, .equal, "1 week", "a week and half board"),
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
            (.duration, .equal, "130", "sessions of 10 minutes and 2 hours"), (.quantity, .equal, "1.5 weeks", "a week and half board"), (.number, .equal, "4200", "one that lasts an hour and ten"),
            (.duration, .equal, "90", "an hour and a quarter"), (.duration, .equal, "60", "an hour and a quarter"), (.duration, .equal, "15", "an hour and a quarter"),
            (.quantity, .equal, "1 year", "a year and a half"), (.quantity, .equal, "2 years", "a year and a half"), (.quantity, .equal, "2 weeks", "two and a half weeks"), (.clock, .equal, "22:00", "half past ten"),
            (.clock, .equal, "11:30", "half past ten"), (.clock, .equal, "09:20", "twenty to nine"), (.clock, .equal, "08:20", "twenty to nine"), (.clock, .equal, "18:10", "at ten to six"),
            (.clock, .equal, "18:00", "at ten to six"), (.clock, .equal, "10:00", "at ten to six"), (.count, .equal, "12", "two dozen"), (.quantity, .equal, "3 miles", "a third of a mile"),
            (.quantity, .equal, "25 miles", "a hundred and twenty-five miles"), (.window, .equal, "12:00 to 14:00", "noon to half past two"), (.window, .equal, "09:00 to 12:00", "from half nine till noon"),
            (.window, .equal, "12:00 to 13:00", "from noon for an hour and a half"), (.window, .equal, "10:00 to 11:00", "for ninety minutes from ten"),
            (.window, .equal, "09:00 to 14:00", "starting at 9, for 2 hours"), (.quantity, .equal, "3 m", "3 and a half metres"), (.quantity, .equal, "6 ft", "six foot two"),
            (.quantity, .equal, "2 pounds", "two pounds four ounces"), (.quantity, .equal, "4 oz", "two pounds four ounces"), (.quantity, .equal, "1 m", "one metre twenty"),
            (.quantity, .equal, "1 day", "half a day"), (.duration, .equal, "120", "a two-and-a-half-hour tour"), (.duration, .equal, "60", "1h30"), (.window, .equal, "20:00 to 12:00", "from 8 till midnight"),
        ])
    }

    @Test("A fraction in digits, money in two parts and in hundredths or thousands are read whole")
    func writtenShort() {
        Self.check([
            (.duration, .equal, "30", "1/2 hour"), (.duration, .equal, "30", "a 1/2 hour slot"), (.duration, .equal, "30", "1/2 an hour"), (.duration, .equal, "90", "1 1/2 hours"),
            (.duration, .equal, "45", "3/4 of an hour"), (.quantity, .equal, "1.5 miles", "a 1 1/2 mile walk"), (.quantity, .oneOf, "3 weeks | 4 weeks", "3/4 weeks"), (.count, .equal, "2", "flat 1/2, for 2 people"),
            (.money, .equal, "2.50 USD", "two dollars fifty"), (.money, .equal, "12.99 EUR", "12 euros 99"), (.money, .equal, "20.00 GBP", "20 pounds 30 minutes"),
            (.money, .equal, "20.00 GBP", "20 pounds 12 people"), (.money, .equal, "2000000.00 GBP", "£2m"), (.number, .equal, "1080", "a 1080p screen"), (.money, .equal, "2500.00 GBP", "£2.5k"),
            (.money, .equal, "0.99 USD", "99 cents"), (.money, .equal, "30.00 GBP", "30 pounds"), (.quantity, .equal, "2 kg", "2 kg"), (.money, .equal, "15.00 GBP", "15 pounds at 10 am"),
        ], [
            (.duration, .equal, "120", "1/2 hour"), (.duration, .equal, "60", "1 1/2 hours"), (.duration, .equal, "120", "1 1/2 hours"), (.quantity, .equal, "2 miles", "a 1 1/2 mile walk"),
            (.money, .equal, "2.00 USD", "two dollars fifty"), (.money, .equal, "2.00 GBP", "£2m"), (.money, .equal, "99.00 USD", "99 cents"), (.money, .equal, "50.00 USD", "two dollars fifty"), (.count, .equal, "5", "a 5k run"), (.quantity, .equal, "5 miles", "a 5k run"),
        ])
    }

    @Test("A number keeps its unit or its noun: what it's said of isn't another kind's length, measure or price")
    func ownUnits() {
        Self.check([
            (.duration, .equal, "120", "for two hours"), (.duration, .equal, "90", "a 90-minute massage"), (.duration, .equal, "45", "book 45 minutes with a tutor"), (.duration, .equal, "45", "a slot of 45"),
            (.duration, .equal, "120", "a 2-hour lesson for 3 people"), (.duration, .equal, "60", "one hour of tennis"), (.duration, .equal, "30", "30 min"), (.duration, .equal, "180", "3 hrs on the lake"),
            (.duration, .equal, "150", "2.5 hours"), (.duration, .equal, "150", "2.5h"), (.duration, .equal, "120", "a hundred and twenty minutes"), (.quantity, .equal, "3 kg", "a 3 kg parcel"),
            (.quantity, .equal, "3 kg", "a parcel of 3kg"), (.quantity, .equal, "6 weeks", "hold it for six weeks"), (.quantity, .equal, "3 months", "a three-month break"),
            (.quantity, .equal, "4 nights", "four nights in a cabin"), (.quantity, .equal, "2 rooms", "2 double rooms"), (.quantity, .equal, "10 rolls", "10 bread rolls"),
            (.quantity, .equal, "12 ft", "a 12ft trailer"), (.quantity, .equal, "5 ft", "5'6\" tall and 5 ft wide"), (.count, .equal, "120", "a hundred and twenty chairs"),
            (.count, .equal, "250", "two hundred and fifty leaflets"), (.count, .equal, "1200", "twelve hundred leaflets"), (.count, .equal, "45", "forty-five chairs"), (.count, .equal, "45", "forty five chairs"),
            (.count, .equal, "1", "a table by the window for one"), (.count, .equal, "2", "two of us"), (.count, .equal, "2", "a pair, so 2"), (.number, .equal, "2.5", "two and a half stars"),
            (.number, .equal, "4.5", "a 4.5 rating"), (.money, .equal, "120.00 GBP", "a hundred and twenty pounds"), (.money, .equal, "2.50 GBP", "two pounds fifty"), (.money, .equal, "0.50 GBP", "50p each"),
            (.money, .equal, "0.50 GBP", "fifty pence each"), (.money, .equal, "50.00 GBP", "under 50"), (.money, .equal, "50.00 GBP", "fifty quid"), (.money, .equal, "1500.00 GBP", "£1.5k"),
            (.money, .equal, "250.00 GBP", "two hundred and fifty pounds"), (.money, .equal, "45.00 EUR", "45 euros"), (.date, .equal, "2026-12-23", "a fortnight from today"),
            (.date, .equal, "2026-12-19", "a week on Saturday"), (.count, .equal, "6", "6 pm for 6"), (.duration, .equal, "90", "a 90 minute deep tissue massage"), (.duration, .equal, "45", "60 or 45 minutes"),
            (.duration, .oneOf, "60 | 90", "60 or 90 minutes"), (.duration, .equal, "90", "1 to 1.5 hours"), (.duration, .equal, "45", "a 45m lesson"), (.duration, .equal, "75", "75 mins of yoga"),
            (.duration, .equal, "120", "2hr"), (.duration, .equal, "120", "120 minutes"), (.duration, .equal, "30", "0.5 hours"), (.quantity, .equal, "2 nights", "2-night stay"),
            (.quantity, .equal, "2 nights", "stay for two nights, for 2 adults"), (.quantity, .equal, "2 adults", "2 adults and 3 children for 4 nights"),
            (.quantity, .equal, "3 children", "2 adults and 3 children for 4 nights"), (.quantity, .equal, "3 pizzas", "3 large margherita pizzas"), (.quantity, .equal, "2 passes", "2 day passes"),
            (.quantity, .equal, "6 bottles", "6 x 500 ml bottles"), (.quantity, .equal, "6 bottles", "6 bottles of 500 ml"), (.quantity, .equal, "500 ml", "6 bottles of 500 ml"),
            (.quantity, .equal, "4 sessions", "4 weekly sessions"), (.quantity, .equal, "2 tickets", "tickets: 2"), (.quantity, .equal, "8 weeks", "6 lessons over 8 weeks"),
            (.quantity, .equal, "1 week", "hold my papers for one week"), (.quantity, .equal, "10 miles", "10-mile race"), (.quantity, .equal, "12 months", "12-month contract"),
            (.quantity, .equal, "2 lanes", "two swimming lanes"), (.quantity, .equal, "5 m", "a room 4 x 5 m"), (.quantity, .equal, "4 m", "a room 4 x 5 m"), (.quantity, .equal, "4 hours", "4 to 5 hours"),
            (.money, .equal, "30.00 GBP", "30 quid"), (.money, .equal, "20.00 GBP", "20 max"), (.money, .equal, "7.00 GBP", "£7 at 7 pm"),
        ], [
            (.quantity, .equal, "2 miles", "two thirds of a mile"),
            (.duration, .equal, "120", "for two days"), (.duration, .equal, "120", "a room for 2 adults"), (.duration, .equal, "180", "a 3 kg parcel"), (.duration, .equal, "45", "a talk for 45 people"),
            (.duration, .equal, "30", "under 30 pounds, an hour long"), (.duration, .equal, "240", "a cabin for 4 nights"), (.duration, .equal, "60", "a flat with 1 bedroom"),
            (.duration, .equal, "120", "a lesson at 2 pm"), (.duration, .equal, "15", "a lesson on 15 December"), (.duration, .equal, "180", "three tickets for a one-hour tour"),
            (.duration, .equal, "120", "2 months"), (.duration, .equal, "30", "half past six"), (.duration, .equal, "15", "quarter to six"), (.duration, .equal, "45", "half an hour"),
            (.duration, .equal, "15", "half an hour"), (.duration, .equal, "30", "a quarter of an hour"), (.duration, .equal, "20", "a hundred and twenty minutes"),
            (.duration, .equal, "100", "a hundred and twenty minutes"), (.duration, .equal, "2", "for two hours"), (.quantity, .equal, "3 kg", "3 metres of 2 kg cord"),
            (.quantity, .equal, "2 weeks", "2 days a week"), (.quantity, .equal, "2 hours", "2 people for 3 hours"), (.quantity, .equal, "6 weeks", "6 lessons over 8 weeks"),
            (.quantity, .equal, "10 m", "10 ft by 3 m"), (.quantity, .equal, "90 minutes", "90 people for 45 minutes"), (.quantity, .equal, "3 days", "3 weeks and 2 days"), (.quantity, .equal, "3 m", "3 cm by 2 m"),
            (.quantity, .equal, "2 kg", "two and a half kg"), (.quantity, .equal, "20 kg", "a hundred and twenty kg"), (.quantity, .equal, "120 g", "120 kg"), (.quantity, .equal, "3 lb", "3 kg, not 5 lb"),
            (.quantity, .equal, "2 nights", "2 rooms for 3 nights"), (.count, .equal, "20", "a hundred and twenty chairs"), (.count, .equal, "100", "a hundred and twenty chairs"),
            (.count, .equal, "200", "two hundred and fifty leaflets"), (.count, .equal, "50", "two hundred and fifty leaflets"), (.count, .equal, "2", "two hundred leaflets"),
            (.count, .equal, "40", "forty-five chairs"), (.count, .equal, "5", "forty-five chairs"), (.count, .equal, "40", "forty five chairs"), (.count, .equal, "12", "twelve hundred leaflets"),
            (.count, .equal, "3", "three hundred"), (.count, .equal, "2", "the second Friday"), (.count, .equal, "150", "a hundred and a half"), (.number, .equal, "2", "two and a half stars"),
            (.number, .equal, "4", "a 4.5 rating"), (.money, .equal, "20.00 GBP", "a hundred and twenty pounds"), (.money, .equal, "100.00 GBP", "a hundred and twenty pounds"), (.money, .equal, "2.00 GBP", "£2.50"),
            (.money, .equal, "2.00 GBP", "two pounds fifty"), (.money, .equal, "50.00 GBP", "50p each"), (.money, .equal, "50.00 GBP", "fifty pence each"),
            (.money, .equal, "200.00 GBP", "two hundred and fifty pounds"), (.money, .equal, "1.50 GBP", "£1.5k"), (.date, .equal, "2026-12-12", "a week on Saturday"), (.date, .equal, "2026-12-10", "10 people"),
            (.duration, .equal, "120", "2 lanes for an hour"), (.duration, .equal, "60", "a table for 2 at 1"), (.duration, .equal, "180", "3-course dinner"), (.duration, .equal, "180", "January 3"),
            (.duration, .equal, "15", "January 15"), (.duration, .equal, "180", "3 of January"), (.duration, .equal, "30", "30%"), (.duration, .equal, "480", "8 am"), (.money, .equal, "30.00 GBP", "30 minutes"),
            (.money, .equal, "7.00 GBP", "7 pm"),
        ])
    }

    @Test("A time said with its half of the day is on that half, and a number of something is no time")
    func halves() {
        Self.check([
            (.clock, .equal, "19:00", "at 7 pm"), (.clock, .equal, "19:30", "at 7.30 pm"), (.clock, .equal, "19:30", "at 7:30pm"), (.clock, .equal, "14:00", "from 2 to 4 pm"), (.clock, .equal, "00:00", "12 am"),
            (.clock, .equal, "12:00", "12 pm"), (.clock, .equal, "07:00", "at seven"), (.clock, .equal, "19:00", "at seven"), (.clock, .equal, "09:15", "nine fifteen"),
            (.clock, .equal, "21:15", "quarter past nine in the evening"), (.window, .equal, "14:00 to 17:00", "from 2 pm for three hours"), (.window, .equal, "14:00 to 16:30", "from 2 pm for two and a half hours"),
            (.window, .equal, "09:00 to 17:00", "nine to five"), (.window, .equal, "14:00 to 15:30", "from 2 to half past three"),
            (.window, .equal, "10:30 to 11:15", "at half past ten for three-quarters of an hour"), (.window, .equal, "18:00 to 21:00", "between 6 and 9 pm"), (.window, .equal, "19:30 to 21:00", "from 7.30 to 9 pm"),
            (.window, .equal, "19:30 to 20:15", "from 7.30 for 45 minutes"), (.window, .equal, "10:00 to 12:30", "10am-12:30pm"), (.clock, .equal, "07:30", "7.30am"), (.clock, .equal, "19:30", "half seven p.m."),
            (.clock, .equal, "12:30", "12:30"), (.clock, .equal, "00:30", "00:30"), (.clock, .equal, "17:30", "17.30"), (.clock, .equal, "14:30", "14:30 on 9 January"),
        ], [
            (.clock, .equal, "07:00", "at 7 pm"), (.clock, .equal, "07:30", "at 7.30 pm"), (.clock, .equal, "07:30", "at 7:30pm"), (.clock, .equal, "21:00", "9 am"), (.clock, .equal, "00:00", "12 pm"),
            (.clock, .equal, "12:00", "12 am"), (.clock, .equal, "15:00", "for three hours"), (.clock, .equal, "14:00", "a room for 2 nights"), (.clock, .equal, "16:00", "2 pm for four hours"),
            (.clock, .equal, "18:00", "half past six"), (.clock, .equal, "18:30", "half past five"), (.clock, .equal, "17:45", "quarter past six"), (.clock, .equal, "18:15", "quarter to six"),
            (.clock, .equal, "18:00", "six people"), (.clock, .equal, "18:00", "quarter to six"), (.clock, .equal, "09:00", "nine fifteen"), (.clock, .equal, "15:00", "nine fifteen"),
            (.clock, .equal, "22:00", "for ten days"), (.window, .equal, "14:00 to 15:00", "from 2 pm for three hours"), (.window, .equal, "14:00 to 16:00", "from 2 pm for two and a half hours"),
            (.window, .equal, "14:00 to 14:30", "from 2 pm for two and a half hours"), (.window, .equal, "14:00 to 15:00", "from 2 to half past three"),
            (.window, .equal, "10:00 to 11:15", "at half past ten for three-quarters of an hour"), (.window, .equal, "10:30 to 11:00", "at half past ten for three-quarters of an hour"),
            (.window, .equal, "06:00 to 09:00", "between 6 and 9 pm"), (.clock, .equal, "15:00", "2.15 to 3 people"), (.clock, .equal, "14:50", "2.50 metres long"), (.clock, .equal, "19:30", "£7.30 each"),
            (.clock, .equal, "19:30", "7.30 kg"), (.window, .equal, "02:00 to 05:00", "from 2 pm for three hours"), (.clock, .equal, "06:30", "half past six pm"),
        ])
    }

    @Test("A number that's only loosened is held to that number")
    func loosened() {
        Self.check([
            (.money, .equal, "50.00 GBP", "about £50"), (.duration, .equal, "120", "around two hours"), (.duration, .equal, "120", "about 2 hours"), (.duration, .equal, "120", "2 hours or so"),
            (.duration, .equal, "60", "an hour or so"), (.quantity, .equal, "3 kg", "roughly 3 kg"), (.count, .equal, "40", "around 40 people"), (.count, .equal, "40", "40 people or so"),
            (.count, .equal, "6", "half a dozen or so"), (.clock, .equal, "19:30", "about 7:30"), (.clock, .equal, "19:30", "around 7.30 pm"), (.clock, .equal, "12:00", "around noon"),
            (.clock, .equal, "19:00", "7ish"), (.clock, .equal, "19:00", "sevenish"), (.clock, .equal, "19:00", "7 pm or so"), (.clock, .equal, "19:00", "7-ish on Friday"), (.clock, .equal, "12:00", "noonish"),
            (.clock, .equal, "19:30", "half sevenish"), (.clock, .equal, "20:00", "around 8 would suit"), (.duration, .equal, "120", "2 hours or thereabouts"), (.duration, .equal, "120", "2 hours, give or take"),
            (.duration, .equal, "120", "two-ish hours"), (.count, .equal, "40", "40-odd people"), (.count, .equal, "40", "40ish people"), (.count, .equal, "40", "fortyish people"), (.duration, .equal, "120", "approx 2 hours"),
            (.duration, .equal, "120", "approx. 2 hours"), (.duration, .equal, "120", "~2 hours"), (.count, .equal, "40", "circa 40 chairs"), (.duration, .equal, "120", "nearly two hours"),
            (.window, .equal, "14:00 to 17:00", "from around 2 pm for three hours"), (.window, .equal, "14:00 to 17:00", "from 2 pm for about three hours"),
        ], [
            (.count, .equal, "7", "sevenish"), (.count, .equal, "7", "around 7ish"), (.clock, .equal, "19:00", "7ish people"), (.duration, .equal, "60", "around two hours"), (.duration, .equal, "720", "noonish"),
            (.count, .equal, "4", "forty-something people"), (.count, .equal, "40", "forty-something people"),
        ])
    }

    @Test("A phrase stops where the next one starts, and a number is of what's beside it")
    func edges() {
        Self.check([
            // A length, and then a time, a day or people of its own.
            (.duration, .equal, "120", "the hall for 2 hours 6-8pm on Friday"), (.window, .equal, "18:00 to 20:00", "the hall for 2 hours 6-8pm on Friday"), (.duration, .equal, "120", "the court for two hours 10 till 12"),
            (.duration, .equal, "180", "a minibus for 3 hours 10 of us"), (.duration, .equal, "180", "the van for 3 hours 14/12"), (.duration, .equal, "135", "parking for 2 hours, 15 minutes"), (.duration, .equal, "135", "2 hrs & 15 mins"),
            (.duration, .equal, "60", "three one-hour lessons"), (.duration, .equal, "15", "two quarter-hour slots"), (.duration, .equal, "30", "two thirty minute sessions"), (.quantity, .oneOf, "1 week | 10 days", "a week or ten days"),
            // Clock times before what they're the time of.
            (.clock, .equal, "07:30", "the 7.30 train to Leeds"), (.clock, .equal, "10:30", "the ten thirty train"), (.clock, .equal, "12:00", "lunch at 12 noon"), (.clock, .equal, "19:30", "a table for two seven thirty tonight"),
            (.count, .equal, "12", "change our table from 20 to 12"), (.clock, .equal, "11:40", "leave at twenty to twelve"), (.clock, .equal, "15:00", "what about 3 pm on Friday"), (.duration, .equal, "120", "what about 2 hours on the lake"),
            // How long, and from which day.
            (.date, .equal, "2026-12-14", "a skip for at least 2 weeks from Monday"), (.quantity, .equal, "2 weeks", "a skip for at least 2 weeks from Monday"), (.date, .equal, "2026-12-14", "a digger for 1 or 2 weeks from Monday"),
            (.date, .equal, "2026-12-14", "a cleaner every two weeks on Monday"),
            // A weekday beside its date.
            (.date, .equal, "2026-12-18", "a room on Friday the 18th"), (.date, .equal, "2026-12-19", "Saturday 19 December"), (.date, .equal, "2026-12-19", "19 December, Saturday"), (.date, .equal, "2026-12-18", "Friday next week"),
            (.date, .equal, "2027-01-09", "the 2nd Saturday in January"), (.date, .equal, "2026-12-12", "in 3 days"), (.date, .equal, "2026-12-23", "in two weeks' time"),
            // Dozens and fractions with their noun, and money in its parts.
            (.quantity, .equal, "24 rolls", "two dozen rolls and butter for 20 people"), (.quantity, .equal, "2 dozen", "two dozen oysters"), (.quantity, .equal, "2.5 kg", "two point five kg of rice"), (.quantity, .equal, "2.5 acres", "2 1/2 acres"),
            (.money, .equal, "1.50 GBP", "a pound fifty each"), (.money, .equal, "2.50 GBP", "two pounds and fifty pence"), (.money, .equal, "75000.00 GBP", "a salary of 75k"), (.money, .equal, "50.00 USD", "I'll pay 50 USD"),
            (.money, .equal, "250000.00 INR", "2.5 lakh rupees"), (.money, .equal, "50.00 GBP", "£50 ALL in"), (.money, .equal, "40.00 GBP", "£40 max, or 45"),
        ], [
            (.duration, .equal, "126", "the hall for 2 hours 6-8pm on Friday"), (.duration, .equal, "130", "the court for two hours 10 till 12"), (.duration, .equal, "190", "a minibus for 3 hours 10 of us"),
            (.duration, .equal, "194", "the van for 3 hours 14/12"), (.duration, .equal, "120", "parking for 2 hours, 15 minutes"), (.duration, .equal, "230", "two thirty minute sessions"), (.duration, .equal, "30", "two quarter-hour slots"),
            (.duration, .equal, "120", "a table for 2 at 7"), (.duration, .equal, "180", "pitch 3 for ninety minutes"), (.clock, .equal, "00:00", "lunch at 12 noon"), (.clock, .equal, "11:40", "change our table from 20 to 12"),
            (.date, .equal, "2026-12-28", "a skip for at least 2 weeks from Monday"), (.date, .equal, "2026-12-28", "a cleaner every two weeks on Monday"),
            (.date, .equal, "2026-12-11", "a room on Friday the 18th"), (.date, .equal, "2026-12-12", "Saturday 19 December"), (.date, .equal, "2026-12-12", "19 December, Saturday"), (.date, .equal, "2026-12-11", "Friday next week"),
            (.date, .equal, "2026-12-19", "this Saturday"), (.date, .equal, "2027-01-02", "the 2nd Saturday in January"),
            (.date, .equal, "2027-02-04", "3 February for 4 nights"), (.date, .equal, "2026-12-08", "the 20th of December for 8 of us"),
            (.quantity, .equal, "24 people", "two dozen rolls and butter for 20 people"), (.quantity, .equal, "2.5 bottles", "two and a half bags of ice and 6 bottles"), (.quantity, .equal, "4 posters", "200 A4 posters"), (.quantity, .equal, "5 kg", "two point five kg of rice"),
            (.money, .equal, "1.00 GBP", "a pound fifty each"), (.money, .equal, "2.00 GBP", "two pounds and fifty pence"), (.money, .equal, "0.50 GBP", "two pounds and fifty pence"), (.money, .equal, "75.00 GBP", "a salary of 75k"),
            (.money, .equal, "50.00 GBP", "I'll pay 50 USD"), (.money, .equal, "50.00 GBP", "AUD 50"), (.money, .equal, "4.00 GBP", "4 tickets, £30 each"), (.count, .equal, "12", "5 tickets at £12"), (.count, .equal, "7", "5 tickets for the 7 pm show"),
        ])
    }

    @Test("A window ends where the words that join it to its start end it, and nowhere else")
    func joined() {
        Self.check([
            (.window, .equal, "14:30 to 15:45", "court 5, from 2:30 pm for an hour and a quarter"), (.window, .equal, "14:20 to 15:00", "from twenty past two in the afternoon for forty minutes"),
            (.window, .equal, "22:00 to 23:30", "from ten at night for an hour and a half"), (.window, .equal, "12:00 to 15:30", "from noon, three and a half hours in all"), (.window, .equal, "14:00 to 16:30", "for two and a half hours, starting at 2 pm"), (.window, .equal, "08:15 to 09:00", "from quarter past eight in the morning on Friday, for forty-five minutes"),
            (.window, .within, "08:00 to 16:00", "any time eight to four"), (.window, .equal, "08:00 to 09:00", "from eight till nine in the morning, then from three till six"), (.window, .equal, "15:00 to 18:00", "from eight till nine in the morning, then from three till six"),
            (.window, .equal, "18:00 to 20:00", "6 to 8 pm"), (.window, .equal, "18:00 to 20:00", "6-8 pm"), (.window, .equal, "08:00 to 20:00", "from 8 am to 8"), (.window, .equal, "21:00 to 02:00", "from nine in the evening until two"), (.window, .equal, "21:00 to 23:00", "between 9 and 11, please"),
            (.window, .equal, "2026-12-11 14:00 to 2026-12-13 16:00", "from 2 pm on Friday to 4 pm on Sunday"), (.window, .equal, "2026-12-11 23:00 to 2026-12-12 05:15", "from 11 pm on Friday until quarter past five"),
            (.window, .equal, "09:00 to 12:00", "The van comes at 9 am and leaves at noon"), (.clock, .equal, "18:00", "6 to 8 pm"), (.clock, .equal, "17:00", "nine to five"),
        ], [
            (.window, .equal, "14:30 to 17:00", "court 5, from 2:30 pm for an hour and a quarter"), (.window, .equal, "14:20 to 14:40", "from twenty past two in the afternoon for forty minutes"), (.window, .equal, "02:20 to 03:00", "from twenty past two in the afternoon for forty minutes"),
            (.window, .equal, "12:00 to 15:00", "from noon, three and a half hours in all"), (.window, .equal, "13:00 to 15:30", "table 3 from 1 pm for two hours. It's free until 3:30 pm."),
            (.window, .equal, "08:00 to 18:00", "from eight till nine in the morning, then from three till six"), (.window, .equal, "06:00 to 20:00", "6 to 8 pm"), (.window, .equal, "08:00 to 08:00", "from 8 am to 8"), (.window, .equal, "09:00 to 23:00", "between 9 and 11, please"),
            (.window, .equal, "08:00 to 04:00", "any time eight to four"), (.window, .equal, "2026-12-11 14:00 to 2026-12-12 16:00", "from 2 pm on Friday to 4 pm on Sunday"), (.window, .equal, "2026-12-11 23:00 to 2026-12-13 05:15", "from 11 pm on Friday until quarter past five"),
            (.clock, .equal, "06:00", "6 to 8 pm"), (.clock, .equal, "05:00", "from nine in the morning to five"), (.window, .equal, "20:00 to 22:00", "a bit after 8 pm for two hours"), (.window, .equal, "10:00 to 11:15", "from 10 am for an hour, fifteen minutes of it outside"),
        ])
    }

    @Test("A clock time is on the half of the day that's said beside it, and a number that only names something is no time")
    func saidHalves() {
        Self.check([
            (.clock, .equal, "21:15", "at quarter past nine in the evening"), (.clock, .equal, "05:45", "quarter to six tomorrow morning"), (.clock, .equal, "17:30", "at half past five on Friday evening"), (.clock, .equal, "23:00", "at eleven at night"), (.clock, .equal, "00:30", "half past twelve at night"),
            (.clock, .equal, "07:00", "7 in the morning"), (.clock, .equal, "08:05", "at eight oh five"), (.clock, .equal, "20:05", "at eight oh five"), (.clock, .equal, "20:05", "the twenty oh five"), (.clock, .equal, "19:00", "doors open at nineteen hundred hours"), (.clock, .equal, "18:00", "Friday's supper, doors 1800 hours"), (.clock, .equal, "15:00", "kick-off fifteen hundred hours, pitch 3"),
            (.clock, .equal, "13:30", "at thirteen thirty hours on the 12th"), (.clock, .equal, "13:30", "from 1330 hours"), (.clock, .equal, "08:45", "at oh eight forty-five"), (.clock, .equal, "14:00", "Friday, 1400 hours, at the gate"), (.clock, .equal, "07:15", "there by 0715"),
            (.window, .equal, "09:00 to 17:30", "open to us from 0900 to 1730"), (.window, .equal, "09:00 to 17:30", "Monday, 0900-1730"), (.window, .equal, "19:00 to 21:30", "from nineteen hundred hours for two and a half hours"), (.clock, .equal, "19:00", "at nineteen hundred hours, with 7 long benches"),
            (.clock, .equal, "09:30", "by 0930 hours"),
            (.clock, .equal, "06:00", "at oh six hundred hours"), (.clock, .equal, "19:30", "doors at nineteen thirty"), (.clock, .equal, "05:45", "at a quarter of six"), (.quantity, .equal, "0.25 miles", "by a quarter of a mile"),
            (.clock, .equal, "19:00", "Friday 7 if you can"), (.clock, .atMost, "20:00", "7 or 8 on Friday"), (.clock, .oneOf, "18:30 | 19:00", "half past six or seven"), (.clock, .equal, "15:00", "3 this afternoon"), (.clock, .equal, "14:30", "a 2.30 viewing"),
        ], [
            (.clock, .equal, "09:15", "at quarter past nine in the evening"), (.clock, .equal, "17:45", "quarter to six tomorrow morning"), (.clock, .equal, "05:30", "at half past five on Friday evening"), (.clock, .equal, "12:30", "half past twelve at night"), (.clock, .equal, "19:00", "7 in the morning"),
            (.clock, .equal, "08:00", "at eight oh five"), (.clock, .equal, "05:00", "at eight oh five"), (.clock, .equal, "08:05", "at eight oh five in the evening"), (.clock, .equal, "18:00", "a pass for 1800 hours"), (.clock, .equal, "18:00", "at eighteen hundred pounds"), (.clock, .equal, "18:00", "up to eighteen hundred"), (.clock, .equal, "13:00", "at thirteen thirty hours"), (.clock, .equal, "20:00", "at oh eight hundred hours"),
            (.clock, .equal, "18:00", "from 1500 to 1800 leaflets"), (.clock, .equal, "19:07", "at nineteen hundred hours, with 7 long benches"), (.count, .equal, "19", "at nineteen hundred hours, with 7 long benches"), (.count, .equal, "1900", "at nineteen hundred hours, with 7 long benches"), (.clock, .equal, "07:15", "code 0715 for the gate"), (.clock, .equal, "07:15", "code 0715-2030"), (.clock, .equal, "09:00", "order 0900 to 7730 Hill Road"), (.clock, .equal, "15:00", "we only need fifteen hundred hours"), (.clock, .equal, "15:00", "fifteen hundred hours of light"), (.clock, .equal, "06:15", "at a quarter of six"), (.clock, .equal, "19:00", "doors at nineteen thirty"), (.clock, .equal, "14:30", "for fourteen thirty-minute lessons"),
            (.clock, .equal, "16:00", "court 4, by the window"), (.clock, .equal, "16:00", "court 4 on Friday"), (.clock, .equal, "17:00", "we need 5"), (.clock, .equal, "16:00", "a table for 4, half seven tonight"), (.clock, .equal, "16:00", "a table for 4 tonight"), (.clock, .equal, "20:00", "about 8 of us"), (.clock, .equal, "20:00", "7 or 8 on Friday"), (.clock, .equal, "18:30", "half past six or seven"), (.count, .equal, "36", "two or three dozen"),
        ])
    }

    @Test("The number words that the formatter doesn't read are read exactly: a score, a gross, triplets, eighths, one for each day of the week")
    func otherNumbers() {
        Self.check([
            (.count, .equal, "40", "two score of lanterns"), (.count, .equal, "65", "He's three score and five"), (.count, .equal, "20", "a score of lanterns"), (.count, .equal, "144", "a gross of pegs"), (.count, .equal, "288", "two gross of pegs"), (.count, .equal, "13", "a baker's dozen of buns"),
            (.money, .equal, "2000.00 GBP", "two grand at most"), (.count, .equal, "2", "a card for the twins"), (.count, .equal, "3", "hats for my triplets"), (.count, .equal, "4", "supper for the quartet"),
            (.count, .equal, "4", "a tee time for our foursome"), (.count, .equal, "2", "a card for the couple"), (.count, .equal, "2", "tickets for both of us"), (.count, .equal, "2", "Water the roses twice"), (.count, .equal, "2", "a brace of partridge"), (.count, .equal, "13", "a bakers dozen of buns"), (.quantity, .equal, "0.125 inches", "an eighth-inch gap"),
            (.quantity, .equal, "2.5 kg", "two kilos five hundred, all plums"), (.quantity, .equal, "150 seconds", "two minutes thirty"),
            (.count, .equal, "7", "a jar for every day of the week"), (.count, .equal, "24", "two cards for each month of the year"),
            (.quantity, .equal, "0.375 inches", "three-eighths of an inch"), (.quantity, .equal, "0.125 inches", "an eighth of an inch"), (.quantity, .equal, "0.1 miles", "a tenth of a mile"), (.quantity, .equal, "2.375 inches", "two and three-eighths inches"), (.quantity, .equal, "0.1875 inches", "3/16 inch"),
            (.quantity, .equal, "10 years", "for another decade"), (.quantity, .equal, "50 years", "half a century"), (.quantity, .equal, "20 years", "two decades"), (.quantity, .equal, "172 lb", "12 stone 4"),
            (.date, .equal, "2026-12-12", "this coming Saturday"), (.date, .equal, "2027-01-05", "the 5th of next month"), (.money, .equal, "500.00 ZAR", "R500 a night"),
        ], [
            (.count, .equal, "2", "two score of lanterns"), (.count, .equal, "60", "He's three score and five"), (.count, .equal, "5", "He's three score and five"), (.count, .equal, "20", "a score of 90"), (.count, .equal, "144", "my gross income"), (.count, .equal, "12", "a baker's dozen of buns"),
            (.money, .equal, "2.00 GBP", "two grand at most"), (.money, .equal, "1000.00 GBP", "a grand piano"), (.count, .equal, "2", "a couple of days"), (.count, .equal, "2", "in the last couple of days"), (.count, .equal, "5", "a five-a-side pitch"), (.count, .equal, "1", "a one-to-one lesson"),
            (.count, .equal, "1", "one jar for every day of the week"), (.count, .equal, "2", "two cards for each month of the year"), (.count, .equal, "12", "one for each week of the year"),
            (.quantity, .equal, "3 inches", "three-eighths of an inch"), (.quantity, .equal, "8 inches", "three-eighths of an inch"), (.duration, .equal, "20", "a third hour"), (.quantity, .equal, "1 year", "for another decade"), (.quantity, .equal, "100 years", "half a century"), (.quantity, .equal, "2 years", "two decades"),
            (.date, .equal, "2026-12-05", "the 5th of next month"), (.date, .equal, "2026-12-19", "this coming Saturday"), (.count, .equal, "45", "a 45-minute lesson"), (.duration, .equal, "30", "30 an hour"), (.money, .equal, "0.50 USD", "50p each"),
        ])
        // The number that's one word with its unit is of a fact in that unit.
        let course = Grounding.ground([WrittenFact(label: "Weeks", relation: .equal, type: .count, value: "6"), WrittenFact(label: "People", relation: .equal, type: .count, value: "6")], ask: "a 6-week course", notes: [], today: Self.today)
        #expect(course.kept.map(\.fact.label) == ["Weeks"])
    }

    @Test("A share, a rate, a thousand written apart, how many of a pack and who a price is for are no value of another kind")
    func besides() {
        Self.check([
            (.quantity, .equal, "40 square metres", "a 40 square metre flat"), (.quantity, .equal, "0.5 acres", "half an acre of grass"), (.quantity, .equal, "3 passes", "3 day passes"), (.quantity, .equal, "25 kg", "2 x 25 kg of sand"), (.count, .equal, "2", "2 x 25 kg of sand"),
            (.quantity, .equal, "750 ml", "six 750ml bottles"), (.count, .equal, "6", "six 750ml bottles"), (.money, .equal, "50.00 AUD", "A$50 for the lot"), (.money, .equal, "50.00 CAD", "CA$50 for the lot"), (.money, .equal, "50.00 USD", "US$50 for the lot"),
            (.money, .equal, "2.50 GBP", "£2.50 each for 12"), (.money, .equal, "200.00 GBP", "a budget of 200 for 2 people"), (.money, .atMost, "50.00 GBP", "I'd get it for 50"), (.money, .atMost, "30.00 GBP", "20 or 30 pounds"), (.money, .atMost, "20.00 GBP", "20 or 30 pounds"),
            (.date, .equal, "2026-12-04", "4 December for 3"), (.date, .equal, "2026-12-15", "the skip for a week from the 15th"),
        ], [
            (.count, .equal, "10", "10% off for groups"), (.count, .equal, "500", "1 500 leaflets"), (.count, .equal, "1", "1 500 leaflets"), (.money, .equal, "500.00 ZAR", "a cottage under R1 500"), (.count, .equal, "24", "a 24/7 plumber"), (.number, .equal, "2", "two thirds of the deposit"),
            (.quantity, .equal, "40 metres", "a 40 square metre flat"), (.quantity, .equal, "2 kg", "2 x 25 kg of sand"), (.quantity, .equal, "6 ml", "six 750ml bottles"), (.quantity, .equal, "750 bottles", "six 750ml bottles"), (.quantity, .equal, "18 courses", "a three-course dinner for eighteen"),
            (.money, .equal, "50.00 USD", "A$50 for the lot"), (.money, .equal, "12.00 GBP", "£2.50 each for 12"), (.money, .equal, "2.00 GBP", "a budget of 200 for 2 people"), (.money, .equal, "6.00 GBP", "50p a ride, 6 rides"), (.money, .equal, "9.00 EUR", "twenty euros a head for 9"),
            (.date, .equal, "2026-12-03", "4 December for 3"), (.date, .equal, "2026-12-04", "a December weekend for 4"), (.date, .equal, "2026-12-15", "a week from the 15th"),
        ])
    }

    @Test("A number word that's part of a name, or stands for something else, says no number")
    func names() {
        Self.check([
            (.count, .equal, "8", "The Heron has room for eight"), (.count, .equal, "2", "Two tickets, please"), (.count, .equal, "2", "Hello! Two tickets, please"), (.count, .equal, "2", "Tickets:\nTwo adults"), (.count, .equal, "2", "BOOK TWO SEATS AT THE GRAND"), (.count, .equal, "2", "Book Two Seats For Friday"),
            (.quantity, .equal, "0.5 acres", "half an acre at Half Mile Barn"), (.clock, .equal, "12:00", "lunch at Noon on Friday"), (.count, .equal, "1", "just one, please"), (.count, .equal, "1", "one ticket"), (.count, .equal, "1", "one for each of us"),
        ], [
            (.count, .equal, "9", "the walk from the Nine Lanterns"), (.clock, .equal, "21:00", "the coach that leaves the Nine Lanterns"), (.quantity, .equal, "0.5 miles", "the stalls at Half Mile Barn"), (.count, .equal, "3", "a table at Trio Cafe"),
            (.count, .equal, "1", "the one at quarter past six"), (.count, .equal, "1", "somewhere one can sit"), (.count, .equal, "1", "the small one"),
        ])
    }

    @Test("Of so many of so many, a fact holds how many there are of what it names: the boxes, or all that's in them")
    func packs() {
        func kept(_ label: String, _ value: String, _ ask: String) -> Bool { !Grounding.ground([WrittenFact(label: label, relation: .equal, type: .count, value: value)], ask: ask, notes: [], today: Self.today).kept.isEmpty }
        let eggs = "three boxes of a dozen quail eggs", bulbs = "Five bags of forty tulip bulbs, please", guests = "two tables of 6", cola = "two six-packs of ginger beer"
        for (label, value, ask) in [("Quail eggs", "36", eggs), ("Boxes", "3", eggs), ("Boxes of eggs", "3", eggs), ("Order size", "3", eggs), ("Tulip bulbs", "200", bulbs), ("Bags", "5", bulbs), ("Guests", "12", guests), ("Tables", "2", guests), ("Ginger beer", "12", cola),
                                    ("Walkers", "12", "a group of 12 walkers"), ("Tickets", "2", "two of the 6 tickets"), ("Lessons", "3", "three lessons of 45 minutes")] {
            #expect(kept(label, value, ask), "\(label) \(value) in \(ask)")
        }
        for (label, value, ask) in [("Quail eggs", "3", eggs), ("Quail eggs", "12", eggs), ("Boxes", "12", eggs), ("Boxes", "36", eggs), ("Tulip bulbs", "40", bulbs), ("Tulip bulbs", "5", bulbs), ("Guests", "6", guests), ("Guests", "2", guests), ("Ginger beer", "2", cola), ("Ginger beer", "6", cola)] {
            #expect(!kept(label, value, ask), "\(label) \(value) in \(ask)")
        }
        Self.check([(.quantity, .equal, "36 eggs", eggs), (.quantity, .equal, "3 boxes", eggs)], [(.quantity, .equal, "12 eggs", eggs), (.quantity, .equal, "3 eggs", eggs), (.quantity, .equal, "12 boxes", eggs)])
    }

    @Test("A fraction in any of its forms is read with its unit, its dozen or its million")
    func writtenFractions() {
        Self.check([
            (.duration, .equal, "90", "the pool for an hour & a half"), (.duration, .equal, "150", "the shed for 2 an a half hours"), (.duration, .equal, "90", "hour n a half of tennis"), (.duration, .equal, "45", "¾ of an hour"), (.duration, .equal, "30", "½ an hour"),
            (.duration, .equal, "80", "1 1/3 hours"), (.duration, .equal, "80", "an hour and a third at most"), (.duration, .equal, "105", "1:45 hours on the water"), (.duration, .equal, "185", "three hours five, with the break"), (.quantity, .equal, "0.5 kg", "½ a kilo of figs"),
            (.quantity, .equal, "0.25 miles", "¼ of a mile"), (.quantity, .equal, "0.5 miles", "0.5 of a mile"), (.quantity, .equal, "0.5 cm", "a gap of .5 cm"), (.quantity, .equal, "0.5 cm", "nought point five cm"), (.quantity, .equal, "0.2 cm", "point two cm"),
            (.count, .equal, "6", "1/2 dozen plums"), (.count, .equal, "6", "½ a dozen plums"), (.count, .equal, "18", "1 1/2 dozen plums"), (.money, .equal, "1500000.00 USD", "a million and a half dollars"), (.money, .equal, "500000.00 USD", "1/2 million dollars"),
            (.count, .equal, "1300", "one thousand, three hundred bricks"), (.count, .equal, "130", "hundred and thirty bricks"), (.count, .equal, "230", "two hundred & thirty bricks"), (.quantity, .equal, "30 square metres", "30m² of turf"), (.quantity, .equal, "30 square metres", "30 metres squared"),
            (.money, .equal, "1200000.00 GBP", "£1.2 m for the barn"), (.money, .equal, "5000.00 GBP", "£5 thou"), (.money, .equal, "3500.00 GBP", "three and a half k for the roof, in pounds"), (.money, .equal, "0.50 USD", "$.50 a plum"),
        ], [
            (.duration, .equal, "60", "the pool for an hour & a half"), (.duration, .equal, "30", "the shed for 2 an a half hours"), (.duration, .equal, "60", "¾ of an hour"), (.duration, .equal, "180", "1 1/3 hours"), (.duration, .equal, "60", "an hour and a third at most"),
            (.duration, .equal, "180", "three hours five, with the break"), (.clock, .equal, "13:45", "1:45 hours on the water"), (.quantity, .equal, "1 mile", "¼ of a mile"), (.quantity, .equal, "5 cm", "a gap of .5 cm"), (.quantity, .equal, "5 cm", "nought point five cm"),
            (.count, .equal, "24", "1/2 dozen plums"), (.quantity, .equal, "3 miles", "a 2/3 mile loop"), (.count, .equal, "1000", "one thousand, three hundred bricks"), (.count, .equal, "300", "one thousand, three hundred bricks"), (.count, .equal, "30", "hundred and thirty bricks"),
            (.count, .equal, "200", "two hundred & thirty bricks"), (.quantity, .equal, "30 metres", "30m² of turf"), (.duration, .equal, "30", "30m² of turf"), (.money, .equal, "1.20 GBP", "£1.2 m for the barn"), (.money, .equal, "5.00 GBP", "£5 thou"),
        ])
    }

    @Test("A number is of what's beside it: a price, a size, a room's number, an age or a pair of numbers is no time and no count of something else")
    func ofWhat() {
        Self.check([
            (.clock, .equal, "07:30", "the 07:30 ferry"), (.clock, .equal, "19:00", "at 7 each Monday"), (.clock, .equal, "10:30", "a table for four ten thirty on Sunday"), (.clock, .equal, "20:00", "supper at eight fifteen of us"), (.clock, .equal, "18:10", "ten after six"), (.clock, .equal, "21:30", "the half nine show"), (.clock, .equal, "16:45", "a quarter to five appointment"), (.clock, .equal, "19:30", "seven thirty dinner for four"), (.clock, .equal, "21:05", "the nine oh five showing"), (.clock, .equal, "19:45", "quarter til 8"),
            (.quantity, .equal, "2 years", "2 yrs on the job"),
            (.clock, .equal, "18:10", "by ten after six"), (.clock, .equal, "19:40", "twenty till eight"), (.clock, .equal, "15:50", "the last boat is at 10 to 4"), (.clock, .equal, "21:35", "the twenty-five to ten boat"), (.clock, .equal, "19:00", "7 oclock"), (.clock, .equal, "16:30", "16h30"),
            (.clock, .equal, "19:30", "doors 7:30p"), (.clock, .equal, "18:30", "doors at 1830hrs"), (.quantity, .equal, "2 tickets", "two £25 tickets"), (.quantity, .equal, "1 night", "for one night"), (.count, .equal, "4", "four 10 litre tubs"), (.quantity, .equal, "10 litres", "four 10 litre tubs"),
            (.quantity, .equal, "2 courses", "a two-course lunch"), (.money, .equal, "800.00 GBP", "an 800 quid laptop"), (.duration, .equal, "45", "Slots: 45"), (.count, .equal, "2", "Book 2 for Sunday"), (.count, .atLeast, "4", "four to six nights"), (.quantity, .atLeast, "4 nights", "between four and six nights"), (.quantity, .atLeast, "4 nights", "4-6 nights"), (.clock, .equal, "19:00", "7 o'clock tonight"),
            (.window, .equal, "18:00 to 20:00", "Tuesdays 6-8 pm"), (.money, .atMost, "3000.00 GBP", "£2 to 3k"), (.count, .equal, "80", "there'll be 80 dancing"), (.window, .equal, "2026-12-11 22:00 to 2026-12-12 07:00", "a sitter from 10 pm on Friday until 7 am on Saturday"),
            (.window, .equal, "2026-12-11 22:00 to 2026-12-12 07:00", "a sitter on Friday, from 10 pm to 7 am"), (.number, .equal, "3.25", "three point two five percent"), (.date, .equal, "2026-12-13", "Sun 13 Dec"), (.date, .equal, "2026-12-12", "are you free Sat at 7"), (.clock, .equal, "19:30", "07:30 in the evening"), (.clock, .equal, "19:30", "this evening at 07:30"), (.duration, .equal, "25", "a 25m slot"),
        ], [
            (.clock, .equal, "19:30", "the 07:30 ferry"), (.clock, .equal, "20:00", "tickets are £8.00"), (.clock, .equal, "16:25", "a loan at 4.25%"), (.clock, .equal, "17:15", "a loan at 5.15 percent"), (.clock, .equal, "12:00", "from 12 a month"), (.clock, .equal, "21:00", "from 9 each"),
            (.clock, .equal, "13:20", "one twenty page booklet"), (.clock, .equal, "18:50", "wine at six fifty a glass"), (.clock, .equal, "18:00", "a rug 8 by 6"), (.clock, .equal, "20:00", "a rug 8 by 6"), (.clock, .equal, "14:40", "a rug 1.80 by 2.40"), (.clock, .equal, "12:12", "the fair is on 12.12"), (.clock, .equal, "14:00", "at 2 of your shops"),
            (.clock, .equal, "18:00", "keep the boiler at 18"), (.clock, .equal, "20:00", "turn the boiler up to 20 tonight"), (.clock, .equal, "20:16", "here since twenty sixteen"), (.clock, .equal, "14:50", "up to two fifty for the bike"), (.clock, .equal, "16:10", "a table for four ten thirty on Sunday"),
            (.clock, .equal, "20:15", "supper at eight fifteen of us"), (.clock, .equal, "18:00", "ten after six"), (.clock, .equal, "20:00", "twenty till eight"), (.clock, .equal, "16:00", "the last boat is at 10 to 4"), (.clock, .equal, "19:00", "my girl turns 7 on Friday"),
            (.clock, .equal, "22:00", "10 should be enough"), (.clock, .equal, "15:00", "Adults: 2, children: 3"), (.clock, .equal, "14:00", "2-3 hundred bricks"), (.clock, .equal, "14:00", "a 2-2 draw"), (.clock, .equal, "23:00", "leave it at 11 The Green for us"),
            (.count, .equal, "15", "Take bus 15 to the pier"), (.duration, .equal, "15", "Take bus 15 to the pier"), (.count, .equal, "30", "I'm 30 and a beginner"), (.duration, .equal, "90", "my gran is 90 now"), (.count, .equal, "70", "my gran's 70 and spry"), (.count, .equal, "5", "a 5 star cabin"),
            (.count, .equal, "8", "an 8 person tent"), (.count, .equal, "1", "Formula 1 tickets"), (.count, .equal, "60", "a 60 watt bulb"), (.count, .equal, "3", "a 3 month membership"), (.count, .equal, "19", "covid-19 tests"), (.count, .equal, "9", "rated 9 out of 10"),
            (.count, .equal, "10", "rated 9 out of 10"), (.count, .equal, "2", "2 for 1 on lunches"), (.count, .equal, "50", "a fifty-fifty raffle"), (.count, .equal, "4", "a 4x4 for the snow"), (.count, .equal, "2", "a 1-2-1 lesson"), (.count, .equal, "2", "twice the size of ours"), (.count, .equal, "27", "a do in May '27"),
            (.count, .equal, "100", "a hundred percent sure"), (.quantity, .equal, "60 seconds", "an over-60s lunch"), (.quantity, .equal, "80 seconds", "an 80s night"), (.quantity, .equal, "1 stone", "a stone cottage"), (.quantity, .equal, "1 foot", "a foot massage"), (.quantity, .equal, "1 day", "a day spa"),
            (.quantity, .equal, "1 yard", "a yard sale"), (.quantity, .equal, "3 stone", "three stone lions"), (.quantity, .equal, "2 days", "two day beds"), (.quantity, .equal, "2 seconds", "two second-hand bikes"), (.quantity, .equal, "15 miles", "15 miles an hour"), (.quantity, .equal, "4 litres", "four 10 litre tubs"),
            (.quantity, .equal, "2 children", "Adults: 2, children: 3"), (.money, .equal, "2.00 GBP", "two pounds of mince"), (.money, .equal, "3.00 GBP", "3 for £10"), (.money, .equal, "9.00 GBP", "size 9, up to £80"), (.money, .equal, "0.01 GBP", "not a penny more"), (.duration, .equal, "10", "10m of rope"),
            (.count, .equal, "7", "we're 6, not 7"), (.count, .equal, "25", "a 25m slot"), (.money, .equal, "2.00 GBP", "two £25 tickets"), (.clock, .equal, "11:00", "we need an hour before noon"), (.clock, .equal, "07:00", "7 o'clock tonight"), (.clock, .equal, "20:00", "a game for ages 8-11"), (.clock, .equal, "18:00", "a pie that serves 4 to 6"),
            (.window, .equal, "13:00 to 22:00", "it's a 7 on a scale of 1 to 10"), (.clock, .equal, "19:30", "I run a mile in 7:30"), (.clock, .equal, "14:04", "we're in room two oh four"), (.count, .equal, "20", "here since twenty sixteen"), (.count, .equal, "16", "here since twenty sixteen"),
            (.date, .equal, "2026-12-11", "an order I placed on Black Friday"), (.date, .equal, "2026-12-13", "a table in the sun"), (.date, .equal, "2026-12-13", "two sun hats"), (.date, .equal, "2026-12-12", "we sat by the door"), (.count, .equal, "2", "a 2-2 draw"), (.count, .equal, "5", "the big five-oh"), (.count, .equal, "1984", "5 copies of 1984"), (.count, .equal, "18", "keep the boiler at 18"),
            (.window, .equal, "2026-12-12 22:00 to 2026-12-13 07:00", "a sitter from 10 pm on Friday until 7 am on Saturday"),
        ])
    }

    @Test("Where the words count what a fact names by one number, another number isn't its count")
    func countedOnce() {
        func kept(_ label: String, _ value: String, _ ask: String, _ type: WrittenFact.ValueType = .count) -> Bool { !Grounding.ground([WrittenFact(label: label, relation: .equal, type: type, value: value)], ask: ask, notes: [], today: Self.today).kept.isEmpty }
        let deposit = "£300 deposit, £1,200 in total", nuts = "5 bags with 12 nuts in each"
        for (label, value, ask, type) in [("Adults", "2", "hut 5 for 2 adults", .count), ("Guests", "8", "Guests: 8. Dogs: 1.", .count), ("Dogs", "1", "Guests: 8. Dogs: 1.", .count), ("Party size", "8", "Guests: 8", .count), ("Room", "12", "we're in room 12", .count), ("Total", "12", "8 adults and 4 children, 12 in total", .count), ("Days", "10", "bay 5 for 10 days", .count), ("Stories", "3", "a three-storey semi", .count), ("Star rating", "5", "a 5 star cabin", .count), ("Child's age", "9", "my son is 9", .count), ("Guests", "4", "for dinner 4 people", .count),
                                          ("Child tickets", "3", "2 adult tickets and 3 child tickets", .count), ("Nuts", "60", nuts, .count), ("Bags", "5", nuts, .count), ("Cans", "48", "two boxes of 24 cans", .count), ("Cans", "72", "half a dozen boxes of 12 cans", .count),
                                          ("Books", "5", "5 copies of 1984", .count), ("Deposit", "300.00 GBP", deposit, .money), ("Total", "1200.00 GBP", deposit, .money)] as [(String, String, String, WrittenFact.ValueType)] {
            #expect(kept(label, value, ask, type), "\(label) \(value) in \(ask)")
        }
        for (label, value, ask, type) in [("Adults", "5", "hut 5 for 2 adults", .count), ("Guests", "1", "Guests: 8. Dogs: 1.", .count), ("Dogs", "8", "Guests: 8. Dogs: 1.", .count), ("Rooms", "12", "we're in room 12", .count), ("Child tickets", "2", "2 adult tickets and 3 child tickets", .count), ("Children", "9", "my son is 9", .count), ("Coats", "12", "a size 12 coat", .count), ("Days", "5", "bay 5 for 10 days", .count), ("Total", "300.00 GBP", deposit, .money),
                                          ("Nuts", "12", nuts, .count), ("Bags", "12", nuts, .count), ("Books", "9920", "5 copies of 1984", .count), ("Loaves", "14", "two loaves of 7-seed bread", .count), ("Deposit", "1200.00 GBP", deposit, .money)] as [(String, String, String, WrittenFact.ValueType)] {
            #expect(!kept(label, value, ask, type), "\(label) \(value) in \(ask)")
        }
    }

    @Test("A fraction with a slash, a decimal comma, an hour and its minutes apart, a night's two ends, one amount in another's place and a price of each are read as they're meant")
    func writtenApart() {
        Self.check([
            (.duration, .equal, "90", "1 and 1/2 hours of piano"), (.duration, .equal, "150", "the van for 2 and 1/2 hours"), (.duration, .equal, "90", "the hall for 1-1/2 hours"), (.duration, .equal, "90", "an hour and 1/2 of tuition"),
            (.duration, .equal, "90", "an hour 1/2 of tuition"), (.quantity, .equal, "2.5 inches", "2-1/2 inch screws"), (.clock, .equal, "18:30", "fetch us at 1/2 past 6"), (.clock, .equal, "19:45", "home by 1/4 to 8"),
            (.clock, .equal, "18:15", "1/4 past 6 at the gate"), (.duration, .equal, "90", "1,5 hours of yoga"), (.quantity, .equal, "2.5 kg", "2,5 kg of plums"), (.duration, .equal, "60", "a facial of an hour, 15 minutes from the tram"),
            (.quantity, .equal, "2 metres", "a desk 2 m, 90 cm deep"), (.quantity, .equal, "90 cm", "a desk 2 m, 90 cm deep"), (.duration, .equal, "150", "2 hours, 30 minutes"), (.duration, .equal, "150", "2 hours, 30 minutes with the coach"),
            (.duration, .equal, "60", "an hour and a half hour tea break"), (.clock, .equal, "19:30", "meet at 7 30 by the gate"), (.clock, .equal, "09:40", "a lift at 9 40 in the morning"), (.clock, .equal, "19:00", "at 7 30 people sat down"),
            (.clock, .equal, "19:30", "the 7.30 train"), (.clock, .equal, "19:00", "Friday 7 for four"), (.window, .equal, "18:00 to 20:00", "the pitch from 6 til 8"), (.clock, .equal, "22:00", "open til 10 tonight"),
            (.window, .equal, "20:00 to 09:00", "a sitter from 8 tonight to 9 tomorrow"), (.window, .equal, "18:00 to 20:00", "the pitch from 6 to 8 tomorrow"),
            (.clock, .equal, "15:00", "a bed for one night, Friday at 3"), (.clock, .equal, "17:15", "an hour later than the 4.15"), (.clock, .equal, "08:50", "ten minutes earlier than 9"), (.clock, .atMost, "18:00", "no later than 6"),
            (.count, .equal, "2000", "two thousand, two hundred of which are blue"), (.count, .equal, "2200", "two thousand, two hundred leaflets"), (.money, .equal, "40.00 GBP", "a table for 6, 40 a head"),
            (.money, .equal, "90.00 GBP", "room 12, no more than 90 a night"), (.duration, .oneOf, "45 | 60", "45 minutes or an hour"), (.duration, .equal, "60", "an hour or more"), (.count, .equal, "8", "8 people instead of 6"),
            (.clock, .equal, "19:00", "7 pm instead of 8 pm"), (.duration, .equal, "60", "an hour rather than 45 minutes"), (.count, .equal, "7", "not 6 but 7 of us"), (.quantity, .equal, "3 nights", "Room 12 - 3 nights"),
            (.quantity, .equal, "3 weeks", "there are 6 coming for 3 weeks"), (.duration, .equal, "120", "studio 30 for 2 hours"), (.duration, .equal, "45", "a slot of 45"), (.count, .equal, "2", "dinner for two and a half bottle of red"),
            (.duration, .equal, "120", "the hall for 2 hours 10 including me"), (.duration, .equal, "60", "the hall for an hour 12 max"), (.count, .equal, "2", "we need 2 for 1 night"), (.count, .equal, "2", "we need 2 for 1 week"), (.money, .equal, "50.00 GBP", "£50 instead of £60"), (.count, .equal, "6", "6 of us, maybe outside"),
            (.quantity, .atLeast, "60 minutes", "60 or 90 minutes"), (.count, .equal, "1250", "one thousand, two hundred and fifty flyers"),
        ], [
            (.duration, .equal, "120", "1 and 1/2 hours of piano"), (.duration, .equal, "120", "the van for 2 and 1/2 hours"), (.duration, .equal, "120", "the hall for 1-1/2 hours"), (.duration, .equal, "60", "an hour and 1/2 of tuition"),
            (.duration, .equal, "60", "an hour 1/2 of tuition"), (.quantity, .equal, "2 inches", "2-1/2 inch screws"), (.clock, .equal, "18:02", "fetch us at 1/2 past 6"), (.clock, .equal, "18:04", "1/4 past 6 at the gate"),
            (.duration, .equal, "300", "1,5 hours of yoga"), (.quantity, .equal, "5 kg", "2,5 kg of plums"), (.duration, .equal, "75", "a facial of an hour, 15 minutes from the tram"), (.quantity, .equal, "290 cm", "a desk 2 m, 90 cm deep"),
            (.duration, .equal, "90", "an hour and a half hour tea break"), (.quantity, .equal, "2.5 bottles", "dinner for two and a half bottle of red"), (.clock, .equal, "19:00", "meet at 7 30 by the gate"),
            (.clock, .equal, "09:00", "a lift at 9 40 in the morning"), (.window, .equal, "18:00 to 19:00", "a sitter from 6 to 7 the next morning"), (.window, .equal, "18:00 to 07:00", "a sitter from 6 to 7 the next morning"), (.window, .equal, "20:00 to 21:00", "a sitter from 8 tonight to 9 tomorrow"),
            (.clock, .equal, "16:15", "an hour later than the 4.15"), (.clock, .equal, "09:00", "ten minutes earlier than 9"), (.clock, .equal, "09:00", "a bit earlier than 9"),
            (.clock, .equal, "18:00", "a party of 6 on Friday"), (.clock, .equal, "19:00", "all 7 on Friday"), (.clock, .equal, "15:00", "only 3 tonight"), (.clock, .equal, "21:00", "about 9 altogether"), (.clock, .equal, "22:00", "around 10 in total"),
            (.clock, .equal, "16:00", "lanes 3 and 4 on Friday"), (.clock, .equal, "14:20", "it was 14.20 last time"), (.clock, .equal, "16:20", "a fare of 4.20 to town"), (.clock, .equal, "13:40", "a sofa under 1.40 wide"),
            (.clock, .equal, "14:20", "a table for two twenty-fifth of May"), (.clock, .equal, "21:40", "our twenty to ten stools"), (.count, .equal, "2200", "two thousand, two hundred of which are blue"),
            (.money, .equal, "6.00 GBP", "a table for 6, 40 a head"), (.money, .equal, "12.00 GBP", "room 12, no more than 90 a night"), (.money, .equal, "3.00 GBP", "three fifty a night"), (.money, .equal, "50.00 GBP", "three fifty a night"),
            (.quantity, .equal, "12 nights", "Room 12 - 3 nights"), (.quantity, .equal, "6 weeks", "there are 6 coming for 3 weeks"), (.quantity, .equal, "6 nights", "we're 6 and want a few nights away"), (.duration, .equal, "30", "studio 30 for 2 hours"),
            (.duration, .equal, "40", "we're 40 for the talk"), (.duration, .equal, "120", "2 hours, maybe 3"), (.duration, .equal, "180", "2 hours, maybe 3"), (.count, .equal, "6", "we're 6, possibly 7"), (.count, .equal, "7", "we're 6, possibly 7"),
            (.clock, .equal, "19:00", "at 7, maybe 8"), (.clock, .equal, "20:00", "at 7, maybe 8"), (.duration, .equal, "45", "45 minutes or an hour"), (.duration, .equal, "60", "45 minutes or an hour"), (.duration, .equal, "10", "ten or fifteen minutes"),
            (.duration, .equal, "15", "ten or fifteen minutes"), (.money, .equal, "40.00 GBP", "40 or 50 quid"), (.money, .equal, "50.00 GBP", "40 or 50 quid"), (.quantity, .equal, "10 days", "ten days or two weeks"),
            (.quantity, .equal, "2 weeks", "ten days or two weeks"), (.quantity, .equal, "10 days", "a week or ten days"), (.quantity, .equal, "1 week", "a week or ten days"), (.count, .equal, "6", "8 people instead of 6"), (.clock, .equal, "20:00", "7 pm instead of 8 pm"), (.duration, .equal, "45", "an hour rather than 45 minutes"),
            (.count, .equal, "2", "no longer 2 rooms"), (.count, .equal, "50", "nowhere near 50 guests"), (.count, .equal, "20", "a few more than 20"), (.duration, .equal, "60", "a few minutes over an hour"), (.duration, .equal, "130", "the hall for 2 hours 10 including me"),
            (.duration, .equal, "72", "the hall for an hour 12 max"), (.count, .equal, "2", "2 for 1 on starters"), (.money, .equal, "60.00 GBP", "£50 instead of £60"), (.clock, .equal, "10:00", "at 10, or 11"), (.clock, .equal, "11:00", "at 10, or 11"), (.duration, .equal, "60", "an hour or maybe two"), (.duration, .equal, "60", "60 or 90 minutes"), (.duration, .equal, "90", "60 or 90 minutes"), (.count, .equal, "6", "not the usual 6"),
            (.count, .equal, "6", "6 guests, maybe 7"), (.count, .equal, "7", "6 guests, maybe 7"), (.duration, .equal, "45", "not our usual 45 minutes"), (.money, .equal, "1500.00 GBP", "a thousand, five hundred now"), (.quantity, .equal, "3 weeks", "a job of 2/3 weeks"), (.quantity, .equal, "2 weeks", "a job of 2/3 weeks"), (.quantity, .equal, "4 hours", "Court 4 - 2 hours"),
        ])
    }

    @Test("A number is a count of what the words give it to: of a party, of each bag, of a list's own line, and not an age, a room's number or how many a cake is for")
    func givenTo() {
        func kept(_ label: String, _ value: String, _ ask: String) -> Bool { !Grounding.ground([WrittenFact(label: label, relation: .equal, type: .count, value: value)], ask: ask, notes: [], today: Self.today).kept.isEmpty }
        for (label, value, ask) in [("Party size", "6", "a party of 6 on Friday"), ("Guests", "6", "a party of 6 on Friday"), ("Boxes", "1", "a box of a dozen eggs"), ("Packs", "2", "two packs of 12"), ("Buns", "60", "5 bags with 12 buns in every bag"),
                                   ("Buns", "60", "5 bags with 12 buns per bag"), ("Adults", "2", "Adults - 2, children - 3"), ("Children", "3", "Adults - 2, children - 3"), ("Guests", "6", "Guests 6, rooms 3"), ("Rooms", "3", "Guests 6, rooms 3"),
                                   ("Cakes", "3", "3 cakes for 30 people"), ("Guests", "30", "a cake for 30 people"), ("Bedrooms", "3", "a three-bedroom flat"), ("Guests", "6", "we're 6 and want a taxi"), ("People", "4", "Table 9 - 4 people"),
                                   ("Party size", "8", "Guests: 8"), ("Party", "8", "a party of 8 for lunch"), ("Group size", "14", "a group of 14 students"), ("Party size", "9", "instead of a party of 6, make it a party of 9"), ("Guests", "12", "there are 12, all the guests are vegan"),
                                   ("Party size", "9", "one party of 9 by the window"), ("Adults", "5", "5 adults, possibly 2 rooms")] {
            #expect(kept(label, value, ask), "\(label) \(value) in \(ask)")
        }
        for (label, value, ask) in [("Party size", "1", "a party of 6 on Friday"), ("Boxes", "12", "a box of 12 for Mum"), ("Box size", "1", "a box of a dozen eggs"), ("Buns", "12", "5 bags with 12 buns in every bag"),
                                   ("Buns", "12", "5 bags with 12 buns per bag"), ("Sweets", "5", "10 party bags, 5 sweets in each"), ("Guests", "8", "3 tables seating 8 each"), ("Adults", "3", "Adults - 2, children - 3"),
                                   ("Children", "2", "Adults - 2, children - 3"), ("Rooms", "6", "Guests 6, rooms 3"), ("Guests", "3", "Guests 6, rooms 3"), ("People", "12", "Room: 12, guests: 3"), ("Children", "6", "my kids are 6 and 9"),
                                   ("Children", "9", "my kids are 6 and 9"), ("Children", "4", "children aged 4, 7 and 10"), ("Children", "7", "children aged 4, 7 and 10"), ("Children", "10", "children aged 4, 7 and 10"),
                                   ("Guests", "14", "we need rooms 12 and 14 for our group"), ("Lanes", "4", "lanes 3 and 4, please"), ("Adults", "3", "2 x adults and 3 x children"), ("Rolls", "9", "4 trays, each with 9 rolls on it"), ("Chairs", "10", "8 out of the 10 chairs are broken"), ("Cakes", "30", "a cake for 30 people"), ("Cakes", "30", "a cake for 30"), ("Taxis", "3", "three of us need a taxi"), ("Taxis", "6", "we're 6 and want a taxi"),
                                   ("Lessons", "8", "we're 8 and want surf lessons"), ("People", "9", "Table 9 - 4 people"), ("Party size", "6", "a party of 6 or 7 on Sunday"), ("Party size", "7", "a party of 6 or 7 on Sunday"), ("Party size", "6", "instead of a party of 6, make it a party of 9"),
                                   ("Children", "5", "my kids are 10, 8, and 5"), ("Children", "8", "my kids are 10, 8, and 5"), ("Kids", "4", "a club for kids aged 4 to 11"), ("Kids", "11", "a club for kids aged 4 to 11"), ("Girls", "8", "the girls are now 8 and 11")] {
            #expect(!kept(label, value, ask), "\(label) \(value) in \(ask)")
        }
    }

    @Test("Two numbers side by side are one only where the words make them one, and a number the words refuse or leave open isn't it")
    func sideBySide() {
        Self.check([
            (.duration, .equal, "45", "a 3/4 hour swim class"), (.duration, .equal, "90", "1 hour, 30 minutes please"), (.duration, .equal, "90", "1 hour 30 max, for the van"), (.duration, .equal, "135", "2 hours 15 tops"), (.count, .equal, "12", "supper at 8, maybe 12 of us"),
            (.clock, .equal, "20:00", "supper at 8, maybe 12 of us"), (.duration, .equal, "120", "2 hours, perhaps 4 of us"), (.clock, .equal, "19:30", "the start is 7.30"), (.clock, .equal, "20:15", "supper's 8.15"), (.clock, .equal, "11:00", "Court 2 11 am"),
            (.clock, .equal, "10:00", "book 3 10 am slots"), (.clock, .equal, "19:00", "supper at 7 15 in total"), (.clock, .equal, "18:45", "ready by 6 45"), (.window, .equal, "09:30 to 11:45", "a cleaner from 9 30 to 11 45"), (.window, .equal, "18:00 to 07:00", "from 6 pm to 7 the next morning"),
            (.window, .equal, "14:00 to 17:00", "the spa from 2 to 5 the following day"), (.clock, .equal, "18:00", "not at 5 but at 6"), (.duration, .equal, "90", "why not a 90 minute massage"), (.duration, .equal, "60", "it won't be 90 minutes, just an hour"), (.clock, .equal, "20:00", "don't book 7 pm, book 8 pm"), (.clock, .equal, "20:00", "why don't we say 8 pm"), (.date, .equal, "2026-12-18", "the 18th instead of the 17th"), (.money, .equal, "12.50 EUR", "two tickets at 12,50 euros"),
            (.quantity, .equal, "1 weeks", "a week 1/2 board"), (.duration, .equal, "120", "2 hours 1/2 price"), (.quantity, .equal, "2 weeks", "2 weeks 4/8 to 18/8"), (.quantity, .equal, "5 days", "10 hours over 5 days"), (.clock, .equal, "10:00", "ideally 10 on Saturday"), (.money, .equal, "80.00 GBP", "6 adults, budget 80"),
            (.money, .equal, "1200.00 GBP", "one thousand, two hundred for the deposit"), (.clock, .equal, "18:20", "20 minutes sooner than the 6.40"), (.clock, .equal, "18:30", "a day later than our usual 6.30"), (.clock, .equal, "18:15", "1/4 after 6"),
        ], [
            (.duration, .equal, "60", "1 hour, 30 minutes please"), (.duration, .equal, "30", "1 hour, 30 minutes please"), (.duration, .equal, "60", "1 hour 30 max, for the van"), (.duration, .equal, "75", "a massage for an hour, 15 minutes in the sauna"), (.count, .equal, "6", "we're 6, or maybe 7"), (.count, .equal, "7", "we're 6, or maybe 7"),
            (.clock, .equal, "18:20", "the parcel was 6.20 to send"), (.clock, .equal, "02:11", "Court 2 11 am"), (.clock, .equal, "03:10", "book 3 10 am slots"), (.clock, .equal, "19:15", "supper at 7 15 in total"), (.clock, .equal, "18:00", "ready by 6 45"), (.clock, .equal, "18:10", "football at 6 10 a side"),
            (.window, .equal, "21:00 to 11:00", "a walk from 9 to 11 the next morning"), (.window, .equal, "18:00 to 19:00", "from 6 pm to 7 the next morning"), (.clock, .equal, "18:15", "an hour or so later than our 6.15"), (.duration, .equal, "90", "it won't be 90 minutes, just an hour"), (.clock, .equal, "19:00", "don't book 7 pm, book 8 pm"), (.count, .equal, "6", "we aren't 6 any more, we're 5"), (.count, .equal, "3", "we don't need 3 rooms, 2 will do"), (.duration, .equal, "45", "we're only 45 so a small hall will do"), (.window, .equal, "14:00 to 05:00", "the spa from 2 to 5 the following day"), (.clock, .equal, "17:00", "not at 5 but at 6"), (.count, .equal, "4", "instead of a table for 4, make it 6"), (.count, .equal, "6", "8 of us instead of just 6"),
            (.duration, .equal, "30", "an hour instead of only 30 minutes"), (.date, .equal, "2026-12-17", "the 18th instead of the 17th"), (.date, .equal, "2026-12-21", "not the 21st but the 22nd"), (.money, .equal, "50.00 EUR", "two tickets at 12,50 euros"), (.quantity, .equal, "8.1 mm", "8,10 mm drill bits"),
            (.duration, .equal, "372", "a table for 6,2 hours"), (.quantity, .equal, "2.3 days", "the tent for 2,3 days"), (.quantity, .equal, "1.5 weeks", "a week 1/2 board"), (.duration, .equal, "150", "2 hours 1/2 price"), (.quantity, .equal, "2.5 weeks", "2 weeks 4/8 to 18/8"), (.duration, .equal, "60", "60 minutes or 90"), (.duration, .equal, "90", "60 minutes or 90"),
            (.duration, .equal, "20", "between 20 and 30 coming, the hall for 3 hours"), (.quantity, .equal, "4 weeks", "between 4 and 6 of us for 2 weeks"), (.clock, .equal, "16:00", "send me 4 tomorrow"), (.clock, .equal, "19:00", "just 7 tomorrow"), (.money, .equal, "6.00 GBP", "6 adults, budget 80"), (.clock, .equal, "18:40", "20 minutes sooner than the 6.40"),
            (.clock, .equal, "11:45", "the villa from 1/4 to 12/4"), (.date, .equal, "2026-12-11", "a Friday afternoon in January"), (.date, .equal, "2026-12-13", "a Sunday in Feb"), (.date, .equal, "2026-12-15", "a Tuesday in early March"), (.window, .equal, "2026-12-11 to 2026-12-20", "a hotel next to the station, Friday to Sunday"),
        ])
    }

    @Test("A time is on the half of the day said before it, moved by the length before it, and a window's ends are the two that its words join")
    func beforeTimes() {
        Self.check([
            (.clock, .equal, "20:00", "tonight at 8"), (.clock, .equal, "09:00", "tomorrow morning at 9"), (.clock, .equal, "18:30", "this evening at half six"), (.window, .equal, "18:00 to 21:00", "Saturday evening from 6 to 9"), (.window, .equal, "14:00 to 16:00", "tomorrow afternoon between 2 and 4"),
            (.clock, .equal, "23:00", "an hour before midnight"), (.clock, .equal, "11:45", "fifteen minutes before noon"), (.clock, .equal, "18:00", "parking for two hours after 6 pm"), (.window, .equal, "14:15 to 15:50", "from quarter past two to ten to four"),
            (.window, .equal, "10:00 to 12:00", "Tuesday 10 to 12 or Thursday 3 to 5"), (.window, .equal, "15:00 to 17:00", "Tuesday 10 to 12 or Thursday 3 to 5"), (.window, .equal, "2026-12-11 15:00 to 2026-12-14 11:00", "in on Friday at 3 pm, out on Monday at 11 am"),
            (.window, .equal, "14:00 to 17:00", "until 5 pm, and we start at 2 pm"),
        ], [
            (.clock, .equal, "08:00", "tonight at 8"), (.clock, .equal, "21:00", "tomorrow morning at 9"), (.clock, .equal, "06:30", "this evening at half six"), (.window, .equal, "06:00 to 09:00", "Saturday evening from 6 to 9"), (.clock, .equal, "00:00", "an hour before midnight"),
            (.clock, .equal, "20:00", "a few minutes after 8"), (.clock, .equal, "18:00", "a while after 6"), (.window, .equal, "12:00 to 15:00", "Tuesday 10 to 12 or Thursday 3 to 5"), (.window, .equal, "2026-12-11 11:00 to 2026-12-14 15:00", "in on Friday at 3 pm, out on Monday at 11 am"),
            (.window, .equal, "2026-12-11 11:00 to 2026-12-14 11:00", "in on Friday at 3 pm, out on Monday at 11 am"),
        ])
    }

    @Test("A day that another day is said by isn't meant, nor is a number that only names a birthday or a floor")
    func besideDays() {
        Self.check([
            (.date, .equal, "2026-12-17", "Thursday 17 for the check-up"), (.date, .equal, "2026-12-11", "Friday 11 at 3 pm"), (.clock, .equal, "15:00", "Friday 11 at 3 pm"), (.clock, .equal, "19:00", "Friday 7 if you can"), (.date, .equal, "2026-12-21", "see you week on Monday"),
            (.date, .equal, "2026-12-24", "fortnight on Thursday"), (.date, .equal, "2026-12-24", "the week after next, on Thursday"), (.date, .equal, "2026-11-27", "a week last Friday"), (.date, .equal, "2026-11-28", "the Saturday before last"), (.date, .equal, "2026-12-06", "the Sunday just gone"),
            (.date, .equal, "2026-12-07", "this past Monday"), (.date, .equal, "2026-12-02", "a week ago today"), (.date, .equal, "2027-01-09", "a month today"), (.date, .equal, "2026-12-19", "one week on from Saturday"), (.date, .equal, "2026-12-19", "the fair is on 19.12.26"), (.date, .equal, "2026-12-19", "the fair is on 19-12-2026"), (.date, .equal, "2027-01-09", "a month from today"),
            (.date, .equal, "2027-01-03", "Sunday the 3rd, after the new year"), (.date, .equal, "2027-05-04", "a cabin on 4 May"), (.date, .atMost, "2026-12-19", "any day before the 19th"), (.window, .equal, "2026-12-11 to 2026-12-13", "Friday to Sunday in a tent"), (.window, .equal, "2026-12-11 to 2026-12-20", "this Friday to next Sunday"), (.window, .equal, "2026-12-11 to 2026-12-21", "Friday to the 21st"), (.date, .equal, "2026-12-12", "a Saturday in December"),
        ], [
            (.date, .equal, "2026-12-10", "Thursday 17 for the check-up"), (.clock, .equal, "17:00", "Thursday 17 for the check-up"), (.clock, .equal, "23:00", "Friday 11 at 3 pm"), (.date, .equal, "2026-12-14", "see you week on Monday"), (.date, .equal, "2026-12-17", "the week after next, on Thursday"),
            (.date, .equal, "2026-12-04", "a week last Friday"), (.date, .equal, "2026-12-05", "the Saturday before last"), (.date, .equal, "2026-12-13", "the Sunday just gone"), (.date, .equal, "2026-12-09", "a week ago today"), (.date, .equal, "2026-12-09", "a month today"),
            (.date, .equal, "2026-12-14", "the Tuesday after the 14th"), (.date, .equal, "2026-12-15", "the Tuesday after the 14th"), (.date, .equal, "2026-12-19", "the night before the 19th"), (.date, .equal, "2026-12-20", "a couple of days before the 20th"), (.date, .equal, "2026-12-14", "the first Monday in the new year"),
            (.date, .equal, "2026-12-03", "Sunday the 3rd, after the new year"), (.date, .equal, "2026-12-18", "an 18th birthday do"), (.date, .equal, "2026-12-10", "a flat on the 10th floor"), (.date, .equal, "2027-05-12", "we may need 12"), (.date, .equal, "2026-12-12", "in December, 12 of us"),
            (.date, .equal, "2027-01-18", "he'll be 18 in January"), (.date, .equal, "2026-12-12", "a Saturday in February"), (.date, .equal, "2026-12-15", "any Tuesday in March"), (.date, .equal, "2027-01-01", "the 1st available appointment"), (.date, .equal, "2027-01-04", "my 4th driving lesson"),
            (.window, .equal, "2026-12-11 to 2026-12-20", "Friday to Sunday in a tent"), (.window, .equal, "2026-12-11 18:00 to 2026-12-20 16:00", "the van from Friday at 6 pm to Sunday at 4 pm"),
        ])
    }

    @Test("What the words refuse is refused in every form: an hour, noon, so many packs; and a number that a comma joins, that's somebody's age or that's a time is no other value")
    func refusedInEveryForm() {
        Self.check([
            (.duration, .equal, "90", "90 minutes instead of an hour"), (.duration, .equal, "60", "an hour rather than half an hour"), (.quantity, .equal, "10 days", "ten days rather than a week"),
            (.clock, .equal, "13:00", "not at noon but at one"),
        ], [
            (.duration, .equal, "60", "90 minutes instead of an hour"), (.duration, .equal, "30", "an hour rather than half an hour"), (.duration, .equal, "30", "not half an hour but a full hour"),
            (.duration, .equal, "60", "it won't be an hour this time"), (.quantity, .equal, "1 week", "ten days rather than a week"), (.quantity, .equal, "2 weeks", "ten days instead of a fortnight"),
            (.duration, .equal, "90", "not an hour and a half, two hours"), (.clock, .equal, "12:00", "not at noon but at one"), (.clock, .equal, "12:00", "one o'clock instead of noon"),
            (.clock, .equal, "00:00", "11 pm rather than midnight"), (.clock, .equal, "18:30", "not at half past six but at seven"), (.clock, .equal, "06:30", "not at half past six but at seven"),
            (.clock, .equal, "19:15", "a quarter to eight instead of a quarter past seven"), (.duration, .equal, "120", "a table for 6,2 hours"), (.duration, .equal, "360", "a table for 6,2 hours"),
            (.quantity, .equal, "10 mm", "8,10 mm drill bits"), (.quantity, .equal, "2 kg", "1,2 kg of flour"), (.quantity, .equal, "5 km", "a 2,5 km walk"), (.duration, .equal, "300", "2,5 hours"),
            (.money, .equal, "10.00 GBP", "£8,10 each"), (.clock, .equal, "20:00", "at 7,8 pm"), (.count, .equal, "7", "my girl turns 7 on Friday"), (.count, .equal, "40", "she's turning 40 in May"),
            (.count, .equal, "6", "Ida is turning 6 on Saturday"), (.count, .equal, "18", "he turned 18 last week"), (.count, .equal, "7", "dinner at 7 pm"), (.count, .equal, "7", "dinner 7 pm"),
            (.count, .equal, "24", "on 24 December"), (.count, .equal, "17", "on the 17th"), (.count, .equal, "10", "10 May, please"), (.count, .equal, "5", "from 5 to 6 pm"), (.count, .equal, "6", "from 5 to 6 pm"),
            (.count, .equal, "30", "at 7:30"), (.count, .equal, "7", "at 7:30"), (.count, .equal, "9", "9 o'clock for the boiler"), (.count, .equal, "19", "19:00 to 21:00"), (.count, .equal, "21", "19:00 to 21:00"),
        ])
        func kept(_ label: String, _ value: String, _ ask: String) -> Bool { !Grounding.ground([WrittenFact(label: label, relation: .equal, type: .count, value: value)], ask: ask, notes: [], today: Self.today).kept.isEmpty }
        for (label, value, ask) in [("Eggs", "40", "40 loose eggs rather than three boxes of a dozen eggs"), ("Candles", "24", "2 packs of 12 candles"), ("Age", "7", "my girl turns 7 on Friday"), ("Age", "40", "she's turning 40 in May"),
                                    ("Seats", "2", "two seats on the 8 am train")] {
            #expect(kept(label, value, ask), "\(label) \(value) in \(ask)")
        }
        for (label, value, ask) in [("Cans", "24", "not 2 boxes of 12 cans, just the one box"), ("Eggs", "36", "instead of 3 boxes of 12 eggs, 5 loose ones"), ("Eggs", "36", "40 loose eggs rather than three boxes of a dozen eggs"),
                                    ("Candles", "24", "don't send 2 packs of 12 candles"), ("Boxes", "2", "not 2 boxes of 12 cans, just the one box"), ("Guests", "7", "my girl turns 7 on Friday"), ("Candles", "6", "a cake for Ida, turning 6"),
                                    ("Tables", "7", "a 7 pm table"), ("Trains", "8", "the 8 am train"), ("Seats", "8", "two seats on the 8 am train"), ("Slots", "3", "3 pm Friday")] {
            #expect(!kept(label, value, ask), "\(label) \(value) in \(ask)")
        }
    }

    @Test("Words that give no one number say no value")
    func noOne() {
        Self.check([
            (.duration, .atMost, "180", "two or three hours"), (.quantity, .oneOf, "2 nights | 3 nights", "two or three nights"), (.count, .atMost, "8", "6 to 8 people"), (.count, .atLeast, "6", "6 to 8 people"),
            (.clock, .atLeast, "16:00", "some time after four"), (.clock, .atLeast, "13:00", "any time after one"), (.duration, .atLeast, "60", "over an hour"), (.money, .atMost, "50.00 GBP", "under £50"),
            (.count, .equal, "2", "2 adults or a family of 4"), (.clock, .equal, "15:10", "right after school at 3:10 pm"), (.window, .equal, "09:00 to 11:00", "between 9 and 11"), (.count, .equal, "8", "8 people from 6 to 7 pm"),
        ], [
            (.duration, .equal, "120", "a few hours"), (.duration, .equal, "180", "a few hours"), (.count, .equal, "3", "a few of us"), (.count, .equal, "100", "a few hundred leaflets"), (.count, .equal, "12", "a few dozen rolls"),
            (.count, .equal, "2", "a couple of us"), (.count, .equal, "20", "scores of leaflets"), (.duration, .equal, "60", "an hour or two"), (.duration, .equal, "120", "an hour or two"), (.quantity, .equal, "2 days", "a day or two"), (.quantity, .equal, "1 day", "a day or two"),
            (.clock, .equal, "20:00", "a bit after eight"), (.clock, .equal, "20:00", "just after 8 pm"), (.clock, .equal, "08:00", "shortly before 8:00"), (.clock, .equal, "12:00", "a little before noon"), (.clock, .equal, "20:00", "a bit past eight"),
            (.clock, .equal, "20:30", "just gone half past eight"), (.duration, .equal, "120", "just over two hours"), (.duration, .equal, "120", "a little under 2 hours"), (.duration, .equal, "60", "a bit more than an hour"),
            (.count, .equal, "100", "well over 100 people"), (.money, .equal, "50.00 GBP", "a bit over £50"), (.quantity, .equal, "3 kg", "slightly less than 3 kg"),
            (.duration, .equal, "120", "two or three hours"), (.duration, .equal, "180", "two or three hours"), (.quantity, .equal, "2 nights", "two or three nights"), (.quantity, .equal, "3 nights", "two or three nights"),
            (.duration, .equal, "60", "slightly longer than an hour"), (.duration, .equal, "60", "not quite an hour"), (.duration, .equal, "120", "just short of two hours"), (.count, .equal, "100", "just shy of 100 guests"), (.duration, .equal, "60", "a fraction of an hour"), (.duration, .equal, "60", "an hour and change"),
            (.quantity, .equal, "5 kg", "just above 5 kg"), (.quantity, .equal, "20 kg", "a touch heavier than 20 kg"), (.count, .equal, "100", "way over 100 said yes"), (.count, .equal, "40", "slightly fewer than 40"), (.count, .equal, "100", "a hundred and something guests"), (.money, .equal, "80.00 GBP", "half of the £80 now"),
            (.money, .equal, "2.00 GBP", "two or three thousand pounds"), (.money, .equal, "3000.00 GBP", "two or three thousand pounds"), (.money, .equal, "2.00 GBP", "£2 to 3k"), (.count, .equal, "1", "between one and two hundred guests"), (.money, .equal, "5.00 GBP", "five to six hundred pounds"),
            (.count, .equal, "10", "ten or twelve of us"), (.count, .equal, "12", "ten or twelve of us"), (.count, .equal, "30", "thirty or forty guests"),
        ])
    }

    @Test("An amount beside a currency's name is in that currency or one that goes by it, and one beside none is in any")
    func named() {
        Self.check([
            (.money, .equal, "45.00 EUR", "45 euros"), (.money, .equal, "50.00 GBP", "fifty pounds"), (.money, .equal, "50.00 USD", "50 dollars"), (.money, .equal, "50.00 CAD", "50 dollars"),
            (.money, .equal, "50.00 CAD", "50 Canadian dollars"), (.money, .equal, "50.00 USD", "50 US dollars"), (.money, .equal, "500000.00 EUR", "half a million euros"),
            (.money, .equal, "500000.00 GBP", "half a million pounds"), (.money, .equal, "2.50 GBP", "two pounds fifty"), (.money, .equal, "2500.00 USD", "two and a half thousand dollars"),
            (.money, .equal, "50.00 USD", "under 50"), (.money, .equal, "50.00 GBP", "under 50"), (.money, .equal, "50.00 GBP", "fifty quid"), (.money, .equal, "50.00 USD", "$50"),
            (.money, .equal, "3000.00 JPY", "3000 yen"), (.money, .equal, "50.00 GBP", "£50 for a lamp worth 50 dollars"), (.money, .equal, "40.00 USD", "40 max, or 45 euros"),
        ], [
            (.money, .equal, "45.00 GBP", "45 euros"), (.money, .equal, "50.00 USD", "fifty pounds"), (.money, .equal, "50.00 GBP", "50 dollars"), (.money, .equal, "50.00 USD", "50 Canadian dollars"),
            (.money, .equal, "500000.00 GBP", "half a million euros"), (.money, .equal, "500000.00 USD", "half a million pounds"), (.money, .equal, "2.50 USD", "two pounds fifty"),
            (.money, .equal, "2500.00 GBP", "two and a half thousand dollars"), (.money, .equal, "50.00 GBP", "$50"), (.money, .equal, "3000.00 USD", "3000 yen"),
        ])
    }
}
