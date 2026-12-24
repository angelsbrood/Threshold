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
            (.clock, .equal, "10:00", "10 or 11"), (.window, .within, "18:00 to 20:00", "6 to 8 pm"), (.clock, .equal, "18:00", "18:00 sharp"),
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
            (.duration, .equal, "60", "60 or 90 minutes"), (.duration, .equal, "90", "1 to 1.5 hours"), (.duration, .equal, "45", "a 45m lesson"), (.duration, .equal, "75", "75 mins of yoga"),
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
            (.duration, .equal, "60", "three one-hour lessons"), (.duration, .equal, "15", "two quarter-hour slots"), (.duration, .equal, "30", "two thirty minute sessions"), (.quantity, .equal, "10 days", "a week or ten days"),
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
