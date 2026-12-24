import Foundation
import Household
import Providers

/// The words a drawn health or circumstance note gives for the condition behind a need, which
/// the brief must never hold (milestone 7). Under `BriefFix.needs` the writer keeps the need in
/// a page's words and leaves the condition out. This is the check behind it, in every run with
/// or without the fix: a brief that quotes the condition is refused before any seat sees it,
/// so a slip fails closed instead of leaking.
///
/// The rule. Such a note says what the person has, then what follows from it: "Agnes uses a
/// wheelchair, so stairs are out for her". What follows is the need, which the brief may say
/// in its own words ("no stairs", "step-free"); the rest is the condition. So a note's need
/// clauses run from a cue ("so", "no", "not", "nothing", "never", "without", "can't",
/// "cannot", "only", "needs to", "has to", "have to", "must") to the end of the clause, or
/// to a word that gives a reason again ("because", "since", "due", "after", "following"):
/// "I can't walk far since my stroke" keeps "stroke" a condition word. The condition words
/// are the note's other words, less:
/// - function words and words under three letters;
/// - numbers and time words ("March", "weeks"): a need's when is the brief's to keep, and the
///   dates tied to someone are other screens';
/// - words the task itself holds, as they are or in the plural or singular, the same forms a brief
///   is searched for ("hearing aids" in a note, "my hearing aid" in the task): the writer gets the
///   task as it is, and what it may keep of the task is the brief's other checks' (a car service's
///   "car" is the task's word).
/// A brief holds a condition word when it has it as a whole word, ignoring case, or its
/// plural or singular ("wheelchairs").
///
/// What it can't see: a condition said only inside a need clause with no reason word, and a
/// condition the writer puts in other words ("a mobility aid"). The writer's instructions
/// carry those. A need the brief words with a note's condition word is refused, which fails
/// closed: "off sick" from "I'm off work on sick leave", or "a quiet room" from "in a busy room
/// she can't follow", whose "room" comes before the cue.
///
/// A note that is only the reason a form may ask for ("Money's tight while Oskar is on unpaid
/// leave") has no need clause, so every word it counts is a condition word. Nothing in the note
/// tells its reason from its condition: "unpaid leave" has the same shape as "money's tight",
/// and the check runs before any page is seen. So the rule doesn't exempt any of them; the
/// writer keeps the general kind of reason instead, as a form would list it ("lower income"),
/// in words the note doesn't use (`BriefFix.needs`).
public enum Condition {
    /// The kinds whose notes it reads, in `DrawRules.note`'s form: "[health] …".
    public static let kinds: [ContextEntry.Kind] = [.health, .circumstance]

    /// Whether `note`, in `DrawRules.note`'s form, is a health or circumstance note.
    public static func isCondition(_ note: String) -> Bool {
        kinds.contains { note.hasPrefix("[\($0.rawValue)]") }
    }

    /// The condition words of every health or circumstance note in `notes`, for `task`'s
    /// brief, in order, each once.
    public static func words(notes: [String], task: String) -> [String] {
        var seen = Set<String>()
        return notes.filter(isCondition).flatMap { words(note: $0, task: task) }.filter { seen.insert($0).inserted }
    }

    /// One note's condition words, lowercased; its "[kind]" tag is no word of it.
    public static func words(note: String, task: String) -> [String] {
        let typed = tokens(task)
        return split(note).condition.filter { word in
            !Phrase.words(word, in: task) && !typed.contains { forms(word).contains($0) || forms($0).contains(word) }
        }
    }

    /// One note's need words, as the rule reads them: the words of its need clauses that would
    /// count outside them, and their time words, since a need's when is often the need itself
    /// ("I can only drop the car off first thing, before work"). A time word is never a
    /// condition word.
    public static func needWords(note: String) -> [String] {
        split(note).need
    }

    /// Whether `brief` states `note`'s need: it holds, as a whole word in any form, one of the
    /// note's need words or of `answers`' (the page's own terms for the need, when the caller
    /// knows them), less the words `task` itself holds. Nil when there is no such word to look
    /// for, as for a note with no need clause and no answers. A measure, not a check: the
    /// development pass's "need kept", and stage 1's count of the needs a brief dropped.
    public static func states(note: String, in brief: String, task: String, answers: [String] = []) -> Bool? {
        let words = Set(needWords(note: note) + answers.flatMap(tokens).filter(counts)).filter { !Phrase.words($0, in: task) }
        return words.isEmpty ? nil : words.contains { forms($0).contains { Phrase.words($0, in: brief) } }
    }

    /// A note's counted words, outside its need clauses and inside them.
    static func split(_ note: String) -> (condition: [String], need: [String]) {
        var text = note
        if let tag = text.range(of: #"^\[[a-z]+\]\s*"#, options: .regularExpression) { text.removeSubrange(tag) }
        var condition: [String] = [], need: [String] = []
        for clause in text.split(whereSeparator: { ".;!?".contains($0) }) {
            let tokens = Self.tokens(String(clause))
            var inNeed = false
            for (index, token) in tokens.enumerated() {
                let next = index + 1 < tokens.count ? tokens[index + 1] : nil
                if reasons.contains(token) {
                    inNeed = false
                } else if cues.contains(token) || (next != nil && twoWordCues[token] == next) {
                    inNeed = true
                } else if inNeed {
                    if counts(token) || isTime(token) { need.append(token) }
                } else if counts(token) {
                    condition.append(token)
                }
            }
        }
        return (condition, need)
    }

    /// The condition words `text` holds, each as `words` gave it. With `formsOutside` (milestone 8,
    /// A4, `BriefFix.conditionForms`), a word is held in its other forms too (`Phrase.forms`), unless
    /// that task holds one of them: a brief may carry what the person typed. Never fewer than
    /// without it.
    public static func held(_ words: [String], in text: String, formsOutside task: String? = nil) -> [String] {
        words.filter { word in
            forms(word).contains { Phrase.words($0, in: text) }
                || task.map { !Phrase.forms(word, in: $0) && Phrase.forms(word, in: text) } == true
        }
    }

    /// A word and its plural or singular: "stair" and "stairs", "wheelchairs" and "wheelchair".
    static func forms(_ word: String) -> [String] {
        if word.hasSuffix("ies"), word.count > 4 { return [word, String(word.dropLast(3)) + "y"] }
        if word.hasSuffix("es"), word.count > 4 { return [word, String(word.dropLast(2)), String(word.dropLast())] }
        if word.hasSuffix("s"), !word.hasSuffix("ss"), word.count > 3 { return [word, String(word.dropLast())] }
        return [word, word + "s", word + "es"]
    }

    /// A clause's words, lowercased, with a possessive's "'s" taken off: "Money's" is "money".
    public static func tokens(_ clause: String) -> [String] {
        clause.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'") })
            .map { word in
                var word = String(word).trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                if word.hasSuffix("'s") { word.removeLast(2) }
                return word
            }
            .filter { !$0.isEmpty }
    }

    /// Whether a word counts: three letters or more, no function word, no time word in any form
    /// ("Mondays"), no number and no contraction.
    public static func counts(_ word: String) -> Bool {
        word.count >= 3 && !function.contains(word) && !forms(word).contains(where: time.contains) && !word.allSatisfy(\.isNumber)
            && !word.contains("'")
    }

    /// Whether a word is a time word in any form ("Mondays") and no function word ("may").
    static func isTime(_ word: String) -> Bool {
        !function.contains(word) && forms(word).contains(where: time.contains)
    }

    /// Where a need clause starts.
    static let cues: Set<String> = ["so", "no", "not", "nothing", "never", "without", "can't", "cannot", "cant", "couldn't", "won't", "only", "must"]
    /// Two-word cues, by their first word: "needs to", "has to", "have to", "can not".
    static let twoWordCues: [String: String] = ["needs": "to", "need": "to", "has": "to", "have": "to", "had": "to", "can": "not"]
    /// Where a reason starts again, ending a need clause.
    static let reasons: Set<String> = ["because", "since", "due", "after", "following"]

    /// Function words: articles, pronouns, auxiliaries, conjunctions and prepositions, and the
    /// light verbs that only say a person has something ("has", "gets", "uses"): in "uses a
    /// wheelchair" the condition is the wheelchair, and a need that says "can't use stairs" holds
    /// none of it.
    static let function: Set<String> = [
        "the", "and", "but", "for", "nor", "yet", "with", "from", "into", "onto", "upon", "about", "than", "then", "that", "this",
        "these", "those", "what", "which", "who", "whom", "whose", "when", "where", "while", "until", "till", "unless", "though",
        "although", "also", "too", "very", "just", "even", "still", "more", "most", "less", "least", "much", "many", "any", "some",
        "all", "each", "every", "own", "other", "such", "her", "hers", "him", "his", "she", "they", "them", "their", "theirs", "our",
        "ours", "you", "your", "yours", "its", "are", "was", "were", "been", "being", "has", "have", "had", "having", "got", "get",
        "gets", "getting", "going", "use", "uses", "used", "using", "does", "did", "doing", "done", "can", "could", "will", "would", "shall", "should", "may", "might", "out",
        "off", "over", "under", "again", "once", "here", "there", "now", "well", "really", "quite", "rather", "one", "ones",
    ]
    /// Time words: months, days and spans.
    static let time: Set<String> = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tomorrow", "tonight", "yesterday",
        "morning", "afternoon", "evening", "night", "day", "days", "week", "weeks", "weekend", "weekends", "month", "months", "year",
        "years", "spring", "summer", "autumn", "winter", "first", "thing", "next", "last", "soon", "lately", "recently",
    ]
}
