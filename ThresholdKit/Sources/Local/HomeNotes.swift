import Fields
import Foundation
import Household

// Milestone 9, B2 (notes first, then ask; the planner, 2026-12-22): the draw sends few notes, so one
// that stayed at home may point to an answer to a site's choice it left open. The Mac reads those too,
// and marks that answer in the question on the phone. It never decides (the planner, 2026-12-23, after
// two wrong picks on 40 fresh asks): only the person's tap does, and no note's words are added to the brief.

/// The household's notes a choice left open may be read against: those the draw left at home, the
/// plain ones apart from the ask-first ones. An ask-first note never sways what a plain one marks,
/// because no read is given both.
public struct HomeNotes: Sendable, Equatable {
    public struct Note: Sendable, Equatable, Identifiable {
        public var id: UUID
        public var words: String

        public init(id: UUID, words: String) {
            self.id = id
            self.words = words
        }
    }

    public var plain: [Note]
    public var askFirst: [Note]

    public init(plain: [Note] = [], askFirst: [Note] = []) {
        self.plain = plain
        self.askFirst = askFirst
    }
}

extension Draw {
    /// The notes left at home a choice may be read against. Never one the person turned down in
    /// this task (an ask-first note they refused, one of two that disagreed), nor one of a kind
    /// that never goes in a brief as it is. Under `ask-alone`, those drawn for the errand are among them.
    public func home(_ compartment: Compartment) -> HomeNotes {
        let asked = Set(question.sensitive + question.contradictions.flatMap { $0 }).subtracting(atHome)
        let left = compartment.entries.filter { destination($0.id) != .brief && !asked.contains($0.id) && DrawRules.readsAtHome($0.kind) }
        func notes(_ entries: [Compartment.Entry]) -> [HomeNotes.Note] { entries.map { HomeNotes.Note(id: $0.id, words: DrawRules.note($0)) } }
        return HomeNotes(plain: notes(left.filter { !$0.sensitive }), askFirst: notes(left.filter(\.sensitive)))
    }
}

extension DrawRules {
    /// Whether a choice may be read against a note of `kind` left at home: people, places and
    /// deliveries never go in a brief, and an occasion goes only as the days until it.
    static func readsAtHome(_ kind: ContextEntry.Kind) -> Bool {
        switch kind {
        case .person, .place, .delivery, .occasion: false
        case .size, .preference, .avoid, .health, .circumstance, .note: true
        }
    }
}

extension SiteChoices {
    /// The answer a note at home points to: by the choice's label and the option's index, with the
    /// note's id. It decides nothing: the phone marks it.
    public struct Marked: Sendable, Equatable {
        public var label: String
        public var option: Int
        public var entry: UUID
    }

    /// One read of one choice against notes left at home: a pick counts only when it names one of
    /// them, since the first read had the ask and the site's facts already.
    static func read(_ choice: SiteChoice, ask: String, notes: [HomeNotes.Note], chooser: any OptionChooser) async throws -> (option: Int, note: Int)? {
        let answer = try await chooser.choose(OptionRequest(ask: ask, question: choice.label, options: choice.options, notes: notes.map(\.words), facts: choice.facts.map(\.line)))
        guard let option = answer.picked, choice.options.indices.contains(option), choice.options.count == choice.values.count,
              answer.sources.count == 1 + notes.count + choice.facts.count, let source = answer.source, (1...notes.count).contains(source) else { return nil }
        return (option, source - 1)
    }

    /// A choice a note's written fact answers one way and the ask's own words another: the options'
    /// words, since the item it's of isn't settled yet, and the note's entry.
    public struct Otherwise: Sendable, Equatable {
        public var label: String
        public var note: String
        public var ask: String
        public var entry: UUID
    }

    /// Of `choices`, those where the ask says otherwise than a note's fact in `decided` (the planner,
    /// 2026-12-23, after mossbank-chemist-a2: the writer took a note's scent where the ask named the
    /// other, and a choice a written fact names is read no further). Another fact of the ask's own
    /// says so by code; with none, the ask alone is read, no note beside it, and only a pick from its
    /// words counts. It decides nothing: the person says which.
    public static func otherwise(_ choices: [SiteChoice], ask: String, decided: [DecidedFact], chooser: any OptionChooser) async throws -> (found: [Otherwise], requests: Int) {
        var found: [Otherwise] = [], requests = 0
        for choice in choices where choice.options.count > 1 {
            func named(_ fact: DecidedFact) -> Int? { fact.relation == .equal ? options(of: choice, namedBy: fact, among: choices).first : nil }
            let noted = decided.lazy.compactMap { fact -> (option: Int, entry: UUID)? in
                guard case .entry(let entry) = fact.source, let option = named(fact) else { return nil }
                return (option, entry)
            }.first
            guard let noted else { continue }
            let said: Int?
            if let written = decided.lazy.filter({ $0.source == .ask }).compactMap(named).first {
                said = written
            } else {
                requests += 1
                let answer = try await chooser.choose(OptionRequest(ask: ask, question: choice.label, options: choice.options, notes: [], facts: choice.facts.map(\.line)))
                said = answer.source == 0 ? answer.picked : nil
            }
            guard let said, choice.options.indices.contains(said), said != noted.option else { continue }
            found.append(Otherwise(label: choice.label, note: choice.options[noted.option], ask: choice.options[said], entry: noted.entry))
        }
        return (found, requests)
    }

    /// What the notes left at home point to, read after `made`'s first read: the plain ones for each
    /// choice nothing decided, and, in a read of their own, the ask-first ones for each such choice
    /// and each a sent note decided. It never decides. A choice's answers come each once, the plain
    /// note's first; for one a sent note decided, only an answer that says otherwise.
    public static func marks(_ made: Decided, choices: [SiteChoice], ask: String, notes: HomeNotes, chooser: any OptionChooser) async throws -> (marked: [Marked], requests: Int) {
        var marks: [Marked] = [], requests = 0
        for chosen in made.chosen {
            guard let choice = choices.first(where: { $0.label == chosen.label }), !choice.options.isEmpty else { continue }
            let decided = made.facts.first { $0.label == choice.label }
            // The ask's own words, or the site's facts, decided it: they win, and nothing more is read.
            if let decided, case .entry = decided.source {} else if decided != nil { continue }
            var said = Set(choice.values.indices.filter { decided?.values == [.held(choice.values[$0])] })
            for group in [decided == nil ? notes.plain : [], notes.askFirst] where !group.isEmpty {
                requests += 1
                guard let pick = try await read(choice, ask: ask, notes: group, chooser: chooser), said.insert(pick.option).inserted else { continue }
                marks.append(Marked(label: choice.label, option: pick.option, entry: group[pick.note].id))
            }
        }
        return (marks, requests)
    }
}
