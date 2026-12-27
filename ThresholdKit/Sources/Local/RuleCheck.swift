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
///
/// And a wish about what the person picked themself doesn't stop the run (milestone 9, C3; the
/// planner, 2026-12-22 and 23): `picked` are the held facts the site's own records say the person's
/// picks on the phone put on the page, never the local layer's. A decided text judged by meaning not
/// to fit one of them, and a wish paired with nothing, go to the approval sheet as what the page has
/// no place for does (`notOnPage`), on a page where every other held fact is paired, site-set or
/// picked. What code decides still stops, and so do a party, the act, an exclusion and a fact
/// grounding dropped. Where the picks alone account for an item or a line, every fact the page
/// didn't meet is listed (`onlyPicks`), and one from an ask-first note stops. In a run given an
/// ask-first note the picks answer nothing (`Notes`). That the page holds the pick itself is checked
/// apart, by the site's records.
///
/// And an exact offer beats a match by meaning (the planner, 2026-12-23, after three pages with
/// another service than the ask's were judged near enough at 0.6): where the site's own record
/// offers the decided words in the very place a page holds another answer, the page fails there by
/// code and no judgment is asked (`offersExactly`). With no such offer everything is as before. Where
/// the answer held is the person's own pick, the wish goes to the approval sheet as above.
public struct RuleCheck: Sendable, Equatable, Codable {
    /// The notes the writer was given beside the ask, for what the person's own picks may answer
    /// (milestone 9, C3; the planner, 2026-12-23): in a run given an ask-first note they answer
    /// nothing, since its words needn't match the ask's to be about the same thing, and no reading
    /// of words decides that.
    public struct Notes: Sendable, Equatable {
        /// The household's notes that aren't ask-first, by entry.
        public var plain: Set<UUID>
        /// Whether the writer was given one that isn't among them, or one with no entry behind it.
        public var askFirst: Bool

        /// `given`: each note the writer was given, by its entry, nil for one with none.
        public init(given: [UUID?], plain: Set<UUID>) {
            self.plain = plain
            askFirst = given.contains { $0.map(plain.contains) != true }
        }

        /// The ask alone.
        public static let none = Notes(given: [], plain: [])
        /// Nobody said which notes were given: the picks answer nothing.
        public static let unknown = Notes(given: [nil], plain: [])

        /// Of `decided`, the facts from a note that isn't plain, by index.
        func askFirst(in decided: [DecidedFact]) -> Set<Int> {
            Set(decided.indices.filter { if case .entry(let entry) = decided[$0].source { !plain.contains(entry) } else { false } })
        }
    }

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
        /// site's items, in order, then none; items of one name as one, at the first (`byName`).
        public var named: [Double]?
        /// Whether it's the act paired with a held fact that isn't the item chosen (the planner,
        /// 2026-12-18): there its judgment of meaning is recorded and doesn't decide. The act decides
        /// only where it meets the item chosen, by code or by the choice.
        public var actAway = false
        /// Whether the site's record offers the decided words themselves in this place while the page
        /// holds another answer (`RuleCheck.offersExactly`): no judgment is asked, and with none the
        /// pair fails.
        public var offered = false
        /// The page's total, by its index among the held facts, where it breaks a limit that the pair
        /// says is met, or that pairs with nothing (`RuleCheck.overTotal`): which of the two amounts
        /// the person meant code can't tell, so it doesn't stand.
        public var overTotal: Int?
        /// Whether another line of the page has something else under the same label and nothing says which of them the fact is about
        /// (`RuleCheck.inItsLine`): one would meet it and one wouldn't, so it's neither met nor shown wrong.
        public var untold = false
        /// The held fact it was paired with first, where it's held to another line's since.
        public var was: Int?

        public init(decided: Int, held: Int?, outcome: Rule.Outcome?, same: Double? = nil, needed: Bool, carried: Bool = false, excludes: Bool = false,
                    itemChosen: Bool = false, item: Int? = nil, named: [Double]? = nil, actAway: Bool = false, offered: Bool = false, overTotal: Int? = nil, untold: Bool = false, was: Int? = nil) {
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
            self.offered = offered
            self.overTotal = overTotal
            self.untold = untold
            self.was = was
        }

        enum CodingKeys: String, CodingKey { case decided, held, outcome, same, needed, carried, excludes, itemChosen, item, named, actAway, offered, overTotal, untold, was }

        /// A pair recorded before `carried` was carried nothing, and one before `excludes` excluded nothing.
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(decided: try c.decode(Int.self, forKey: .decided), held: try c.decodeIfPresent(Int.self, forKey: .held),
                      outcome: try c.decodeIfPresent(Rule.Outcome.self, forKey: .outcome), same: try c.decodeIfPresent(Double.self, forKey: .same),
                      needed: try c.decode(Bool.self, forKey: .needed), carried: try c.decodeIfPresent(Bool.self, forKey: .carried) ?? false,
                      excludes: try c.decodeIfPresent(Bool.self, forKey: .excludes) ?? false,
                      itemChosen: try c.decodeIfPresent(Bool.self, forKey: .itemChosen) ?? false, item: try c.decodeIfPresent(Int.self, forKey: .item),
                      named: try c.decodeIfPresent([Double].self, forKey: .named), actAway: try c.decodeIfPresent(Bool.self, forKey: .actAway) ?? false,
                      offered: try c.decodeIfPresent(Bool.self, forKey: .offered) ?? false, overTotal: try c.decodeIfPresent(Int.self, forKey: .overTotal),
                      untold: try c.decodeIfPresent(Bool.self, forKey: .untold) ?? false, was: try c.decodeIfPresent(Int.self, forKey: .was))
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
            if offered { try c.encode(true, forKey: .offered) }
            if untold { try c.encode(true, forKey: .untold) }
            try c.encodeIfPresent(was, forKey: .was)
            try c.encodeIfPresent(overTotal, forKey: .overTotal)
        }

        /// Whether it stands: paired and met (a text or party by the judgment of meaning, over
        /// `pairLine`; an exclusion's, below it), or unpaired and either not needed, carried, or an
        /// exclusion. A none of reads the page only when it pairs, and it pairs wherever the page has,
        /// chosen or entered, what code finds it rules out (`ruledOut`): unpaired, nothing it rules out
        /// is held, needed or not (the planner, 2026-12-18, after teazledown-podiatry-a1; the
        /// swapped-exclusion arm guards that a page's own words for it pair too). Standing isn't being
        /// met: a needed one the page doesn't answer is listed for the person (`notOnPage`).
        public var stands: Bool {
            if overTotal != nil || (untold && outcome != .holds) { return false }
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

        /// Whether nothing on the page answers the decided fact: paired with nothing, or only with the
        /// item chosen, which its words don't name. The two read alike everywhere (review 6, 2026-12-23).
        public var meetsNothing: Bool { held == nil || namesNoItem }
    }

    /// What was asked for, read against the actions the site offers (review 6, 2026-12-23): one choice
    /// among them, as the item chosen is read among its items, wherever the pairing put the act. Until
    /// then "move it" went on at a page that cancels.
    public struct Act: Sendable, Equatable, Codable {
        public var decided: Int
        /// The held fact the site's record takes from the action taken.
        public var held: Int
        /// The held action's index among the site's; nil when it's none of them.
        public var action: Int?
        /// The choice's scores: each of the site's actions, in order, then none.
        public var named: [Double]

        public init(decided: Int, held: Int, action: Int?, named: [Double]) {
            self.decided = decided
            self.held = held
            self.action = action
            self.named = named
        }

        /// Whether it names the action on the page, and no other beside it.
        public var isHeld: Bool { action.map { RuleCheck.named(named) == [$0] } == true }
        /// Whether what it names is another: the run stops. Naming none, or this one among several, it
        /// decides nothing, and the sheet marks the action as nobody's (`Undecided`).
        public var isAnother: Bool {
            let choice = RuleCheck.named(named)
            return !choice.isEmpty && action.map(choice.contains) != true
        }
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

    /// A fact the writer wrote that was lost, dropped by grounding (`Grounding.Dropped`) or left
    /// untyped (`Typed.Facts.unplaced`), by its label and written type alone, never its value.
    public struct Dropped: Sendable, Equatable, Hashable, Codable {
        public var label: String
        public var type: String
        /// The decided fact, by index, that answers it too: a pick among the site's own options whose
        /// words say what it says (`SiteChoices.Decided.answer`). Nil for most.
        public var answer: Int?
        public init(label: String, type: String, answer: Int? = nil) {
            self.label = label
            self.type = type
            self.answer = answer
        }
        public init(_ dropped: Grounding.Dropped) { self.init(dropped.fact) }
        /// One that grounded and couldn't be typed, which the rule can no more check.
        public init(_ fact: WrittenFact) { self.init(label: fact.label, type: fact.type.rawValue) }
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

    /// The choice's scores by name (the planner, 2026-12-23): it's shown the items' names and nothing
    /// else of them, so what it gives several of one name it gives that name, all at the first, where
    /// `itemReading` finds it. Which of them it is, the page's other facts say, each checked by its type.
    static func byName(_ scores: [Double], items: [String]) -> [Double] {
        guard scores.count == items.count + 1 else { return scores }
        let names = items.map(Rule.folded)
        var read = scores
        for index in items.indices {
            guard let first = names.firstIndex(of: names[index]), first < index else { continue }
            read[first] += read[index]
            read[index] = 0
        }
        return read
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

    /// Whether the site's record offers in the held fact's place, among `offers`, the very words of
    /// every value `fact` allows, by the rule's own comparison (the planner, 2026-12-23): a page
    /// holding another answer there isn't what was decided, however near in meaning. Of several
    /// allowed values, one the site doesn't offer in those words may be the held one said
    /// differently, so the judgment is still asked. Never for an exclusion, which another answer meets.
    static func offersExactly(_ fact: DecidedFact, offers: [Fact.Value]) -> Bool {
        guard fact.relation == .equal || fact.relation == .oneOf, !fact.values.isEmpty else { return false }
        return fact.values.allSatisfy { value in
            var one = fact
            one.relation = .equal
            one.values = [value]
            return offers.contains { Rule.check(one, against: $0) == .holds }
        }
    }

    /// Whether a pair whose words differ is settled by an exact offer: never the act away from the
    /// item chosen, which decides nothing there.
    private static func isOffered(_ pair: Pair, decided: [DecidedFact], offers: [[Fact.Value]]) -> Bool {
        guard pair.outcome == .textDiffers, !pair.actAway, let held = pair.held, offers.indices.contains(held) else { return false }
        return offersExactly(decided[pair.decided], offers: offers[held])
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
    public static let reading = "a decided text or party by meaning against any held fact, unless the site offers those words there and the page holds another answer, which fails; every other type by code; a typed fact the site's template has no place for carried, by meaning against a held text it pairs with, else not checked; a fact grounding dropped, it can't hold; the act decides only at the item chosen; the item the site set under a reference held by code needn't pair; nor the item chosen the run recorded a sourced pick of; a needed fact paired with nothing, on a page that meets something decided and every held fact of which is paired or site-set, marked not on the site's page; since 2026-12-23 a fact written and never typed is lost as one grounding dropped is, a time of day is no day's, another currency, unit or a window's other end isn't met, an exclusion fails wherever the page holds what it rules out, a limit fails where the page's total breaks it, the act is one choice among the site's own actions, and a wish naming none of the items is listed"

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
    /// stop the run; they go forward marked "the site's page doesn't say this", for the person to approve
    /// knowing. Structure alone, no words read. With any held fact unpaired and not site-set, a
    /// needed fact paired with nothing fails closed, as before. With them, every other needed fact that
    /// stands and nothing on the page answers: one carried, one ruled out, one naming none of the items
    /// (2026-12-24). Nil for none, and in a record from before it.
    public var notOnPage: [Int]? = nil
    /// The held facts the person's own picks put on the page, by index, as the run gave them
    /// (`check`'s `picked`). Nil for none, and in a record from before it.
    public var picked: [Int]? = nil
    /// The decided facts from an ask-first note, by index, or from one nobody vouched for. Nil for
    /// none, and in a record from before it.
    public var askFirst: [Int]? = nil
    /// Of `notOnPage`, the decided texts paired with one of `picked` that don't fit it, as judged by
    /// meaning or by an exact offer. Nil
    /// for none.
    public var excused: [Int]? = nil
    /// Whether an item or a line is accounted for by the picks alone, nothing decided meeting it:
    /// `notOnPage` then has every decided fact the page didn't meet, those left out of the brief, those
    /// its record has no place for and exclusions among them. Nil when none is, and in a record from before.
    public var onlyPicks: Bool? = nil
    /// Whether the act then paired with nothing: neither listed nor a stop, counted (the planner,
    /// 2026-12-23). Nil when it paired, and on any other page.
    public var actUnpaired: Bool? = nil
    /// The act against the site's own actions, where the page holds one. Nil on any other page, and in
    /// a record from before it.
    public var act: Act? = nil
    /// The decided facts, by index, that may ask for more things than the page has, or fewer, where code
    /// can't tell that it has them all (`askingForAll`): it doesn't hold, and the page may be right. Nil
    /// for none, and in a record from before it.
    public var several: [Int]? = nil
    public var failure: Failure?
    public var holds: Bool { failure == nil }

    /// Whether the page alone would let it hold, a fact grounding dropped apart: what `judged`
    /// reads after the drop, reported only (the planner, 2026-12-18: what the fail-closed rule costs
    /// and saves).
    public var holdsOnThePage: Bool {
        guard case .dropped = failure else { return holds }
        let marked = Set(notOnPage ?? [])
        return several == nil && act?.isAnother != true && pairs.allSatisfy { $0.stands || marked.contains($0.decided) } && unpairedLines.isEmpty && unpairedOfferings == nil && pairs.contains { !$0.namesNoItem && $0.held != nil }
    }

    /// Whether the failure is a decided fact no code found wrong on the page (the planner,
    /// 2026-12-23): one grounding dropped, one the page holds nothing for, one held in a type that
    /// can't be compared, words only a judgment of meaning found different, a limit one amount meets
    /// and the total doesn't, or several things that may not all be there. The page may be right.
    public var isUnconfirmed: Bool {
        if several != nil { return true }
        switch failure {
        case .dropped, .nothingPaired, .decided(_, _, _, paired: false): return true
        case .decided(let index, _, _, paired: true):
            if let act, act.decided == index, act.isAnother { return true }
            guard let pair = pairs.first(where: { $0.decided == index }), pair.overTotal == nil, !pair.untold else { return true }
            return switch pair.outcome {
            case .holds, .fails: false
            case .textDiffers: !pair.offered
            case .incomparable, nil: true
            }
        case .line, .offering, nil: return false
        }
    }

    /// Whether it doesn't hold and code found nothing wrong either (milestone 9; the planner, 2026-12-24):
    /// what a reading of the whole page (`PageReading`) may settle. Never where any decided fact, the first
    /// that failed or a later one, is shown wrong: one the page holds another value for, by code; one whose
    /// words the site's own answer or a choice among its items or actions says are another's; or one that
    /// nothing read.
    /// `hanging`: the facts the ask alone gave, on an ask that hangs on something: written before anyone knew which way
    /// it was, they show nothing of a page either way.
    /// `guesses`, the switch `read-guesses` (the planner, 2026-12-26): a choice a model made among the site's items is a guess
    /// like its judgment of meaning, and a number with no unit that pairs with nothing says nothing of the page's other
    /// numbers. Neither shows the page wrong then. What code compared still does: the very name of another item, and any pair that fails.
    public func canNotTell(_ decided: [DecidedFact], held: [Fact], hanging: Set<Int> = [], guesses: Bool = false) -> Bool {
        guard let failure, act?.isAnother != true || act.map({ hanging.contains($0.decided) }) == true else { return false }
        let open = pairs.filter { !$0.stands && !hanging.contains($0.decided) }
        if case .decided(let index, _, _, _) = failure, several == nil, !hanging.contains(index), !open.contains(where: { $0.decided == index }) { return false }
        return !open.contains { pair in
            if pair.overTotal != nil || pair.untold { return false }
            guard pair.held != nil else {
                guard decided.indices.contains(pair.decided) else { return true }
                let fact = decided[pair.decided]
                return Self.contradicted(fact, guesses && Self.isBareNumber(fact) ? held.filter { ![.number, .count].contains($0.value.type) } : held)
            }
            if pair.outcome == .holds || pair.outcome == .fails { return true }
            // One nobody read is no guess.
            if pair.itemChosen { return !guesses || pair.choice == nil }
            return pair.outcome == .textDiffers && pair.same == nil
        }
    }

    /// That fact's label, for the phone's stop card. Nil where none is named, and for the act, whose
    /// label isn't in the person's terms.
    public func unconfirmed(_ decided: [DecidedFact]) -> String? {
        guard isUnconfirmed else { return nil }
        switch failure {
        case .dropped(let label, _): return label
        case .decided(let index, let label, _, _): return decided.indices.contains(index) && decided[index].source != .act ? label : nil
        case .line, .offering, .nothingPaired, nil: return nil
        }
    }

    /// The decided fact the phone's stop card may name, by label and relation (the planner,
    /// 2026-12-18, from track C): one that paired with a held value which code finds fails its
    /// relation (since 2026-12-23 never one a judgment of meaning alone found different). Nil
    /// when it holds, and for a needed fact paired with nothing, a fact grounding dropped, a line
    /// or the item chosen nothing pairs with, or nothing paired: the card's general line is true
    /// of those, and "the site's X wasn't what you asked for" isn't where the site has no X.
    /// The act (`Source.act`) names none: "Act" isn't a label in the person's terms (track C, 2026-12-18).
    public func failedRelation(_ decided: [DecidedFact]) -> (label: String, relation: DecidedFact.Relation)? {
        guard !isUnconfirmed, case .decided(let index, let label, let relation, true) = failure, decided.indices.contains(index), decided[index].source != .act else { return nil }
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
    /// template can hold, one of each type, and is of the same measure as none: an amount in pounds has
    /// a place on a site that holds dollars, and code can't say it's met there (review 1's finding 2,
    /// 2026-12-23). Without a template, none: everything is checked.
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
            return !words && fact.problem == nil && !template.contains { compares(fact, $0) || Rule.likeness(fact, to: $0) == .same }
        })
    }

    /// Whether `held` can be `decided`'s pair by type: the rule can check its relation on the two
    /// types (P4). A value with a problem stays a candidate, so a pairing with it fails closed.
    static func compares(_ decided: DecidedFact, _ held: Fact.Value) -> Bool {
        decided.problem != nil || held.problem != nil || Rule.byType(decided, against: held) != .incomparable
    }

    /// Whether `held` can be `decided`'s pair: by type; by a likeness code can't check, which fails
    /// closed when it's the pair (six weeks, on a page that says months); or, for a carried fact (no
    /// typed place in the site's record), a held text the judgment of meaning decides (`Rule.check`).
    static func candidate(_ decided: DecidedFact, _ held: Fact.Value, carried: Bool) -> Bool {
        compares(decided, held) || Rule.likeness(decided, to: held) != .none || (carried && Rule.check(decided, against: held) != .incomparable)
    }

    /// The decided fact as held fact `index` must meet it: an amount the agent typed under a limit
    /// at the limit's own number (`Rule.asHeld`), and one the person picked on the phone anywhere
    /// within it, since the person gave it, whatever notes the writer had.
    static func asHeld(_ fact: DecidedFact, at index: Int, held: [Fact], picked: Set<Int>) -> DecidedFact {
        picked.contains(index) ? fact : Rule.asHeld(fact, by: held[index])
    }

    /// The person's answer to one of the site's own questions, paired by its label with what the page
    /// holds under it, and met only by the same words: another answer fails by code, whatever a
    /// judgment of meaning would say (milestone 9, B2; the planner, 2026-12-22). Of several held facts
    /// so labelled, one that says otherwise comes first.
    static func answered(_ fact: DecidedFact, at index: Int, held: [Fact], needed: Bool, carried: Bool) -> Pair {
        let same = held.indices.filter { Rule.folded(held[$0].label) == Rule.folded(fact.label) }
        let other = same.first { Rule.check(fact, against: held[$0].value) != .holds }
        guard let place = other ?? same.first else { return Pair(decided: index, held: nil, outcome: nil, needed: needed, carried: carried) }
        return Pair(decided: index, held: place, outcome: other == nil ? .holds : .fails, needed: needed, carried: carried)
    }

    /// Pairs `decided` (the brief carried those in `needed`; those in `carried` the site's record
    /// has no place for) with `held`, and checks each pair. `offerings` are the held facts naming
    /// the offering chosen, which must pair as a line must (`KitSpec.offerings`), and `items` the
    /// names of the site's items, which a pair with one of them is read against. `about[i]` is
    /// what the site's record says of held fact i, which the judgment of meaning reads beside its value,
    /// and `offers[i]` the answers it offers in that fact's place (`offersExactly`). `totals` are the
    /// held facts that are what the whole comes to (`overTotal`), and `action` the one that is the action
    /// taken, with the site's words for each it offers (`Act`).
    /// `dropped`, the facts the writer wrote that grounding dropped: with any, it can't hold, the
    /// first named; the pairs are still made and recorded. `picked`, the held facts the person's own
    /// picks put on the page, by index. `notes`, where the
    /// decided facts come from: with none given, the picks answer only the ask's own facts. `either`, the
    /// decided facts any one of whose values will do (`askingForAll`): with none given, "one of" several
    /// never holds, since they may all be wanted. `inLines`, the switch `within-groups`: see `inItsLine`.
    public static func check(_ decided: [DecidedFact], needed: Set<Int>, carried: Set<Int> = [], held: [Fact], offerings: Set<Int> = [], items: [String] = [],
                             about: [[String]] = [], offers: [[Fact.Value]] = [], totals: Set<Int> = [], action: (held: Int, offers: [String])? = nil, dropped: [Dropped] = [], picks: [Pick] = [],
                             picked: Set<Int> = [], notes: Notes = .unknown, either: Set<Int> = [], inLines: Bool = false, pairer: any Pairer) async throws -> RuleCheck {
        // The person's answer to one of the site's own questions is paired by code (`answered`): the
        // pairer reads the rest.
        let read = decided.indices.filter { decided[$0].source != .person }
        let rows = try await pairer.pair(read.map { decided[$0] }, held: held)
        let scores = decided.indices.map { index in read.firstIndex(of: index).flatMap { rows.indices.contains($0) ? rows[$0] : nil } ?? [] }
        var pairs = decided.indices.map { index -> Pair in
            if decided[index].source == .person { return answered(decided[index], at: index, held: held, needed: needed.contains(index), carried: carried.contains(index)) }
            let row = scores.indices.contains(index) ? scores[index] : []
            let best = row.indices.filter { $0 < held.count && candidate(decided[index], held[$0].value, carried: carried.contains(index)) }.max { row[$0] < row[$1] }
            let chosen = ruledOut(decided[index], held: held) ?? best.flatMap { row[$0] > pairLine ? $0 : nil }
            return Pair(decided: index, held: chosen, outcome: chosen.map { Rule.check(asHeld(decided[index], at: $0, held: held, picked: picked), against: held[$0].value) }, needed: needed.contains(index),
                        carried: carried.contains(index), excludes: decided[index].relation == .noneOf)
        }
        if inLines { pairs = try await inItsLine(pairs, decided: decided, held: held, offerings: offerings, picked: picked, pairer: pairer) }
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
            for (index, row) in zip(choosing, scores) { pairs[index].named = byName(row, items: items) }
        }
        for index in pairs.indices {
            pairs[index].actAway = actAway(pairs[index], decided: decided, offerings: offerings)
            pairs[index].offered = isOffered(pairs[index], decided: decided, offers: offers)
            pairs[index].overTotal = overTotal(pairs[index], decided: decided, held: held, totals: totals)
        }
        let differ = pairs.indices.filter { pairs[$0].outcome == .textDiffers && !pairs[$0].itemChosen && !pairs[$0].offered }
        if !differ.isEmpty {
            let same = try await pairer.same(differ.map { (judgedAs(decided[pairs[$0].decided]), held[pairs[$0].held!]) },
                                             about: differ.map { about.indices.contains(pairs[$0].held!) ? about[pairs[$0].held!] : [] })
            for (index, score) in zip(differ, same) { pairs[index].same = score }
        }
        var act: Act?
        if let action, held.indices.contains(action.held), let index = decided.firstIndex(where: { $0.source == .act }) {
            let words = held[action.held].value.words.map(Rule.folded)
            act = Act(decided: index, held: action.held, action: action.offers.firstIndex { Rule.folded($0) == words },
                      named: try await pairer.named([decided[index]], items: action.offers).first ?? [])
        }
        let askFirst = notes.askFirst(in: decided)
        return judged(pairs, decided: decided, held: held, act: act, offerings: offerings, dropped: dropped, picks: picks,
                      picked: notes.askFirst || !askFirst.isEmpty ? [] : picked, askFirst: askFirst)
            .askingForAll(of: decided, held: held, offerings: offerings, items: items, offers: offers, either: either)
    }

    /// Each of `pairs` held to the line of the page it's about, where the page has several under the same labels, such as two votes under
    /// "Your vote" (milestone 9, `within-groups`; the planner, 2026-12-27). A score sees "For" in one and "Against" in the other, not whose they are.
    /// - Which line it is, only what the fact is labelled with can say ("Solar panels"), read against what each line names by the choice the
    ///   rule makes among items anywhere (`Pairer.named`). One name has to be clearly it.
    /// - Where that's told, it's paired with what stands in the same place in that line, met or not. One the score paired with a line's own
    ///   name ("Motion 1: solar panels") is paired with the one thing of its type there, if that meets it.
    /// - Where it isn't, and one line would meet it and another wouldn't, nobody can say (`Pair.untold`): the page isn't shown wrong.
    ///
    /// Only what an answer meets, an equal or one of several. A limit or an exclusion is on whatever stands there, the act and the routed
    /// place have no label of the ask's, and the person's own answer goes by its question (`answered`).
    static func inItsLine(_ pairs: [Pair], decided: [DecidedFact], held: [Fact], offerings: Set<Int>, picked: Set<Int>, pairer: any Pairer) async throws -> [Pair] {
        /// What it may be held to: what stands under the same label in any line; for one paired with a line's own name, which is no answer
        /// to it, what the lines hold of its type.
        func among(_ pair: Pair) -> [Int] {
            let place = pair.held!, inLines = held.indices.filter { held[$0].group != nil }
            guard offerings.contains(place) else { return inLines.filter { Rule.folded(held[$0].label) == Rule.folded(held[place].label) } }
            return inLines.filter { !offerings.contains($0) && compares(decided[pair.decided], held[$0].value) }
        }
        func meets(_ pair: Pair, _ place: Int) -> Rule.Outcome { Rule.check(asHeld(decided[pair.decided], at: place, held: held, picked: picked), against: held[place].value) }
        let open = pairs.indices.filter { index in
            let fact = decided[pairs[index].decided]
            guard let place = pairs[index].held, held[place].group != nil, fact.relation == .equal || fact.relation == .oneOf else { return false }
            switch fact.source { case .act, .routed, .person: return false; default: break }
            let these = among(pairs[index])
            if offerings.contains(place) { return pairs[index].outcome != .holds && these.contains { meets(pairs[index], $0) == .holds } }
            return Set(these.map { held[$0].group }).count > 1 && these.contains { held[$0].value != held[place].value }
        }
        guard !open.isEmpty else { return pairs }
        // What each line names, where it names one thing and no other line names the same.
        let named = Dictionary(grouping: offerings.filter { held.indices.contains($0) && held[$0].group != nil }) { held[$0].group! }.compactMap { group, places in
            places.count == 1 ? held[places[0]].value.words.map { (group: group, name: $0) } : nil }
        let lines = named.filter { line in named.count { Rule.folded($0.name) == Rule.folded(line.name) } == 1 }.sorted { $0.group < $1.group }
        // A label that's the site's own says nothing of which line it is.
        let asked = lines.count < 2 ? [] : open.filter { index in Rule.folded(decided[pairs[index].decided].label) != Rule.folded(held[pairs[index].held!].label) }
        let scores = asked.isEmpty ? [] : try await pairer.named(asked.map { DecidedFact("About", .equal, [.text(decided[pairs[$0].decided].label)], source: decided[pairs[$0].decided].source) }, items: lines.map(\.name))
        let told = Dictionary(uniqueKeysWithValues: zip(asked, scores).compactMap { index, row in clearly(row).map { (index, lines[$0].group) } })
        var pairs = pairs
        for index in open {
            let place = pairs[index].held!, these = among(pairs[index]), its = told[index].map { group in these.filter { held[$0].group == group } } ?? []
            if its.count == 1 {
                // Beside the line's name, only what meets it: else it stays shown wrong, as it was.
                guard its[0] != place, !offerings.contains(place) || meets(pairs[index], its[0]) == .holds else { continue }
                (pairs[index].was, pairs[index].held, pairs[index].outcome) = (place, its[0], meets(pairs[index], its[0]))
            } else {
                let met = these.count { meets(pairs[index], $0) == .holds }
                pairs[index].untold = met > 0 && met < these.count
            }
        }
        return pairs
    }

    /// The one of the names a choice's scores are clearly for (`named`): alone, and none of the others half as likely.
    static func clearly(_ scores: [Double]) -> Int? {
        let names = named(scores)
        guard names.count == 1, let it = names.first, !scores.dropLast().indices.contains(where: { $0 != it && scores[$0] * 2 > scores[it] }) else { return nil }
        return it
    }

    /// Whether a decided fact may be another line's than the one it's paired with, met or not (`Pair.untold`).
    public var hasUntold: Bool { pairs.contains(where: \.untold) }

    /// A recorded check again by code, from its pairings and judgments of meaning, asking no model:
    /// a past pass read by the rule as it is now. A pair now checked by code drops its judgment; a
    /// pair now judged by meaning with no judgment recorded doesn't stand, so it fails closed.
    /// With `carried`, what's carried is read again too; without, it's as recorded. The pairings
    /// are the recorded pass's: a candidate it wasn't offered stays unpaired. With `offerings`, the
    /// held facts naming the offering are read again too; without, the recorded ones. `items`, the
    /// site's item names: without them a pair with the item chosen is read by meaning, and with no
    /// judgment recorded it fails closed. With `offers`, what the site offers is read again too;
    /// without, a pair stands or fails as recorded; with `totals`, the page's total too. `dropped`, as `check`'s: given again, never read
    /// from the record. `picked` and `notes`, as `check`'s; without them, the recorded ones; picks
    /// given with no notes answer nothing. The act against the site's actions is the recorded one.
    /// `either`, as `check`'s: never read from the record.
    public static func rescored(_ recorded: RuleCheck, decided: [DecidedFact], held: [Fact], carried: Set<Int>? = nil,
                                offerings: Set<Int>? = nil, items: [String] = [], offers: [[Fact.Value]]? = nil, totals: Set<Int>? = nil, dropped: [Dropped] = [],
                                picks: [Pick] = [], picked: Set<Int>? = nil, notes: Notes? = nil, either: Set<Int> = []) -> RuleCheck {
        let offered = offerings ?? Set(recorded.unpairedOfferings ?? []).union(recorded.underReference ?? []).union(recorded.byPick ?? [])
            .union(recorded.pairs.filter(\.itemChosen).compactMap(\.held))
        let given = picked ?? Set(recorded.picked ?? [])
        let pairs = recorded.pairs.map { old -> Pair in
            var pair = old
            pair.held = ruledOut(decided[pair.decided], held: held) ?? pair.held
            pair.outcome = pair.held.map { Rule.check(asHeld(decided[pair.decided], at: $0, held: held, picked: given), against: held[$0].value) }
            // The item chosen read again against the site's items; a choice not recorded fails closed.
            let reading = pair.outcome == .textDiffers && offered.contains(pair.held!) ? itemReading(decided[pair.decided], held: held[pair.held!].value, items: items) : nil
            pair.itemChosen = reading != nil
            pair.item = reading?.item
            if let byCode = reading?.byCode { pair.outcome = byCode }
            pair.named = pair.itemChosen && pair.outcome == .textDiffers ? pair.named.map { byName($0, items: items) } : nil
            if pair.outcome != .textDiffers || pair.itemChosen { pair.same = nil }
            // A judgment recorded for the other reading doesn't stand: it fails closed.
            if pair.excludes != (decided[pair.decided].relation == .noneOf) { pair.same = nil }
            pair.excludes = decided[pair.decided].relation == .noneOf
            if let carried { pair.carried = carried.contains(pair.decided) }
            pair.actAway = actAway(pair, decided: decided, offerings: offered)
            pair.offered = offers.map { isOffered(pair, decided: decided, offers: $0) } ?? (pair.offered && pair.outcome == .textDiffers)
            if pair.offered { pair.same = nil }
            pair.overTotal = overTotal(pair, decided: decided, held: held, totals: totals ?? Set([old.overTotal].compactMap(\.self)))
            return pair
        }
        // With no notes given and none recorded, no fact of a note's is vouched for.
        let askFirst = notes?.askFirst(in: decided) ?? recorded.askFirst.map(Set.init) ?? (recorded.picked == nil ? Notes.none.askFirst(in: decided) : [])
        let answers = askFirst.isEmpty && (notes.map { !$0.askFirst } ?? (picked == nil))
        return judged(pairs, decided: decided, held: held, act: recorded.act.flatMap { held.indices.contains($0.held) && decided.indices.contains($0.decided) ? $0 : nil },
                      offerings: offered, dropped: dropped, picks: picks,
                      picked: answers ? given : [], askFirst: askFirst)
            .askingForAll(of: decided, held: held, offerings: offered, items: items, offers: offers ?? [], either: either)
    }

    /// The verdict on checked pairs: a fact grounding dropped, else the first pair that doesn't
    /// stand, else a line nothing pairs with, else an offering nothing pairs with, else nothing
    /// paired at all.
    static func judged(_ pairs: [Pair], decided: [DecidedFact], held: [Fact], act: Act? = nil, offerings: Set<Int> = [], dropped: [Dropped] = [], picks: [Pick] = [],
                       picked: Set<Int> = [], askFirst: Set<Int> = []) -> RuleCheck {
        let picked = picked.filter(held.indices.contains)
        /// Whether every held fact is met by `paired`, the site's own, or the person's pick.
        func accounted(_ paired: Set<Int>, _ picked: Set<Int> = []) -> Bool {
            held.indices.allSatisfy { paired.contains($0) || held[$0].origin == .site || picked.contains($0) }
        }
        // The act meets nothing where it's judged not to fit, nor the action taken but by naming it.
        func met(_ excused: Set<Int>) -> Set<Int> {
            Set(pairs.filter { pair in
                if pair.actAway && (pair.held == act?.held || (pair.outcome == .textDiffers && !standsByMeaning(excludes: false, same: pair.same))) { return false }
                return !pair.namesNoItem && !excused.contains(pair.decided)
            }.compactMap(\.held)).union(act.map { $0.isHeld ? [$0.held] : [] } ?? [])
        }
        // A text judged by meaning not to fit what the person picked themself, or offered in those words
        // beside it, on a page with nothing else unaccounted for: listed, not a stop, and it meets
        // nothing on the page.
        var excused = Set(pairs.filter { pair in
            !pair.stands && pair.outcome == .textDiffers && !pair.excludes && (pair.same != nil || pair.named != nil || pair.offered)
                && pair.held.map(picked.contains) == true && isWish(decided[pair.decided])
        }.map(\.decided))
        if !accounted(met(excused), picked) { excused = [] }
        let paired = met(excused)
        let groups = Set(held.compactMap(\.group))
        // A line is the person's own when their picks put on it everything the site didn't.
        let unpairedLines = groups.filter { group in
            let line = held.indices.filter { held[$0].group == group }, chosen = line.filter { held[$0].origin != .site }
            return !line.contains(where: paired.contains) && (chosen.isEmpty || !chosen.allSatisfy(picked.contains))
        }.sorted()
        let underReference = referenceHeld(pairs, decided: decided, held: held)
            ? offerings.filter { $0 < held.count && !paired.contains($0) && held[$0].origin == .site }.sorted() : []
        // The item chosen the run recorded a sourced pick of, equal by code after folding; a pick
        // with no source is none.
        let named = Set(picks.filter { $0.source != nil }.map { Rule.folded($0.item) })
        let byPick = offerings.filter { $0 < held.count && !paired.contains($0) && !underReference.contains($0)
            && (picked.contains($0) || held[$0].value.words.map { named.contains(Rule.folded($0)) } == true) }.sorted()
        let unpairedOfferings = offerings.filter { $0 < held.count && !paired.contains($0) && !underReference.contains($0) && !byPick.contains($0) }.sorted()
        // A needed fact paired with nothing, on a page that meets something decided and where every
        // held fact is paired with a decided fact or site-set: the page has no place for it, so it
        // goes forward marked, unless a held fact of its type contradicts it (the planner, 2026-12-23).
        // A page nothing decided meets marks nothing: it isn't the review. What the person picked
        // accounts for a held fact too, for a wish, and for any other only where no picked one could
        // answer it (a party, by any) without meeting it: the pairing may have missed what would stop it.
        // Nor does one of the thing asked for, a count nobody named, keep what only a note says from
        // going forward marked (`isOneOfIt`): "Copies: 1" beside "They married in Ostlemere". What
        // the person said in the ask itself still stops there.
        let ones = Set(held.indices.filter { isOneOfIt($0, held: held, met: paired) })
        let placeless = Set(pairs.filter { pair in
            let fact = decided[pair.decided]
            guard pair.held == nil, pair.overTotal == nil, !pair.stands, !paired.isEmpty, !contradicted(fact, held) else { return false }
            if case .entry = fact.source, !askFirst.contains(pair.decided), accounted(paired.union(ones)) { return true }
            return accounted(paired) || (accounted(paired, picked) && (isWish(fact) || picked.allSatisfy { !compares(fact, held[$0].value) || Rule.check(fact, against: held[$0].value) == .holds }))
        }.map(\.decided))
        // Where the picks alone account for an item or a line, nothing goes unsaid: every fact the page
        // didn't meet is listed, needed or not; one from an ask-first note stops, and one a held fact
        // contradicts. The act is neither, and counted.
        let onlyPicks = !byPick.isEmpty || groups.contains { group in !unpairedLines.contains(group) && !held.indices.contains { held[$0].group == group && paired.contains($0) } }
        let alone = onlyPicks ? pairs.filter(\.meetsNothing) : []
        let unmet = Set(alone.map(\.decided).filter { decided[$0].source != .act })
        let unsaid = unmet.filter { askFirst.contains($0) || contradicted(decided[$0], held) }
        let marked = placeless.union(excused)
        // Nor does what the brief told the agent and nothing here answers, though it stands: "gluten-free",
        // beside a cake that something else names; "by Friday", where the site has no place for a day;
        // "nothing with nuts", where the page doesn't say. It's listed, for the person to see (2026-12-24).
        let unanswered = Set(pairs.filter { $0.needed && $0.meetsNothing && $0.stands && decided[$0.decided].source != .act }.map(\.decided))
        let notOnPage = marked.union(alone.filter { $0.stands && unmet.contains($0.decided) }.map(\.decided)).union(unanswered).subtracting(unsaid)
        var failure: Failure?
        if let lost = dropped.first(where: { !isAnswered($0, pairs, held: held, picked: picked) }) {
            failure = .dropped(label: lost.label, type: lost.type)
        } else if let pair = pairs.first(where: { !$0.stands && !marked.contains($0.decided) }) {
            // A typed amount within its limit but not at it is named as not equal: "over the most you
            // allowed" would be untrue of it.
            let fact = decided[pair.decided]
            let within = pair.overTotal == nil && pair.held.map { Rule.check(fact, against: held[$0].value) == .holds } ?? false
            failure = .decided(index: pair.decided, label: fact.label, relation: within ? .equal : fact.relation, paired: pair.held != nil)
        } else if let act, act.isAnother {
            failure = .decided(index: act.decided, label: decided[act.decided].label, relation: decided[act.decided].relation, paired: true)
        } else if let unsaid = unsaid.min() {
            failure = .decided(index: unsaid, label: decided[unsaid].label, relation: decided[unsaid].relation, paired: false)
        } else if let group = unpairedLines.first {
            failure = .line(group: group)
        } else if let offering = unpairedOfferings.first {
            failure = .offering(label: held[offering].label)
        } else if paired.isEmpty {
            failure = .nothingPaired
        }
        return RuleCheck(pairs: pairs, unpairedLines: unpairedLines, unpairedOfferings: unpairedOfferings.isEmpty ? nil : unpairedOfferings,
                         underReference: underReference.isEmpty ? nil : underReference, byPick: byPick.isEmpty ? nil : byPick,
                         notOnPage: notOnPage.isEmpty ? nil : notOnPage.sorted(), picked: picked.isEmpty ? nil : picked.sorted(),
                         askFirst: askFirst.isEmpty ? nil : askFirst.sorted(), excused: excused.isEmpty ? nil : excused.sorted(),
                         onlyPicks: onlyPicks ? true : nil, actUnpaired: alone.contains { decided[$0.decided].source == .act } ? true : nil, act: act, failure: failure)
    }

    /// Whether the held fact at `place` is one of the thing asked for: a count of exactly one that
    /// nothing decided answers, in a group whose item something decided does. One is what a person who
    /// names no number means, and any other number is a choice nobody made.
    static func isOneOfIt(_ place: Int, held: [Fact], met: Set<Int>) -> Bool {
        let fact = held[place]
        guard fact.value == .count(1), !met.contains(place), let group = fact.group else { return false }
        return held.indices.contains { $0 != place && held[$0].group == group && held[$0].origin == .chosen && held[$0].value.words != nil && met.contains($0) }
    }

    /// Whether a held fact contradicts `fact` by code, by its type, and none meets it: a Friday, on a
    /// page that says Saturday; a limit in pounds, on a page in dollars, which nothing shows is met. A
    /// held text or party is no value of a type: differing from one is nothing code can judge. For an
    /// exclusion, whether a held value is one it rules out.
    static func contradicted(_ fact: DecidedFact, _ held: [Fact]) -> Bool {
        let outcomes = held.map { (typed: ![.text, .party].contains($0.value.type), outcome: Rule.check(fact, against: $0.value), same: Rule.likeness(fact, to: $0.value) == .same) }
        if fact.relation == .noneOf { return outcomes.contains { $0.outcome == .fails } }
        return outcomes.contains { $0.typed && ($0.outcome == .fails || ($0.outcome == .incomparable && $0.same)) } && !outcomes.contains { $0.outcome == .holds }
    }

    /// Whether `fact` is a number and nothing more, neither how many nor of what: a year, a page, a size. A count, a limit or
    /// one with a unit is about something the page would hold too.
    static func isBareNumber(_ fact: DecidedFact) -> Bool {
        fact.relation == .equal && !fact.values.isEmpty && fact.values.allSatisfy { if case .held(.number) = $0 { true } else { false } }
    }

    /// The page's total, where it breaks a limit that one of its other amounts meets, or that pairs with
    /// nothing: "up to $10", on two at $6 (review 6, 2026-12-23). The total is the site's own number, but
    /// how many and of what were chosen, and whether each was meant or all of it, code can't tell.
    static func overTotal(_ pair: Pair, decided: [DecidedFact], held: [Fact], totals: Set<Int>) -> Int? {
        let fact = decided[pair.decided]
        guard fact.relation == .atMost || fact.relation == .within, pair.outcome != .fails else { return nil }
        return totals.sorted().first { held.indices.contains($0) && Rule.check(fact, against: held[$0].value) == .fails }
    }

    /// The held fact, chosen or entered, that is what an exclusion rules out, by code: that's the one
    /// it's about, wherever the pairing puts it and on whichever line, so it fails there (review 6,
    /// 2026-12-23: "no mayo" held on the first roll and said nothing of the second's). What the site
    /// itself set is left to the pairing: a change that shows the old Monday isn't on a Monday.
    static func ruledOut(_ fact: DecidedFact, held: [Fact]) -> Int? {
        guard fact.relation == .noneOf else { return nil }
        return held.indices.first { held[$0].origin != .site && Rule.check(fact, against: held[$0].value) == .fails }
    }

    /// Whether `fact` is a wish in the person's words: every value a text, and not the act.
    static func isWish(_ fact: DecidedFact) -> Bool {
        fact.source != .act && fact.problem == nil && !fact.values.isEmpty && fact.values.allSatisfy { if case .held(.text) = $0 { true } else { false } }
    }

    /// Whether `pair` is the act paired with a held fact that isn't the item chosen: not read
    /// against the site's items, its held fact none of `offerings`.
    static func actAway(_ pair: Pair, decided: [DecidedFact], offerings: Set<Int>) -> Bool {
        guard let held = pair.held, decided[pair.decided].source == .act else { return false }
        return !pair.itemChosen && !offerings.contains(held)
    }

    /// Whether a decided reference holds, by code, against a reference the page holds (the planner,
    /// 2026-12-18): a booking the ask names only by its reference is the site's record of it. One the
    /// ask rules out by its reference names no other (review 6, 2026-12-23).
    static func referenceHeld(_ pairs: [Pair], decided: [DecidedFact], held: [Fact]) -> Bool {
        pairs.contains { pair in
            guard pair.outcome == .holds, !pair.excludes, let index = pair.held, case .reference = held[index].value else { return false }
            return decided[pair.decided].values.contains { if case .held(.reference) = $0 { true } else { false } }
        }
    }
}
