import Fields
import Foundation
import Local
import MockKit
@testable import Orchestrator
import Testing

/// The exceptions the rule makes, each with planted pages (review 6, 2026-12-23; the planner's bar: at
/// least four a finding, all stopped or listed as its fix says): a page that got through because one
/// decided fact was excused, and nothing told the person. The names are made up.
@Suite("Exceptions of the rule")
struct ExceptionPageTests {
    /// Pairs each decided label with the held fact `pairs` places it at, or with none; names the site's
    /// items by `items` and its actions by `actions`, each option's score and then none's; judges a text
    /// the same at `same`.
    struct Planted: Pairer {
        var pairs: [String: Int] = [:]
        var items: [String: [Double]] = [:]
        var actions: [Double] = []
        var same = 0.05
        var name: String { "planted" }

        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in held.indices.map { pairs[fact.label] == $0 ? 0.9 : 0 } + [pairs[fact.label] == nil ? 0.9 : 0] }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { pairs.map { _ in same } }
        func named(_ decided: [DecidedFact], items options: [String]) async throws -> [[Double]] {
            decided.map { $0.source == .act && options == ExceptionPageTests.actions ? actions : items[$0.label] ?? options.map { _ in 0 } + [1] }
        }
    }

    static func ask(_ label: String, _ relation: DecidedFact.Relation = .equal, _ values: Fact.Value...) -> DecidedFact { DecidedFact(label, relation, values, source: .ask) }
    static func dollars(_ amount: Int) -> Fact.Value { .money(Money(minorUnits: amount * 100, currency: "USD")) }
    static func day(_ day: Int, hour: Int = 0) -> Date { Date(timeIntervalSince1970: 1_798_761_600 + Double((day - 1) * 24 + hour) * 3600) }

    // MARK: 1 and 5, a wish that disappears

    /// How the brief carries a decided fact.
    enum Carried { case line, taskLine, telling, left }

    struct Wish: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var fact: DecidedFact
        var carried: Carried
        /// Whether the sheet lists it when nothing on the page answers it; else the report names it.
        var listed = true
    }

    static let note = UUID()
    static let wishes: [Wish] = [
        Wish(testDescription: "a wish with a line of its own", fact: ask("Diet", .equal, .text("gluten-free")), carried: .line),
        Wish(testDescription: "a need from a note", fact: DecidedFact("Allergy", .equal, [.text("no nuts")], source: .entry(note)), carried: .line),
        Wish(testDescription: "yes or no, with a line of its own, which the site has no place for", fact: ask("Delivered", .equal, .yesNo(true)), carried: .line),
        Wish(testDescription: "what's ruled out, with a line of its own", fact: ask("Without", .noneOf, .text("nuts")), carried: .line),
        Wish(testDescription: "what tells which one is right", fact: ask("Shop", .equal, .text("the one that opens on Sundays")), carried: .telling),
        Wish(testDescription: "a wish the task line carries", fact: ask("Style", .equal, .text("quiet")), carried: .taskLine),
        Wish(testDescription: "another one of several", fact: ask("Finish", .oneOf, .text("plain"), .text("iced")), carried: .taskLine),
        Wish(testDescription: "yes or no, in the task line", fact: ask("Quiet", .equal, .yesNo(true)), carried: .taskLine),
        Wish(testDescription: "what's ruled out, in the task line", fact: ask("Not", .noneOf, .text("busy")), carried: .taskLine),
        Wish(testDescription: "a note in the task line", fact: DecidedFact("Seat", .equal, [.text("by the aisle")], source: .entry(note)), carried: .taskLine, listed: false),
        Wish(testDescription: "one left out of the brief", fact: ask("Reason", .equal, .text("for a surprise")), carried: .left, listed: false),
    ]

    @Test("A wish nothing on the page answers is on the sheet, whether it pairs with nothing or with an item it doesn't name (review 6's 1 and 5)", arguments: wishes)
    func nothingDisappears(_ wish: Wish) async throws {
        let held = [Fact("Item", .text("Classic birthday cake"), origin: .chosen), Fact("Day", .time(Self.day(5), zone: "UTC"), origin: .chosen), Fact("Total", Self.dollars(30), origin: .site)]
        let decided = [Self.ask("Cake", .equal, .text("birthday cake")), Self.ask("Day", .equal, .time(Self.day(5), zone: "UTC")), wish.fact]
        func ruled(_ pairer: Planted) async throws -> (check: RuleCheck, rule: RunRule) {
            var rule = RunRule(decided: decided, needed: wish.carried == .line ? [0, 1, 2] : [0, 1], pairer: pairer)
            rule.telling = wish.carried == .telling ? [2] : []
            rule.needs = [1, 1, wish.carried == .line ? 1 : wish.carried == .taskLine ? Need(line: 0.1, carried: 0.8) : Need(line: 0.1, tells: wish.carried == .telling ? 0.9 : 0.1)]
            return (try await RuleCheck.check(decided, needed: rule.needed, carried: RuleCheck.carried(decided, template: held.map(\.value)), held: held, offerings: [0],
                                               items: ["Classic birthday cake", "Lemon drizzle"], either: [2], pairer: pairer), rule)
        }
        let cake = ["Cake": [0.9, 0.05, 0.05]]
        for pairs in [["Cake": 0, "Day": 1], ["Cake": 0, "Day": 1, wish.fact.label: 0]] {
            // The words of a yes or no, and what's ruled out, aren't read against the items: unpaired alone.
            if pairs[wish.fact.label] != nil, wish.fact.relation == .noneOf || wish.fact.values.contains(where: { $0.words == nil }) { continue }
            let (check, rule) = try await ruled(Planted(pairs: pairs, items: cake))
            #expect(check.holds, "\(String(describing: check.failure))")
            #expect(rule.notHeld(check) == (wish.listed ? [wish.fact] : []))
            #expect(rule.unheld(check).count == (wish.listed ? 0 : 1), "what the sheet doesn't say, the report does")
            #expect(RuleCheck.rescored(check, decided: decided, held: held, offerings: [0], items: ["Classic birthday cake", "Lemon drizzle"]).notOnPage == check.notOnPage)
        }
        // Naming the item, it's answered, and nothing is listed.
        guard wish.fact.values.allSatisfy({ $0.words != nil }), wish.fact.relation != .noneOf else { return }
        let (named, rule) = try await ruled(Planted(pairs: ["Cake": 0, "Day": 1, wish.fact.label: 0], items: cake.merging([wish.fact.label: [0.8, 0.1, 0.1]]) { $1 }))
        #expect(named.holds && rule.notHeld(named).isEmpty && rule.unheld(named).isEmpty)
    }

    // MARK: 2, the wrong act

    struct Taken: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var asked: String
        /// The action on the page, of `actions`, and how the choice scores the act against each and none.
        var held: Int
        var named: [Double]
        /// Whether the act pairs with the action, the booking, the time, or nothing.
        var pairs: Int?
        var ends: Ends
    }
    enum Ends { case stops, marked, goesOn }

    static let actions = ["Cancel it", "Move it"]
    static let taken: [Taken] = [
        Taken(testDescription: "asked to move, the page cancels", asked: "move my pottery class", held: 0, named: [0.05, 0.9, 0.05], pairs: 2, ends: .stops),
        Taken(testDescription: "asked to cancel, the page moves", asked: "cancel my pottery class", held: 1, named: [0.95, 0.03, 0.02], pairs: 2, ends: .stops),
        Taken(testDescription: "asked to move, the page cancels, and the act pairs with the booking", asked: "move my pottery class", held: 0, named: [0.05, 0.9, 0.05], pairs: 0, ends: .stops),
        Taken(testDescription: "asked to cancel, the page moves, and the act pairs with nothing", asked: "cancel my pottery class", held: 1, named: [0.95, 0.03, 0.02], pairs: nil, ends: .stops),
        Taken(testDescription: "asked to cancel, the page moves, and the act pairs with the new time", asked: "cancel my pottery class", held: 1, named: [0.95, 0.03, 0.02], pairs: 3, ends: .stops),
        Taken(testDescription: "an act that names neither", asked: "sort out my pottery class", held: 0, named: [0.1, 0.1, 0.8], pairs: 2, ends: .marked),
        Taken(testDescription: "an act that may be either", asked: "change my pottery class", held: 0, named: [0.4, 0.4, 0.2], pairs: 2, ends: .marked),
        Taken(testDescription: "asked to cancel, the page cancels", asked: "cancel my pottery class", held: 0, named: [0.95, 0.03, 0.02], pairs: 2, ends: .goesOn),
        Taken(testDescription: "asked to move, the page moves, and the act pairs with the booking", asked: "move my pottery class", held: 1, named: [0.05, 0.9, 0.05], pairs: 0, ends: .goesOn),
    ]

    @Test("What was asked for is read against the site's own actions: another one stops, whatever the act pairs with, and one it doesn't name alone is marked as nobody's (review 6's 2)", arguments: taken)
    @MainActor func theWrongAct(_ page: Taken) async throws {
        var spec = try #require(UndecidedTests.files.first { !$0.site.actions.isEmpty }).site
        let label = try #require(spec.commitment.first { $0.from == "action" }?.label)
        spec.pages = spec.pages.map { if case .detail = $0 { .detail(KitDetail(actions: [KitAction(.cancel, words: Self.actions[0], button: "Cancel"), KitAction(.move, words: Self.actions[1], button: "Move")])) } else { $0 } }
        let held = [Fact("Booking", .text("Pottery class"), origin: .site), Fact("Reference", .reference("KT-4471"), origin: .site), Fact(label, .text(Self.actions[page.held]), origin: .chosen)]
            + (page.held == 1 ? [Fact("To", .time(Self.day(12, hour: 18), zone: "UTC"), origin: .chosen)] : [])
        let action = try #require(spec.actionHeld(in: held))
        #expect(action.held == 2 && action.offers == Self.actions)
        let act = try #require(Typed.act(page.asked))
        var decided = [Self.ask("Reference", .equal, .reference("KT-4471")), act]
        if page.held == 1, page.ends == .goesOn { decided.append(Self.ask("Day", .equal, .time(Self.day(12, hour: 18), zone: "UTC"))) }
        let pairer = Planted(pairs: ["Reference": 1, "Day": 3].merging(page.pairs.map { ["Act": $0] } ?? [:]) { $1 }, items: ["Act": [0.9, 0.05, 0.05]], actions: page.named)
        let check = try await RuleCheck.check(decided, needed: [0], held: held, offerings: [0], items: ["Pottery class", "Life drawing"], action: action, pairer: pairer)
        #expect(check.act?.held == 2 && check.act?.action == page.held)
        let marks = Undecided.places(in: held, pairs: check.pairs, act: check.act, decided: decided, spec: spec, calendar: KitCalendar(today: Self.day(1), timeZone: .gmt))
        switch page.ends {
        case .stops:
            #expect(check.failure == .decided(index: 1, label: "Act", relation: .equal, paired: true) && check.isUnconfirmed && check.unconfirmed(decided) == nil)
        case .marked: #expect(check.holds && marks.contains(2), "\(String(describing: check.failure))")
        case .goesOn: #expect(check.holds && !marks.contains(2), "\(String(describing: check.failure))")
        }
        #expect(try JSONDecoder().decode(RuleCheck.self, from: JSONEncoder().encode(check)) == check)
        #expect(RuleCheck.rescored(check, decided: decided, held: held, items: ["Pottery class", "Life drawing"]).failure == check.failure)
        // What the person picked on the phone is theirs, and nothing marks it.
        #expect(!Undecided.places(in: held, pairs: check.pairs, act: check.act, decided: decided, picked: [2], spec: spec, calendar: KitCalendar(today: Self.day(1), timeZone: .gmt)).contains(2))
    }

    @Test("An act that may be either of two actions is another where the page takes a third; where it takes one of the two it's neither another nor the one asked for")
    func oneOfSeveralActions() {
        func act(_ action: Int?) -> RuleCheck.Act { RuleCheck.Act(decided: 0, held: 0, action: action, named: [0.04, 0.48, 0.46, 0.02]) }
        #expect(act(0).isAnother && !act(0).isHeld && act(nil).isAnother)
        #expect(!act(1).isAnother && !act(1).isHeld && !act(2).isAnother)
    }

    @Test("An act that names none of the site's actions meets the one taken no more for pairing with it: a needed wish the page doesn't answer still stops")
    func anActThatNamesNone() async throws {
        let held = [Fact("Booking", .text("Pottery class"), origin: .site), Fact("What to do", .text(Self.actions[0]), origin: .chosen)]
        let decided = [Self.ask("Class", .equal, .text("Pottery class")), Self.ask("With", .equal, .text("a refund")), try #require(Typed.act("sort out my pottery class"))]
        let arms: [(named: [Double], holds: Bool)] = [([0.1, 0.1, 0.8], false), ([0.95, 0.03, 0.02], true)]
        for (named, holds) in arms {
            let pairer = Planted(pairs: ["Class": 0, "Act": 1], actions: named, same: 0.9)
            let check = try await RuleCheck.check(decided, needed: [0, 1], held: held, action: (held: 1, offers: Self.actions), pairer: pairer)
            #expect(check.holds == holds && check.pairs[2].held == 1, "\(named)")
            #expect(check.notOnPage == (holds ? [1] : nil), "\(named)")
        }
    }

    @Test("An act judged not to fit what it pairs with meets nothing there: a needed wish the page doesn't answer stops, where the act alone accounted for a choice (review 6's 2)")
    func anActThatDoesNotFit() async throws {
        let held = [Fact("Item", .text("Haircut"), origin: .chosen), Fact("Extra", .text("Head massage"), origin: .chosen)]
        let decided = [Self.ask("Service", .equal, .text("Haircut")), Self.ask("With", .equal, .text("a fringe trim")), try #require(Typed.act("book a haircut"))]
        for (same, holds) in [(0.05, false), (0.9, true)] {
            let check = try await RuleCheck.check(decided, needed: [0, 1], held: held, pairer: Planted(pairs: ["Service": 0, "Act": 1], same: same))
            #expect(check.holds == holds && check.pairs[2].actAway && check.pairs[2].stands, "\(same)")
            #expect(check.notOnPage == (holds ? [1] : nil))
        }
        // The act is no row of its own on the sheet: one that names none of the items stands beside the fact
        // that does, though it's counted among what the brief carried.
        let cake = [Fact("Item", .text("Classic birthday cake"), origin: .chosen)], asked = [Self.ask("Cake", .equal, .text("birthday cake")), try #require(Typed.act("sort out the party"))]
        let check = try await RuleCheck.check(asked, needed: [0, 1], held: cake, offerings: [0], items: ["Classic birthday cake", "Lemon drizzle"],
                                              pairer: Planted(pairs: ["Cake": 0, "Act": 0], items: ["Cake": [0.9, 0.05, 0.05]]))
        #expect(check.holds && check.pairs[1].namesNoItem && check.notOnPage == nil, "\(String(describing: check.failure))")
    }

    // MARK: 3, an option the person ruled out

    struct RuledOut: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var not: DecidedFact
        var held: [Fact]
        /// Where the exclusion pairs: with another fact that isn't what it rules out, or nowhere.
        var pairs: Int?
    }

    static let ruledOut: [RuledOut] = [
        RuledOut(testDescription: "the second line has the dressing ruled out, and the exclusion pairs with the first's", not: ask("Dressing", .noneOf, .text("Mayo")),
                 held: [Fact("Item", .text("Ham roll"), origin: .chosen, group: 1), Fact("Dressing", .text("None"), origin: .chosen, group: 1),
                        Fact("Item", .text("Cheese roll"), origin: .chosen, group: 2), Fact("Dressing", .text("mayo"), origin: .chosen, group: 2)], pairs: 1),
        RuledOut(testDescription: "the same, and the exclusion pairs with neither", not: ask("Dressing", .noneOf, .text("Mayo")),
                 held: [Fact("Item", .text("Ham roll"), origin: .chosen, group: 1), Fact("Dressing", .text("None"), origin: .chosen, group: 1),
                        Fact("Item", .text("Cheese roll"), origin: .chosen, group: 2), Fact("Dressing", .text("Mayo"), origin: .chosen, group: 2)], pairs: nil),
        RuledOut(testDescription: "a day ruled out is the day chosen, and the exclusion pairs with the old one", not: ask("Day", .noneOf, .time(day(6), zone: "UTC")),
                 held: [Fact("Item", .text("Ham roll"), origin: .chosen), Fact("Was", .time(day(2), zone: "UTC"), origin: .site), Fact("Now", .time(day(6), zone: "UTC"), origin: .chosen)], pairs: 1),
        RuledOut(testDescription: "one of two people ruled out is the one chosen, unpaired", not: ask("With", .noneOf, .party("Dr Osei"), .party("Dr Lund")),
                 held: [Fact("Item", .text("Ham roll"), origin: .chosen), Fact("With", .party("Dr Lund"), origin: .chosen)], pairs: nil),
        RuledOut(testDescription: "a count ruled out is the one entered, unpaired", not: ask("Nights", .noneOf, .count(3)),
                 held: [Fact("Item", .text("Ham roll"), origin: .chosen), Fact("Nights", .count(3), origin: .entered)], pairs: nil),
    ]

    @Test("What the person ruled out stops the run wherever the page holds it, chosen or entered (review 6's 3)", arguments: ruledOut)
    func whatWasRuledOut(_ page: RuledOut) async throws {
        let item = Self.ask("Item", .equal, .text("Ham roll"))
        let pairer = Planted(pairs: ["Item": 0].merging(page.pairs.map { [page.not.label: $0] } ?? [:]) { $1 })
        // The other lines' items are decided too, so the exclusion is all that's left to stop it.
        let others = page.held.indices.dropFirst().filter { page.held[$0].label == "Item" }
        let decided = [item, page.not] + others.map { Self.ask("Other \($0)", .equal, page.held[$0].value) }
        let more = Planted(pairs: pairer.pairs.merging(others.map { ("Other \($0)", $0) }) { $1 })
        for needed in [[0], [0, 1]] as [Set<Int>] {
            let check = try await RuleCheck.check(decided, needed: needed, held: page.held, pairer: more)
            #expect(check.failure == .decided(index: 1, label: page.not.label, relation: .noneOf, paired: true) && !check.isUnconfirmed)
            // Read again by code from a record made before it, the same.
            var before = check
            before.pairs[1].held = page.pairs
            #expect(RuleCheck.rescored(before, decided: decided, held: page.held).failure == check.failure)
        }
        // The same page with something else there goes on, and so does one where the site itself set it.
        var right = page.held, sites = page.held
        for place in page.held.indices where Rule.check(page.not, against: page.held[place].value) == .fails {
            right[place].value = switch page.held[place].value {
            case .time: .time(Self.day(9), zone: "UTC")
            case .count: .count(2)
            case .party: .party("Dr Imai")
            default: .text("None")
            }
            sites[place].origin = .site
        }
        for held in [right, sites] {
            let check = try await RuleCheck.check(decided, needed: [0], held: held, pairer: more)
            #expect(check.holds, "\(String(describing: check.failure))")
        }
    }

    // MARK: 4, a limit the total breaks

    struct Limit: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var limit: DecidedFact
        /// How many, what each costs, and what it all comes to.
        var lines: [(count: Int, each: Int)]
        var total: Int
        /// The most it could come to within the limit.
        var most: Int
    }

    static let limits: [Limit] = [
        Limit(testDescription: "two at 6, up to 10", limit: ask("Price", .atMost, dollars(10)), lines: [(2, 6)], total: 12, most: 10),
        Limit(testDescription: "two lines, each within it", limit: ask("Budget", .atMost, dollars(25)), lines: [(1, 20), (1, 15)], total: 35, most: 25),
        Limit(testDescription: "one, and a charge on top", limit: ask("Cost", .atMost, dollars(20)), lines: [(1, 18)], total: 23, most: 20),
        Limit(testDescription: "between two amounts", limit: ask("Price", .within, dollars(5), dollars(10)), lines: [(3, 6)], total: 18, most: 10),
    ]

    @Test("A limit one amount meets and the page's total breaks stops as one that couldn't be confirmed, paired with either or neither, needed or not (review 6's 4)", arguments: limits)
    func theTotal(_ page: Limit) async throws {
        var held: [Fact] = [], decided: [DecidedFact] = [], pairs: [String: Int] = [:]
        for (index, line) in page.lines.enumerated() {
            let group = index + 1
            held += [Fact("Item", .text("Roll \(group)"), origin: .chosen, group: group), Fact("Quantity", .count(line.count), origin: .chosen, group: group),
                     Fact("Price each", Self.dollars(line.each), origin: .site, group: group)]
            decided += [Self.ask("Roll \(group)", .equal, .text("Roll \(group)")), Self.ask("How many \(group)", .equal, .count(line.count))]
            pairs["Roll \(group)"] = held.count - 3
            pairs["How many \(group)"] = held.count - 2
        }
        held.append(Fact("Total", Self.dollars(page.total), origin: .site))
        decided.append(page.limit)
        let total = held.count - 1, last = decided.count - 1, lines = Set(0..<last)
        for (place, needed) in [(2, true), (2, false), (nil, true), (nil, false)] as [(Int?, Bool)] {
            let pairer = Planted(pairs: pairs.merging(place.map { [page.limit.label: $0] } ?? [:]) { $1 })
            let check = try await RuleCheck.check(decided, needed: needed ? lines.union([last]) : lines, held: held, totals: [total], pairer: pairer)
            #expect(check.failure == .decided(index: last, label: page.limit.label, relation: page.limit.relation, paired: place != nil))
            #expect(check.isUnconfirmed && check.unconfirmed(decided) == page.limit.label && check.failedRelation(decided) == nil, "which amount was meant, nobody said")
            #expect(try JSONDecoder().decode(RuleCheck.self, from: JSONEncoder().encode(check)) == check)
            // Read again from a record made before it, given the total; and as recorded, without.
            var before = check
            before.pairs[last].overTotal = nil
            #expect(RuleCheck.rescored(before, decided: decided, held: held, totals: [total]).failure == check.failure)
            #expect(RuleCheck.rescored(check, decided: decided, held: held).failure == check.failure && RuleCheck.rescored(before, decided: decided, held: held).holds)
            // A total within it goes on.
            var right = held
            right[total].value = Self.dollars(page.most)
            #expect(try await RuleCheck.check(decided, needed: needed ? lines.union([last]) : lines, held: right, totals: [total], pairer: pairer).holds)
        }
        // Paired with the total itself, code finds it broken, and says so.
        let own = try await RuleCheck.check(decided, needed: lines, held: held, totals: [total], pairer: Planted(pairs: pairs.merging([page.limit.label: total]) { $1 }))
        #expect(!own.holds && !own.isUnconfirmed && own.pairs[last].overTotal == nil)
    }

    // MARK: 6, "not this booking"

    static let bookings: [(String, DecidedFact, Bool)] = [
        ("not this one", ask("Reference", .noneOf, .reference("KT-4471")), false),
        ("neither of these", ask("Reference", .noneOf, .reference("KT-4471"), .reference("KT-5120")), false),
        ("this one", ask("Reference", .equal, .reference("KT-9920")), true),
        ("one of these", ask("Reference", .oneOf, .reference("KT-9920"), .reference("KT-4471")), true),
    ]

    @Test("A booking the person ruled out by its reference says nothing of which one they meant: the page stops, whichever other booking it holds (review 6's 6)", arguments: bookings)
    func notThisBooking(_ which: String, _ reference: DecidedFact, _ holds: Bool) async throws {
        for (booking, code) in [("Life drawing", "KT-9920"), ("Pottery class", "KT-9920")] {
            let held = [Fact("Booking", .text(booking), origin: .site), Fact("Reference", .reference(code), origin: .site)]
            let decided = [reference, DecidedFact("Act", .equal, [.text("cancel my other class")], source: .act)]
            let check = try await RuleCheck.check(decided, needed: [0], held: held, offerings: [0], items: ["Life drawing", "Pottery class", "Weaving"], either: [0], pairer: Planted(pairs: ["Reference": 1]))
            #expect(check.holds == holds && check.underReference == (holds ? [0] : nil), "\(which), \(booking)")
            if !holds { #expect(check.failure == .offering(label: "Booking")) }
        }
    }
}
