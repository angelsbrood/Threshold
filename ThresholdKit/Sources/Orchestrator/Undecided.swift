import Facts
import Foundation
import Local
import MockKit

/// The commitment's chosen facts nobody decided (milestone 9, C3; the person's yes to C2's fifth
/// question, 2026-12-18; the planner, 2026-12-23): the approval sheet marks each, so the person
/// approves knowing it. From the site's own record, the rule's pairs and the types: no word of a
/// page and no kind of site is named here.
public enum Undecided {
    /// The places in `held` of what was chosen or entered with more than one answer left open.
    ///
    /// The answers are the ones the site's record offers for the item on the page: its services, its
    /// option's values, its free times, each form question's choices, the reasons. An answer is left
    /// when code finds it allowed by everything decided about the facts it puts in the record, and
    /// alike in those the person picked. With another left beside the one held, the agent chose: a
    /// week leaves its days open and "after ten" its hours, though the rule holds on both. What the
    /// judgment of meaning matched to a decided text is decided whole; an exclusion decides only
    /// what code rules out by it, and the act decides nothing here.
    ///
    /// A number or words typed in a field have no answers listed, so anything paired with them
    /// decides them. Never marked: what the person picked on the phone (`picked`), a count of 1,
    /// what the site set, and what its record takes from the item, itself or the action: the rule
    /// already holds the item to a decided fact.
    public static func places(in held: [Fact], pairs: [RuleCheck.Pair], decided: [DecidedFact], picked: Set<Int> = [], spec: KitSpec, calendar: KitCalendar) -> [Int] {
        let pairs = pairs.filter { $0.held != nil && $0.stands && decided.indices.contains($0.decided) && decided[$0.decided].source != .act }
        let record = Record(spec: spec, calendar: calendar)
        // What the record takes from the item, the site or the action, which are no answer of a form.
        let given = Set(spec.commitment.filter { !$0.sources.isEmpty && $0.sources.allSatisfy(Record.isGiven) }.compactMap(\.label))

        /// Whether `answer`, the facts one answer puts in the record, is left open by what was decided
        /// about, and picked for, the facts at `places` it stands in for.
        func isLeft(_ answer: [Fact], for places: [Int]) -> Bool {
            answer.allSatisfy { fact in
                places.filter { held[$0].label == fact.label }.allSatisfy { place in
                    let alike = Record.alike(fact.value, held[place].value)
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
            guard fact.origin == .chosen || fact.origin == .entered, !given.contains(fact.label), !picked.contains(place), fact.value != .count(1) else { return false }
            // A basket's line is read alone; any other record is one choice's.
            let beside = held.indices.filter { !spec.holdsLines || held[$0].group == fact.group }
            guard let answers = record.choices(for: beside.map { held[$0] }).first(where: { $0.contains { $0.contains { $0.label == fact.label } } }) else {
                return !pairs.contains { $0.held == place && !$0.excludes }
            }
            return answers.contains { answer in
                answer.contains { $0.label == fact.label && !Record.alike($0.value, fact.value) } && isLeft(answer, for: beside)
            }
        }
    }

    /// The site's record, read for the answers it offers.
    private struct Record {
        let spec: KitSpec
        let calendar: KitCalendar

        func facts(_ offered: KitOffered) -> [Fact] { spec.offered(offered, calendar: calendar) }

        /// Each choice the site offers for the items `held` names (every item where it names none),
        /// as its answers' facts.
        func choices(for held: [Fact]) -> [[[Fact]]] {
            func holds(_ offered: KitOffered) -> Bool {
                let own = facts(offered)
                return !own.isEmpty && own.allSatisfy { fact in held.contains { $0.label == fact.label && Self.alike(fact.value, $0.value) } }
            }
            let named = spec.items.filter { holds(.item($0)) }, items = named.isEmpty ? spec.items : named
            let services = items.flatMap { item in (item.services ?? []).map { (item: item, service: $0) } }
            let chosen = services.filter { holds(.service($0.item, $0.service)) }
            let times = (chosen.isEmpty ? services : chosen).flatMap { item, service in
                (item.hours.map { hours in calendar.times(hours, minutes: service.minutes).filter { !calendar.takenAlready($0, item: item.id, service: service.id, hours: hours) } }) ?? []
            }
            let offered: [[KitOffered]] = [services.map { .service($0.item, $0.service) }, items.flatMap { item in (item.option?.values ?? []).map { .option(item, $0) } },
                                           times.map { .time($0) }, (spec.reasons?.reasons ?? []).map { .reason($0) }]
                + spec.questions.map { question in (question.choices ?? []).map { .answer(question, $0) } }
            return offered.map { $0.map(facts) }
        }

        /// Whether a source of the record's is the item, the site or the action.
        static func isGiven(_ source: String) -> Bool {
            source == "action" || source.hasPrefix("item.") || source.hasPrefix("site.") || ["line.name", "line.price", "lines.total"].contains(source)
        }

        /// Whether two values are one answer: a time stands as its start, as the record offers it.
        static func alike(_ a: Fact.Value, _ b: Fact.Value) -> Bool {
            if case .window(let from, _, _) = a, case .window(let other, _, _) = b { from == other } else { a == b }
        }
    }
}
