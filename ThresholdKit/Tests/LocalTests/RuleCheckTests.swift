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

    static func check(_ held: [Fact], decided: [DecidedFact] = decided, needed: Set<Int> = needed) async throws -> RuleCheck {
        try await RuleCheck.check(decided, needed: needed, held: held, pairer: ScriptedPairer())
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
}
