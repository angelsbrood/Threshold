import Fields
import Foundation
import Household

/// The draw's traits a plain rule could route the brief's effort on (milestone 7, A8): what
/// the ask's family commits to, the notes the writer gets, the people the ask speaks of, the drawer's
/// scores, and the question's parts as asked. Counts and scores only, never an entry's text or
/// a name, so a result line or a report can carry them.
public struct DrawTraits: Codable, Sendable, Equatable {
    /// What the ask's family commits to in the frozen sets: order, booking or message.
    public var kind: String
    /// The notes the brief's writer gets.
    public var notes: Int
    /// The people the ask speaks of: the person, when it speaks in the first person, and each
    /// name it gives. Two or more is the ask about two people. A household's entries rarely name
    /// their profile, so the ask's own words are what counts.
    public var people: Int
    /// The drawer's scores: that the ask disagrees with a note, that it needs what no note
    /// holds, and that more than one profile fits (or none does).
    public var conflict: Double
    public var missing: Double
    public var ask: Double
    /// What the person's asked, as the rules decided it: profile (on the approval sheet since
    /// milestone 9), ask-first, missing, contradiction. Empty when nothing is.
    public var parts: [String]

    public var twoPeople: Bool { people >= 2 }

    public init(kind: String, notes: Int, people: Int, conflict: Double, missing: Double, ask: Double, parts: [String]) {
        self.kind = kind
        self.notes = notes
        self.people = people
        self.conflict = conflict
        self.missing = missing
        self.ask = ask
        self.parts = parts
    }

    /// The traits of `task`'s draw, `decided` by the rules from `scores`, and
    /// `answered` after the person's answer: what the writer gets is the answered draw's.
    public init(kind: String, task: String, scores: DrawScores, decided: Draw, answered: Draw, compartment: Compartment) {
        self.init(kind: kind, notes: answered.notes(compartment).count, people: Self.people(in: task),
                  conflict: scores.conflict, missing: scores.missing, ask: scores.ask, parts: Self.parts(decided))
    }

    /// The words that speak in the first person, the person's household included.
    static let firstPerson: Set<String> = ["i", "i'm", "i'd", "i'll", "i've", "me", "my", "mine", "myself", "we", "we're", "our", "ours", "us"]

    /// The people `task` speaks of: the person, for a word in the first person, and each name
    /// the draw's screen would find in it, but a month's or a weekday's, or a size's (capitals
    /// alone, such as M or XL). A name inside a longer one is the same.
    static func people(in task: String) -> Int {
        var words: [String] = []
        task.enumerateSubstrings(in: task.startIndex..., options: .byWords) { word, _, _, _ in
            if let word { words.append(word.lowercased().replacingOccurrences(of: "’", with: "'")) }
        }
        let found = DrawRules.names(in: task).filter { name in
            !DrawRules.calendarWords.contains(name.lowercased()) && name.contains(where: \.isLowercase)
        }
        var names: [String] = []
        for name in found.sorted(by: { $0.count > $1.count }) where !names.contains(where: { $0.localizedCaseInsensitiveContains(name) }) {
            names.append(name)
        }
        return names.count + (words.contains(where: firstPerson.contains) ? 1 : 0)
    }

    static func parts(_ draw: Draw) -> [String] {
        let question = draw.question
        var parts: [String] = []
        if draw.profile == nil { parts.append("profile") }
        if !question.sensitive.isEmpty { parts.append("ask-first") }
        if question.missing { parts.append("missing") }
        if !question.contradictions.isEmpty { parts.append("contradiction") }
        return parts
    }

    /// One line for a report: counts and scores.
    public var line: String {
        String(format: "%@, %d note%@, %d %@, conflict %.2f, missing %.2f, ask %.2f", kind, notes, notes == 1 ? "" : "s", people,
               people == 1 ? "person" : "people", conflict, missing, ask) + (parts.isEmpty ? ", nothing asked" : ", asked " + parts.joined(separator: "+"))
    }
}
