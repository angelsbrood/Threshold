import Foundation

/// Words looked for in text, as whole words, ignoring case: "m" matches "size M." but not "I'm"
/// or "medium", "Ingrid" matches "Ingrid's", and "wheelchair" matches 'wheelchair' in single
/// quotes, straight or curly (milestone 7): after a letter an apostrophe joins a word ("I'm"),
/// after anything else it opens a quote. So a name after an elided article stays unmatched
/// ("Arcy" in "d'Arcy"). The evaluation set's labels use it, with
/// alternatives separated by "|" (`matches`), and the request log's screen uses it for the
/// details a brief left out (`words`).
public enum Phrase {
    /// Whether any of `phrase`'s alternatives, separated by "|", is in `text`.
    public static func matches(_ phrase: String, in text: String) -> Bool {
        phrase.split(separator: "|").contains { words(String($0), in: text) }
    }

    /// Whether `words` is in `text`, as whole words, ignoring case.
    public static func words(_ words: String, in text: String) -> Bool {
        guard !words.isEmpty else { return false }
        let pattern = #"(?<![\p{L}\p{N}])(?<![\p{L}\p{N}]['’])"# + NSRegularExpression.escapedPattern(for: words) + #"(?![\p{L}\p{N}])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Whether `words` is in `text` as `words(_:in:)` finds it, or with a word of it in another
    /// form (milestone 8, A4, the person's call "Build it before A8"): a word of four letters or
    /// more is found as itself with one of `endings`, or as its stem (`stems`) with one, so
    /// "pregnant" is in "pregnancy" and "pregnancies", and "allergy" in "allergic". A word that
    /// only starts the same isn't ("pain" in "painting"), a shorter word is looked for whole
    /// ("art" isn't in "article"), and the rest of the detail, its digits, spaces and
    /// punctuation, is looked for as it is. Never looser than `words`: what it finds, this finds.
    public static func forms(_ words: String, in text: String) -> Bool {
        if Self.words(words, in: text) { return true }
        guard let pattern = formsPattern(words), let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// The endings a word's other forms take: inflections, then derivations, each a whole ending
    /// ("ancies", not "ies" after "anc").
    static let endings = [
        "s", "es", "d", "ed", "ing", "er", "ers", "est", "ly",
        "y", "ies", "ied", "ier", "iest", "ily", "iness", "ness",
        "ant", "ants", "ance", "ances", "ancy", "ancies", "ent", "ents", "ence", "ences", "ency", "encies",
        "ic", "ics", "ical", "ically", "ion", "ions", "ation", "ations", "ity", "ities", "al", "ally",
        "ment", "ments", "ous", "ously", "ive", "ism", "isms", "ist", "ists", "ise", "ised", "ize", "ized",
    ]

    /// A word's stems, lowercased: itself less its longest ending where four letters stay (three
    /// before a "y": "baby" and "babies"), and less a final "e" where four stay ("dance" and
    /// "dancing"). None for a word with no ending.
    static func stems(_ word: String) -> [String] {
        let word = word.lowercased()
        var stems: [String] = []
        if let ending = endings.filter({ word.hasSuffix($0) && word.count - $0.count >= ($0 == "y" ? 3 : 4) }).max(by: { $0.count < $1.count }) {
            stems.append(String(word.dropLast(ending.count)))
        }
        if word.hasSuffix("e"), word.count > 4, !stems.contains(String(word.dropLast())) { stems.append(String(word.dropLast())) }
        return stems
    }

    /// `forms`' pattern: each run of four letters or more as itself with an ending or none, or a
    /// stem with an ending; everything else as it is; whole words, as `words` bounds them.
    static func formsPattern(_ words: String) -> String? {
        guard !words.isEmpty else { return nil }
        let ending = "(?:" + endings.sorted { $0.count > $1.count }.joined(separator: "|") + ")"
        var pattern = "", run = ""
        func close() {
            guard !run.isEmpty else { return }
            if run.count >= 4 {
                let word = NSRegularExpression.escapedPattern(for: run.lowercased())
                pattern += "(?:" + ([word + ending + "?"] + stems(run).map { NSRegularExpression.escapedPattern(for: $0) + ending }).joined(separator: "|") + ")"
            } else {
                pattern += NSRegularExpression.escapedPattern(for: run)
            }
            run = ""
        }
        for character in words {
            if character.isLetter {
                run.append(character)
            } else {
                close()
                pattern += NSRegularExpression.escapedPattern(for: String(character))
            }
        }
        close()
        return #"(?<![\p{L}\p{N}])(?<![\p{L}\p{N}]['’])"# + pattern + #"(?![\p{L}\p{N}])"#
    }

    /// A left-out detail as a screen looks for it: its ends trimmed of spaces and punctuation,
    /// so "Leeds." is looked for as "Leeds". Nil when nothing's left.
    public static func detail(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// A text that was sent, to a site or to an agent, looked through for details however either is written (milestone 9, the mask):
/// as `Phrase.words` finds one, and by letters and digits alone, accents folded, on both sides. So "St Orrin's ward" is in
/// "/visit/st-orrins-ward", "Café table" in "/table/cafe-table" and "hearing loop" in "/room/hearingloop".
public struct SentText: Sendable {
    private let text: String
    /// Each line's words, folded, and each line with the words' breaks taken out and the places they were at.
    private let lines: [(joined: [UInt8], breaks: Set<Int>)]
    /// All its words, a space between any two, so a detail split over the fields of a form is in it too.
    private let plain: String
    /// What its words start with, one letter to three: in any form a word keeps its first three (`Phrase.stems`).
    private let starts: Set<Substring>

    public init(_ text: String) {
        self.text = text
        let lines = text.split(whereSeparator: \.isNewline).map { Self.folded(String($0)) }
        self.lines = lines.map { words in
            var breaks: Set<Int> = [0], joined: [UInt8] = []
            for word in words { joined += Array(word.utf8); breaks.insert(joined.count) }
            return (joined, breaks)
        }
        plain = " " + lines.joined().joined(separator: " ") + " "
        starts = lines.joined().reduce(into: []) { starts, word in for length in 1...3 { starts.insert(word.prefix(length)) } }
    }

    /// Whether any word of it starts as `words`' first does. Where none does it says nothing of them in any form, which is quick to
    /// tell: a run asks it of every detail and every request.
    private func hasStart(of words: [String]) -> Bool { words.first.map { starts.contains($0.prefix(3)) } ?? true }

    /// Whether `detail` is in it, from the start of a word to the end of one.
    public func holds(_ detail: String) -> Bool { holds(detail, Self.folded(detail)) }
    private func holds(_ detail: String, _ words: [String]) -> Bool {
        guard hasStart(of: words) else { return false }
        if Phrase.words(detail, in: text) { return true }
        let joined = words.flatMap { Array($0.utf8) }
        // What's left of "C++" is a letter, which is in every text.
        guard joined.count > 1 || joined.count == detail.count, !joined.isEmpty else { return false }
        return plain.contains(" " + words.joined(separator: " ") + " ") || lines.contains { line in
            line.breaks.contains { start in
                line.breaks.contains(start + joined.count) && line.joined[start..<start + joined.count].elementsEqual(joined)
            }
        }
    }

    /// Whether it says `detail`: holds it, or with a word of it in another form ("wheelchairs", `Phrase.forms`).
    public func says(_ detail: String) -> Bool {
        let words = Self.folded(detail)
        return hasStart(of: words) && (holds(detail, words) || Phrase.forms(detail, in: text) || Phrase.forms(words.joined(separator: " "), in: plain))
    }

    /// Whether it tells of `detail`: says it, or each of the words that tell of it (`telling`), in any form and order and with
    /// others between them. So "a sailing that was cancelled" tells of "Sailing cancelled".
    public func tells(_ detail: String) -> Bool {
        if says(detail) { return true }
        let words = Self.telling(detail)
        return !words.isEmpty && words.allSatisfy(says)
    }

    /// The words of `detail` that tell of it wherever they stand: its numbers, and its words of four letters or more. Where
    /// none is that long, its longest. None for a detail that's one letter and signs ("C++").
    public static func telling(_ detail: String) -> [String] {
        let words = folded(detail)
        guard words.joined().count > 1 || words.joined().count == detail.count else { return [] }
        func isNumber(_ word: String) -> Bool { word.contains(where: \.isNumber) }
        let least = min(4, words.filter { !isNumber($0) }.map(\.count).max() ?? 0)
        return words.filter { isNumber($0) || $0.count >= least }
    }

    /// `text`'s words by letters and digits alone, lower case, in Latin letters without accents.
    private static func folded(_ text: String) -> [String] {
        (text.applyingTransform(StringTransform("Any-Latin; Latin-ASCII; Lower"), reverse: false) ?? text.lowercased())
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
