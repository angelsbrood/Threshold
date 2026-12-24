import Facts
import Fields
import Foundation
@testable import Local
import Testing

/// Milestone 9, after the fourth unseen set (F10, 2026-12-24): the note says "They married in
/// Ostlemere", the archive's last page has no place for that, and "Copies: 1", which nobody named,
/// kept it from going forward marked.
@Suite("One of the thing asked for leaves nothing open")
struct OneOfItTests {
    static let id = UUID(), note = DecidedFact.Source.entry(id)
    static let entry = DecidedFact("Entry", .equal, [.text("the marriage entry of 1911")], source: .ask)
    static let place = DecidedFact("Place", .equal, [.party("Ostlemere")], source: note)
    static func item(_ words: String = "the marriage entry of 1911") -> Fact { Fact("Entry", .text(words), origin: .chosen, group: 1) }
    static func copies(_ count: Int, group: Int? = 1) -> Fact { Fact("Copies", .count(count), origin: .chosen, group: group) }

    static func check(_ decided: [DecidedFact], _ held: [Fact], needed: Set<Int>? = nil, askFirst: Bool = false) async throws -> RuleCheck {
        try await RuleCheck.check(decided, needed: needed ?? Set(decided.indices), held: held, offerings: [0], notes: RuleCheck.Notes(given: [id], plain: askFirst ? [] : [id]), pairer: ScriptedPairer())
    }

    @Test("The right page goes on, and the sheet says the page doesn't have what the note says")
    func theRightPage() async throws {
        let check = try await Self.check([Self.entry, Self.place], [Self.item(), Self.copies(1)])
        #expect(check.holds && check.notOnPage == [1], "\(String(describing: check.failure))")
    }

    @Test("A page with anything else open stops", arguments: [
        // Another number than one, and one of nothing asked for: a group of its own, none, another line's.
        ([entry, place], [item(), copies(2)]), ([entry, place], [item(), copies(12)]), ([entry, place], [item(), copies(1, group: nil)]), ([entry, place], [item(), copies(1, group: 2)]),
        // Something else chosen that nobody named, beside it or in its place.
        ([entry, place], [item(), copies(1), Fact("Frame", .text("Oak"), origin: .chosen, group: 1)]), ([entry, place], [item(), copies(1), Fact("Sent by", .option("Courier"), origin: .entered)]),
        ([entry, place], [item(), Fact("Cost", .money(Money(minorUnits: 100, currency: "GBP")), origin: .chosen, group: 1)]), ([entry, place], [item(), Fact("Length", .quantity(1, unit: "year"), origin: .chosen, group: 1)]),
        // What the person said themself and the page doesn't have: two of it, a pair, another place.
        ([entry, DecidedFact("Copies wanted", .equal, [.count(2)], source: .ask)], [item(), Fact("How many", .count(1), origin: .chosen, group: 1)]),
        ([entry, DecidedFact("How many", .equal, [.text("a pair")], source: .ask)], [item(), copies(1)]), ([entry, DecidedFact("Place", .equal, [.party("Ostlemere")], source: .ask)], [item(), copies(1)]),
        // A note's number that isn't one, and its day against the page's.
        ([entry, DecidedFact("How many", .equal, [.count(2)], source: note)], [item(), copies(1)]),
        ([entry, place, DecidedFact("Day", .equal, [.date(CalendarDay(year: 2026, month: 12, day: 14)!)], source: note)], [item(), copies(1), Fact("Sent", .date(CalendarDay(year: 2026, month: 12, day: 15)!), origin: .site)]),
        // Another item.
        ([entry, place], [item("the baptism of 1886"), copies(1)]),
    ] as [([DecidedFact], [Fact])])
    func near(_ decided: [DecidedFact], _ held: [Fact]) async throws {
        #expect(try await !Self.check(decided, held).holds)
    }

    @Test("One of it is a count of one nothing decided answers, in the line of an item something decided names")
    func oneOfIt() {
        let held = [Self.item(), Self.copies(1), Self.copies(1, group: 2), Self.copies(2)]
        #expect(RuleCheck.isOneOfIt(1, held: held, met: [0]))
        for (place, met) in [(1, []), (1, [0, 1]), (1, [2]), (2, [0]), (3, [0]), (0, [0])] as [(Int, Set<Int>)] { #expect(!RuleCheck.isOneOfIt(place, held: held, met: met), "\(place), \(met)") }
    }

    @Test("A note to ask about first still stops it")
    func askFirst() async throws {
        #expect(try await !Self.check([Self.entry, Self.place], [Self.item(), Self.copies(1)], askFirst: true).holds)
    }
}
