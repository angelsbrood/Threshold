import Fields
import Foundation
import Testing
@testable import Wording

/// The phone's text check (milestone 9, C1). The bid at a made-up auction is the probe's unseen
/// domain; nothing here names a kind of task. Each mutation test changes one thing in a text that
/// passes, and names the problem it must find.
struct WordingCheckTests {
    static let locale = Locale(identifier: "en_US")
    static let zone = TimeZone(identifier: "America/New_York")!
    /// 2026-12-16, noon in New York.
    static let now = Date(timeIntervalSince1970: 1_797_440_400)
    static let rendering = Rendering(locale: locale, timeZone: zone, now: now)

    static var closes: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 18))!
    }

    /// The bid's facts, in the site's order.
    static var bid: [ShownFact] {
        [
            rendering.count("Lot", 14),
            rendering.words("Item", "Walnut writing desk", kind: .option),
            rendering.money("Maximum bid", minorUnits: 6000, currency: "USD"),
            rendering.time("Closes", closes),
        ]
    }

    static let request = WordingRequest(moment: .approve, site: "Quillmoor Auctions", facts: bid)

    /// A text that shows every fact once and nothing else.
    static let good = Wording(title: "Bid up to $60.00 on lot 14 at Quillmoor Auctions?",
                              lines: ["Walnut writing desk", "Bidding closes Friday, December 18 at 6:00 PM."])

    static func problems(_ wording: Wording, _ request: WordingRequest = request) -> [WordingCheck.Problem] {
        WordingCheck.problems(wording, facts: request.checked, allowed: request.allowed, others: request.others, locale: locale)
    }

    // MARK: - Renderings

    @Test("Money, counts and times render in the phone's locale, with the forms the check accepts")
    func renderings() {
        #expect(Self.rendering.money(minorUnits: 6000, currency: "USD") == ["$60.00", "$60"])
        #expect(Self.rendering.money(minorUnits: 1450, currency: "USD") == ["$14.50"], "no whole form when there are cents")
        #expect(Self.rendering.money(minorUnits: 500, currency: "JPY") == ["¥500"], "a currency with no minor units")
        #expect(Self.rendering.count(2) == ["2", "two"])
        #expect(Self.rendering.count(1250) == ["1,250", "1250", "one thousand two hundred fifty"])
        let time = Self.rendering.time(Self.closes).map(WordingCheck.normalized)
        #expect(time == ["Friday, December 18 at 6:00 PM", "December 18 at 6:00 PM"])
        let elsewhere = Rendering(locale: Self.locale, timeZone: TimeZone(identifier: "America/Los_Angeles")!, now: Self.now)
        #expect(elsewhere.time(Self.closes, zone: Self.zone).map(WordingCheck.normalized).first == "Friday, December 18 at 6:00 PM EST",
                "a time in another zone than the phone's says its zone")
        #expect(Self.rendering.date(year: 2027, month: 1, day: 4) == ["Monday, January 4, 2027", "January 4, 2027"], "another year says it")
        #expect(Self.rendering.duration(seconds: 5400) == ["1 hour, 30 minutes", "1 hr, 30 min", "90 minutes"])
        // Seconds are said when there are any: under a minute there's nothing else to say.
        #expect(Self.rendering.duration(seconds: 45) == ["45 seconds", "45 sec"])
        #expect(Self.rendering.duration(seconds: 90) == ["1 minute, 30 seconds", "1 min, 30 sec"])
        #expect(Self.rendering.duration(seconds: 1800) == ["30 minutes", "30 min"], "whole minutes say no seconds")
        #expect(Self.rendering.yesNo("Gift wrap", true).shown == "Gift wrap: yes")
        // A row that draws the label itself says it once.
        #expect([true, false].map { Self.rendering.value(Fact("Gift wrap", .yesNo($0), origin: .chosen)) } == ["yes", "no"])
        let count = Fact("Tickets", .count(2), origin: .chosen)
        #expect(Self.rendering.value(count) == Self.rendering.shown(count).shown)
    }

    // MARK: - The check

    @Test("A text that shows every fact once, and nothing else, passes")
    func goodPasses() {
        #expect(Self.problems(Self.good).isEmpty)
        let other = Wording(title: "Place a bid at Quillmoor Auctions?",
                            lines: ["Lot 14: Walnut writing desk", "Your maximum bid is $60.", "Bidding closes December 18 at 6:00 PM."])
        #expect(Self.problems(other).isEmpty, "the other accepted forms: $60 for $60.00, the time without its weekday")
    }

    @Test("A dropped fact is caught")
    func dropped() {
        let text = Wording(title: Self.good.title, lines: ["Walnut writing desk"])
        #expect(Self.problems(text) == [.notShown(fact: 4)])
    }

    @Test("A fact shown twice is caught")
    func doubled() {
        let text = Wording(title: Self.good.title, lines: Self.good.lines + ["Up to $60.00, no more."])
        #expect(Self.problems(text) == [.shownAgain(fact: 3)])
    }

    @Test("An invented time is caught, in digits or in words")
    func inventedTime() {
        let digits = Wording(title: Self.good.title, lines: Self.good.lines + ["You'll hear back by 9:00 AM."])
        let found = Self.problems(digits)
        #expect(found.contains(.invented(.number)) && found.contains(.invented(.date)))
        #expect(!found.contains { if case .notShown = $0 { true } else { false } }, "every fact is still shown")
        let words = Wording(title: Self.good.title, lines: Self.good.lines + ["You'll hear back tonight."])
        #expect(Self.problems(words) == [.invented(.date)])
        let day = Wording(title: Self.good.title, lines: Self.good.lines + ["You'll hear back on Saturday."])
        #expect(Self.problems(day) == [.invented(.date)])
    }

    @Test("A changed amount is caught: the fact isn't shown, and the amount is invented")
    func changedAmount() {
        let text = Wording(title: "Bid up to $65.00 on lot 14 at Quillmoor Auctions?", lines: Self.good.lines)
        #expect(Self.problems(text) == [.notShown(fact: 3), .invented(.number), .invented(.amount)])
        let tenfold = Wording(title: "Bid up to $600.00 on lot 14 at Quillmoor Auctions?", lines: Self.good.lines)
        #expect(Self.problems(tenfold).contains(.notShown(fact: 3)), "$60.00 isn't inside $600.00")
    }

    @Test("A stray name is caught")
    func strayName() {
        let middle = Wording(title: Self.good.title, lines: ["Walnut writing desk, for Ash Morrow", Self.good.lines[1]])
        #expect(Self.problems(middle) == [.invented(.name)], "a capitalised name mid-sentence")
        let fact = Wording(title: Self.good.title, lines: ["Walnut writing desk", "The Walnut desk's bidding closes Friday, December 18 at 6:00 PM."])
        #expect(Self.problems(fact).isEmpty, "a fact's own name again in part isn't a new name")
    }

    @Test("Two facts of one sort can't trade places")
    func swapped() {
        let facts = [Self.rendering.money("Maximum bid", minorUnits: 6000, currency: "USD"),
                     Self.rendering.money("Current bid", minorUnits: 3500, currency: "USD")]
        let request = WordingRequest(moment: .approve, site: "Quillmoor Auctions", facts: facts)
        let right = Wording(title: "Bid up to $60.00 at Quillmoor Auctions?", lines: ["The current bid is $35.00."])
        #expect(Self.problems(right, request).isEmpty)
        let swapped = Wording(title: "Bid up to $35.00 at Quillmoor Auctions?", lines: ["The current bid is $60.00."])
        #expect(Self.problems(swapped, request) == [.outOfOrder(fact: 2)])
    }

    @Test("A count isn't found inside a time, a price or another number")
    func edges() {
        let facts = [Self.rendering.count("Tickets", 6), Self.rendering.time("Starts", Self.closes)]
        let request = WordingRequest(moment: .approve, site: nil, facts: facts)
        let inTime = Wording(title: "Book tickets?", lines: ["Starts Friday, December 18 at 6:00 PM."])
        #expect(Self.problems(inTime, request) == [.notShown(fact: 0)], "the 6 of 6:00 isn't the count")
        let inPrice = Wording(title: "Book tickets?", lines: ["$6 each", "Starts Friday, December 18 at 6:00 PM."])
        #expect(Self.problems(inPrice, request).contains(.notShown(fact: 0)), "the 6 of $6 isn't the count")
        let shown = Wording(title: "Book 6 tickets?", lines: ["Starts Friday, December 18 at 6:00 PM."])
        #expect(Self.problems(shown, request).isEmpty)
    }

    @Test("A count may be written in words; any other number in words is invented, an ordinal isn't")
    func spelled() {
        let facts = [Self.rendering.count("Tickets", 2)]
        let request = WordingRequest(moment: .approve, site: "Ostlemere Cinemas", facts: facts)
        #expect(Self.problems(Wording(title: "Book two tickets at Ostlemere Cinemas?", lines: ["For your first visit."]), request).isEmpty)
        #expect(Self.problems(Wording(title: "Book two tickets at Ostlemere Cinemas?", lines: ["Three seats are left."]), request) == [.invented(.number)])
    }

    @Test("A name the phone holds that isn't a fact, such as another row of a choice, is caught")
    func others() {
        let request = WordingRequest(moment: .approve, site: "Quillmoor Auctions", facts: Self.bid, others: ["Walnut side table"])
        #expect(Self.problems(Self.good, request).isEmpty)
        let text = Wording(title: Self.good.title, lines: ["Walnut writing desk, not the walnut side table", Self.good.lines[1]])
        #expect(Self.problems(text, request) == [.invented(.option)])
    }

    @Test("The text's shape: a title, and one to four lines")
    func shape() {
        #expect(Self.problems(Wording(title: " ", lines: Self.good.lines)).contains(.shape(.noTitle)))
        #expect(Self.problems(Wording(title: Self.good.title, lines: [])).contains(.shape(.noLines)))
        let five = Wording(title: "Quillmoor Auctions", lines: ["Lot 14", "Walnut writing desk", "Up to $60.00", "Closes Friday, December 18 at 6:00 PM", "Thanks"])
        #expect(Self.problems(five) == [.shape(.tooManyLines)])
    }

    @Test("The site is a fact unless another fact already shows it")
    func site() {
        let named = WordingRequest(moment: .done, site: "Quillmoor Auctions", facts: [Self.rendering.words("Seller", "Quillmoor Auctions", kind: .party)])
        #expect(named.checked.count == 1)
        #expect(Self.request.checked.count == 5 && Self.request.checked[0].shown == "Quillmoor Auctions")
    }

    // MARK: - What's shown

    /// The fallback's fixed title, naming the site where it's given one.
    static func title(_ site: String?) -> String { site.map { "Approve this at \($0)?" } ?? "Approve this?" }

    @Test("A text that fails the check is never shown: the fallback's label and value lines are, the site in its title")
    func fallback() async {
        var request = Self.request
        request.action = "Place bid"
        let failing = ScriptedWording { _ in Wording(title: "Bid up to $65.00 on lot 14 at Quillmoor Auctions?", lines: Self.good.lines) }
        let worded = await PhoneWords.word(request, writer: failing, fallbackTitle: Self.title, locale: Self.locale)
        #expect(worded.source == .failedCheck)
        #expect(worded.wording == Wording(title: "Approve this at Quillmoor Auctions?", lines: [
            "Lot: 14", "Item: Walnut writing desk", "Maximum bid: $60.00",
            "Closes: \(Self.rendering.time(Self.closes)[0])",
        ]))
        #expect(worded.problems.contains(.notShown(fact: 3)))
        // The fallback holds the plan's rule itself: every fact once, the site's name too.
        #expect(Self.problems(worded.wording).isEmpty)

        let passing = ScriptedWording { _ in Self.good }
        let shown = await PhoneWords.word(request, writer: passing, fallbackTitle: Self.title, locale: Self.locale)
        #expect(shown.source == .written && shown.wording == Self.good)

        let none = await PhoneWords.word(request, writer: nil, fallbackTitle: Self.title, locale: Self.locale)
        #expect(none.source == .noWriter && none.wording.lines.count == 4)
        let broken = ScriptedWording { _ in nil }
        #expect(await PhoneWords.word(request, writer: broken, fallbackTitle: Self.title, locale: Self.locale).source == .noWriter)

        // A fact that shows the site already: the title names none, and the fact keeps its line.
        let named = WordingRequest(moment: .approve, site: "Quillmoor Auctions", facts: [Self.rendering.words("Seller", "Quillmoor Auctions", kind: .party)])
        #expect(named.fallback(title: Self.title) == Wording(title: "Approve this?", lines: ["Seller: Quillmoor Auctions"]))
    }

    @Test("Where the site names no act, an approval's title and a finished card's are code's, and the writer's lines stay")
    func noActNoTitle() async {
        let lines = ["Lot 14", "Walnut writing desk", "A maximum bid of $60.00", "Bidding closes Friday, December 18 at 6:00 PM."]
        // The act a writer made up, as Apple's model did over a message (seen on the Simulator,
        // 2026-12-23): the check finds nothing wrong with it.
        let made = Wording(title: "Book a seat at Quillmoor Auctions?", lines: lines)
        #expect(Self.problems(made).isEmpty)
        func shown(_ moment: WordingRequest.Moment, action: String?) async -> Worded {
            let request = WordingRequest(moment: moment, site: "Quillmoor Auctions", action: action, facts: Self.bid)
            return await PhoneWords.word(request, writer: ScriptedWording { _ in made }, fallbackTitle: Self.title, locale: Self.locale)
        }
        for moment in [WordingRequest.Moment.approve, .done] {
            for action in [nil, "", " \n"] {
                let worded = await shown(moment, action: action)
                #expect(worded.wording == Wording(title: "Approve this at Quillmoor Auctions?", lines: lines), "\(moment), “\(action ?? "none")”")
                #expect(worded.source == .written)
            }
            #expect(await shown(moment, action: "Place bid").wording == made, "the control: with an act to go by, the title is the writer's")
        }
        // Neither has an act of the site's: their titles say what was looked up, or that it stopped.
        for moment in [WordingRequest.Moment.found, .stopped] {
            #expect(await shown(moment, action: nil).wording == made)
        }
    }

    /// One fact of each of dialect 5's thirteen types, as a commitment keeps them.
    static var facts: [Fact] {
        [
            Fact("Lot", .text("Walnut writing desk"), origin: .chosen),
            Fact("Rating", .number(Decimal(string: "4.5")!), origin: .site),
            Fact("Weight", .quantity(Decimal(string: "2.5")!, unit: "kg"), origin: .site),
            Fact("Maximum bid", .money(Money(minorUnits: 6000, currency: "USD")), origin: .entered),
            Fact("Quantity", .count(2), origin: .entered, group: 1),
            Fact("Closes", .time(closes, zone: "America/New_York"), origin: .site),
            Fact("Day", .date(CalendarDay("2026-12-17")!), origin: .chosen),
            Fact("When", .window(from: closes, to: closes.addingTimeInterval(1800), zone: "America/New_York"), origin: .chosen),
            Fact("Length", .duration(seconds: 1800), origin: .site),
            Fact("To", .party("Ash"), origin: .chosen),
            Fact("Reference", .reference("B-7"), origin: .entered),
            Fact("Gift wrap", .yesNo(false), origin: .chosen),
            Fact("Ticket", .option("Adult"), origin: .picked, group: 1),
        ]
    }

    @Test("The site's words for the act have a row of their own when the title doesn't hold them")
    func theActsRow() {
        var request = Self.request
        request.action = "Place bid"
        let fallback = request.fallback(title: Self.title)
        #expect(!fallback.title.contains("bid") && request.act(beside: fallback) == "Place bid", "the fallback's title never says the act")
        func act(_ title: String) -> String? { request.act(beside: Wording(title: title, lines: [])) }
        #expect(act("Place a bid at Quillmoor Auctions?") == nil, "a title that holds its words, in order, case aside, says it")
        #expect(act("Make an offer at Quillmoor Auctions?") == "Place bid")
        #expect(act("Placement of a bidder's desk?") == "Place bid", "a word inside another isn't the word")
        #expect(act("Bid in the first place?") == "Place bid", "nor are the words in another order")
        request.action = "Pay 20"
        #expect(act("Pay at Quillmoor Auctions?") == "Pay 20", "a number is one of its words")
        request.action = " "
        #expect(act("Approve this?") == nil)
        request.action = nil
        #expect(act("Approve this?") == nil, "a site that names no act has no row")
    }

    @Test("Each of the thirteen value types renders as its own builder does, keeping its label, type and group")
    func everyTypeRenders() {
        let shown = Self.rendering.shown(Self.facts)
        #expect(Set(shown.map(\.kind)) == Set(Fact.ValueType.allCases))
        for (fact, shown) in zip(Self.facts, shown) {
            #expect(shown.label == fact.label && shown.kind == fact.value.type && shown.group == fact.group)
        }
        let r = Self.rendering
        #expect(shown[0].renderings == r.words("Lot", "Walnut writing desk").renderings)
        #expect(shown[3].renderings == r.money(minorUnits: 6000, currency: "USD"))
        #expect(shown[4].renderings == r.count(2))
        #expect(shown[5].renderings == r.time(Self.closes))
        #expect(shown[6].renderings == r.date(year: 2026, month: 12, day: 17))
        #expect(shown[7].renderings == r.window(from: Self.closes, to: Self.closes.addingTimeInterval(1800)))
        #expect(shown[8].renderings == r.duration(seconds: 1800))
        // A time in another zone than the phone's names its zone.
        let london = r.shown(Fact("Closes", .time(Self.closes, zone: "Europe/London"), origin: .site))
        #expect(london.renderings == r.time(Self.closes, zone: TimeZone(identifier: "Europe/London")))
        #expect(london.renderings != r.time(Self.closes))
        // The ordered types are dialect 5's: a window isn't one.
        #expect(Fact.ValueType.allCases.filter(\.isOrdered) == [.number, .quantity, .money, .count, .time, .date, .duration])
    }
}
