import Fields
import Foundation

/// A choice the routed site's record says the person makes among the site's own options (milestone
/// 9, B1): a form's question with fixed answers, an item's option. The ask may name the option in
/// other words than the site's, which grounding by code can't find (P4: every other commitment the
/// rule let through by meaning differed from the right page by such an option, and B1 had decided
/// nothing for it). Its options come from the site's own record, never from code that names a site.
public struct SiteChoice: Sendable, Equatable, Codable {
    /// Its label in the site's record.
    public var label: String
    /// Each option's words, as the site shows them.
    public var options: [String]
    /// The value the site's record holds for each option, in the options' order.
    public var values: [Fact.Value]
    /// The site's own facts about the options, from its record: what an item holds of its sizes
    /// ("Feeds: Small 1, Medium 2, Large 4"). Read with the ask, they decide an option the ask
    /// names by what it needs, not by the option's words (the planner, 2026-12-17).
    public var facts: [SiteFact]

    /// A site fact about the options: its label, what it's about (an item's name), and its words.
    public struct SiteFact: Sendable, Equatable, Codable {
        public var label: String
        public var of: String
        public var words: String

        public init(label: String, of: String, words: String) {
            self.label = label
            self.of = of
            self.words = words
        }

        /// As the chooser reads it: "Weekly veg box, Feeds: Small 1, Medium 2, Large 4".
        public var line: String { (of.isEmpty ? "" : of + ", ") + label + ": " + words }
    }

    /// `values`, when the record holds an option as something other than its words; else each
    /// option's words as an option.
    public init(label: String, options: [String], values: [Fact.Value]? = nil, facts: [SiteFact] = []) {
        self.label = label
        self.options = options
        self.values = values ?? options.map(Fact.Value.option)
        self.facts = facts
    }
}

/// B1's choices: for each choice the routed site offers that no decided fact already names by one
/// of its options' words, the option the person's words pick, by `OptionChooser`'s scored choice
/// among the site's options plus none (the planner, 2026-12-17: one component with C3's outlined
/// runs). One call reads the ask, the notes the draw sent and the site's own facts about the
/// options together, and the pick names what it follows from: the ask, a note (its vault entry is
/// the decided fact's source) or a site fact (the source is the ask, read with the site's fact,
/// whose label is recorded). A pick that names no source is none (the planner's one call, after
/// P5: the ask's silence picked an option that says no need). Code checks that a pick is one of the
/// site's options and that a note it names was sent; it's kept as an `=` decided fact with its
/// record's value, its scores recorded beside it. None leaves the choice undecided: on an outlined
/// site C3's choice path asks the person.
public enum SiteChoices {
    /// One choice as it was decided: by which words, the option picked, and the scores. Indexes,
    /// labels and scores only, never an option's words.
    public struct Chosen: Sendable, Equatable, Codable {
        public var label: String
        /// The note the pick follows from (by index in the notes), nil for another source or for
        /// none.
        public var note: Int?
        /// The option picked, by index, or nil for none.
        public var picked: Int?
        public var scores: OptionChoice
        /// The requests it took: one in the one call (before it, the ask's and one for each note read).
        public var requests: Int
        /// The site fact the pick follows from, by its label; nil for another source or for none.
        public var fact: String? = nil
        /// Each source's probability, the ask's, each note's and each site fact's, and nothing
        /// given's; nil in a pass from before the one call.
        public var sources: [Double]? = nil
        public var unsourced: Double? = nil
        /// What came of judging the pick once more (`BriefFix.secondYes`); nil where nobody did.
        public var second: SecondYes? = nil

        /// For a none, why it goes down the choice path: "doubted" when the pick was judged once more and not let in, "tie" when the likeliest option is above
        /// none but short of a pick (the options split), else "silence" (nothing given says which,
        /// or the pick names no source). Nil for a pick.
        public var path: String? {
            guard picked == nil else { return nil }
            guard second == nil else { return "doubted" }
            guard let best = scores.options.max(), best > scores.none, best < OptionChoice.least else { return "silence" }
            return "tie"
        }

        /// The pick's source by kind: "ask", "note" or "site fact"; nil for none.
        public var from: String? {
            guard picked != nil else { return nil }
            return note != nil ? "note" : fact != nil ? "site fact" : "ask"
        }
    }

    /// The option a pick took, in the site's words, and the note it follows from, nil for the ask.
    public struct Option: Sendable, Equatable {
        public var words: String
        public var note: Int?

        public init(words: String, note: Int?) {
            self.words = words
            self.note = note
        }
    }

    public struct Decided: Sendable, Equatable {
        public var facts: [DecidedFact] = []
        /// Each of `facts`' option, in their order.
        public var options: [Option] = []
        public var chosen: [Chosen] = []
        /// Picks from a note with no vault entry behind it: dropped, as `Typed` drops such a fact.
        public var unplaced = 0
        public var requests: Int { chosen.map(\.requests).reduce(0, +) }

        public init(facts: [DecidedFact] = [], options: [Option] = [], chosen: [Chosen] = [], unplaced: Int = 0) {
            self.facts = facts
            self.options = options
            self.chosen = chosen
            self.unplaced = unplaced
        }
    }

    /// Whether a decided fact already names one of `choice`'s options by its words, folded. Words
    /// that another of the site's `choices` offers too (a form may ask yes or no twice) name an
    /// option of the choice whose label the fact has, and of no other: one yes never answers both
    /// (the planner, 2026-12-23).
    static func named(_ choice: SiteChoice, by decided: [DecidedFact], among choices: [SiteChoice]) -> Bool {
        decided.contains { !options(of: choice, namedBy: $0, among: choices).isEmpty }
    }

    /// The options of `choice` that `fact` names, by place (`named`).
    public static func options(of choice: SiteChoice, namedBy fact: DecidedFact, among choices: [SiteChoice]) -> [Int] {
        func offers(_ choice: SiteChoice, _ words: String) -> Bool { choice.options.contains { Rule.folded($0) == words } }
        let words = Set(fact.values.compactMap { value in if case .held(let held) = value { held.words.map(Rule.folded) } else { nil } })
        return choice.options.indices.filter { index in
            let option = Rule.folded(choice.options[index])
            return words.contains(option) && (choices.count { offers($0, option) } == 1 || Rule.folded(fact.label) == Rule.folded(choice.label))
        }
    }

    /// `decided`, each fact in no words that says exactly one of its own choice's options held as the
    /// site's record holds that option: a size the writer wrote as a number is the site's own "42", not
    /// a second fact beside a pick of it, which only words are seen to name (milestone 9, B2, after kestrel-run-a2, where the brief left
    /// out one of the two and was refused for holding the other). Its own choice is the one with its
    /// label, and saying is its line's words (`FactLines`), both equal after folding.
    public static func asOffered(_ decided: [DecidedFact], by choices: [SiteChoice]) -> [DecidedFact] {
        decided.map { fact in
            guard fact.relation == .equal, fact.values.compactMap(\.words).isEmpty, let choice = choices.first(where: { Rule.folded($0.label) == Rule.folded(fact.label) }),
                  choice.options.count == choice.values.count,
                  let place = choice.options.firstIndex(where: { Rule.folded($0) == Rule.folded(FactLines.said(fact)) }) else { return fact }
            var fact = fact
            fact.values = [.held(choice.values[place])]
            return fact
        }
    }

    /// The choices `choices` the person's words decide. `entries[i]` is the vault entry behind
    /// note i, `granted` the notes a grant gave; `decided` the facts already written, grounded and typed.
    public static func decide(_ choices: [SiteChoice], ask: String, notes: [String], entries: [UUID], granted: Set<Int> = [], decided: [DecidedFact],
                              chooser: any OptionChooser) async throws -> Decided {
        var made = Decided()
        for choice in choices where !choice.options.isEmpty && choice.options.count == choice.values.count && !named(choice, by: decided, among: choices) {
            let request = OptionRequest(ask: ask, question: choice.label, options: choice.options, notes: notes, facts: choice.facts.map(\.line))
            let answer = try await chooser.choose(request)
            var chosen = Chosen(label: choice.label, note: nil, picked: nil, scores: answer.scores, requests: 1, sources: answer.sources,
                                unsourced: answer.unsourced, second: answer.second)
            // Code checks the pick: one of the site's options, from a source that was given.
            if let picked = answer.picked, choice.options.indices.contains(picked), let named = answer.source,
               answer.sources.count == 1 + notes.count + choice.facts.count {
                chosen.picked = picked
                if named > notes.count {
                    chosen.fact = choice.facts[named - 1 - notes.count].label
                } else if named > 0 {
                    chosen.note = named - 1
                }
            }
            made.chosen.append(chosen)
            guard let picked = chosen.picked else { continue }
            guard let source = Typed.source(chosen.note, entries: entries, granted: granted) else { made.unplaced += 1; continue }
            let fact = DecidedFact(choice.label, .equal, values: [.held(choice.values[picked])], source: source)
            guard fact.problem == nil else { made.unplaced += 1; continue }
            made.facts.append(fact)
            made.options.append(Option(words: choice.options[picked], note: chosen.note))
        }
        return made
    }
}
