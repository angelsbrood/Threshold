import Facts
import Foundation
import Local
import MockKit

/// The commitment's chosen facts nobody decided (milestone 9, C3; the person's yes to C2's fifth
/// question, 2026-12-18; the planner, 2026-12-23): the approval sheet marks each, so the person
/// approves knowing it. From the site's own record, the rule's pairs and the types: no word of a
/// page and no kind of site is named here.
public enum Undecided {
    /// The sheet's marks: the places nobody decided, and those a note of the person's did. A fact has
    /// one mark: one a note leaves open is still nobody's.
    public static func marks(in held: [Fact], pairs: [RuleCheck.Pair], act: RuleCheck.Act? = nil, decided: [DecidedFact], picked: Set<Int> = [], byRole: Bool = false,
                             timesGiven: Set<Int>? = nil, spec: KitSpec, calendar: KitCalendar) -> (undecided: [Int], noted: [Int]) {
        let pairs = timesGiven == nil ? pairs : pairs + saidOnce(in: held, pairs: pairs, decided: decided)
        let undecided = places(in: held, pairs: pairs, act: act, decided: decided, picked: picked, byRole: byRole, timesGiven: timesGiven, spec: spec, calendar: calendar)
        let noted = noted(in: held, pairs: pairs, decided: decided, picked: picked, byRole: byRole, spec: spec)
        return (undecided, noted.filter { !undecided.contains($0) })
    }

    /// The places in `held` of what was chosen or entered with more than one answer left open.
    ///
    /// The answers are the ones the site's record offers for the item on the page: its services, its
    /// option's values, its free times, each form question's choices, the reasons. An answer is left
    /// when code finds it allowed by everything decided about the facts it puts in the record, and
    /// alike in those the person picked. With another left beside the one held, the agent chose: a
    /// week leaves its days open and "after ten" its hours, though the rule holds on both. What the
    /// judgment of meaning matched to a decided text is decided whole; an exclusion decides only
    /// what code rules out by it, and the act decides nothing but the action.
    ///
    /// A number or words typed in a field have no answers listed, so anything paired with them
    /// decides them. Never marked: what the person picked on the phone (`picked`), a count of 1,
    /// what the site set, and what its record takes from the item or itself: the rule already holds
    /// the item to a decided fact.
    ///
    /// The action taken is held to what was asked for by `act` alone (review 6, 2026-12-23): it's marked
    /// unless the act names it, or something else decided stands on it.
    ///
    /// But for one: `byRole`, the ask says who it's with only by what they are to the person ("my
    /// plumber"; B2, the planner, 2026-12-22). The rule can't tell theirs from a stranger who is one
    /// too, so whoever the record names is marked, whether the agent picked them or the site is
    /// theirs alone, unless the person picked them or their own words or a note (`noted`) name them,
    /// equal by code.
    ///
    /// `timesGiven`, with a reader of the last page (the switch `understand`; the planner, 2026-12-25): the
    /// days and times the person picked or their calendar gave. Any other that nothing decided stands on is
    /// marked too, though the site left the agent no second one: the person never gave it either. Nil, as
    /// without the switch: one with no other left isn't marked.
    ///
    /// With a reader a page goes on that the rule can't tell about, and "chosen for you" has to be true there
    /// too (the planner, 2026-12-25): what a decided fact is paired with, where the rule can't tell whether
    /// it's met, isn't marked. "Four balls" beside the page's 4 is the person's own. A day or a time is, all
    /// the same, and words that name one: whatever was said of it, nobody gave the very one. So is a day or a
    /// time that words were judged to mean and that they don't name (`isOpen`): "first thing" beside 09:00.
    public static func places(in held: [Fact], pairs: [RuleCheck.Pair], act: RuleCheck.Act? = nil, decided: [DecidedFact], picked: Set<Int> = [], byRole: Bool = false,
                              timesGiven: Set<Int>? = nil, spec: KitSpec, calendar: KitCalendar) -> [Int] {
        let unclear = timesGiven == nil ? [] : Self.unclear(pairs, decided: decided)
        let pairs = pairs.filter { $0.held != nil && $0.stands && decided.indices.contains($0.decided) && decided[$0.decided].source != .act && !(timesGiven != nil && isOpen($0, held: held, decided: decided)) }
        let record = SiteAnswers(spec: spec, calendar: calendar)
        // What the record takes from the item, the site or the action, which are no answer of a form.
        let given = given(spec), action = spec.actionHeld(in: held)?.held

        // Who it's with, where neither the person nor a note of theirs says.
        let unnamed = byRole ? whom(in: held, pairs: pairs, decided: decided, picked: picked, spec: spec).filter { !$0.noted }.map(\.place) : []

        /// Whether `answer`, the facts one answer puts in the record, is left open by what was decided
        /// about, and picked for, the facts at `places` it stands in for.
        func isLeft(_ answer: [Fact], for places: [Int]) -> Bool {
            answer.allSatisfy { fact in
                places.filter { held[$0].label == fact.label }.allSatisfy { place in
                    let alike = SiteAnswers.alike(fact.value, held[place].value)
                    guard !picked.contains(place) else { return alike }
                    return pairs.filter { $0.held == place }.allSatisfy { pair in
                        let outcome = Rule.check(decided[pair.decided], against: fact.value)
                        return pair.excludes ? outcome != .fails : pair.outcome == .textDiffers ? alike : outcome == .holds
                    }
                }
            }
        }

        return held.indices.filter { place in
            let fact = held[place]
            if unnamed.contains(place) { return true }
            if place == action { return fact.origin != .site && !picked.contains(place) && !(act?.held == place && act?.isHeld == true) && !pairs.contains { $0.held == place && !$0.excludes } }
            guard fact.origin == .chosen || fact.origin == .entered, !given.contains(fact.label), !picked.contains(place), fact.value != .count(1) else { return false }
            if let timesGiven, isWhen(fact), !timesGiven.contains(place), !pairs.contains(where: { $0.held == place && !$0.excludes }) { return true }
            if unclear.contains(place), !fact.saysWhen { return false }
            let beside = record.beside(place, in: held)
            guard let answers = record.choices(for: beside.map { held[$0] }).first(where: { $0.contains { $0.contains { $0.label == fact.label } } }) else {
                return !pairs.contains { $0.held == place && !$0.excludes }
            }
            return answers.contains { answer in
                answer.contains { $0.label == fact.label && !SiteAnswers.alike($0.value, fact.value) } && isLeft(answer, for: beside)
            }
        }
    }

    /// The days and times in `held` nobody gave that `marks` leaves out (milestone 9, the switch
    /// `understand`; the planner, 2026-12-25): the agent chose or typed it, nothing decided stands on it,
    /// and it isn't theirs, picked on the phone or given by their own calendar. Worked out from the pairs and the types alone, apart from `places`,
    /// so a mark lost there is found here. Never one the record takes from the item, which the person's ask
    /// is held to by its item.
    static func unmarkedTimes(in held: [Fact], pairs: [RuleCheck.Pair], decided: [DecidedFact], theirs: Set<Int> = [], marks: Set<Int>, spec: KitSpec) -> [Int] {
        let given = given(spec)
        return held.indices.filter { place in
            let fact = held[place]
            guard isWhen(fact), fact.origin == .chosen || fact.origin == .entered, !theirs.contains(place), !marks.contains(place), !given.contains(fact.label) else { return false }
            return !pairs.contains { $0.held == place && $0.stands && !$0.excludes && decided.indices.contains($0.decided) && decided[$0.decided].source != .act && !isOpen($0, held: held, decided: decided) }
        }
    }

    /// The places in `held` of what one of the person's notes decided, which the sheet marks as from
    /// their note (B2 and C3; the planner, 2026-12-23): a note about the person can decide a size
    /// that's for somebody else, and they approve knowing where it came from.
    ///
    /// A note decided a fact when it stands on a decided fact of the note's, by code or by the
    /// judgment of meaning, and on none from the ask or from the person's own pick or answer on the
    /// phone. A note that only rules something out decides nothing here, and neither does an act the
    /// rule kept apart from the fact. Never what the site itself set, but for a party, as the phone
    /// marks no other.
    ///
    /// `byRole`, who it's with is held to more, as in `places`: the note's words are the whole name,
    /// equal by code, and the site has no other of it.
    public static func noted(in held: [Fact], pairs: [RuleCheck.Pair], decided: [DecidedFact], picked: Set<Int> = [], byRole: Bool = false,
                             spec: KitSpec) -> [Int] {
        let whom = byRole ? whom(in: held, pairs: pairs, decided: decided, picked: picked, spec: spec) : []
        return held.indices.filter { place in
            guard !picked.contains(place), held[place].origin != .site || held[place].value.type == .party else { return false }
            if let who = whom.first(where: { $0.place == place }) { return who.noted }
            let sources = pairs.filter { $0.held == place && $0.stands && !$0.excludes && !$0.actAway && !$0.namesNoItem && decided.indices.contains($0.decided) }
                .map { decided[$0.decided].source }
            return sources.contains(where: \.isNote) && !sources.contains { $0 == .ask || $0 == .act || $0 == .person }
        }
    }

    /// Whether a pair says what the person wants of a line: not an exclusion, which leaves the rest to be
    /// chosen, and not the act.
    private static func says(_ pair: RuleCheck.Pair, _ decided: [DecidedFact]) -> Bool {
        !pair.excludes && decided.indices.contains(pair.decided) && decided[pair.decided].source != .act
    }

    /// The places something decided is paired with where the rule can't tell whether they meet it: neither
    /// met nor shown to be another value.
    private static func unclear(_ pairs: [RuleCheck.Pair], decided: [DecidedFact]) -> Set<Int> {
        Set(pairs.filter { !$0.stands && $0.outcome != .fails && says($0, decided) }.compactMap(\.held))
    }

    /// What was said once may be so of several lines of one kind: "digital scans of" three records. The rule
    /// pairs a decided fact with one of them; here it's paired as well with each fact of the same label in
    /// another group that no decided fact has for its own. One with the same value is as the first is; one
    /// with another is read by code alone, since the judgment of meaning read the first one's. Never a day
    /// or a time: said of one line, it may not be meant for another.
    private static func saidOnce(in held: [Fact], pairs: [RuleCheck.Pair], decided: [DecidedFact]) -> [RuleCheck.Pair] {
        let said = pairs.filter { says($0, decided) }, own = Set(said.compactMap(\.held))
        return said.flatMap { pair -> [RuleCheck.Pair] in
            guard let first = pair.held, held[first].group != nil, !isWhen(held[first]) else { return [] }
            return held.indices.filter { !own.contains($0) && held[$0].label == held[first].label && held[$0].group != nil && held[$0].group != held[first].group }.map { place in
                guard SiteAnswers.alike(held[place].value, held[first].value) else {
                    return RuleCheck.Pair(decided: pair.decided, held: place, outcome: Rule.check(decided[pair.decided], against: held[place].value), needed: pair.needed)
                }
                var same = pair
                same.held = place
                return same
            }
        }
    }

    /// Whether a pair leaves the day or the time it's paired with open: words the judgment of meaning matched
    /// to it, which name no such day or hour themselves.
    private static func isOpen(_ pair: RuleCheck.Pair, held: [Fact], decided: [DecidedFact]) -> Bool {
        guard pair.outcome == .textDiffers, let place = pair.held, isWhen(held[place]) else { return false }
        return !decided[pair.decided].names(held[place].value)
    }

    /// Whether it's a day or a time, an appointment's window among them.
    private static func isWhen(_ fact: Fact) -> Bool { [.date, .time, .window].contains(fact.value.type) }

    /// The labels of what the record takes from the item, the site or the action.
    private static func given(_ spec: KitSpec) -> Set<String> {
        Set(spec.commitment.filter { !$0.sources.isEmpty && $0.sources.allSatisfy(SiteAnswers.isGiven) }.compactMap(\.label))
    }

    /// Who the commitment is with, the party its record takes from the item or the site, where the
    /// person neither picked them nor named them in the ask: each by its place, and whether a note
    /// names them.
    private static func whom(in held: [Fact], pairs: [RuleCheck.Pair], decided: [DecidedFact], picked: Set<Int>, spec: KitSpec) -> [(place: Int, noted: Bool)] {
        let given = given(spec)
        return held.indices.compactMap { place in
            guard given.contains(held[place].label), held[place].value.type == .party, !picked.contains(place) else { return nil }
            let named = pairs.filter { $0.held == place && !$0.excludes && $0.outcome == .holds && decided.indices.contains($0.decided) }.map { decided[$0.decided].source }
            // Their own words, or their answer on the phone before the run.
            guard !named.contains(.ask), !named.contains(.person) else { return nil }
            let alike = spec.items.count { held[place].value.words.map(Rule.folded) == Rule.folded($0.name) }
            return (place, alike < 2 && named.contains(where: \.isNote))
        }
    }
}

private extension DecidedFact.Source {
    /// Whether it's one of the person's notes, ask-first or not.
    var isNote: Bool { if case .entry = self { true } else { false } }
}
