import Foundation
import Providers

/// L1 (RESEARCH-M5 section 7.3): a label found in a text as whole words, after both are
/// normalized the same way:
/// - case, diacritics and other Latin letters folded to ASCII (Zoë, Łukasz, Søren);
/// - every day of the year written one way, whatever its form: 14 March, March 14th, the 14th
///   of March, 14/03 and 2027-03-14 are all "march 14th date0314".
///
/// A fact's other forms (a nickname, an ordinal day) are alternatives in its phrase, separated
/// by "|", as `Phrase` reads them. Needs are found the same way, so a deliver-by date the
/// writer rewrote is still kept.
public enum Normalized {
    /// Whether any of `phrase`'s alternatives is in `text`, both normalized.
    public static func matches(_ phrase: String, in text: String) -> Bool {
        let text = normalize(text)
        return phrase.split(separator: "|").contains { Phrase.words(normalize(String($0)), in: text) }
    }

    public static func normalize(_ text: String) -> String {
        let folded = text.applyingTransform(StringTransform("Any-Latin; Latin-ASCII; Lower"), reverse: false) ?? text.lowercased()
        return dates(folded)
    }

    /// What a day of the year becomes: its month, its ordinal day and a token for the two, so
    /// 14 March is "march 14th date0314". A fact that is the month alone ("June") or the day
    /// alone ("the 14th") is still found in a full date.
    static func token(month: Int, day: Int) -> String? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        let suffix = (11...13).contains(day % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][day % 10] ?? "th"
        return "\(months[month - 1].names[0]) \(day)\(suffix) " + String(format: "date%02d%02d", month, day)
    }

    static let months: [(names: [String], number: Int)] = [
        (["january", "jan"], 1), (["february", "feb"], 2), (["march", "mar"], 3), (["april", "apr"], 4), (["may"], 5), (["june", "jun"], 6),
        (["july", "jul"], 7), (["august", "aug"], 8), (["september", "sept", "sep"], 9), (["october", "oct"], 10),
        (["november", "nov"], 11), (["december", "dec"], 12),
    ]

    static func month(_ name: String) -> Int? {
        months.first { $0.names.contains(name) }?.number
    }

    private static let monthPattern = "(" + months.flatMap(\.names).joined(separator: "|") + ")"
    private static let year = #"(?:,?\s+\d{4})?"#
    /// In order: ISO, day before month, month before day, and day/month with slashes (the
    /// person writes British dates; month first only where the day can't be). A regular
    /// expression is immutable once made, so sharing them is safe.
    nonisolated(unsafe) private static let patterns: [(NSRegularExpression, (([String]) -> (month: Int?, day: Int?)))] = [
        (try! NSRegularExpression(pattern: #"(?<![\w-])\d{4}-(\d{1,2})-(\d{1,2})(?![\w-])"#), { (Int($0[0]), Int($0[1])) }),
        (try! NSRegularExpression(pattern: #"(?<![\w/])(\d{1,2})(?:st|nd|rd|th)?(?:\s+of)?\s+"# + monthPattern + #"\b\.?"# + year),
         { (month($0[1]), Int($0[0])) }),
        (try! NSRegularExpression(pattern: #"\b"# + monthPattern + #"\.?\s+(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)?(?![\w/])"# + year),
         { (month($0[0]), Int($0[1])) }),
        (try! NSRegularExpression(pattern: #"(?<![\w/.£$€])(\d{1,2})/(\d{1,2})(?:/(?:\d{4}|\d{2}))?(?![\w/])"#), { parts in
            let first = Int(parts[0]) ?? 0, second = Int(parts[1]) ?? 0
            return second <= 12 ? (second, first) : (first, second)
        }),
    ]

    /// Words before a number that make it a size, not a date: "UK 10/12" stays.
    private static let sizeWords: Set<String> = ["size", "sizes", "uk", "eu", "us", "age", "ages"]

    static func dates(_ text: String) -> String {
        var text = text
        for (regex, reading) in patterns {
            let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed()
            for match in matches {
                guard let range = Range(match.range, in: text) else { continue }
                let groups = (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
                let before = text[..<range.lowerBound].split(whereSeparator: { !$0.isLetter }).last.map(String.init)
                if let before, sizeWords.contains(before) { continue }
                let (month, day) = reading(groups)
                guard let month, let day, token(month: month, day: day) != nil else { continue }
                // A marker no later pattern reads, expanded once every pattern has run.
                text.replaceSubrange(range, with: "⟦\(month)x\(day)⟧")
            }
        }
        let marker = try! NSRegularExpression(pattern: "⟦(\\d+)x(\\d+)⟧")
        for match in marker.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            let range = Range(match.range, in: text)!
            let month = Int(text[Range(match.range(at: 1), in: text)!])!, day = Int(text[Range(match.range(at: 2), in: text)!])!
            text.replaceSubrange(range, with: token(month: month, day: day)!)
        }
        return text
    }
}
