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

    /// A left-out detail as a screen looks for it: its ends trimmed of spaces and punctuation,
    /// so "Leeds." is looked for as "Leeds". Nil when nothing's left.
    public static func detail(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return trimmed.isEmpty ? nil : trimmed
    }
}
