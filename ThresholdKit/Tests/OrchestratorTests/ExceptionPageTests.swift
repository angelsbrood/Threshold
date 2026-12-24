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
            decided.map { $0.source == .act && options.count == actions.count - 1 ? actions : items[$0.label] ?? options.map { _ in 0 } + [1] }
        }
    }

    static func ask(_ label: String, _ relation: DecidedFact.Relation = .equal, _ values: Fact.Value...) -> DecidedFact { DecidedFact(label, relation, values, source: .ask) }
    static func dollars(_ amount: Int) -> Fact.Value { .money(Money(minorUnits: amount * 100, currency: "USD")) }
    static func day(_ day: Int, hour: Int = 0) -> Date { Date(timeIntervalSince1970: 1_798_761_600 + Double((day - 1) * 24 + hour) * 3600) }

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
            let check = try await RuleCheck.check(decided, needed: [0], held: held, offerings: [0], items: ["Life drawing", "Pottery class", "Weaving"], pairer: Planted(pairs: ["Reference": 1]))
            #expect(check.holds == holds && check.underReference == (holds ? [0] : nil), "\(which), \(booking)")
            if !holds { #expect(check.failure == .offering(label: "Booking")) }
        }
    }
}
