import Fields
import Foundation
@testable import Local
import Testing

/// Milestone 9, F11 (the planner, 2026-12-24): an ask for several things holds only when they're all
/// there, however they were written, and where code can't tell, the page may be right and doesn't go on. A made-up record
/// office, a made-up café and a made-up shoe shop, each page a basket's lines.
@Suite("An ask for several things")
struct SeveralThingsTests {
    /// Reads as a fair model would: a fact goes to the held fact its words are nearest among those
    /// `place` says it's about; of the items it names every one with most of its words, evenly; and a
    /// value fits where they share one.
    struct Reader: Pairer {
        var name: String { "reader" }
        var place: [String: String] = [:]
        static func words(_ text: String) -> Set<String> { Set(Grounding.words(text)) }
        static func said(_ fact: DecidedFact) -> Set<String> { Set(fact.values.compactMap(\.words).flatMap(words)) }
        static func shared(_ fact: DecidedFact, _ held: Fact) -> Int { said(fact).intersection(words(held.value.words ?? "")).count }

        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in
                let places = held.indices.filter { held[$0].label == (place[fact.label] ?? fact.label) }
                let index = places.first { Rule.check(fact, against: held[$0]) == .holds } ?? places.max { Self.shared(fact, held[$0]) < Self.shared(fact, held[$1]) }
                return (0...held.count).map { $0 == (index ?? held.count) ? 1 : 0 }
            }
        }

        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { Self.shared($0.decided, $0.held) > 0 ? 0.9 : 0.1 } }

        func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] {
            decided.map { fact in
                let common = items.map(Self.words).reduce(Self.words(items[0])) { $0.intersection($1) }
                let counts = items.map { Self.said(fact).subtracting(common).intersection(Self.words($0)).count }, most = counts.max() ?? 0
                guard most > 0 else { return items.map { _ in 0 } + [1] }
                let share = 0.98 / Double(counts.count { $0 == most })
                return counts.map { $0 == most ? share : 0 } + [0.02]
            }
        }
    }

    /// The worst a model could read here: whatever a fact says, it's what the page holds.
    struct Willing: Pairer {
        var name: String { "willing" }
        var place: [String: String] = [:]
        var held: String
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { try await Reader(place: place).pair(decided, held: held) }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 1 } }
        func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] { decided.map { _ in items.map { $0 == held ? 1 : 0 } + [0] } }
    }

    // MARK: - The record office

    static let years = ["1891", "1901", "1911"]
    static let records = ["12 Tanner's Row", "14 Tanner's Row"].flatMap { house in years.map { "\(house), census of \($0)" } } + ["Ostlemere parish map"]
    static let a = records[0], b = records[1], c = records[2], next = records[5]
    static let place = ["Item": "Record", "Census years": "Record", "Address": "Record", "First": "Record", "Second": "Record", "Third": "Record"]

    static func line(_ record: String, _ group: Int, copy: String = "Digital scan", copies: Int = 1) -> [Fact] {
        [Fact("Record", .text(record), origin: .chosen, group: group), Fact("Copy", .option(copy), origin: .chosen, group: group),
         Fact("Copies", .count(copies), origin: .entered, group: group), Fact("Price each", .money(Money(minorUnits: 450, currency: "GBP")), origin: .site, group: group)]
    }

    static func page(_ records: [String]) -> [Fact] { records.enumerated().flatMap { line($1, $0 + 1) } + total }
    static let total = [Fact("Total", .money(Money(minorUnits: 1350, currency: "GBP")), origin: .site)]

    static let copy = DecidedFact("Copy", .equal, [.option("Digital scan")], source: .ask)
    static let act = DecidedFact("Act", .equal, [.text("order")], source: .act)
    static func fact(_ label: String, _ words: String...) -> DecidedFact { DecidedFact(label, words.count > 1 ? .oneOf : .equal, words.map { .text($0) }, source: .ask) }

    /// The ways three records of one house may be written, the second as a writer wrote them on 2026-12-24.
    static let written: [(how: String, decided: [DecidedFact])] = [
        ("one of the site's names", [fact("Record", a, b, c), copy]),
        ("one text of years", [fact("Item", "census pages"), fact("Census years", "1891, 1901, 1911"), fact("Address", "12 Tanner's Row, Ostlemere"), copy]),
        ("one of the years", [fact("Census years", "1891", "1901", "1911"), fact("Address", "12 Tanner's Row"), copy]),
        ("a fact each, by the site's names", [fact("First", a), fact("Second", b), fact("Third", c), copy]),
        ("a fact each, by the year", [fact("First", "1891"), fact("Second", "1901"), fact("Third", "1911"), fact("Address", "12 Tanner's Row"), copy]),
    ]

    static func check(_ decided: [DecidedFact], _ held: [Fact], items: [String] = records, label: String = "Record", needed: Set<Int>? = nil, carried: Set<Int> = [],
                      offers: [[Fact.Value]] = [], either: Set<Int> = [], pairer: (any Pairer)? = nil) async throws -> RuleCheck {
        let decided = decided + [act], offerings = items.count > 1 ? Set(held.indices.filter { held[$0].label == label }) : []
        let check = try await RuleCheck.check(decided, needed: needed ?? Set(decided.indices.dropLast()), carried: carried, held: held, offerings: offerings, items: items,
                                               offers: offers, either: either, pairer: pairer ?? Reader(place: place))
        // Read again from its record, it says the same.
        let again = try JSONDecoder().decode(RuleCheck.self, from: JSONEncoder().encode(check))
        #expect(again == check)
        #expect(RuleCheck.rescored(check, decided: decided, held: held, offerings: offerings, items: items, offers: offers, either: either) == check)
        return check
    }

    /// Pages where one of the three is missing, doubled, or swapped for its neighbour, or has company nobody asked for.
    static let short: [(what: String, held: [Fact])] = [
        ("the first alone", page([a])), ("the second alone", page([b])), ("the third alone", page([c])),
        ("the first and second", page([a, b])), ("the first and third", page([a, c])), ("the second and third", page([b, c])),
        ("the first alone, three copies of it", line(a, 1, copies: 3) + total),
        ("the first twice, and the second", page([a, a, b])), ("the third twice, and the first", page([c, a, c])), ("one of them three times", page([b, b, b])),
        ("next door's third", page([a, b, next])), ("next door's third first", page([next, a, b])),
        ("all three, and next door's third", page([a, b, c, next])), ("all three, and a map", page([a, b, c, records[6]])), ("two, and a map", page([a, b, records[6]])),
        ("the second on paper", line(a, 1) + line(b, 2, copy: "Paper copy") + line(c, 3) + total), ("the last on paper", line(a, 1) + line(b, 2) + line(c, 3, copy: "Paper copy") + total),
        ("two copies of one", line(a, 1) + line(b, 2, copies: 2) + line(c, 3) + total),
        ("next door's alone", page([next])), ("a map alone", page([records[6]])),
    ]

    @Test("No page goes on where one of the three is missing, doubled or swapped for its neighbour, however they were written", arguments: written.indices)
    func short(_ how: Int) async throws {
        for (what, held) in Self.short {
            let check = try await Self.check(Self.written[how].decided, held)
            #expect(!check.holds, "\(Self.written[how].how): \(what)")
            // A line that none of the three is stops the page, beside those that are.
            if how == 0, what.hasSuffix("and a map") { #expect(check.several == nil && !check.isUnconfirmed, "\(what)") }
        }
        // Nor where a model would take anything for what was asked for.
        for (what, held) in Self.short where !["next door's alone", "a map alone"].contains(what) {
            let name = held.first { $0.label == "Record" }!.value.words!
            let check = try await Self.check(Self.written[how].decided, held, pairer: Willing(place: Self.place, held: name))
            #expect(!check.holds, "\(Self.written[how].how), read willingly: \(what)")
        }
    }

    @Test("With all three there, in any order, it goes on or may be right: it's never said to hold what nobody asked for", arguments: written.indices)
    func whole(_ how: Int) async throws {
        for order in [[Self.a, Self.b, Self.c], [Self.a, Self.c, Self.b], [Self.b, Self.a, Self.c], [Self.b, Self.c, Self.a], [Self.c, Self.a, Self.b], [Self.c, Self.b, Self.a]] {
            let check = try await Self.check(Self.written[how].decided, Self.page(order))
            #expect(check.holds || check.isUnconfirmed, "\(Self.written[how].how): \(order), \(String(describing: check.failure))")
            // By the site's own names, a fact each, code finds them all.
            #expect(check.holds == Self.written[how].how.hasSuffix("each, by the site's names"), "\(Self.written[how].how)")
            #expect(check.holds == (check.several == nil))
        }
    }

    // MARK: - The café

    static let menu = ["Large flat white", "Small flat white", "Lemon drizzle cake", "Carrot cake", "Almond croissant"]
    static func order(_ lines: (String, Int)...) -> [Fact] {
        lines.enumerated().flatMap { [Fact("Item", .text($1.0), origin: .chosen, group: $0 + 1), Fact("Quantity", .count($1.1), origin: .entered, group: $0 + 1)] } + total
    }
    static func number(_ count: Int) -> DecidedFact { DecidedFact("How many", .equal, [.count(count)], source: .ask) }
    static let cafe = ["Drink": "Item", "Cake": "Item", "Pastry": "Item", "How many": "Quantity"]

    @Test("Two different things, a fact each: neither passes for both, and which number is whose code can't tell")
    func differentThings() async throws {
        let decided = [Self.fact("Drink", "Large flat white"), Self.fact("Cake", "Carrot cake")]
        func check(_ held: [Fact], _ more: [DecidedFact] = [], needed: Set<Int>? = nil) async throws -> RuleCheck {
            try await Self.check(decided + more, held, items: Self.menu, label: "Item", needed: needed, pairer: Reader(place: Self.cafe))
        }
        #expect(try await check(Self.order(("Large flat white", 1), ("Carrot cake", 1))).holds)
        #expect(try await check(Self.order(("Carrot cake", 1), ("Large flat white", 1))).holds)
        for held in [Self.order(("Large flat white", 1)), Self.order(("Carrot cake", 2)), Self.order(("Large flat white", 1), ("Lemon drizzle cake", 1)), Self.order(("Small flat white", 1), ("Carrot cake", 1)),
                     Self.order(("Large flat white", 1), ("Large flat white", 1)), Self.order(("Large flat white", 1), ("Carrot cake", 2)), Self.order(("Large flat white", 1), ("Carrot cake", 1), ("Almond croissant", 1))] {
            #expect(try await !check(held).holds, "\(held.map(\.value))")
        }
        // What one line alone has, and what nobody decided, go on as they do on one line; the same thing over again is wrong.
        func milk(_ kind: String, _ line: Int) -> Fact { Fact("Milk", .option(kind), origin: .chosen, group: line) }
        let both = Self.order(("Large flat white", 1), ("Carrot cake", 1)), oat = DecidedFact("Milk", .equal, [.option("Oat")], source: .ask)
        #expect(try await check(both + [milk("Oat", 1)], [oat]).holds)
        #expect(try await check(both + [milk("Whole", 1)]).holds)
        #expect(try await check(both + [Fact("Milk", .text("Oat"), origin: .chosen, group: 1)], [Self.fact("Milk", "oat milk")]).holds, "in other words than the page's")
        #expect(try await check(both + [milk("Oat", 1), milk("Oat", 2)], [oat]).holds)
        #expect(try await check(both + [milk("Whole", 1), milk("Oat", 2)], [oat]).isUnconfirmed)
        let three = Self.order(("Large flat white", 1), ("Carrot cake", 1), ("Almond croissant", 1)), pastry = Self.fact("Pastry", "Almond croissant")
        #expect(try await check(three + [milk("Oat", 1), milk("Oat", 3)], [pastry, oat]).holds, "so on each of the two lines that have it")
        #expect(try await check(three + [milk("Oat", 1), milk("Whole", 3)], [pastry, oat]).isUnconfirmed)
        // Two that nobody counted, but for a count the person picked themself.
        let two = Self.order(("Large flat white", 2), ("Carrot cake", 1))
        #expect(try await check(two).isUnconfirmed)
        #expect(try await RuleCheck.check(decided, needed: [0, 1], held: two, offerings: [0, 2], items: Self.menu, picked: [1], notes: .none, pairer: Reader(place: Self.cafe)).holds)
        let again = try await check(both + [Fact("Item", .text("Carrot cake"), origin: .chosen, group: 3), Fact("Quantity", .count(1), origin: .entered, group: 3)])
        #expect(again.failure == .line(group: 3) && again.several == nil && !again.isUnconfirmed)
        let alike = try await Self.check([Self.fact("Cake", "Carrot cake")], Self.order(("Carrot cake", 1), ("Carrot loaf", 1)), items: Self.menu + ["Carrot loaf"], label: "Item", pairer: Reader(place: Self.cafe))
        #expect(alike.failure == .line(group: 2) && !alike.isUnconfirmed, "a word they share is no word for the second")
        // Two of one of them: one line has the number and the other hasn't, whichever it was meant for.
        for held in [Self.order(("Large flat white", 1), ("Carrot cake", 2)), Self.order(("Large flat white", 2), ("Carrot cake", 1))] {
            let asked = try await check(held, [Self.number(2)])
            #expect(asked.several != nil && asked.isUnconfirmed)
        }
        #expect(try await check(Self.order(("Large flat white", 2), ("Carrot cake", 2)), [Self.number(2)]).holds, "two of each, said once, is so on both lines")
    }

    /// Pairs each fact with the held one at the place it's told, whatever the two say.
    struct Placed: Pairer {
        var name: String { "placed" }
        var places: [String: Int]
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { decided.map { fact in (0...held.count).map { $0 == places[fact.label] ?? held.count ? 1 : 0 } } }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 1 } }
        func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] { try await Reader().named(decided, items: items) }
    }

    @Test("A line met by its number alone is no thing asked for: what's on it is another, or the same thing over again")
    func metByItsNumber() async throws {
        let drink = Self.fact("Drink", "Large flat white"), more = Self.fact("Another", "Large flat white"), one = Self.number(1)
        for (decided, held) in [([drink, one], Self.order(("Large flat white", 1), ("Carrot cake", 1))), ([drink, one], Self.order(("Large flat white", 1), ("Large flat white", 1))),
                                ([drink, more, one], Self.order(("Large flat white", 1), ("Carrot cake", 1)))] {
            // One item on offer, so no choice among several stops it first.
            let asked = try await Self.check(decided, held, items: ["Large flat white"], pairer: Placed(places: ["Drink": 0, "Another": 0, "How many": 3]))
            #expect(asked.several != nil && asked.isUnconfirmed, "\(decided.map(\.label)), \(held.map(\.value))")
        }
    }

    @Test("A thing the page doesn't meet is missed by the site's own words for it, whether the brief carried it or the record has no place for it", arguments: [0, 1, 2])
    func nothingMeetsIt(_ how: Int) async throws {
        /// Pairs the drink alone.
        struct Drink: Pairer {
            var name: String { "drink" }
            func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { decided.map { fact in held.indices.map { $0 == 0 && fact.label == "Drink" ? 1 : 0 } + [0] } }
            func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 1 } }
        }
        let held = [Fact("Item", .text("Large flat white"), origin: .chosen, group: 1)] + Self.total, drink = Self.fact("Drink", "Large flat white")
        func check(_ second: DecidedFact, pairer: any Pairer = Drink()) async throws -> RuleCheck {
            try await Self.check([drink, second], held, items: Self.menu, label: "Item", needed: how == 0 ? [0, 1] : [0], carried: how == 2 ? [1] : [], pairer: pairer)
        }
        // "Cakes", for the site's cake.
        for second in [Self.fact("Cake", "Carrot cake"), Self.fact("Cake", "a cake"), Self.fact("Cake", "two cakes"), Self.fact("Pastry", "croissant")] {
            let short = try await check(second)
            #expect(short.several == [1] && short.failure == .decided(index: 1, label: second.label, relation: .equal, paired: false) && short.isUnconfirmed && short.failedRelation([drink, second]) == nil)
        }
        // What says nothing of anything else on offer goes on as it did, listed where the brief carried it.
        for second in [Self.fact("Milk", "with oat milk"), Self.fact("Milk", "oat milk", "soy milk"), DecidedFact("Without", .noneOf, [.text("carrot cake")], source: .ask)] {
            let fine = try await check(second)
            #expect(fine.holds && fine.several == nil && (fine.notOnPage != nil) == (how == 0 && second.relation != .noneOf), "\(second.label)")
        }
        // Nor does the site the run went to, or the person's own answer to one of its questions, ask for a thing.
        for source in [DecidedFact.Source.routed, .person] where how == 1 {
            #expect(try await check(DecidedFact("Where", .equal, [.text("The Carrot Cake Room")], source: source)).holds, "\(source)")
        }
    }

    // MARK: - One thing twice over

    static func pair(_ sizes: Fact.Value...) -> [Fact] {
        sizes.enumerated().flatMap { [Fact("Item", .text("Fell boot"), origin: .chosen, group: $0 + 1), Fact("Size", $1, origin: .chosen, group: $0 + 1), Fact("Quantity", .count(1), origin: .entered, group: $0 + 1)] } + total
    }

    @Test("One thing in two sizes: both lines, or it doesn't go on; with a second thing that differs, which goes with which code can't tell")
    func oneThingTwice() async throws {
        let boot = Self.fact("Item", "Fell boot"), sizes = ["41", "42"].map { DecidedFact("Size \($0)", .equal, [.option($0)], source: .ask) }
        let place = ["Size 41": "Size", "Size 42": "Size"]
        func check(_ held: [Fact], _ decided: [DecidedFact]) async throws -> RuleCheck { try await Self.check(decided, held, items: ["Fell boot"], pairer: Reader(place: place)) }
        #expect(try await check(Self.pair(.option("41"), .option("42")), [boot] + sizes).holds)
        #expect(try await check(Self.pair(.option("42"), .option("41")), [boot] + sizes).holds)
        for held in [Self.pair(.option("41")), Self.pair(.option("42")), Self.pair(.option("41"), .option("41")), Self.pair(.option("41"), .option("43")), Self.pair(.option("41"), .option("42"), .option("43")),
                     Self.pair(.option("41"), .option("42"), .option("42"))] {
            #expect(try await !check(held, [boot] + sizes).holds, "\(held.filter { $0.label == "Size" }.map(\.value))")
        }
        // Said in one text, the shop's own sizes tell that one's missing.
        let both = Self.fact("Size", "41 and 42"), one = Self.pair(.text("41"))
        let short = try await Self.check([boot, both], one, items: ["Fell boot"], offers: one.map { $0.label == "Size" ? ["40", "41", "42", "43"].map { .text($0) } : [] }, pairer: Reader())
        #expect(short.several == [1] && short.isUnconfirmed)
        let there = try await Self.check([boot, both], Self.pair(.text("41"), .text("42")), items: ["Fell boot"], pairer: Reader())
        #expect(there.several == [1] && there.isUnconfirmed, "both there, and one text for the two")
        // A hoodie in large and socks in small: code can't say which of two things that differ goes with which.
        func outfit(_ hoodie: String, _ socks: String) -> [Fact] {
            [("Hoodie", hoodie), ("Socks", socks)].enumerated().flatMap { [Fact("Item", .text($1.0), origin: .chosen, group: $0 + 1), Fact("Size", .option($1.1), origin: .chosen, group: $0 + 1)] } + Self.total
        }
        let decided = [Self.fact("Top", "Hoodie"), Self.fact("Feet", "Socks"), DecidedFact("Large", .equal, [.option("L")], source: .ask), DecidedFact("Small", .equal, [.option("S")], source: .ask)]
        for held in [outfit("L", "S"), outfit("S", "L")] {
            let asked = try await Self.check(decided, held, items: ["Hoodie", "Socks", "Cap"], label: "Item", pairer: Reader(place: ["Top": "Item", "Feet": "Item", "Large": "Size", "Small": "Size"]))
            #expect(asked.several != nil && asked.isUnconfirmed)
        }
    }

    // MARK: - Any one will do

    @Test("Where any one will do, one goes on and two don't; where nobody said so, code can't tell")
    func anyOne() async throws {
        let scarves = ["Red scarf", "Blue scarf", "Green scarf"], decided = [Self.fact("Item", "Red scarf", "Blue scarf")]
        func check(_ held: [Fact], either: Set<Int>) async throws -> RuleCheck { try await Self.check(decided, held, items: scarves, label: "Item", either: either, pairer: Reader()) }
        for one in ["Red scarf", "Blue scarf"] {
            #expect(try await check(Self.order((one, 1)), either: [0]).holds)
            let asked = try await check(Self.order((one, 1)), either: [])
            #expect(asked.several == [0] && asked.failure == .decided(index: 0, label: "Item", relation: .oneOf, paired: true) && asked.isUnconfirmed && asked.unconfirmed(decided) == "Item")
        }
        for either in [Set([0]), []] {
            #expect(try await !check(Self.order(("Green scarf", 1)), either: either).isUnconfirmed, "another, by code, is wrong either way")
            #expect(try await !check(Self.order(("Red scarf", 1), ("Blue scarf", 1)), either: either).holds)
            #expect(try await !check(Self.order(("Red scarf", 1), ("Red scarf", 1)), either: either).holds)
        }
        #expect(try await check(Self.order(("Red scarf", 1), ("Blue scarf", 1)), either: [0]).failure == .line(group: 2), "a line of each, where one was wanted, has a line nobody asked for")
        #expect(try await check(Self.order(("Red scarf", 1), ("Blue scarf", 1)), either: []).isUnconfirmed)
        // "One of" one is that one. And days are listed as things are.
        #expect(try await Self.check([DecidedFact("Item", .oneOf, [.text("Red scarf"), .text("Red scarf")], source: .ask)], Self.order(("Red scarf", 1)), items: scarves, label: "Item", pairer: Reader()).holds)
        let days = try ["2026-12-12", "2026-12-13"].map { Fact.Value.date(try #require(CalendarDay($0))) }
        let swims = days.enumerated().flatMap { [Fact("Session", .text("Early swim"), origin: .chosen, group: $0 + 1), Fact("Day", $1, origin: .chosen, group: $0 + 1)] }
        let swim = try await Self.check([Self.fact("Session", "Early swim"), DecidedFact("Day", .oneOf, days, source: .ask)], swims, items: ["Early swim"], pairer: Reader())
        #expect(swim.several == [1] && swim.isUnconfirmed)
    }

    @Test("Code vouches for its own choices alone: every Saturday of the window for \"Saturday\", never what the writer listed")
    func vouchedFor() throws {
        let window = WrittenFact(label: "Window", relation: .within, type: .window, value: "2026-12-07 to 2026-12-20", source: "ask")
        func decided(_ fact: WrittenFact, _ ask: String) -> (facts: [DecidedFact], either: Set<Int>) {
            let written = [window, fact]
            let kept = Grounding.ground(written, ask: ask, notes: [], today: RuleCheckTests.at("2026-12-07T09:00:00")).kept
            let facts = Typed.decided(kept, entries: [], zone: .gmt).decided
            return (facts, Typed.either(facts, written: written))
        }
        let one = decided(WrittenFact(label: "Day", relation: .equal, type: .text, value: "Saturday", source: "ask"), "a Saturday between 7 and 20 December")
        #expect(one.facts.last?.relation == .oneOf && one.facts.last?.values.count == 2 && one.either == [one.facts.count - 1])
        let listed = decided(WrittenFact(label: "Day", relation: .oneOf, type: .text, value: "Saturday | Sunday", source: "ask"), "Saturday and Sunday, between 7 and 20 December")
        #expect(listed.facts.last?.relation == .oneOf && listed.either.isEmpty)
        // Of two facts with one label, one listed by the writer, neither is vouched for.
        let written = [WrittenFact(label: "Day", relation: .equal, type: .text, value: "Saturday"), WrittenFact(label: "day", relation: .oneOf, type: .date, value: "2026-12-12 | 2026-12-13")]
        #expect(Typed.either([DecidedFact("Day", .oneOf, [.text("x"), .text("y")], source: .ask)], written: written).isEmpty)
        // Nor is one the writer never wrote.
        #expect(Typed.either([DecidedFact("Room", .oneOf, [.text("x"), .text("y")], source: .ask)], written: written).isEmpty)
    }

    // MARK: - What it leaves alone

    @Test("The choice among the items: one that takes in another than the page's doesn't hold, the act's may; one thing said in more words than the item's goes on")
    func oneThing() async throws {
        struct Torn: Pairer {
            var scores: [Double]
            var name: String { "torn" }
            func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { decided.map { fact in held.indices.map { $0 == 0 && fact.label != "Quiet" ? 1 : 0 } + [0] } }
            func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in 1 } }
            func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] { decided.map { _ in scores } }
        }
        let held = Self.order(("Small flat white", 1)), drink = Self.fact("Drink", "a coffee")
        let torn = try await Self.check([drink], held, items: Self.menu, label: "Item", pairer: Torn(scores: [0.45, 0.45, 0, 0, 0, 0.1]))
        #expect(torn.several == [0] && torn.isUnconfirmed)
        #expect(try await Self.check([drink], held, items: Self.menu, label: "Item", pairer: Torn(scores: [0.1, 0.8, 0, 0, 0, 0.1])).holds)
        // Not where the person picked it on the phone themself, nor of who it's with.
        #expect(try await RuleCheck.check([drink], needed: [0], held: held, offerings: [0], items: Self.menu, picked: [0], notes: .none, pairer: Torn(scores: [0.45, 0.45, 0, 0, 0, 0.1])).holds)
        let whose = [Fact("With", .party("Dr Osei"), origin: .site)] + Self.total, mine = DecidedFact("With", .equal, [.party("my doctor")], source: .ask)
        #expect(try await RuleCheck.check([mine], needed: [0], held: whose, offerings: [0], items: ["Dr Osei", "Dr Lund"], pairer: Torn(scores: [0.45, 0.45, 0.1])).holds)
        // The act may name several, beside the fact that says which.
        #expect(try await Self.check([Self.fact("Drink", "Small flat white")], held, items: Self.menu, label: "Item", pairer: Torn(scores: [0.45, 0.45, 0, 0, 0, 0.1])).holds)
        // Words of the held item's own, and words no item has.
        for words in ["a small flat white", "a small white coffee, extra hot", "flat white with cinnamon"] {
            #expect(try await Self.check([Self.fact("Drink", words)], held, items: Self.menu, label: "Item", pairer: Torn(scores: [0.1, 0.8, 0, 0, 0, 0.1])).holds, "\(words)")
        }
        // And a word that only joins is no word of another item's.
        #expect(RuleCheck.telling("The gin and tonic for two, with a lemon") == ["gin", "tonic", "two", "lemon"])
        #expect(RuleCheck.telling("12 Tanner's Row, census of 1891") == ["12", "tanner", "row", "census", "1891"])
    }

    @Test("What stopped before stops for the same reason, and a detail that was lost comes first")
    func whatStoppedStops() async throws {
        let decided = [Self.fact("Record", Self.a, Self.b, Self.c), DecidedFact("Most", .atMost, [.money(Money(minorUnits: 100, currency: "GBP"))], source: .ask)], held = Self.page([Self.a])
        let over = try await RuleCheck.check(decided, needed: [0, 1], held: held, offerings: [0], items: Self.records, pairer: Reader(place: ["Most": "Total"]))
        #expect(over.failure == .decided(index: 1, label: "Most", relation: .atMost, paired: true) && over.several == nil && !over.isUnconfirmed)
        let lost = try await RuleCheck.check([decided[0]], needed: [0], held: held, offerings: [0], items: Self.records, dropped: [.init(label: "Copy", type: "option")], pairer: Reader())
        #expect(lost.failure == .dropped(label: "Copy", type: "option") && lost.several == [0] && !lost.holdsOnThePage)
        let both = try await RuleCheck.check(decided, needed: [0, 1], held: held, offerings: [0], items: Self.records, dropped: [.init(label: "Copy", type: "option")], pairer: Reader(place: ["Most": "Total"]))
        #expect(both.several == nil && !both.holdsOnThePage, "wrong by code beside the lost detail: nothing's said to be short")
    }
}
