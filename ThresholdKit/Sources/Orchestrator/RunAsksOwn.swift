import Facts
import Fields
import Foundation
import Local
import MockKit
import Providers

/// What row 18 goes by where an agent told the ask's own words picks an option of the site's that home picked too (milestone 9, the sieve;
/// the planner, 2026-12-26): it asks where the words came from, not who picked. Nothing of it is made without the sieve, and then no
/// such pick is let off.
struct AsksOwn: Sendable, Equatable {
    /// An option of the site's that home picked from the ask alone, or from a note where a detail of the ask's that was told says the same.
    struct Option: Sendable, Equatable {
        /// The site's own label for the choice, and the field of its form that asks it.
        var label: String
        var field: String
        var words: String
        /// Where the judge that read today's brief left its line out for what it says of someone, how sure it was, and how sure the
        /// sieve's was of the words that went.
        var today: Double?
        var sieve: Double?
        /// Whether home picked it from a note (`RunBrief.toldOptions`).
        var isNotes = false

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
        let fields = spec?.choiceFields ?? [:], noted = toldOptions
        return AsksOwn(lines: (told.first == .whole || told.first == .cut ? [told.line] : []) + told.went.map(\.line), options: (asksOptions + noted).compactMap { place in
            guard let field = fields[decided[place].label], let words = decided[place].values.first?.words else { return nil }
            let read = needs[place].read
            return AsksOwn.Option(label: decided[place].label, field: field, words: words, today: read?.answer == .words ? read?.words : nil, sieve: sieve, isNotes: noted.contains(place))
        }, words: ofTheAsk + outside.ofTheAsk.filter { word in !isSaidElsewhere(word, but: nil) })
    }

    /// The options of the site's that home picked from the ask alone, by place among the decided facts: the brief made with nothing from
    /// home picked the same one from the ask; no note answers the choice, was marked in it or says otherwise, nor did the person; nor
    /// is it kept back, but by the judge of a line of today's brief, which the sieve doesn't tell (`isKeptBack`).
    var asksOptions: [Int] {
        guard let made, let alone = outside?.made else { return [] }
        func isTheAsks(_ picks: SiteChoices.Decided, _ fact: DecidedFact) -> Bool {
            fact.source == .ask && fact.values.count == 1 && picks.facts.contains(fact) && picks.chosen.contains { $0.label == fact.label && $0.from == "ask" }
        }
        let byNotes = byNotes(made)
        return decided.indices.filter { place in
            let fact = decided[place]
            return isTheAsks(made.picks, fact) && isTheAsks(alone.picks, fact) && !byNotes.contains(fact.label) && isTheAsksOwn(place)
        }
    }

    /// Those that home picked from a note and that say what a detail of the ask's says, the very same day or the very same words, where the
    /// agent outside was told that detail on purpose, in the ask's own words (the planner, 2026-12-27, after pellmere-courier-a3: "this
    /// Friday" was told, and the paper of that Friday picked by a note). Held to the rest as those are; what the requests told of it is the log's to say.
    var toldOptions: [Int] {
        guard let made, let told, let outside else { return [] }
        // In the ask's own first line stands what the ask says; an option a model picked of it only where its words do.
        let picks = outside.made?.picks.facts ?? []
        func isInTheFirstLine(_ fact: DecidedFact, _ place: Int) -> Bool {
            [.whole, .cut].contains(told.first) && told.says(fact, at: place) && (!picks.contains(fact) || fact.values.compactMap(\.words).allSatisfy { BoxPicks.stands($0, in: told.line) })
        }
        let its = outside.decided.indices.filter { place in
            let fact = outside.decided[place]
            return fact.source == .ask && (told.went.contains { $0.place == place } || isInTheFirstLine(fact, place))
        }.map { outside.decided[$0] }
        return decided.indices.filter { place in
            let fact = decided[place]
            guard fact.source.isANote, fact.values.count == 1, let option = fact.values[0].words, made.picks.facts.contains(fact) else { return false }
            return its.contains { Self.saysJust(option, $0) } && !byNotes(made).contains(fact.label) && needs[place].atHome != true && !hanging.contains(place) && !isKeptBack(place)
                && !isSaidElsewhere(option, but: place)
        }
    }
    /// Whether an option says what `fact` says and nothing more: its very words, or its day, however either is written.
    static func saysJust(_ option: String, _ fact: DecidedFact) -> Bool {
        guard fact.relation == .equal, fact.values.count == 1, case .held(let value) = fact.values[0] else { return false }
        guard case .date(let day) = value else { return value.words.map { Rule.folded($0) == Rule.folded(option) } ?? false }
        let calendar = Grounding.calendar
        guard let date = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) else { return false }
        return Set(Grounding.words(option)).isSubset(of: Grounding.words(Grounding.day(date)))
            && BoxPicks.says(option, .text(String(format: "%04d-%02d-%02d", day.year, day.month, day.day)), of: FormBox("", .day), today: date, calendar: calendar)
    }
    /// The choices a note had a say in beside the pick itself: one was marked in it, answers it or says otherwise.
    private func byNotes(_ made: Decided) -> Set<String> {
        Set((home?.marked.filter { !$0.value.isEmpty }.keys).map(Array.init) ?? []).union(made.told.map(\.label)).union(made.otherwise.map(\.label))
    }

    /// The words of what's decided from the ask alone.
    private var ofTheAsk: [String] { decided.indices.filter(isTheAsksOwn).flatMap { decided[$0].values.compactMap(\.words) } }
    /// Whether the fact at `place` is the ask's, with nothing from home that says the same, and not kept back.
    private func isTheAsksOwn(_ place: Int) -> Bool {
        decided[place].source == .ask && needs[place].atHome != true && !hanging.contains(place) && !isKeptBack(place)
            && !decided[place].values.compactMap(\.words).contains { isSaidElsewhere($0, but: nil) }
    }
    /// Whether a name kept at home, or a fact that isn't the ask's, says `word` or stands in it; `but` the fact at that place.
    private func isSaidElsewhere(_ word: String, but place: Int?) -> Bool {
        let others = names + decided.indices.filter { $0 != place && [.ask, .act, .routed].contains(decided[$0].source) == false }.flatMap { decided[$0].values.compactMap(\.words) }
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
