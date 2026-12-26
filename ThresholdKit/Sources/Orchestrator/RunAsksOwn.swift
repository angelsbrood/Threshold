import Facts
import Foundation
import Local
import MockKit
import Providers

/// What row 18 goes by where an agent told the ask's own words picks an option of the site's that home picked too (milestone 9, the sieve;
/// the planner, 2026-12-26): it asks where the words came from, not who picked. Nothing of it is made without the sieve, and then no
/// such pick is let off.
struct AsksOwn: Sendable, Equatable {
    /// An option of the site's that home picked from the ask alone.
    struct Option: Sendable, Equatable {
        /// The site's own label for the choice, and the field of its form that asks it.
        var label: String
        var field: String
        var words: String
        /// Where the judge that read today's brief left its line out for what it says of someone, how sure it was, and how sure the
        /// sieve's was of the words that went.
        var today: Double?
        var sieve: Double?

        /// How a report names it: by the label and the scores, never by the option.
        var note: String {
            label + (today.map { String(format: ": today's brief left it out, %.2f; the sieve let it go, ", $0) + (sieve.map { String(format: "%.2f", $0) } ?? "with no number") } ?? "")
        }
    }

    /// The lines of what an agent outside is told that are the ask's own, as they're sent.
    var lines: [String] = []
    var options: [Option] = []
    /// The words of what's decided from the ask alone, which such an option's own words may say.
    var words: [String] = []
}

extension RunBrief {
    /// `spec`: the site's, whose forms ask the choices.
    func asksOwn(on spec: KitSpec?) -> AsksOwn {
        guard let told, let outside else { return AsksOwn() }
        let sieve = switch told.first { case .whole: own?.goes; case .cut: own?.cutGoes; case .line, .site: told.went.compactMap(\.goes).min() }
        let fields = spec?.choiceFields ?? [:]
        return AsksOwn(lines: (told.first == .whole || told.first == .cut ? [told.line] : []) + told.went.map(\.line), options: asksOptions.compactMap { place in
            guard let field = fields[decided[place].label], let words = decided[place].values.first?.words else { return nil }
            let read = needs[place].read
            return AsksOwn.Option(label: decided[place].label, field: field, words: words, today: read?.answer == .words ? read?.words : nil, sieve: sieve)
        }, words: ofTheAsk + outside.ofTheAsk.filter { word in !isSaidElsewhere(word) })
    }

    /// The options of the site's that home picked from the ask alone, by place among the decided facts: the brief made with nothing from
    /// home picked the same one from the ask; no note answers the choice, was marked in it or says otherwise, nor did the person; nor
    /// is it kept back, but by the judge of a line of today's brief, which the sieve doesn't tell (`isKeptBack`).
    var asksOptions: [Int] {
        guard let made, let alone = outside?.made else { return [] }
        func isTheAsks(_ picks: SiteChoices.Decided, _ fact: DecidedFact) -> Bool {
            fact.source == .ask && fact.values.count == 1 && picks.facts.contains(fact) && picks.chosen.contains { $0.label == fact.label && $0.from == "ask" }
        }
        let byNotes = Set((home?.marked.filter { !$0.value.isEmpty }.keys).map(Array.init) ?? []).union(made.told.map(\.label)).union(made.otherwise.map(\.label))
        return decided.indices.filter { place in
            let fact = decided[place]
            return isTheAsks(made.picks, fact) && isTheAsks(alone.picks, fact) && !byNotes.contains(fact.label) && isTheAsksOwn(place)
        }
    }

    /// The words of what's decided from the ask alone.
    private var ofTheAsk: [String] { decided.indices.filter(isTheAsksOwn).flatMap { decided[$0].values.compactMap(\.words) } }
    /// Whether the fact at `place` is the ask's, with nothing from home that says the same, and not kept back.
    private func isTheAsksOwn(_ place: Int) -> Bool {
        decided[place].source == .ask && needs[place].atHome != true && !hanging.contains(place) && !isKeptBack(place)
            && !decided[place].values.compactMap(\.words).contains(where: isSaidElsewhere)
    }
    /// Whether a name kept at home, or a fact that isn't the ask's, says `word` or stands in it.
    private func isSaidElsewhere(_ word: String) -> Bool {
        let others = names + decided.filter { [.ask, .act, .routed].contains($0.source) == false }.flatMap { $0.values.compactMap(\.words) }
        return others.compactMap(Phrase.detail).contains { SentText(word).says($0) || SentText($0).says(word) }
    }

    /// Which options home picked from the ask the brief made with nothing from home picked too, for the report: by the site's own
    /// labels, never an option.
    var asksOptionsSaid: String? {
        guard let made, let alone = outside?.made else { return nil }
        let picked = made.picks.facts.filter { $0.source == .ask && decided.contains($0) }, same = picked.filter(alone.picks.facts.contains)
        guard !picked.isEmpty else { return nil }
        func named(_ facts: [DecidedFact]) -> String { facts.isEmpty ? "none" : "\(facts.count) (\(facts.map(\.label).joined(separator: ", ")))" }
        return "of the site's options picked from the ask, the brief made with nothing from home picked the same: \(named(same)); another, or none: \(named(picked.filter { !same.contains($0) }))"
    }
}
