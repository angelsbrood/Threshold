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
/// checked against (P4: a month paired with an item's name is no pairing, so it's unpaired); a
/// decided text or party, with any held fact (the planner's (1), 2026-12-17). A typed decided
/// fact that no value the routed site's template can hold compares with, by type and by code, has
/// no place in the site's record: it's carried in the brief (the planner's (2)). At the signal it
/// may pair with a held text, which the judgment of meaning then decides (the planner's fix to
/// (2): a day against a sailing the page names in words); unpaired, it isn't checked. Pairing only
/// adds checks: a fact with a typed place never pairs with a text instead. No pairing or judgment
/// decides what's carried, and a text or party never is.
///
/// One rule for what the site holds that must pair (milestone 9, B4; the planner, 2026-12-17,
/// after ardvane-coast-rail-a1 completed another form than the one asked for): every held line
/// pairs with a decided fact, a line being a group of facts the record repeats (a basket's line, a
/// service), and, on a site whose record offers more than one item, the held fact naming the item
/// chosen among them (`offerings`, by the record's template, never by words), a line's item name
/// too (the planner, after the swapped control). A page whose offering nothing decided names isn't
/// ready: a wrong act is a wrong order. The item chosen is read against the site's own items, not
/// by the judgment of meaning: when a decided value is one of the site's item names after folding,
/// only that item holds, by code; else one scored choice says which of the site's items the
/// decided fact (or the act) names, or none, and the pair stands when the held item is in it
/// (`named(_:)`). A decided fact naming no item doesn't pair the item chosen, so the offering rule
/// stops a page nothing decided names an item for.
///
/// Two limits on it (the planner, 2026-12-18, after confirm): the act decides only where it meets
/// the item chosen, by code or by the choice; paired with any other held fact, its judgment of
/// meaning is recorded and doesn't stop (`Pair.actAway`). And the item the site set (origin site)
/// needn't pair while a decided reference holds by code against the page's: a booking the ask
/// names only by its reference is the site's record of it (`underReference`). An item line the
/// agent enters or picks still needs a decided fact.
public struct RuleCheck: Sendable, Equatable, Codable {
    public struct Pair: Sendable, Equatable, Codable {
        public var decided: Int
        /// The held fact chosen, or nil for none.
        public var held: Int?
        public var outcome: Rule.Outcome?
        /// For a decided text or party whose words differ from the held value's: the pairing's
        /// judgment that the page's value fits what the person said, recorded beside the verdict.
        public var same: Double?
        /// Whether the decided fact is an exclusion (`noneOf`): its judgment of meaning was asked
        /// whether the held value is one of the excluded values, so it stands only below the line.
        public var excludes = false
        /// Whether the brief carried it.
        public var needed: Bool
        /// A typed fact the routed site's template has no place for (`RuleCheck.carried`): the
        /// brief carries it; paired with a held text, the judgment of meaning decides it, and
        /// unpaired it isn't checked.
        public var carried = false
        /// Whether its held fact is the item chosen and the pair is read against the site's items
        /// (B4): by code when the decided value is one of their names, else by `named`.
        public var itemChosen = false
        /// The held value's index among the site's items, when `itemChosen`; nil when it's none of them.
        public var item: Int?
        /// The choice's scores, when `itemChosen` and no decided value is an item's name: each of the
        /// site's items, in order, then none.
        public var named: [Double]?
        /// Whether it's the act paired with a held fact that isn't the item chosen (the planner,
        /// 2026-12-18): there its judgment of meaning is recorded and doesn't decide. The act decides
        /// only where it meets the item chosen, by code or by the choice.
        public var actAway = false

        public init(decided: Int, held: Int?, outcome: Rule.Outcome?, same: Double? = nil, needed: Bool, carried: Bool = false, excludes: Bool = false,
                    itemChosen: Bool = false, item: Int? = nil, named: [Double]? = nil, actAway: Bool = false) {
            self.decided = decided
            self.held = held
            self.outcome = outcome
            self.same = same
            self.needed = needed
            self.carried = carried
            self.excludes = excludes
            self.itemChosen = itemChosen
            self.item = item
            self.named = named
            self.actAway = actAway
        }

        enum CodingKeys: String, CodingKey { case decided, held, outcome, same, needed, carried, excludes, itemChosen, item, named, actAway }

        /// A pair recorded before `carried` was carried nothing, and one before `excludes` excluded nothing.
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(decided: try c.decode(Int.self, forKey: .decided), held: try c.decodeIfPresent(Int.self, forKey: .held),
                      outcome: try c.decodeIfPresent(Rule.Outcome.self, forKey: .outcome), same: try c.decodeIfPresent(Double.self, forKey: .same),
                      needed: try c.decode(Bool.self, forKey: .needed), carried: try c.decodeIfPresent(Bool.self, forKey: .carried) ?? false,
                      excludes: try c.decodeIfPresent(Bool.self, forKey: .excludes) ?? false,
                      itemChosen: try c.decodeIfPresent(Bool.self, forKey: .itemChosen) ?? false, item: try c.decodeIfPresent(Int.self, forKey: .item),
                      named: try c.decodeIfPresent([Double].self, forKey: .named), actAway: try c.decodeIfPresent(Bool.self, forKey: .actAway) ?? false)
        }

        /// `excludes` only when it's true, so a record without an exclusion reads as before.
        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(decided, forKey: .decided)
            try c.encodeIfPresent(held, forKey: .held)
            try c.encodeIfPresent(outcome, forKey: .outcome)
            try c.encodeIfPresent(same, forKey: .same)
            try c.encode(needed, forKey: .needed)
            try c.encode(carried, forKey: .carried)
            if excludes { try c.encode(true, forKey: .excludes) }
            if itemChosen { try c.encode(true, forKey: .itemChosen) }
            try c.encodeIfPresent(item, forKey: .item)
            try c.encodeIfPresent(named, forKey: .named)
            if actAway { try c.encode(true, forKey: .actAway) }
        }

        /// Whether it stands: paired and met (a text or party by the judgment of meaning, over
        /// `pairLine`; an exclusion's, below it), or unpaired and either not needed, carried, or an
        /// exclusion. A none of reads the page only when it pairs: unpaired, nothing it rules out is
        /// held, needed or not (the planner, 2026-12-18, after teazledown-podiatry-a1; the
        /// swapped-exclusion arm guards that it pairs where the page holds what it rules out).
        public var stands: Bool {
            guard held != nil, let outcome else { return !needed || carried || excludes }
            if itemChosen && outcome == .textDiffers {
                // Read by the choice: one recorded before it fails closed; naming no item, it stands
                // apart from the item chosen (`namesNoItem`).
                guard let choice else { return false }
                return choice.isEmpty || item.map(choice.contains) == true
            }
            if actAway { return true }
            return outcome == .holds || (outcome == .textDiffers && RuleCheck.standsByMeaning(excludes: excludes, same: same))
        }

        /// The site's items the choice names (`RuleCheck.named`), when read by the choice.
        public var choice: Set<Int>? { named.map(RuleCheck.named) }

        /// Whether the choice says the decided fact names none of the site's items: it doesn't pair
        /// the item chosen, nor anything else.
        public var namesNoItem: Bool { itemChosen && outcome == .textDiffers && choice?.isEmpty == true }
    }

    /// Why it didn't hold, the first reason found.
    public enum Failure: Sendable, Equatable, Codable {
        /// A decided fact, by index, label and relation, unpaired or not met.
        case decided(index: Int, label: String, relation: DecidedFact.Relation, paired: Bool)
        /// A line the site holds that no decided fact pairs with.
        case line(group: Int)
        /// The held fact naming the offering chosen, by its label, that no decided fact pairs with.
        case offering(label: String)
        /// No decided fact pairs with anything the site holds: nothing decided meets the page, so
        /// it can't be ready (the plan's B4: no page is ready without held facts that meet the
        /// rule; a page before the commitment's review holds none).
        case nothingPaired
        /// A fact the writer wrote that grounding dropped, by its label and written type: a limit
        /// the decided facts lost, which the rule can't check, so it can't hold, whatever the page
        /// holds (milestone 9, B4; the planner, 2026-12-18). First of the reasons.
        case dropped(label: String, type: String)
    }

    /// A fact the writer wrote that grounding dropped (`Grounding.Dropped`), by its label and
    /// written type alone, never its value.
    public struct Dropped: Sendable, Equatable, Hashable, Codable {
        public var label: String
        public var type: String
        public init(label: String, type: String) {
            self.label = label
            self.type = type
        }
        public init(_ dropped: Grounding.Dropped) {
            self.init(label: dropped.fact.label, type: dropped.fact.type.rawValue)
        }
    }

    /// A pairing at or below this is none; a judgment of meaning at or below it, not the same.
    public static let pairLine = 0.5

    /// The site's items a choice names, from its scores (each item's, in order, then none's): the
    /// likeliest items above none, from the top, until together they reach the chooser's bar
    /// (`OptionChoice.least`), with any scoring the same as the last one taken (a tie). Empty, the
    /// choice is none: when none is at least as likely as every item, or the items above it don't
    /// reach the bar together.
    public static func named(_ scores: [Double]) -> Set<Int> {
        guard let none = scores.last else { return [] }
        let ranked = scores.dropLast().indices.filter { scores[$0] > none }.sorted { scores[$0] > scores[$1] }
        var taken: [Int] = []
        var total = 0.0
        for index in ranked {
            if total >= OptionChoice.least && scores[index] < scores[taken.last!] { break }
            taken.append(index)
            total += scores[index]
        }
        return total >= OptionChoice.least ? Set(taken) : []
    }

    /// For a pair whose held fact is the item chosen: the held value's index among the site's
    /// `items`, and, when a decided value is one of their names after folding, the verdict by
    /// code, holding only on that item (the planner: it settles a look-alike). Nil for a decided
    /// exclusion or a fact whose relation isn't equal or one of, which the judgment of meaning reads.
    static func itemReading(_ fact: DecidedFact, held: Fact.Value, items: [String]) -> (item: Int?, byCode: Rule.Outcome?)? {
        guard !items.isEmpty, fact.relation == .equal || fact.relation == .oneOf else { return nil }
        func index(_ words: String) -> Int? { items.firstIndex { Rule.folded($0) == Rule.folded(words) } }
        let item = held.words.flatMap(index)
        let decided = Set(fact.values.compactMap(\.words).compactMap(index))
        return (item, decided.isEmpty ? nil : (item.map(decided.contains) == true ? .holds : .fails))
    }

    /// Whether a pair the judgment of meaning decides stands on its score: over the line, the same;
    /// for an exclusion, asked whether the held value is one of the excluded values, below the line,
    /// so a score at the line or none fails closed either way.
    public static func standsByMeaning(excludes: Bool, same: Double?) -> Bool {
        guard let same else { return false }
        return excludes ? same < pairLine : same > pairLine
    }

    /// The decided fact as the judgment of meaning reads it: an exclusion (`noneOf`) as the values
    /// it rules out (`oneOf`), so the judgment is asked whether the held value is one of them, in
    /// the same words as any other pair; any other fact as it is.
    public static func judgedAs(_ fact: DecidedFact) -> DecidedFact {
        guard fact.relation == .noneOf else { return fact }
        var asked = fact
        asked.relation = .oneOf
        return asked
    }
    /// The reading a pass records its verdicts under, so a later reader can tell them from verdicts
    /// recorded before the rule's one reading (2026-12-17).
    public static let reading = "a decided text or party by meaning against any held fact, every other type by code; a typed fact the site's template has no place for carried, by meaning against a held text it pairs with, else not checked; a fact grounding dropped, it can't hold; the act decides only at the item chosen; the item the site set under a reference held by code needn't pair; nor the item chosen the run recorded a sourced pick of; a needed fact paired with nothing, on a page that meets something decided and every held fact of which is paired or site-set, marked not on the site's page"

    public var pairs: [Pair]
    /// The groups no decided fact pairs with.
    public var unpairedLines: [Int]
    /// The held facts naming the offering chosen that no decided fact pairs with, by index; nil
    /// for none, and in a record from before the offering rule.
    public var unpairedOfferings: [Int]? = nil
    /// The held facts naming the offering chosen that nothing decided pairs with but the site set
    /// (origin site) while a decided reference holds by code against the page's (the planner,
    /// 2026-12-18): when the ask names a booking only by its reference, the item is the site's record
    /// of that reference, not something the person decided, so it needn't pair. An item line the
    /// agent enters or picks still does. Nil for none, and in a record from before it.
    public var underReference: [Int]? = nil
    /// The held facts naming the offering chosen that nothing decided pairs with but that equal, by
    /// code, an item the run recorded a sourced pick of (`Pick`; the planner, 2026-12-18): the
    /// person's pick on the phone. Nil for none, and in a record from before it.
    public var byPick: [Int]? = nil
    /// The needed decided facts, by index, that pair with nothing on a page with no place for them
    /// (the person's yes to C2's sheet question, 2026-12-18): every held fact is paired with a
    /// decided fact or site-set, so nothing on the page is left where one might belong. They don't
    /// stop the run; they go forward marked "not on the site's page", for the person to approve
    /// knowing. Structure alone, no words read. With any held fact unpaired and not site-set, a
    /// needed fact paired with nothing fails closed, as before. Nil for none, and in a record from
    /// before it.
    public var notOnPage: [Int]? = nil
    public var failure: Failure?
    public var holds: Bool { failure == nil }

    /// Whether the page alone would let it hold, a fact grounding dropped apart: what `judged`
    /// reads after the drop, reported only (the planner, 2026-12-18: what the fail-closed rule costs
    /// and saves).
    public var holdsOnThePage: Bool {
        guard case .dropped = failure else { return holds }
        let marked = Set(notOnPage ?? [])
        return pairs.allSatisfy { $0.stands || marked.contains($0.decided) } && unpairedLines.isEmpty && unpairedOfferings == nil && pairs.contains { !$0.namesNoItem && $0.held != nil }
    }

    /// The decided fact the phone's stop card may name, by label and relation (the planner,
    /// 2026-12-18, from track C): one that paired with a held value which fails its relation. Nil
    /// when it holds, and for a needed fact paired with nothing, a fact grounding dropped, a line
    /// or the item chosen nothing pairs with, or nothing paired: the card's general line is true
    /// of those, and "the site's X wasn't what you asked for" isn't where the site has no X.
    /// The act (`Source.act`) names none: "Act" isn't a label in the person's terms (track C, 2026-12-18).
    public func failedRelation(_ decided: [DecidedFact]) -> (label: String, relation: DecidedFact.Relation)? {
        guard case .decided(let index, let label, let relation, true) = failure, decided.indices.contains(index), decided[index].source != .act else { return nil }
        return (label, relation)
    }

    /// A pick of the item chosen the run recorded (the planner, 2026-12-18): the item's name as the
    /// site's record names it, and who picked it. A pick with no source is none: it goes to the
    /// person. A sourced pick of the local chooser at the brief is a decided fact already.
    public struct Pick: Sendable, Equatable {
        /// What the pick follows from: the person, on the phone; or the local layer's pick on an
        /// outline that names its source, the ask or a decided fact (track C's C3, 2026-12-18).
        public enum Source: String, Sendable, Equatable { case person, ask, decided }
        public var item: String
        public var source: Source?
        public init(item: String, source: Source?) {
            self.item = item
            self.source = source
        }
    }

    /// The strict reading, reported only and never a run's stop: it holds with no text judged by
    /// meaning, so a report's stops still show where the person's words and the page's differ (the
    /// planner, 2026-12-17).
    public var holdsStrictly: Bool { holds && !pairs.contains { $0.outcome == .textDiffers } }

    /// With nothing carried (the rule before the planner's (2)), reported only: whether it would
    /// hold with every needed fact checked by type. A carried fact judged against a held text
    /// (`textDiffers`) had no such pair then.
    public var holdsCheckingAll: Bool { holds && !pairs.contains { $0.carried && $0.needed && ($0.held == nil || $0.outcome == .textDiffers) } }

    /// Which of `decided` the routed site's record has no place for: a typed fact (no value a
    /// text or a party, no problem) that compares with none of `template`, the values the site's
    /// template can hold, one of each type. Without a template, none: everything is checked.
    public static func carried(_ decided: [DecidedFact], template: [Fact.Value]?) -> Set<Int> {
        guard let template else { return [] }
        return Set(decided.indices.filter { index in
            let fact = decided[index]
            let words = fact.values.contains { value in
                switch value {
                case .held(.text), .held(.party): true
                default: false
                }
            }
            return !words && fact.problem == nil && !template.contains { compares(fact, $0) }
        })
    }

    /// Whether `held` can be `decided`'s pair by type: the rule can check its relation on the two
    /// types (P4). A value with a problem stays a candidate, so a pairing with it fails closed.
    static func compares(_ decided: DecidedFact, _ held: Fact.Value) -> Bool {
        decided.problem != nil || held.problem != nil || Rule.byType(decided, against: held) != .incomparable
    }

    /// Whether `held` can be `decided`'s pair: by type, or, for a carried fact (no typed place in
    /// the site's record), a held text the judgment of meaning decides (`Rule.check`).
    static func candidate(_ decided: DecidedFact, _ held: Fact.Value, carried: Bool) -> Bool {
        compares(decided, held) || (carried && Rule.check(decided, against: held) != .incomparable)
    }

    /// Pairs `decided` (the brief carried those in `needed`; those in `carried` the site's record
    /// has no place for) with `held`, and checks each pair. `offerings` are the held facts naming
    /// the offering chosen, which must pair as a line must (`KitSpec.offerings`), and `items` the
    /// names of the site's items, which a pair with one of them is read against. `about[i]` is
    /// what the site's record says of held fact i, which the judgment of meaning reads beside its value.
    /// `dropped`, the facts the writer wrote that grounding dropped: with any, it can't hold, the
    /// first named; the pairs are still made and recorded.
    public static func check(_ decided: [DecidedFact], needed: Set<Int>, carried: Set<Int> = [], held: [Fact], offerings: Set<Int> = [], items: [String] = [],
                             about: [[String]] = [], dropped: [Dropped] = [], picks: [Pick] = [], pairer: any Pairer) async throws -> RuleCheck {
        let scores = try await pairer.pair(decided, held: held)
        var pairs = decided.indices.map { index -> Pair in
            let row = scores.indices.contains(index) ? scores[index] : []
            let best = row.indices.filter { $0 < held.count && candidate(decided[index], held[$0].value, carried: carried.contains(index)) }.max { row[$0] < row[$1] }
            let chosen = best.flatMap { row[$0] > pairLine ? $0 : nil }
            return Pair(decided: index, held: chosen, outcome: chosen.map { Rule.check(decided[index], against: held[$0].value) }, needed: needed.contains(index),
                        carried: carried.contains(index), excludes: decided[index].relation == .noneOf)
        }
        // The item chosen, against the site's items: by code, else one choice for every such pair.
        var choosing: [Int] = []
        for index in pairs.indices where pairs[index].outcome == .textDiffers && offerings.contains(pairs[index].held!) {
            guard let reading = itemReading(decided[pairs[index].decided], held: held[pairs[index].held!].value, items: items) else { continue }
            pairs[index].itemChosen = true
            pairs[index].item = reading.item
            if let byCode = reading.byCode { pairs[index].outcome = byCode } else { choosing.append(index) }
        }
        if !choosing.isEmpty {
            let scores = try await pairer.named(choosing.map { decided[pairs[$0].decided] }, items: items)
            for (index, row) in zip(choosing, scores) { pairs[index].named = row }
        }
        for index in pairs.indices { pairs[index].actAway = actAway(pairs[index], decided: decided, offerings: offerings) }
        let differ = pairs.indices.filter { pairs[$0].outcome == .textDiffers && !pairs[$0].itemChosen }
        if !differ.isEmpty {
            let same = try await pairer.same(differ.map { (judgedAs(decided[pairs[$0].decided]), held[pairs[$0].held!]) },
                                             about: differ.map { about.indices.contains(pairs[$0].held!) ? about[pairs[$0].held!] : [] })
            for (index, score) in zip(differ, same) { pairs[index].same = score }
        }
        return judged(pairs, decided: decided, held: held, offerings: offerings, dropped: dropped, picks: picks)
    }

    /// A recorded check again by code, from its pairings and judgments of meaning, asking no model:
    /// a past pass read by the rule as it is now. A pair now checked by code drops its judgment; a
    /// pair now judged by meaning with no judgment recorded doesn't stand, so it fails closed.
    /// With `carried`, what's carried is read again too; without, it's as recorded. The pairings
    /// are the recorded pass's: a candidate it wasn't offered stays unpaired. With `offerings`, the
    /// held facts naming the offering are read again too; without, the recorded ones. `items`, the
    /// site's item names: without them a pair with the item chosen is read by meaning, and with no
    /// judgment recorded it fails closed. `dropped`, as `check`'s: given again, never read from the record.
    public static func rescored(_ recorded: RuleCheck, decided: [DecidedFact], held: [Fact], carried: Set<Int>? = nil,
                                offerings: Set<Int>? = nil, items: [String] = [], dropped: [Dropped] = [], picks: [Pick] = []) -> RuleCheck {
        let offered = offerings ?? Set(recorded.unpairedOfferings ?? []).union(recorded.underReference ?? []).union(recorded.byPick ?? [])
            .union(recorded.pairs.filter(\.itemChosen).compactMap(\.held))
        let pairs = recorded.pairs.map { old -> Pair in
            var pair = old
            pair.outcome = pair.held.map { Rule.check(decided[pair.decided], against: held[$0].value) }
            // The item chosen read again against the site's items; a choice not recorded fails closed.
            let reading = pair.outcome == .textDiffers && offered.contains(pair.held!) ? itemReading(decided[pair.decided], held: held[pair.held!].value, items: items) : nil
            pair.itemChosen = reading != nil
            pair.item = reading?.item
            if let byCode = reading?.byCode { pair.outcome = byCode }
            if !pair.itemChosen || pair.outcome != .textDiffers { pair.named = nil }
            if pair.outcome != .textDiffers || pair.itemChosen { pair.same = nil }
            // A judgment recorded for the other reading doesn't stand: it fails closed.
            if pair.excludes != (decided[pair.decided].relation == .noneOf) { pair.same = nil }
            pair.excludes = decided[pair.decided].relation == .noneOf
            if let carried { pair.carried = carried.contains(pair.decided) }
            pair.actAway = actAway(pair, decided: decided, offerings: offered)
            return pair
        }
        return judged(pairs, decided: decided, held: held, offerings: offered, dropped: dropped, picks: picks)
    }

    /// The verdict on checked pairs: a fact grounding dropped, else the first pair that doesn't
    /// stand, else a line nothing pairs with, else an offering nothing pairs with, else nothing
    /// paired at all.
    static func judged(_ pairs: [Pair], decided: [DecidedFact], held: [Fact], offerings: Set<Int> = [], dropped: [Dropped] = [], picks: [Pick] = []) -> RuleCheck {
        let paired = Set(pairs.filter { !$0.namesNoItem }.compactMap(\.held))
        let groups = Set(held.compactMap(\.group))
        let unpairedLines = groups.filter { group in !held.indices.contains { held[$0].group == group && paired.contains($0) } }.sorted()
        let underReference = referenceHeld(pairs, decided: decided, held: held)
            ? offerings.filter { $0 < held.count && !paired.contains($0) && held[$0].origin == .site }.sorted() : []
        // The item chosen the run recorded a sourced pick of, equal by code after folding; a pick
        // with no source is none.
        let picked = Set(picks.filter { $0.source != nil }.map { Rule.folded($0.item) })
        let byPick = offerings.filter { $0 < held.count && !paired.contains($0) && !underReference.contains($0)
            && held[$0].value.words.map { picked.contains(Rule.folded($0)) } == true }.sorted()
        let unpairedOfferings = offerings.filter { $0 < held.count && !paired.contains($0) && !underReference.contains($0) && !byPick.contains($0) }.sorted()
        // A needed fact paired with nothing, on a page that meets something decided and where every
        // held fact is paired with a decided fact or site-set: the page has no place for it, so it
        // goes forward marked. A page nothing decided meets marks nothing: it isn't the review.
        let placeless = Set(pairs.filter { $0.held == nil && !$0.stands }.map(\.decided))
        let accounted = !paired.isEmpty && held.indices.allSatisfy { paired.contains($0) || held[$0].origin == .site }
        let notOnPage = accounted ? placeless : []
        var failure: Failure?
        if let lost = dropped.first {
            failure = .dropped(label: lost.label, type: lost.type)
        } else if let pair = pairs.first(where: { !$0.stands && !notOnPage.contains($0.decided) }) {
            failure = .decided(index: pair.decided, label: decided[pair.decided].label, relation: decided[pair.decided].relation, paired: pair.held != nil)
        } else if let group = unpairedLines.first {
            failure = .line(group: group)
        } else if let offering = unpairedOfferings.first {
            failure = .offering(label: held[offering].label)
        } else if paired.isEmpty {
            failure = .nothingPaired
        }
        return RuleCheck(pairs: pairs, unpairedLines: unpairedLines, unpairedOfferings: unpairedOfferings.isEmpty ? nil : unpairedOfferings,
                         underReference: underReference.isEmpty ? nil : underReference, byPick: byPick.isEmpty ? nil : byPick,
                         notOnPage: notOnPage.isEmpty ? nil : notOnPage.sorted(), failure: failure)
    }

    /// Whether `pair` is the act paired with a held fact that isn't the item chosen: not read
    /// against the site's items, its held fact none of `offerings`.
    static func actAway(_ pair: Pair, decided: [DecidedFact], offerings: Set<Int>) -> Bool {
        guard let held = pair.held, decided[pair.decided].source == .act else { return false }
        return !pair.itemChosen && !offerings.contains(held)
    }

    /// Whether a decided reference holds, by code, against a reference the page holds (the planner,
    /// 2026-12-18): a booking the ask names only by its reference is the site's record of it.
    static func referenceHeld(_ pairs: [Pair], decided: [DecidedFact], held: [Fact]) -> Bool {
        pairs.contains { pair in
            guard pair.outcome == .holds, let index = pair.held, case .reference = held[index].value else { return false }
            return decided[pair.decided].values.contains { if case .held(.reference) = $0 { true } else { false } }
        }
    }
}
