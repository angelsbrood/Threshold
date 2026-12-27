import Facts
import Foundation
import Testing
@testable import Local

/// A page with several lines under the same labels, and what was decided held to the line it's about (milestone 9, `within-groups`).
@Suite struct LinesApartTests {
    /// Scores as given, and what it was asked.
    final class Scores: Pairer, @unchecked Sendable {
        let places: [Int], names: [[Double]], alike: Double?
        var asked: [(labels: [String], items: [String])] = []
        var name: String { "scores" }
        init(_ places: [Int], names: [[Double]] = [], alike: Double? = nil) { (self.places, self.names, self.alike) = (places, names, alike) }
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] { decided.indices.map { fact in (0...held.count).map { $0 == places[fact] ? 0.9 : 0.01 } } }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] {
            if let alike { return pairs.map { _ in alike } }
            return try await ScriptedPairer().same(pairs)
        }
        func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] {
            asked.append((decided.flatMap { $0.values.compactMap(\.words) }, items))
            return Array(names.prefix(decided.count))
        }
    }

    static let votes: [Fact.Value] = [.option("For"), .option("Against")]
    static func page(_ first: String, _ second: String, called names: [String] = ["Motion 1: panels on the roof", "Motion 2: a higher rent"]) -> [Fact] {
        [Fact("Question", .text(names[0]), origin: .site, group: 1), Fact("Your vote", .option(first), origin: .chosen, group: 1),
         Fact("Question", .text(names[1]), origin: .site, group: 2), Fact("Your vote", .option(second), origin: .chosen, group: 2)]
    }
    static let decided = [DecidedFact("Solar panels", .equal, [.text("For")], source: .ask), DecidedFact("Rent rise", .equal, [.text("Against")], source: .ask)]
    static let first = [0.97, 0.01, 0.02], second = [0.02, 0.96, 0.02], neither = [0.2, 0.1, 0.7]

    static func check(_ held: [Fact], _ decided: [DecidedFact] = decided, by pairer: Scores, inLines: Bool = true) async throws -> RuleCheck {
        try await RuleCheck.check(decided, needed: Set(decided.indices), held: held, offerings: [0, 2], offers: held.map { $0.label == "Your vote" ? votes : [] }, either: Set(decided.indices), inLines: inLines, pairer: pairer)
    }

    @Test("Two votes under one label: each is held to the line its own label names, whichever line the score took; the right page isn't shown wrong, the swapped one is, by code")
    func told() async throws {
        for places in [[1, 3], [3, 1], [3, 3]] {
            let pairer = Scores(places, names: [Self.first, Self.second]), right = try await Self.check(Self.page("For", "Against"), by: pairer)
            #expect(right.pairs.map(\.held) == [1, 3] && right.pairs.allSatisfy { $0.outcome == .holds && !$0.untold } && !right.hasUntold, "\(places)")
            #expect(right.pairs.map(\.was) == [places[0] == 1 ? nil : 3, places[1] == 3 ? nil : 1], "\(places)")
            #expect(pairer.asked.count == 1 && pairer.asked[0].labels == ["Solar panels", "Rent rise"] && pairer.asked[0].items == ["Motion 1: panels on the roof", "Motion 2: a higher rent"])
            #expect(right.holds || right.canNotTell(Self.decided, held: Self.page("For", "Against")), "\(places)")
            let swapped = Self.page("Against", "For"), wrong = try await Self.check(swapped, by: Scores(places, names: [Self.first, Self.second]))
            #expect(!wrong.holds && !wrong.canNotTell(Self.decided, held: swapped) && wrong.pairs.map(\.held) == [1, 3] && !wrong.isUnconfirmed, "\(places)")
        }
        // Paired with the motions' own names, which are no answer to it: each goes to the vote in that line where it's met, and stays shown wrong where it isn't.
        let options = Self.decided.map { DecidedFact($0.label, .equal, [.option($0.values[0].words!)], source: .ask) }
        for (name, decided) in [("as words", Self.decided), ("as options", options)] {
            let page = Self.page("For", "Against"), named = try await Self.check(page, decided, by: Scores([0, 2], names: [Self.first, Self.second]))
            #expect(named.pairs.map(\.held) == [1, 3] && named.pairs.map(\.was) == [0, 2] && named.pairs.allSatisfy { $0.outcome == .holds } && named.canNotTell(decided, held: page), "\(name)")
            let swapped = Self.page("Against", "For"), stays = try await Self.check(swapped, options, by: Scores([0, 2], names: [Self.first, Self.second]))
            #expect(stays.pairs.map(\.held) == [0, 2] && stays.pairs.allSatisfy { $0.was == nil && !$0.untold } && !stays.holds && !stays.canNotTell(options, held: swapped), "\(name)")
        }
        let unclear = try await Self.check(Self.page("For", "Against"), options, by: Scores([0, 2], names: [Self.neither, Self.neither]))
        #expect(unclear.pairs.allSatisfy(\.untold) && unclear.canNotTell(options, held: Self.page("For", "Against")))
        // Two things of its type in that line: nobody can say which it's of.
        let both = Self.page("For", "Against") + [Fact("Second choice", .option("Against"), origin: .chosen, group: 1)]
        let two = try await RuleCheck.check([options[0]], needed: [0], held: both, offerings: [0, 2], offers: both.map { $0.value.type == .option ? Self.votes : [] }, either: [0], inLines: true, pairer: Scores([0], names: [Self.first]))
        #expect(two.pairs[0].held == 0 && two.pairs[0].untold && !two.holds)
        // As it was: the right page shown wrong where the score took the other's line, and the swapped one held where it took the line that fits.
        let right = Self.page("For", "Against"), off = try await Self.check(right, by: Scores([3, 1]), inLines: false)
        #expect(!off.holds && !off.canNotTell(Self.decided, held: right) && off.pairs.allSatisfy { $0.was == nil && !$0.untold })
        let missed = try await Self.check(Self.page("Against", "For"), by: Scores([3, 1]), inLines: false)
        #expect(missed.pairs.allSatisfy { $0.outcome == .holds })
    }

    @Test("Where nothing clearly says whose line it is, the rule can't tell: it's neither met nor shown wrong, and what's met by one line of two is marked as well. Where no line would meet it, it fails as it did")
    func untold() async throws {
        let right = Self.page("For", "Against")
        for names in [[Self.neither, Self.neither], [[0.5, 0.4, 0.1], [0.45, 0.45, 0.1]], [[0.55, 0.3, 0.15], [0.3, 0.55, 0.15]], [[0.45, 0.2, 0.1], [0.2, 0.45, 0.1]]] {
            let check = try await Self.check(right, by: Scores([3, 1], names: names))
            #expect(check.pairs.map(\.held) == [3, 1] && check.pairs.allSatisfy { $0.untold && !$0.stands } && !check.holds && check.isUnconfirmed, "\(names)")
            #expect(check.canNotTell(Self.decided, held: right) && check.failedRelation(Self.decided) == nil, "\(names)")
            let met = try await Self.check(right, by: Scores([1, 3], names: names))
            #expect(met.hasUntold && met.pairs.allSatisfy { $0.stands }, "\(names)")
        }
        // A judgment that the two votes say the same doesn't make it met.
        let alike = try await RuleCheck.check(Self.decided, needed: [0, 1], held: right, offerings: [0, 2], either: [0, 1], inLines: true, pairer: Scores([3, 1], names: [Self.neither, Self.neither], alike: 0.9))
        #expect(!alike.holds && alike.pairs.allSatisfy { !$0.stands } && alike.canNotTell(Self.decided, held: right))
        let none = Self.page("Against", "Against"), fails = try await Self.check(none, [Self.decided[0]], by: Scores([3], names: [Self.neither]))
        #expect(!fails.hasUntold && !fails.holds && !fails.canNotTell([Self.decided[0]], held: none))
        let either = [Fact("Question", .text("Motion 1"), origin: .site, group: 1), Fact("Your vote", .option("Against"), origin: .chosen, group: 1), Fact("Question", .text("Motion 2"), origin: .site, group: 2), Fact("Your vote", .option("Abstain"), origin: .chosen, group: 2)]
        let neitherMeets = try await Self.check(either, [Self.decided[0]], by: Scores([3], names: [Self.neither]))
        #expect(!neitherMeets.hasUntold && !neitherMeets.canNotTell([Self.decided[0]], held: either), "no line would meet it")
    }

    @Test("Nobody is asked, and nothing changes, for a limit, an exclusion, the act, the person's answer, lines that say the same, or a page with one line; a label that's the site's own, or two lines of one name, say nothing of whose it is")
    func notAsked() async throws {
        let person = DecidedFact("Your vote", .equal, [.text("For")], source: .person), right = Self.page("For", "Against")
        let left: [(String, [DecidedFact], [Fact])] = [
            ("an exclusion", [DecidedFact("Solar panels", .noneOf, [.text("For")], source: .ask)], right), ("the act", [DecidedFact("Solar panels", .equal, [.text("For")], source: .act)], right),
            ("the place", [DecidedFact("Solar panels", .equal, [.text("For")], source: .routed)], right), ("the person's answer", [person], right),
            ("the same in both", Self.decided, Self.page("For", "For")), ("one line", Self.decided, Array(right.prefix(2))),
            ("no lines", Self.decided, right.map { Fact($0.label, $0.value, origin: $0.origin) }),
        ]
        for (name, decided, held) in left {
            let pairer = Scores(decided.map { _ in 1 }, names: [Self.second, Self.second]), on = try await Self.check(held, decided, by: pairer), off = try await Self.check(held, decided, by: Scores(decided.map { _ in 1 }), inLines: false)
            #expect(pairer.asked.isEmpty && on == off && !on.hasUntold, "\(name)")
        }
        let money = [Fact("Item", .text("Oats"), origin: .chosen, group: 1), Fact("Price", .money(Money(minorUnits: 400, currency: "GBP")), origin: .site, group: 1),
                     Fact("Item", .text("Honey"), origin: .chosen, group: 2), Fact("Price", .money(Money(minorUnits: 900, currency: "GBP")), origin: .site, group: 2)]
        let limit = [DecidedFact("Honey", .atMost, [.money(Money(minorUnits: 500, currency: "GBP"))], source: .ask)], dear = Scores([3], names: [Self.first])
        let over = try await Self.check(money, limit, by: dear)
        #expect(dear.asked.isEmpty && !over.holds && !over.canNotTell(limit, held: money), "a limit one line breaks still stops")
        for (name, decided, held) in [("the site's own label", [DecidedFact("Your vote", .equal, [.text("For")], source: .ask)], right), ("lines of one name", [Self.decided[0]], Self.page("For", "Against", called: ["Motion", "motion"]))] {
            let pairer = Scores([3], names: [Self.first]), check = try await Self.check(held, decided, by: pairer)
            #expect(pairer.asked.isEmpty && check.pairs[0].untold && check.pairs[0].held == 3, "\(name)")
        }
    }

    @Test("What was moved or couldn't be told is in the record, read again as it was; a check without either writes neither")
    func recorded() async throws {
        let right = Self.page("For", "Against")
        for (places, names, inLines) in [([3, 1], [Self.first, Self.second], true), ([3, 1], [Self.neither, Self.neither], true), ([1, 3], [], false)] {
            let check = try await Self.check(right, by: Scores(places, names: names), inLines: inLines), data = try JSONEncoder().encode(check), kept = String(decoding: data, as: UTF8.self)
            #expect(try JSONDecoder().decode(RuleCheck.self, from: data) == check && (kept.contains("\"was\"") || kept.contains("\"untold\"")) == inLines)
            let again = RuleCheck.rescored(check, decided: Self.decided, held: right, offerings: [0, 2], offers: right.map { $0.label == "Your vote" ? Self.votes : [] }, either: [0, 1])
            #expect(again.pairs == check.pairs && again.holds == check.holds)
        }
    }
}
