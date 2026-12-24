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
