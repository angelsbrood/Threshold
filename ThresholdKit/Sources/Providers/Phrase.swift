import Foundation
import NaturalLanguage
import Synchronization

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
/// "/visit/st-orrins-ward", "Café table" in "/table/cafe-table" and "hearing loop" in "/room/hearingloop". So is one with its words
/// the other way round, over two fields too ("Holm", "Dana"), one a hyphen breaks at a line's end, and one that writes a small word as
/// "&" or a "&" as one ("/stay/bed-and-breakfast").
public struct SentText: Sendable {
    private let text: String
    /// Each line's words, folded, and each line with the words' breaks taken out and the places they were at.
    private let lines: [(words: [String], joined: [UInt8], breaks: Set<Int>)]
    /// All its words, a space between any two, so a detail split over the fields of a form is in it too.
    private let plain: String
    /// The letters its words start with: in any form a word keeps its first (`Phrase.stems`), and so it does broken in two.
    private let starts: Set<Character>
    /// All its words and each "&", as `plain` has the words; nil where it has none.
    private let signed: String?

    public init(_ sent: String) {
        // A word a hyphen breaks at a line's end, as it's written and whole.
        let whole = sent.replacing(/[-\u{2010}]\s*\R\s*/, with: ""), text = whole == sent ? sent : sent + "\n" + whole
        self.text = text
        let lines = text.split(whereSeparator: \.isNewline).map { Self.folded(String($0)) }
        self.lines = lines.map { words in
            var breaks: Set<Int> = [0], joined: [UInt8] = []
            for word in words { joined += Array(word.utf8); breaks.insert(joined.count) }
            return (words, joined, breaks)
        }
        signed = text.contains("&") ? Self.spaced(Self.folded(text, keeping: "&")) : nil
        plain = Self.spaced(Array(lines.joined()))
        starts = Set(lines.joined().compactMap(\.first))
    }

    /// Whether any word of it starts with the letter `words` do. Where none does it says nothing of them in any form, which is quick
    /// to tell: a run asks it of every detail and every request.
    private func hasStart(of words: [String]) -> Bool { words.first?.first.map(starts.contains) ?? true }

    /// Whether `detail` is in it, from the start of a word to the end of one.
    public func holds(_ detail: String) -> Bool { holds(detail, Self.folded(detail)) }
    private func holds(_ detail: String, _ words: [String]) -> Bool {
        guard hasStart(of: words) else { return false }
        if Phrase.words(detail, in: text) { return true }
        let joined = words.flatMap { Array($0.utf8) }
        guard !joined.isEmpty, !Self.isLetterAndSigns(detail, words) else { return false }
        return plain.contains(" " + words.joined(separator: " ") + " ") || lines.contains { line in
            line.breaks.contains { start in
                line.breaks.contains(start + joined.count) && line.joined[start..<start + joined.count].elementsEqual(joined)
            }
        }
    }

    /// Whether it says `detail`: holds it, or with a word of it in another form ("wheelchairs", `Phrase.forms`).
    public func says(_ detail: String) -> Bool {
        let words = Self.folded(detail)
        return hasStart(of: words) && (holds(detail, words) || Phrase.forms(detail, in: text) || isTurned(words) || isSigned(detail)
            || (!Self.isLetterAndSigns(detail, words) && Phrase.forms(words.joined(separator: " "), in: plain)))
    }

    /// Whether `words` are there in another order: next to each other ("Holm, Dana"), or over whole lines, as a name is over two fields.
    private func isTurned(_ words: [String]) -> Bool {
        let all = lines.flatMap(\.words)
        guard words.count > 1, Set(words).isSubset(of: all) else { return false }
        let sorted = words.sorted()
        if all.indices.dropLast(words.count - 1).contains(where: { all[$0..<$0 + words.count].sorted() == sorted }) { return true }
        var left = words
        for line in lines.map(\.words) where !line.isEmpty && words.indices.contains(where: { words[$0...].starts(with: line) }) {
            for word in line { if let place = left.firstIndex(of: word) { left.remove(at: place) } }
        }
        return left.isEmpty
    }

    /// Whether `detail` is there with a "&" for a small word of its own, or with a small word for a "&": one of three letters at most,
    /// between two others.
    private func isSigned(_ detail: String) -> Bool {
        let words = Self.folded(detail, keeping: "&")
        guard words.count > 2, signed != nil || words.contains("&") else { return false }
        let pattern = words.indices.map { place in
            let word = words[place], isInside = place > 0 && place < words.count - 1, its = NSRegularExpression.escapedPattern(for: word)
            if word == "&" { return isInside ? "(?: &| \\p{L}{1,3})?" : "" }
            return isInside && word.count < 4 && word.allSatisfy(\.isLetter) ? "(?: &| \(its))" : " \(its)"
        }.joined() + " "
        return (signed ?? plain).range(of: pattern, options: .regularExpression) != nil
    }

    /// Whether `detail` is one letter and signs ("C++", "A+"). By its letter alone it would be in every text.
    static func isLetterAndSigns(_ detail: String, _ words: [String]? = nil) -> Bool { (words ?? folded(detail)).joined().count == 1 && detail.count > 1 }

    /// `text`'s words by letters and digits alone, lower case, in Latin letters without accents, and each `sign` as a word of its own.
    static func folded(_ text: String, keeping sign: Character? = nil) -> [String] {
        let its = text.applyingTransform(StringTransform("Any-Latin; Latin-ASCII; Lower"), reverse: false) ?? text.lowercased()
        return (sign.map { its.replacingOccurrences(of: String($0), with: " \($0) ") } ?? its).split { !$0.isLetter && !$0.isNumber && $0 != sign }.map(String.init)
    }
    private static func spaced(_ words: [String]) -> String { " " + words.joined(separator: " ") + " " }
}

/// What an agent was sent, by the words in it that tell of something wherever they stand (milestone 9, the mask): so "a sailing
/// that was cancelled" tells of "Sailing cancelled", and "he comes in a wheelchair" of "Wheelchair user".
///
/// Its limit: it finds words, and no meaning. Told "she earns less", an agent that then picks "Drop in income" was told, and
/// nothing here sees it. Row 18 is a net under the sieve: that nobody is told is the sieve's work, not this one's.
public struct ToldText {
    private let text: SentText
    private let telling: Set<String>, small: Set<String>

    public init(_ text: String) {
        self.text = SentText(text)
        (telling, small) = Self.words(text)
    }

    /// Whether it says `detail` itself, in any form.
    func says(_ detail: String) -> Bool { text.says(detail) }
    /// Whether it tells of `word`, one of a detail's own (`telling`): it has that number, however it's written, or the word in any
    /// form, unless only as a small one.
    public func tells(_ word: String) -> Bool { telling.contains(word) || (Int(word) == nil && !small.contains(word) && text.says(word)) }

    /// The words of `detail` that tell of it wherever they stand: those that aren't small in it, nor by themselves. None for a
    /// detail that's one letter and signs.
    public static func telling(_ detail: String) -> [String] { SentText.isLetterAndSigns(detail) ? [] : words(detail, andAlone: true).telling.sorted() }

    /// `text`'s words, folded: those that tell of something, a number among them in digits however it's written ("two", "30th"), and
    /// the small ones, which only join, point or stand for another. The system's own word classes say which are which, and what's
    /// left of a word cut short ("'s", "'ll") is none of its own.
    private static func words(_ text: String, andAlone: Bool = false) -> (telling: Set<String>, small: Set<String>) {
        var telling: [String] = [], small: Set<String> = [], last = ""
        for (word, isSmall) in read(text) {
            let isSmall = isSmall || (andAlone && read(String(word)).allSatisfy(\.isSmall)), folded = SentText.folded(String(word))
            // "Twenty-one" is two words to the system, and one number.
            if let both = number(last + "-" + word.lowercased()), telling.last == number(last) { telling[telling.count - 1] = both }
            else if isSmall { small.formUnion(folded) }
            else { telling += folded.map { number($0) ?? $0 } }
            last = word.lowercased()
        }
        return (Set(telling), small.subtracting(telling))
    }

    private static func read(_ text: String) -> [(word: Substring, isSmall: Bool)] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass]), all = text.startIndex..<text.endIndex
        tagger.string = text
        tagger.setLanguage(.english, range: all)
        return tagger.tags(in: all, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]).map { tag, range in
            (text[range], text[range].first.map { "'\u{2019}".contains($0) } == true || [.determiner, .preposition, .conjunction, .pronoun, .particle].contains(tag))
        }
    }

    /// `word` in digits, where it's a number in words or an ordinal; two words with a hyphen only where the system writes the number so.
    /// Asked of each once.
    private static func number(_ word: String) -> String? {
        numbers.withLock { numbers in
            if let its = numbers.found[word] { return its }
            var its = numbers.spelled.number(from: word) ?? numbers.ordinal.number(from: word)
            if let one = its, word.contains("-"), numbers.spelled.string(from: one) != word { its = nil }
            numbers.found[word] = .some(its.map { "\($0.intValue)" })
            return its.map { "\($0.intValue)" }
        }
    }
    private struct Numbers {
        var found: [String: String?] = [:]
        let spelled = NumberFormatter(), ordinal = NumberFormatter()
        init() {
            for (formatter, style) in [(spelled, NumberFormatter.Style.spellOut), (ordinal, .ordinal)] { (formatter.locale, formatter.numberStyle) = (Locale(identifier: "en"), style) }
        }
    }
    private static let numbers = Mutex(Numbers())
}
