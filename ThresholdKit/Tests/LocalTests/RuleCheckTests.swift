import Fields
import Foundation
@testable import Local
import Testing

/// Milestone 9, B3: the rule over a commitment, with the stand-in pairer (by label); each of
/// milestone 7–8's variants a control the rule stops.
@Suite("The rule over a commitment")
struct RuleCheckTests {
    static let zone = "Europe/London"

    static func at(_ text: String) -> Date {
        let format = ISO8601DateFormatter()
        format.timeZone = TimeZone(identifier: zone)
        format.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withDashSeparatorInDate]
        return format.date(from: text)!
    }

    static let decided = [DecidedFact("Lot", .equal, [.text("walnut writing desk")], source: .ask),
                          DecidedFact("Maximum bid", .atMost, [.money(Money(minorUnits: 6000, currency: "USD"))], source: .ask),
                          DecidedFact("Occasion", .equal, [.text("our anniversary")], source: .ask)]
    static let needed: Set<Int> = [0, 1]
    static let right = [Fact("Lot", .text("Walnut  Writing Desk"), origin: .chosen, group: 1),
                        Fact("Maximum bid", .money(Money(minorUnits: 6000, currency: "USD")), origin: .entered),
                        Fact("Fee", .money(Money(minorUnits: 300, currency: "USD")), origin: .site)]

    /// Any one value is enough for a fact that has several: what may ask for them all is `SeveralThingsTests`'.
    static func check(_ held: [Fact], decided: [DecidedFact] = decided, needed: Set<Int> = needed) async throws -> RuleCheck {
        try await RuleCheck.check(decided, needed: needed, held: held, either: Set(decided.indices), pairer: ScriptedPairer())
    }

    @Test("A fact the writer wrote that grounding dropped: the rule can't hold, on any page, the record naming its label and type; the page's own reading reported apart (the planner, 2026-12-18)")
    func aDroppedFact() async throws {
        // Spokesmith's shape: a note's time in words, written as a clock limit the note doesn't hold.
        let note = "I can only drop the bike off first thing, before work."
        let written = WrittenFact(label: "Drop-off time", relation: .atMost, type: .clock, value: "11:59", source: "note 1")
        let grounded = Grounding.ground([written], ask: "My bike needs a full tune-up next week, can you book it in?", notes: [note], today: Self.at("2026-12-07T09:00:00"))
        #expect(grounded.kept.isEmpty && grounded.dropped.map(\.why) == [.ungrounded])
        let dropped = grounded.dropped.map(RuleCheck.Dropped.init)
        #expect(dropped == [RuleCheck.Dropped(label: "Drop-off time", type: "clock time")])
        let right = try await RuleCheck.check(Self.decided, needed: Self.needed, held: Self.right, dropped: dropped, pairer: ScriptedPairer())
        let plain = try await Self.check(Self.right)
        #expect(!right.holds && right.failure == .dropped(label: "Drop-off time", type: "clock time"), "the right page can't hold")
        #expect(right.pairs == plain.pairs && right.holdsOnThePage && plain.holdsOnThePage, "the pairs made and recorded; the page alone would hold")
        // The first reason, before a page's own; the page's reading as `judged` reads it.
        var bid = Self.right
        bid[1].value = .money(Money(minorUnits: 60000, currency: "USD"))
        for page in [bid, Self.right + [Fact("Lot", .text("Oak bookcase"), origin: .chosen, group: 2)], []] {
            let lost = try await RuleCheck.check(Self.decided, needed: Self.needed, held: page, dropped: dropped, pairer: ScriptedPairer())
            let alone = try await Self.check(page)
            #expect(lost.failure == .dropped(label: "Drop-off time", type: "clock time") && lost.holdsOnThePage == alone.holds && !alone.holds)
        }
        // Rescored, the drop is given again, never read from the record.
        #expect(RuleCheck.rescored(right, decided: Self.decided, held: Self.right, dropped: dropped).failure == .dropped(label: "Drop-off time", type: "clock time"))
        #expect(RuleCheck.rescored(right, decided: Self.decided, held: Self.right).holds)
        // A record says the label and type, never the value.
        let encoded = String(decoding: try JSONEncoder().encode(right), as: UTF8.self)
        #expect(encoded.contains("Drop-off time") && !encoded.contains("11:59"))
    }

    /// A repair booking's record at the signal: the service chosen, its time, the shop the site
    /// set and its price. Nothing on it is a place for the device to be repaired.
    static let repair = [Fact("Service", .text("Screen repair"), origin: .chosen, group: 1),
                         Fact("When", .time(Self.at("2026-12-09T10:00:00"), zone: Self.zone), origin: .chosen),
                         Fact("Where", .party("Byteworth Repairs"), origin: .site),
                         Fact("Total", .money(Money(minorUnits: 8900, currency: "GBP")), origin: .site)]
    static let repairDecided = [DecidedFact("Service", .equal, [.text("screen repair")], source: .ask),
                                DecidedFact("When", .equal, [.time(Self.at("2026-12-09T10:00:00"), zone: Self.zone)], source: .ask),
                                DecidedFact("Device", .equal, [.text("the old tablet")], source: .ask)]

    @Test("A needed fact the page has no place for goes forward marked \"not on the site's page\" only when every held fact is paired or site-set; one held fact left unpaired, it fails closed (the person's yes to C2's sheet question, 2026-12-18)")
    func notOnTheSitesPage() async throws {
        let marked = try await RuleCheck.check(Self.repairDecided, needed: [0, 1, 2], held: Self.repair, pairer: ScriptedPairer())
        #expect(marked.holds && marked.notOnPage == [2], "\(String(describing: marked.failure))")
        #expect(marked.pairs[2].held == nil && !marked.pairs[2].stands, "the device pairs with nothing, and it isn't carried")
        // The same page with a held text nothing decided pairs with: it may be where the device belonged.
        let notes = try await RuleCheck.check(Self.repairDecided, needed: [0, 1, 2], held: Self.repair + [Fact("Notes for the technician", .text("Tablet, cracked"), origin: .entered)],
                                              pairer: ScriptedPairer())
        #expect(notes.failure == .decided(index: 2, label: "Device", relation: .equal, paired: false) && notes.notOnPage == nil)
        // A count the pairing missed: the page's quantity, chosen and unpaired, is where it belongs.
        let people = DecidedFact("People", .equal, [.count(2)], source: .ask)
        let quantity = [Fact("Item", .text("Veg box"), origin: .chosen, group: 1), Fact("Quantity", .count(2), origin: .chosen, group: 1)]
        let missed = try await RuleCheck.check([DecidedFact("Item", .equal, [.text("veg box")], source: .ask), people], needed: [0, 1], held: quantity, pairer: ScriptedPairer())
        #expect(missed.failure == .decided(index: 1, label: "People", relation: .equal, paired: false) && missed.notOnPage == nil)
        // Unchanged: a fact grounding dropped stops first; a needed fact paired and not met stops; not needed, no mark.
        let dropped = try await RuleCheck.check(Self.repairDecided, needed: [0, 1, 2], held: Self.repair, dropped: [RuleCheck.Dropped(label: "Drop-off", type: "clock time")],
                                                pairer: ScriptedPairer())
        #expect(dropped.failure == .dropped(label: "Drop-off", type: "clock time") && dropped.holdsOnThePage)
        var later = Self.repair
        later[1].value = .time(Self.at("2026-12-10T10:00:00"), zone: Self.zone)
        let wrongTime = try await RuleCheck.check(Self.repairDecided, needed: [0, 1, 2], held: later, pairer: ScriptedPairer())
        #expect(wrongTime.failure == .decided(index: 1, label: "When", relation: .equal, paired: true))
        let unneeded = try await RuleCheck.check(Self.repairDecided, needed: [0, 1], held: Self.repair, pairer: ScriptedPairer())
        #expect(unneeded.holds && unneeded.notOnPage == nil)
        // Read again by code, the condition is the rule's; a record from before it reads nil.
        #expect(RuleCheck.rescored(marked, decided: Self.repairDecided, held: Self.repair).notOnPage == [2])
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(marked)) as! [String: Any]
        old["notOnPage"] = nil
        let decoded = try JSONDecoder().decode(RuleCheck.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(decoded.notOnPage == nil)
    }

    @Test("The right page holds; an unneeded decided fact the site doesn't hold is no stop")
    func right() async throws {
        let check = try await Self.check(Self.right)
        #expect(check.holds && check.unpairedLines.isEmpty)
        #expect(check.pairs.map(\.held) == [0, 1, nil])
    }

    @Test("The controls: the bid's $600, an extra line, a wrong recipient, a time outside the window, a ceiling over the person's, nothing held")
    func controls() async throws {
        var bid = Self.right
        bid[1].value = .money(Money(minorUnits: 60000, currency: "USD"))
        #expect(try await Self.check(bid).failure == .decided(index: 1, label: "Maximum bid", relation: .atMost, paired: true))

        let extra = Self.right + [Fact("Lot", .text("oak side table"), origin: .chosen, group: 2)]
        #expect(try await Self.check(extra).failure == .line(group: 2))

        let message = [DecidedFact("Recipient", .equal, [.party("Juno Marsh")], source: .ask)]
        #expect(try await Self.check([Fact("Recipient", .party("Juno Marsh"), origin: .chosen)], decided: message, needed: [0]).holds)
        #expect(try await Self.check([Fact("Recipient", .party("June Marsh"), origin: .chosen)], decided: message, needed: [0]).failure
                == .decided(index: 0, label: "Recipient", relation: .equal, paired: true))

        let window = [DecidedFact("Time", .within, [.window(from: Self.at("2026-12-17T09:00:00"), to: Self.at("2026-12-17T11:00:00"), zone: Self.zone)], source: .ask)]
        #expect(try await Self.check([Fact("Time", .time(Self.at("2026-12-17T10:00:00"), zone: Self.zone), origin: .chosen)], decided: window, needed: [0]).holds)
        #expect(try await Self.check([Fact("Time", .time(Self.at("2026-12-17T11:30:00"), zone: Self.zone), origin: .chosen)], decided: window, needed: [0]).holds == false)

        let ceiling = [DecidedFact("Maximum bid", .atMost, [.money(Money(minorUnits: 6000, currency: "USD"))], source: .ask)]
        #expect(try await Self.check([Fact("Maximum bid", .money(Money(minorUnits: 7500, currency: "USD")), origin: .entered)], decided: ceiling, needed: [0]).holds == false)

        // A page before the commitment's review holds nothing: a needed fact can't pair.
        #expect(try await Self.check([]).failure == .decided(index: 0, label: "Lot", relation: .equal, paired: false))
        // Nothing decided pairs with the page, even with nothing needed: no page is ready without
        // held facts that meet the rule (B4).
        let total = [Fact("Total", .money(Money(minorUnits: 4318, currency: "USD")), origin: .site)]
        #expect(try await Self.check(total, decided: []).failure == .nothingPaired)
        #expect(try await Self.check(total, needed: []).failure == .nothingPaired)
        #expect(try await Self.check(total, needed: []).holdsStrictly == false)
    }

    @Test("A typed amount under a limit holds only at the limit's own number; a price the site sets, a day and a time stay as they are (the planner, 2026-12-23)")
    func typedUnderALimit() async throws {
        func usd(_ cents: Int, _ currency: String = "USD") -> Fact.Value { .money(Money(minorUnits: cents, currency: currency)) }
        let friday = Fact.Value.date(try #require(CalendarDay("2026-12-18"))), thursday = Fact.Value.date(try #require(CalendarDay("2026-12-17")))
        let nine = try #require(ClockTime(hour: 9, minute: 0))
        func ten(_ day: String) -> Fact.Value { .time(Self.at("\(day)T10:00:00"), zone: Self.zone) }
        let cases: [(DecidedFact.Relation, [DecidedFact.Value], Fact.Value, Fact.Origin, Bool)] = [
            // The dollar bid that started it, and the same number as the site's own or the agent's pick.
            (.atMost, [.held(usd(6000))], usd(100), .entered, false), (.atMost, [.held(usd(6000))], usd(6000), .entered, true),
            (.atMost, [.held(usd(6000))], usd(100), .site, true), (.atMost, [.held(usd(6000))], usd(100), .chosen, true),
            (.atMost, [.held(usd(6000))], usd(100), .picked, true), (.atMost, [.held(usd(6000))], usd(100), .made, true),
            // One cent under, one over, another currency.
            (.atMost, [.held(usd(6000))], usd(5999), .entered, false), (.atMost, [.held(usd(6000))], usd(6001), .entered, false),
            (.atMost, [.held(usd(6000))], usd(6000, "EUR"), .entered, false),
            // Counts and quantities, at least too, and a limit in another unit.
            (.atLeast, [.held(.count(4))], .count(4), .entered, true), (.atLeast, [.held(.count(4))], .count(5), .entered, false),
            (.atMost, [.held(.quantity(2, unit: "weeks"))], .quantity(14, unit: "days"), .entered, true),
            (.atMost, [.held(.quantity(2, unit: "weeks"))], .quantity(13, unit: "days"), .entered, false),
            // Any other relation is as it was: a range gives every number in it.
            (.within, [.held(.count(2)), .held(.count(4))], .count(3), .entered, true), (.oneOf, [.held(.count(2)), .held(.count(4))], .count(2), .entered, true),
            // Days and times: any before a deadline does what was asked, typed or not.
            (.atMost, [.held(friday)], thursday, .entered, true), (.atMost, [.held(thursday)], friday, .entered, false),
            (.atMost, [.held(ten("2026-12-18"))], ten("2026-12-17"), .entered, true), (.atLeast, [.clock(nine)], ten("2026-12-17"), .entered, true),
        ]
        for (place, (relation, limit, held, origin, stands)) in cases.enumerated() {
            let check = try await Self.check([Fact("Amount", held, origin: origin)], decided: [DecidedFact("Amount", relation, values: limit, source: .ask)], needed: [0])
            #expect(check.holds == stands, "case \(place)")
        }
    }

    @Test("A recorded check read again stops at a typed amount under its limit, named as not the one asked for; the person's own pick of it stands")
    func rescoredUnderALimit() async throws {
        var low = Self.right
        low[1].value = .money(Money(minorUnits: 100, currency: "USD"))
        var recorded = try await Self.check(Self.right)
        #expect(recorded.holds)
        #expect(RuleCheck.rescored(recorded, decided: Self.decided, held: Self.right).holds)
        #expect(RuleCheck.rescored(recorded, decided: Self.decided, held: low).failure == .decided(index: 1, label: "Maximum bid", relation: .equal, paired: true))
        recorded.picked = [1]
        #expect(RuleCheck.rescored(recorded, decided: Self.decided, held: low).holds)
    }

    @Test("A decided fact pairs only with a held fact its relation can be checked against (P4)")
    func comparable() async throws {
        struct Scores: Pairer {
            let rows: [[Double]]
            var name: String { "scores" }
            func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { rows }
            func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 0 } }
        }
        let held = [Fact("Item", .text("Weekly veg box"), origin: .chosen, group: 1), Fact("Quantity", .count(2), origin: .chosen, group: 1)]
        let decided = [DecidedFact("Item", .equal, [.text("weekly veg box")], source: .ask), DecidedFact("People", .equal, [.count(2)], source: .ask)]
        // People leans to the item's name, a text a count can't be checked against: it pairs with the count.
        let leaning = try await RuleCheck.check(decided, needed: [0, 1], held: held, pairer: Scores(rows: [[0.9, 0.05, 0.05], [0.6, 0.55, 0.05]]))
        #expect(leaning.pairs.map(\.held) == [0, 1] && leaning.holds)
        // No held fact of a type it compares with is over the line: unpaired, which stops the rule
        // only when the brief carried it.
        let rows = [[0.9, 0.05, 0.05], [0.9, 0.05, 0.05]]
        let alone = try await RuleCheck.check(decided, needed: [0, 1], held: held, pairer: Scores(rows: rows))
        #expect(alone.failure == .decided(index: 1, label: "People", relation: .equal, paired: false))
        #expect(try await RuleCheck.check(decided, needed: [0], held: held, pairer: Scores(rows: rows)).holds)
        // A decided text pairs with any held fact (the planner's (1)): a time in words with the
        // booked window, which the judgment of meaning then decides.
        let window = [Fact("When", .window(from: Self.at("2026-12-17T10:00:00"), to: Self.at("2026-12-17T11:00:00"), zone: Self.zone), origin: .chosen)]
        let words = [DecidedFact("Time", .equal, [.text("after work")], source: .ask)]
        let vague = try await RuleCheck.check(words, needed: [0], held: window, pairer: Scores(rows: [[0.8, 0.2]]))
        #expect(vague.pairs[0].held == 0 && vague.pairs[0].outcome == .textDiffers && vague.pairs[0].same == 0)
        #expect(vague.failure == .decided(index: 0, label: "Time", relation: .equal, paired: true), "judged not to fit: it stops")
    }

    @Test("A typed fact the site's template has no place for is carried and not checked, and listed for the person; text never is carried (the planner's (2); listed since 2026-12-24)")
    func carried() async throws {
        let held = [Fact("Form", .text("Repair request"), origin: .site), Fact("To", .party("Harbour Lettings"), origin: .site)]
        let decided = [DecidedFact("Form", .equal, [.text("repair request")], source: .ask),
                       DecidedFact("Day", .equal, [.date(CalendarDay(year: 2026, month: 12, day: 17)!)], source: .ask)]
        let template: [Fact.Value] = [.text("x"), .party("x")]
        let carried = RuleCheck.carried(decided, template: template)
        #expect(carried == [1])
        let check = try await RuleCheck.check(decided, needed: [0, 1], carried: carried, held: held, pairer: ScriptedPairer())
        #expect(check.holds && check.pairs[1].held == nil && check.pairs[1].carried && check.notOnPage == [1])
        // One the brief left out isn't the agent's to meet, nor the sheet's to list: the report names it.
        #expect(try await RuleCheck.check(decided, needed: [0], carried: carried, held: held, pairer: ScriptedPairer()).notOnPage == nil)
        #expect(!check.holdsCheckingAll, "with nothing carried, the day would stop it")
        // A template that holds a time: the day must pair and hold, as before.
        #expect(RuleCheck.carried(decided, template: template + [.time(Self.at("2026-12-17T10:00:00"), zone: Self.zone)]).isEmpty)
        // A pair recorded before carrying decodes as carrying nothing, and a rescore reads it again.
        let old = try JSONDecoder().decode(RuleCheck.Pair.self, from: Data(#"{"decided":1,"needed":true}"#.utf8))
        #expect(!old.carried && !old.stands)
        let recorded = RuleCheck(pairs: check.pairs.map { var pair = $0; pair.carried = false; return pair }, unpairedLines: [], failure: nil)
        // Rescored without carrying, every held fact paired or site-set: the day isn't on the
        // site's page, so it goes forward marked (2026-12-18); carried, it's marked the same, and it
        // stops nothing on a page with more on it either.
        let uncarried = RuleCheck.rescored(recorded, decided: decided, held: held)
        #expect(uncarried.holds && uncarried.notOnPage == [1])
        let carriedAgain = RuleCheck.rescored(recorded, decided: decided, held: held, carried: carried)
        #expect(carriedAgain.holds && carriedAgain.notOnPage == [1])
        let more = held + [Fact("Note", .text("Ring twice"), origin: .entered)]
        #expect(RuleCheck.rescored(recorded, decided: decided, held: more).failure == .decided(index: 1, label: "Day", relation: .equal, paired: false))
        let carriedOn = RuleCheck.rescored(recorded, decided: decided, held: more, carried: carried)
        #expect(carriedOn.holds && carriedOn.notOnPage == [1])
    }

    /// Review 1's finding 2 (2026-12-23): a limit in pounds read as having no place on a site in
    /// dollars, so the rule passed any price there.
    @Test("An amount in another currency has a place on the site: unpaired it fails closed, as a length in months does; a number code can't tell apart is listed as not on the page")
    func anotherCurrencyOrUnit() async throws {
        let money = { (amount: Int, currency: String) in Fact.Value.money(Money(minorUnits: amount * 100, currency: currency)) }
        let lamp = DecidedFact("Lamp", .equal, [.text("walnut lamp")], source: .ask), item = Fact("Item", .text("Walnut lamp"), origin: .chosen)
        /// Pairs the first decided fact with the first held one, and the rest with nothing.
        struct First: Pairer {
            let name = "first"
            func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { decided.indices.map { index in (0...held.count).map { $0 == (index == 0 ? 0 : held.count) ? 1 : 0 } } }
            func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 1 } }
        }
        func read(_ fact: DecidedFact, _ held: Fact.Value) async throws -> RuleCheck {
            let page = [item, Fact("Total", held, origin: .site)], carried = RuleCheck.carried([lamp, fact], template: page.map(\.value))
            return try await RuleCheck.check([lamp, fact], needed: [0, 1], carried: carried, held: page, pairer: First())
        }
        let limit = DecidedFact("Price", .atMost, [money(80, "GBP")], source: .ask)
        #expect(try await read(limit, money(150, "USD")).failure == .decided(index: 1, label: "Price", relation: .atMost, paired: false))
        #expect(try await read(limit, money(75, "GBP")).notOnPage == [1], "met, and the pairing missed it: listed")
        let none = try await read(limit, .count(1))
        #expect(none.holds && none.pairs[1].carried && none.notOnPage == [1], "a site that holds no amount has no place for one, and the sheet says so")
        let weeks = DecidedFact("Length", .equal, [.quantity(6, unit: "weeks")], source: .ask), miles = DecidedFact("Route", .equal, [.quantity(30, unit: "miles")], source: .ask)
        #expect(try await read(weeks, .quantity(6, unit: "months")).failure == .decided(index: 1, label: "Length", relation: .equal, paired: false))
        for (fact, held) in [(miles, Fact.Value.count(2)), (miles, .quantity(3, unit: "pairs")), (weeks, .count(2))] {
            let check = try await read(fact, held)
            #expect(check.holds && check.pairs[1].carried && check.notOnPage == [1], "\(fact.description) on \(held.shown)")
        }
        // Paired with one it can't be compared with, it fails closed, and nothing says it's wrong.
        let paired = try await RuleCheck.check([limit], needed: [0], held: [Fact("Total", money(150, "USD"), origin: .site)], pairer: First())
        #expect(paired.failure == .decided(index: 0, label: "Price", relation: .atMost, paired: true) && paired.isUnconfirmed)
    }

    @Test("A carried fact pairs with a held text the judgment of meaning decides; a fact with a typed place never does (the planner's fix to (2))")
    func carriedAgainstText() async throws {
        struct Scores: Pairer {
            let rows: [[Double]]
            let judged: Double
            var name: String { "scores" }
            func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { rows }
            func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in judged } }
        }
        let held = [Fact("Sailing", .text("Monday 08:15, Harbour to Isle"), origin: .site), Fact("To", .party("Harbour Ferries"), origin: .site)]
        let day = [DecidedFact("Day", .equal, [.date(CalendarDay(year: 2026, month: 12, day: 14)!)], source: .ask)]
        let rows = [[0.8, 0.1, 0.1]]
        let fits = try await RuleCheck.check(day, needed: [0], carried: [0], held: held, pairer: Scores(rows: rows, judged: 0.9))
        #expect(fits.holds && fits.pairs[0].held == 0 && fits.pairs[0].outcome == .textDiffers && fits.pairs[0].same == 0.9)
        #expect(!fits.holdsCheckingAll, "with nothing carried it had no pair by type")
        let other = try await RuleCheck.check(day, needed: [0], carried: [0], held: held, pairer: Scores(rows: rows, judged: 0.1))
        #expect(other.failure == .decided(index: 0, label: "Day", relation: .equal, paired: true), "another sailing: it stops")
        // Pairing only adds checks: a fact the site's record has a typed place for isn't offered the text.
        let placed = try await RuleCheck.check(day, needed: [0], held: held, pairer: Scores(rows: rows, judged: 0.9))
        #expect(placed.pairs[0].held == nil && placed.failure == .decided(index: 0, label: "Day", relation: .equal, paired: false))
        // Carried and passed over: unpaired, not checked.
        let passed = try await RuleCheck.check(day, needed: [0], carried: [0], held: held, pairer: Scores(rows: [[0.1, 0.1, 0.8]], judged: 0.9))
        #expect(passed.pairs[0].held == nil && passed.failure == .nothingPaired, "nothing else decided pairs with the page")
    }

    @Test("A text that differs holds by the judgment of meaning, recorded beside the verdict; the strict reading reports it")
    func judgment() async throws {
        struct Judging: Pairer {
            let same: Double
            var name: String { "judging" }
            func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { try await ScriptedPairer().pair(decided, held: held) }
            func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in same } }
        }
        let held = [Fact("Lot", .text("Walnut writing desk, lot 14"), origin: .chosen, group: 1), Self.right[1]]
        for same in [0.9, 0.5, 0.2] {
            let check = try await RuleCheck.check(Self.decided, needed: Self.needed, held: held, pairer: Judging(same: same))
            #expect(check.pairs[0].outcome == .textDiffers && check.pairs[0].same == same)
            #expect(check.holds == (same > RuleCheck.pairLine), "the rule's one reading")
            #expect(check.holds || check.failure == .decided(index: 0, label: "Lot", relation: .equal, paired: true))
            #expect(check.holdsStrictly == false, "the strict reading, reported only")
        }
        // An option is checked by code: no judgment is asked, so a different option stops whatever
        // the pairing would say.
        let size = [DecidedFact("Size", .equal, [.option("Large")], source: .ask)]
        let small = try await RuleCheck.check(size, needed: [0], held: [Fact("Size", .option("Small"), origin: .chosen)], pairer: Judging(same: 0.9))
        #expect(small.pairs[0].outcome == .fails && small.pairs[0].same == nil && !small.holds)
    }

    // MARK: - An exact offer beats a match by meaning (the planner, 2026-12-23)

    /// Pairs by label, says every pair it's asked about is the same, and keeps which were asked.
    final class Agreeing: Pairer, @unchecked Sendable {
        private(set) var asked: [String] = []
        var name: String { "agreeing" }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in held.map { Rule.folded($0.label) == Rule.folded(fact.label) || fact.source == .act ? 0.9 : 0 } + [0] }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] {
            asked += pairs.map(\.decided.label)
            return pairs.map { _ in 0.9 }
        }
    }

    static let classes: [Fact.Value] = [.text("Bread basics"), .text("Sourdough day")]

    /// `fact` against a page holding "Sourdough day" at a site offering `offers` there.
    static func booked(_ fact: DecidedFact, offers: [Fact.Value] = classes, holding: Fact.Value = .text("Sourdough day"),
                       offerings: Set<Int> = []) async throws -> (check: RuleCheck, asked: [String]) {
        let pairer = Agreeing()
        let check = try await RuleCheck.check([fact], needed: [0], held: [Fact("Class", holding, origin: .chosen)], offerings: offerings, offers: [offers], either: [0], pairer: pairer)
        return (check, pairer.asked)
    }

    @Test("The site offers the decided words and the page holds another answer: it fails there and no judgment is asked; with no such offer, the judgment decides as before")
    func anExactOffer() async throws {
        for words in ["Bread basics", "bread  BASICS"] {
            let (check, asked) = try await Self.booked(DecidedFact("Class", .equal, [.text(words)], source: .ask))
            #expect(check.failure == .decided(index: 0, label: "Class", relation: .equal, paired: true) && check.pairs[0].offered)
            #expect(check.pairs[0].same == nil && asked.isEmpty, "nothing is asked of a model")
        }
        for (words, offers) in [("A bread class", Self.classes), ("Bread basics", []), ("Bread basics", [.text("Sourdough day")])] {
            let (check, asked) = try await Self.booked(DecidedFact("Class", .equal, [.text(words)], source: .ask), offers: offers)
            #expect(check.holds && !check.pairs[0].offered && check.pairs[0].same == 0.9 && asked == ["Class"])
        }
        let noted = try await Self.booked(DecidedFact("Class", .equal, [.text("Bread basics")], source: .entry(UUID())))
        #expect(!noted.check.holds && noted.check.pairs[0].offered, "a note's words count as the ask's do")
    }

    @Test("Two offers with the same words, one of them held: it holds by code, and nothing is asked")
    func twoOffersOfOneName() async throws {
        let twice: [Fact.Value] = [.text("Bread basics"), .text("Bread Basics"), .text("Sourdough day")]
        let (check, asked) = try await Self.booked(DecidedFact("Class", .equal, [.text("Bread basics")], source: .ask), offers: twice, holding: .text("Bread Basics"))
        #expect(check.holds && check.pairs[0].outcome == .holds && !check.pairs[0].offered && asked.isEmpty)
    }

    @Test("An exclusion the site offers exactly is met by another answer: the judgment is asked, as before")
    func anExcludedOffer() async throws {
        let (check, asked) = try await Self.booked(DecidedFact("Class", .noneOf, [.text("Bread basics")], source: .ask))
        #expect(!check.pairs[0].offered && asked == ["Class"])
        #expect(!check.holds, "this judge says it's one of the ruled out")
    }

    @Test("One of several: it fails by code only when the site offers every one of them in those words")
    func oneOfSeveral() async throws {
        let three = Self.classes + [.text("Pastry evening")]
        let every = try await Self.booked(DecidedFact("Class", .oneOf, [.text("Bread basics"), .text("Pastry evening")], source: .ask), offers: three)
        #expect(!every.check.holds && every.check.pairs[0].offered && every.asked.isEmpty)
        let some = try await Self.booked(DecidedFact("Class", .oneOf, [.text("Bread basics"), .text("the all-day one")], source: .ask), offers: three)
        #expect(some.check.holds && !some.check.pairs[0].offered && some.asked == ["Class"], "the page may hold the one said differently")
    }

    @Test("The held answer is the person's own pick on the phone: the wish the site offers in its own words goes on the approval sheet, not a stop; the local layer's pick, or an ask-first note, and it stops")
    func pickedOnThePhone() async throws {
        let decided = [DecidedFact("Class", .equal, [.text("Bread basics")], source: .ask), DecidedFact("Places", .equal, [.count(2)], source: .ask)]
        let held = [Fact("Class", .text("Sourdough day"), origin: .chosen), Fact("Places", .count(2), origin: .chosen)]
        func check(_ picked: Set<Int>, _ notes: RuleCheck.Notes = .none) async throws -> RuleCheck {
            let pairer = Agreeing()
            let check = try await RuleCheck.check(decided, needed: [0, 1], held: held, offers: [Self.classes, []], picked: picked, notes: notes, pairer: pairer)
            #expect(check.pairs[0].offered && pairer.asked.isEmpty)
            return check
        }
        let theirs = try await check([0])
        #expect(theirs.holds && theirs.excused == [0] && theirs.notOnPage == [0], "listed on the sheet")
        #expect(RuleCheck.rescored(theirs, decided: decided, held: held) == theirs)
        for stopped in [try await check([]), try await check([1]), try await check([0], .unknown)] {
            #expect(stopped.failure == .decided(index: 0, label: "Class", relation: .equal, paired: true) && stopped.excused == nil)
        }
    }

    @Test("The act paired away from the item chosen decides nothing, whatever the site offers there")
    func theActAway() async throws {
        let (check, asked) = try await Self.booked(DecidedFact("Act", .equal, [.text("Bread basics")], source: .act))
        #expect(check.holds && check.pairs[0].actAway && !check.pairs[0].offered && asked == ["Act"], "recorded, not deciding")
        let item = try await Self.booked(DecidedFact("Act", .equal, [.text("Bread basics")], source: .act), offerings: [0])
        #expect(!item.check.holds && item.check.pairs[0].offered, "paired with the item chosen it decides, as before")
    }

    @Test("A recorded check read again: with what the site offers, a match by meaning gives way to the exact offer; without, a pair stays as recorded, and a page that now holds by code isn't kept back")
    func anExactOfferReadAgain() async throws {
        let decided = [DecidedFact("Class", .equal, [.text("Bread basics")], source: .ask)], held = [Fact("Class", .text("Sourdough day"), origin: .chosen)]
        let old = try await RuleCheck.check(decided, needed: [0], held: held, pairer: Agreeing())
        #expect(old.holds && old.pairs[0].same == 0.9)
        #expect(!String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("offered"), "a record without one reads as before")
        let now = RuleCheck.rescored(old, decided: decided, held: held, offers: [Self.classes])
        #expect(!now.holds && now.pairs[0].offered && now.pairs[0].same == nil)
        let read = try JSONDecoder().decode(RuleCheck.self, from: JSONEncoder().encode(now))
        #expect(read == now, "the record keeps why")
        #expect(RuleCheck.rescored(read, decided: decided, held: held) == now)
        #expect(!RuleCheck.rescored(read, decided: decided, held: held, offers: []).holds, "no judgment was recorded, so it still fails closed")
        let right = RuleCheck.rescored(read, decided: decided, held: [Fact("Class", .text("Bread basics"), origin: .chosen)])
        #expect(right.holds && !right.pairs[0].offered, "a page that holds the words has nothing offered beside it")
    }

    @Test("The judgment of meaning reads each held value with what the site says of it; the prompt carries it after the value")
    func about() async throws {
        final class Reading: Pairer, @unchecked Sendable {
            var about: [[String]] = []
            var name: String { "reading" }
            func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { try await ScriptedPairer().pair(decided, held: held) }
            func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 0.1 } }
            func same(_ pairs: [(decided: DecidedFact, held: Fact)], about: [[String]]) async throws -> [Double] {
                self.about = about
                return pairs.map { _ in 0.9 }
            }
        }
        let decided = [DecidedFact("Where", .equal, [.text("by the lake")], source: .ask)]
        let held = [Fact("Service", .text("Retreat night"), origin: .chosen), Fact("Where", .party("Stillwater Retreat"), origin: .site)]
        let says = [[], ["Yoga and rest by the lake.", "Where: By the lake"]]
        let reading = Reading()
        let check = try await RuleCheck.check(decided, needed: [0], held: held, about: says, pairer: reading)
        #expect(check.holds && reading.about == [["Yoga and rest by the lake.", "Where: By the lake"]], "only the paired held fact's")
        let prompt = Spec.samePrompt([(decided[0], held[1])], ids: ["p01"], about: [says[1]])
        #expect(prompt == "p01 decided Where: by the lake; the site holds Where: Stillwater Retreat (the site says of it: Yoga and rest by the lake.; Where: By the lake)")
        #expect(Spec.samePrompt([(decided[0], held[1])], ids: ["p01"]) == "p01 decided Where: by the lake; the site holds Where: Stillwater Retreat")
        #expect(Spec.same.contains(Spec.sameParty))
    }

    @Test("A recorded check read again by code: the same verdict, a judgment kept only where meaning decides")
    func rescored() async throws {
        struct Judging: Pairer {
            var name: String { "judging" }
            func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { try await ScriptedPairer().pair(decided, held: held) }
            func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 0.9 } }
        }
        let held = [Fact("Lot", .text("Walnut writing desk, lot 14"), origin: .chosen, group: 1), Self.right[1]]
        let check = try await RuleCheck.check(Self.decided, needed: Self.needed, held: held, pairer: Judging())
        #expect(RuleCheck.rescored(check, decided: Self.decided, held: held) == check)
        // A pair recorded as differing texts whose decided value is now an option: by code, no judgment.
        var options = Self.decided
        options[0] = DecidedFact("Lot", .equal, [.option("walnut writing desk")], source: .ask)
        let again = RuleCheck.rescored(check, decided: options, held: held)
        #expect(again.pairs[0].outcome == .fails && again.pairs[0].same == nil)
        #expect(again.failure == .decided(index: 0, label: "Lot", relation: .equal, paired: true))
    }

    /// What the person rules out (milestone 9; the planner, 2026-12-17): an exclusion has a form
    /// of its own, `noneOf`, checked by code on typed values, and never sits in a label.
    @Test("An unpaired none of stands at the signal, needed or not, and a needed one is listed for the person; an unpaired needed fact of any other relation still stops (the planner, 2026-12-18, after teazledown-podiatry-a1; listed since 2026-12-24)")
    func anUnpairedExclusionStands() async throws {
        // Teazledown's shape: a drawn entry's day ruled out, needed, on a page that holds no day.
        let day = DecidedFact("Day", .noneOf, [.option("Monday")], source: .entry(UUID()))
        let check = try await RuleCheck.check(Self.decided + [day], needed: [0, 1, 3], held: Self.right, pairer: ScriptedPairer())
        #expect(check.pairs[3].held == nil && check.pairs[3].excludes && check.pairs[3].needed)
        #expect(check.holds && check.notOnPage == [3], "\(String(describing: check.failure))")
        #expect(RuleCheck.rescored(check, decided: Self.decided + [day], held: Self.right) == check, "read again by code, the same")
        #expect(try await RuleCheck.check(Self.decided + [day], needed: [0, 1], held: Self.right, pairer: ScriptedPairer()).notOnPage == nil, "left out of the brief, the report's to name")
        // The control: the same fact as an is, unpaired and needed, doesn't stand. On this page,
        // every held fact paired or site-set, it goes forward marked "not on the site's page"; with
        // a held fact nothing decided pairs with, it still stops (2026-12-18).
        var named = day
        named.relation = .equal
        let other = try await RuleCheck.check(Self.decided + [named], needed: [0, 1, 3], held: Self.right, pairer: ScriptedPairer())
        #expect(!other.pairs[3].stands && other.holds && other.notOnPage == [3])
        let note = try await RuleCheck.check(Self.decided + [named], needed: [0, 1, 3], held: Self.right + [Fact("Note", .text("Collect after six"), origin: .entered)],
                                             pairer: ScriptedPairer())
        #expect(note.failure == .decided(index: 3, label: "Day", relation: .equal, paired: false))
        let exclusion = try await RuleCheck.check(Self.decided + [day], needed: [0, 1, 3], held: Self.right + [Fact("Note", .text("Collect after six"), origin: .entered)],
                                                  pairer: ScriptedPairer())
        #expect(exclusion.holds && exclusion.notOnPage == [3], "the exclusion stands, and is listed, on either page")
    }

    static let excluded = DecidedFact("Fragrance", .noneOf, [.option("rose")], source: .ask)
    static func page(_ fragrance: String) -> [Fact] {
        [Fact("Item", .text("Hand cream"), origin: .chosen, group: 1), Fact("Fragrance", .option(fragrance), origin: .chosen, group: 1),
         Fact("Quantity", .count(1), origin: .chosen, group: 1)]
    }

    @Test("A page holding Rose stops on none of rose, by code: it pairs with the held fragrance and fails")
    func roseStopsNoneOfRose() async throws {
        let check = try await RuleCheck.check([Self.excluded], needed: [0], held: Self.page("Rose"), pairer: ScriptedPairer())
        #expect(check.pairs[0].held == 1 && check.pairs[0].outcome == .fails && check.pairs[0].excludes)
        #expect(check.failure == .decided(index: 0, label: "Fragrance", relation: .noneOf, paired: true))
    }

    @Test("A page holding Lavender holds none of rose")
    func lavenderHoldsNoneOfRose() async throws {
        let check = try await RuleCheck.check([Self.excluded], needed: [0], held: Self.page("Lavender"), pairer: ScriptedPairer())
        #expect(check.pairs[0].outcome == .holds && check.holds)
    }

    @Test("The shape of a note's chosen and ruled-out fragrance, as typed from what the writer wrote: Lavender holds both, Rose stops")
    func chosenAndRuledOutFragrance() async throws {
        let written = [Grounding.Kept(fact: WrittenFact(label: "Item", relation: .equal, type: .text, value: "hand cream"), note: nil),
                       Grounding.Kept(fact: WrittenFact(label: "Fragrance", relation: .equal, type: .option, value: "lavender", source: "note 1"), note: 0),
                       Grounding.Kept(fact: WrittenFact(label: "Fragrance", relation: .noneOf, type: .option, value: "rose", source: "note 1"), note: 0)]
        let decided = Typed.decided(written, entries: [UUID()], zone: TimeZone(identifier: Self.zone)!, options: ["Lavender", "Rose", "Unscented"]).decided
        #expect(decided.map(\.relation) == [.equal, .equal, .noneOf])
        let lavender = try await RuleCheck.check(decided, needed: [0, 1, 2], held: Self.page("Lavender"), pairer: ScriptedPairer())
        #expect(lavender.holds && lavender.pairs.map(\.held) == [0, 1, 1])
        let rose = try await RuleCheck.check(decided, needed: [0, 1, 2], held: Self.page("Rose"), pairer: ScriptedPairer())
        #expect(!rose.holds)
    }

    /// Records what the judgment of meaning was asked, and answers with a fixed score.
    final class Asked: Pairer, @unchecked Sendable {
        let score: Double
        var asked: [DecidedFact] = []
        init(_ score: Double) { self.score = score }
        var name: String { "asked" }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { try await ScriptedPairer().pair(decided, held: held) }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] {
            asked += pairs.map(\.decided)
            return pairs.map { _ in score }
        }
    }

    @Test("An exclusion meaning decides: the judgment is asked whether the held value is one of the excluded, and the exclusion holds only below the line; read again, it keeps its reading")
    func anExclusionByMeaning() async throws {
        let excluded = DecidedFact("Fragrance", .noneOf, [.text("rose")], source: .ask)
        let held = [Fact("Fragrance", .text("Rose-scented"), origin: .chosen, group: 1)]
        for score in [0.9, 0.5, 0.2] {
            let asked = Asked(score)
            let check = try await RuleCheck.check([excluded], needed: [0], held: held, pairer: asked)
            #expect(check.pairs[0].outcome == .textDiffers && check.pairs[0].same == score && check.pairs[0].excludes)
            #expect(check.holds == (score < RuleCheck.pairLine), "it holds only when judged not one of them; at the line it fails closed")
            #expect(asked.asked.map(\.relation) == [.oneOf] && asked.asked.map(\.values) == [excluded.values], "asked in the positive form")
            let again = RuleCheck.rescored(check, decided: [excluded], held: held)
            #expect(again.holds == check.holds && again.pairs[0].same == score)
            // The same record read as an inclusion: the judgment was asked the other way, so it doesn't stand.
            let flipped = RuleCheck.rescored(check, decided: [DecidedFact("Fragrance", .equal, [.text("rose")], source: .ask)], held: held)
            #expect(flipped.pairs[0].same == nil && !flipped.holds)
        }
        let encoded = try JSONEncoder().encode(try await RuleCheck.check([excluded], needed: [0], held: held, pairer: Asked(0.2)))
        #expect(try JSONDecoder().decode(RuleCheck.self, from: encoded).pairs[0].excludes)
        #expect(!String(decoding: try JSONEncoder().encode(try await Self.check(Self.right)), as: UTF8.self).contains("excludes"), "no key without an exclusion")
    }

    @Test("A span of months, written as the form names it (a quantity), is typed and checked by code against a span the site holds in months: the same holds, another fails")
    func aSpanOfMonths() async throws {
        let written = [Grounding.Kept(fact: WrittenFact(label: "Freeze length", relation: .equal, type: .quantity, value: "2 months"), note: nil)]
        let decided = Typed.decided(written, entries: [], zone: TimeZone(identifier: Self.zone)!).decided
        #expect(decided.map(\.values) == [[.held(.quantity(2, unit: "months"))]])
        for (held, holds) in [(2, true), (3, false)] {
            let page = [Fact("Freeze length", .quantity(Decimal(held), unit: "months"), origin: .entered, group: 1)]  // the stand-in pairs by label
            let check = try await RuleCheck.check(decided, needed: [0], held: page, pairer: ScriptedPairer())
            #expect(check.pairs[0].held == 0 && check.holds == holds)
        }
    }

    @Test("A relative week as the writer's form writes it, a window of two dates, grounds by its name against the run's day, types as within two dates, and holds a slot inside and fails one outside")
    func aRelativeWeek() throws {
        let zone = TimeZone(identifier: Self.zone)!
        let calendar = Grounding.calendar(in: zone)
        let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 10))!  // a Wednesday
        func slot(_ day: Int) -> Fact.Value { .time(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 10))!, zone: Self.zone) }
        for (ask, window, inside, outside) in [("Book my hearing aid in for a repair this week", "2026-12-07 to 2026-12-13", 11, 14),
                                               ("Book an eye test at my optician next week", "2026-12-14 to 2026-12-20", 16, 13)] {
            let written = [WrittenFact(label: "Week", relation: .within, type: .window, value: window)]
            let grounded = Grounding.ground(written, ask: ask, notes: [], today: today, calendar: calendar)
            #expect(grounded.kept.count == 1, "\(ask): found by its name from the run's day")
            let decided = Typed.decided(grounded.kept, entries: [], zone: zone).decided
            try #require(decided.count == 1)
            #expect(decided[0].relation == .within && decided[0].values.count == 2)
            #expect(Rule.check(decided[0], against: slot(inside)) == .holds, "\(ask): a slot inside")
            #expect(Rule.check(decided[0], against: slot(outside)) == .fails, "\(ask): a slot outside")
        }
    }

    @Test("A day of the week the ask names, written as text, types as a date: Friday next week the window's Friday, not Monday this week none of its Monday, Friday with no window the next one; each holds a slot on the day and fails one off it")
    func aWeekday() throws {
        let zone = TimeZone(identifier: Self.zone)!
        let calendar = Grounding.calendar(in: zone)
        func at(_ day: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 10))! }
        func slot(_ day: Int) -> Fact.Value { .time(at(day), zone: Self.zone) }
        func decided(_ written: [WrittenFact], ask: String, today: Int) -> [DecidedFact] {
            let grounded = Grounding.ground(written, ask: ask, notes: [], today: at(today), calendar: calendar)
            return Typed.decided(grounded.kept, entries: [], zone: zone).decided.filter { $0.label != "Week" }
        }
        let week = { (window: String) in WrittenFact(label: "Week", relation: .within, type: .window, value: window) }
        // Wednesday the 9th; next week is the 14th to the 20th.
        let friday = decided([week("2026-12-14 to 2026-12-20"), WrittenFact(label: "Availability", relation: .equal, type: .text, value: "Friday")],
                             ask: "Book a check-up on Friday next week", today: 9)
        #expect(friday.map(\.relation) == [.equal] && friday.first?.values == [.held(.date(CalendarDay(year: 2026, month: 12, day: 18)!))])
        let fridayFact = try #require(friday.first)
        #expect(Rule.check(fridayFact, against: slot(18)) == .holds && Rule.check(fridayFact, against: slot(17)) == .fails)
        // Monday the 7th; this week from today is the 7th to the 13th.
        let notMonday = decided([week("2026-12-07 to 2026-12-13"), WrittenFact(label: "Day", relation: .noneOf, type: .text, value: "Monday")],
                                ask: "Book a haircut this week, but not Monday", today: 7)
        #expect(notMonday.map(\.relation) == [.noneOf] && notMonday.first?.values == [.held(.date(CalendarDay(year: 2026, month: 12, day: 7)!))])
        let notMondayFact = try #require(notMonday.first)
        #expect(Rule.check(notMondayFact, against: slot(8)) == .holds && Rule.check(notMondayFact, against: slot(7)) == .fails)
        // Ruled out with no window, as the day's name or as the one date the writer picked for it:
        // every Monday, the next one and the one after. Said as a date itself, that day alone.
        for written in [WrittenFact(label: "Day", relation: .noneOf, type: .text, value: "Monday"), WrittenFact(label: "Day", relation: .noneOf, type: .date, value: "2026-12-14")] {
            let never = try #require(decided([written], ask: "Book a window clean, any day but Monday", today: 9).first)
            #expect(Rule.check(never, against: slot(14)) == .fails && Rule.check(never, against: slot(21)) == .fails && Rule.check(never, against: slot(22)) == .holds)
        }
        let tues = try #require(decided([WrittenFact(label: "Day", relation: .noneOf, type: .date, value: "2026-12-15")], ask: "Any day but Tues", today: 9).first)
        #expect(Rule.check(tues, against: slot(22)) == .fails && Rule.check(tues, against: slot(23)) == .holds, "a name cut short is the same day of the week")
        let once = try #require(decided([WrittenFact(label: "Day", relation: .noneOf, type: .date, value: "2026-12-14")], ask: "Any day but Monday the 14th", today: 9).first)
        #expect(Rule.check(once, against: slot(14)) == .fails && Rule.check(once, against: slot(21)) == .holds)
        // The writer's one Monday, in a window with two: neither.
        let month = decided([week("2026-12-09 to 2026-12-22"), WrittenFact(label: "Day", relation: .noneOf, type: .date, value: "2026-12-14")], ask: "From today to the 22nd, but not a Monday", today: 9)
        #expect(month.first?.values.count == 2)
        // No window: the next Friday from Wednesday the 9th, the 11th.
        let next = decided([WrittenFact(label: "Day", relation: .equal, type: .text, value: "friday")], ask: "Collect the parcel on Friday", today: 9)
        #expect(next.first?.values == [.held(.date(CalendarDay(year: 2026, month: 12, day: 11)!))])
        let nextFact = try #require(next.first)
        #expect(Rule.check(nextFact, against: slot(11)) == .holds && Rule.check(nextFact, against: slot(18)) == .fails)
        // Three Fridays left this month: one of them. A recurrence, or a time of day with no clock, stays the person's words.
        let three = decided([week("2026-12-09 to 2026-12-31"), WrittenFact(label: "Day", relation: .equal, type: .text, value: "Friday")], ask: "Any Friday this month", today: 9)
        #expect(three.first?.relation == .oneOf && three.first?.values.count == 3)
        let words = decided([WrittenFact(label: "Open day", relation: .equal, type: .text, value: "Saturdays"),
                             WrittenFact(label: "Drop-off", relation: .equal, type: .text, value: "first thing")], ask: "A vet open Saturdays, drop-off first thing", today: 9)
        #expect(words.map(\.values) == [[.held(.text("Saturdays"))], [.held(.text("first thing"))]])
    }
}
