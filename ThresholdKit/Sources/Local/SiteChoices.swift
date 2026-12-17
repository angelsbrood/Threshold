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

    /// `values`, when the record holds an option as something other than its words; else each
    /// option's words as an option.
    public init(label: String, options: [String], values: [Fact.Value]? = nil) {
        self.label = label
        self.options = options
        self.values = values ?? options.map(Fact.Value.option)
    }
}

/// B1's choices: for each choice the routed site offers that no decided fact already names by one
/// of its options' words, the option the person's words pick, by `OptionChooser`'s scored choice
/// among the site's options plus none (the planner, 2026-12-17: one component with C3's outlined
/// runs). The ask is read first; when it picks none, each note in turn, so a fact a note decides
/// keeps that note's entry as its source. A pick is one of the site's options by construction, kept
/// as an `=` decided fact with its record's value, and its scores are recorded beside it. None
/// leaves the choice undecided: on an outlined site C3's choice path asks the person.
public enum SiteChoices {
    /// One choice as it was decided: by which words, the option picked, and the scores of the
    /// last request. Indexes and scores only, never an option's words.
    public struct Chosen: Sendable, Equatable, Codable {
        public var label: String
        /// The note whose words picked it (by index in the notes), nil for the ask's own words or
        /// for none.
        public var note: Int?
        /// The option picked, by index, or nil for none.
        public var picked: Int?
        public var scores: OptionChoice
        /// The requests it took: the ask's, then one for each note read.
        public var requests: Int
    }

    public struct Decided: Sendable, Equatable {
        public var facts: [DecidedFact] = []
        public var chosen: [Chosen] = []
        /// Picks from a note with no vault entry behind it: dropped, as `Typed` drops such a fact.
        public var unplaced = 0
        public var requests: Int { chosen.map(\.requests).reduce(0, +) }
    }

    /// Whether a decided fact already names one of `choice`'s options by its words, folded.
    static func named(_ choice: SiteChoice, by decided: [DecidedFact]) -> Bool {
        let options = Set(choice.options.map(Rule.folded))
        return decided.contains { fact in
            fact.values.contains { value in
                guard case .held(let held) = value, let words = held.words else { return false }
                return options.contains(Rule.folded(words))
            }
        }
    }

    /// The choices `choices` the person's words decide. `entries[i]` is the vault entry behind
    /// note i; `decided` the facts already written, grounded and typed.
    public static func decide(_ choices: [SiteChoice], ask: String, notes: [String], entries: [UUID], decided: [DecidedFact],
                              chooser: any OptionChooser) async throws -> Decided {
        var made = Decided()
        for choice in choices where !choice.options.isEmpty && choice.options.count == choice.values.count && !named(choice, by: decided) {
            var scores = try await chooser.choose(ask: ask, question: choice.label, options: choice.options)
            var chosen = Chosen(label: choice.label, note: nil, picked: scores.picked, scores: scores, requests: 1)
            if chosen.picked == nil {
                for (index, note) in notes.enumerated() {
                    scores = try await chooser.choose(ask: ask + "\n" + note, question: choice.label, options: choice.options)
                    chosen.requests += 1
                    chosen.scores = scores
                    if let picked = scores.picked {
                        chosen.picked = picked
                        chosen.note = index
                        break
                    }
                }
            }
            made.chosen.append(chosen)
            guard let picked = chosen.picked else { continue }
            let source: DecidedFact.Source
            if let note = chosen.note {
                guard entries.indices.contains(note) else { made.unplaced += 1; continue }
                source = .entry(entries[note])
            } else {
                source = .ask
            }
            let fact = DecidedFact(choice.label, .equal, values: [.held(choice.values[picked])], source: source)
            if fact.problem == nil { made.facts.append(fact) } else { made.unplaced += 1 }
        }
        return made
    }
}
