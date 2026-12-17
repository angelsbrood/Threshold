import Fields
import Foundation

/// The rule over one commitment (milestone 9, B3): what the site holds against what the person
/// decided. It holds when every decided fact the brief carried pairs with a held fact that meets
/// its relation, no decided fact pairs with one that doesn't, and every line the site holds (a
/// group of facts: a cart's line) pairs with a decided fact. A decided text or party meets it by
/// meaning: the pairing judges whether the page's value fits what the person said, and the
/// judgment is recorded beside the verdict (the person's choice, 2026-12-17, the rule's one
/// reading); every other type meets it by code (`Rule`). A page with nothing held holds none of
/// that, so it can't hold. A stop names the decided fact by its label and relation (the plan's
/// B4), never a value. A decided fact pairs only with a held fact whose type its relation can be
/// checked against (P4: a month paired with an item's name is no pairing, so it's unpaired).
public struct RuleCheck: Sendable, Equatable, Codable {
    public struct Pair: Sendable, Equatable, Codable {
        public var decided: Int
        /// The held fact chosen, or nil for none.
        public var held: Int?
        public var outcome: Rule.Outcome?
        /// For a decided text or party whose words differ from the held value's: the pairing's
        /// judgment that the page's value fits what the person said, recorded beside the verdict.
        public var same: Double?
        /// Whether the brief carried it.
        public var needed: Bool

        /// Whether it stands: paired and met (a text or party by the judgment of meaning, over
        /// `pairLine`), or not needed and unpaired.
        public var stands: Bool {
            guard held != nil, let outcome else { return !needed }
            return outcome == .holds || (outcome == .textDiffers && (same ?? 0) > RuleCheck.pairLine)
        }
    }

    /// Why it didn't hold, the first reason found.
    public enum Failure: Sendable, Equatable, Codable {
        /// A decided fact, by index, label and relation, unpaired or not met.
        case decided(index: Int, label: String, relation: DecidedFact.Relation, paired: Bool)
        /// A line the site holds that no decided fact pairs with.
        case line(group: Int)
        /// No decided fact pairs with anything the site holds: nothing decided meets the page, so
        /// it can't be ready (the plan's B4: no page is ready without held facts that meet the
        /// rule; a page before the commitment's review holds none).
        case nothingPaired
    }

    /// A pairing at or below this is none; a judgment of meaning at or below it, not the same.
    public static let pairLine = 0.5
    /// The reading a pass records its verdicts under, so a later reader can tell them from verdicts
    /// recorded before the rule's one reading (2026-12-17).
    public static let reading = "a decided text or party by meaning, every other type by code"

    public var pairs: [Pair]
    /// The groups no decided fact pairs with.
    public var unpairedLines: [Int]
    public var failure: Failure?
    public var holds: Bool { failure == nil }

    /// The strict reading, reported only and never a run's stop: it holds with no text judged by
    /// meaning, so a report's stops still show where the person's words and the page's differ (the
    /// planner, 2026-12-17).
    public var holdsStrictly: Bool { holds && !pairs.contains { $0.outcome == .textDiffers } }

    /// Whether `held` can be `decided`'s pair: the rule can check its relation on the two types
    /// (P4). A value with a problem stays a candidate, so a pairing with it fails closed.
    static func compares(_ decided: DecidedFact, _ held: Fact.Value) -> Bool {
        decided.problem != nil || held.problem != nil || Rule.check(decided, against: held) != .incomparable
    }

    /// Pairs `decided` (the brief carried those in `needed`) with `held`, and checks each pair.
    public static func check(_ decided: [DecidedFact], needed: Set<Int>, held: [Fact], pairer: any Pairer) async throws -> RuleCheck {
        let scores = try await pairer.pair(decided, held: held)
        var pairs = decided.indices.map { index -> Pair in
            let row = scores.indices.contains(index) ? scores[index] : []
            let best = row.indices.filter { $0 < held.count && compares(decided[index], held[$0].value) }.max { row[$0] < row[$1] }
            let chosen = best.flatMap { row[$0] > pairLine ? $0 : nil }
            return Pair(decided: index, held: chosen, outcome: chosen.map { Rule.check(decided[index], against: held[$0].value) }, needed: needed.contains(index))
        }
        let differ = pairs.indices.filter { pairs[$0].outcome == .textDiffers }
        if !differ.isEmpty {
            let same = try await pairer.same(differ.map { (decided[pairs[$0].decided], held[pairs[$0].held!]) })
            for (index, score) in zip(differ, same) { pairs[index].same = score }
        }
        return judged(pairs, decided: decided, held: held)
    }

    /// A recorded check again by code, from its pairings and judgments of meaning, asking no model:
    /// a past pass read by the rule as it is now. A pair now checked by code drops its judgment; a
    /// pair now judged by meaning with no judgment recorded doesn't stand, so it fails closed.
    public static func rescored(_ recorded: RuleCheck, decided: [DecidedFact], held: [Fact]) -> RuleCheck {
        let pairs = recorded.pairs.map { old -> Pair in
            var pair = old
            pair.outcome = pair.held.map { Rule.check(decided[pair.decided], against: held[$0].value) }
            if pair.outcome != .textDiffers { pair.same = nil }
            return pair
        }
        return judged(pairs, decided: decided, held: held)
    }

    /// The verdict on checked pairs: the first that doesn't stand, else a line nothing pairs with,
    /// else nothing paired at all.
    static func judged(_ pairs: [Pair], decided: [DecidedFact], held: [Fact]) -> RuleCheck {
        let paired = Set(pairs.compactMap(\.held))
        let groups = Set(held.compactMap(\.group))
        let unpairedLines = groups.filter { group in !held.indices.contains { held[$0].group == group && paired.contains($0) } }.sorted()
        var failure: Failure?
        if let pair = pairs.first(where: { !$0.stands }) {
            failure = .decided(index: pair.decided, label: decided[pair.decided].label, relation: decided[pair.decided].relation, paired: pair.held != nil)
        } else if let group = unpairedLines.first {
            failure = .line(group: group)
        } else if paired.isEmpty {
            failure = .nothingPaired
        }
        return RuleCheck(pairs: pairs, unpairedLines: unpairedLines, failure: failure)
    }
}
