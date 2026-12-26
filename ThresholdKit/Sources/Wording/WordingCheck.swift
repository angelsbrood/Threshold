import Fields
import Foundation
import NaturalLanguage

/// What the phone shows about a task: a title and one to four lines (milestone 9, C1).
public struct Wording: Sendable, Equatable, Hashable, Codable {
    public var title: String
    public var lines: [String]

    public init(title: String, lines: [String]) {
        self.title = title
        self.lines = lines
    }

    /// The fallback: `title`, then each fact as "label: value", every one of them, in order.
    public static func fallback(title: String, facts: [ShownFact]) -> Wording {
        Wording(title: title, lines: facts.map { $0.kind == .yesNo || !$0.label.hasWords ? $0.shown : "\($0.label): \($0.shown)" })
    }
}

/// The plan's rule for any text the phone shows about a task, by code (milestone 9, C1):
/// - every fact's value appears exactly once, in one of its canonical renderings;
/// - facts of one ordered kind (amounts, counts, times…) appear in their given order, so two
///   amounts or two times can't trade places;
/// - no other number, amount, time or date appears, and no name or option that isn't a fact's.
/// A text that fails any of it is never shown: the phone shows "label: value" lines instead.
///
/// It reads the text's shape (digits, currency signs, the calendar's names, capitalised words,
/// the system's name tagger) against the facts it was given. It lists no words of any site or
/// kind of task.
public enum WordingCheck {
    public enum Problem: Sendable, Equatable, Hashable, Codable {
        /// The fact, by its index among the facts given, isn't in the text.
        case notShown(fact: Int)
        /// The fact is in the text more than once.
        case shownAgain(fact: Int)
        /// The fact comes before one of its own kind that's given before it.
        case outOfOrder(fact: Int)
        /// Something of this sort is in the text that no fact holds.
        case invented(Invented)
        /// The text's shape: an empty title, no lines, too many.
        case shape(Shape)
    }

    public enum Invented: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
        case number
        case amount
        case date
        case name
        case option
    }

    public enum Shape: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
        case noTitle
        case noLines
        case tooManyLines
        case emptyLine
        case tooLong
    }

    public static let maxLines = 4
    public static let maxTitle = 100
    public static let maxLine = 220

    /// The problems with `wording` as a view of `facts`: none means it may be shown.
    /// - `allowed`: words that aren't facts and may show, such as the labels' words and the
    ///   site's own word for the action. Every fact's label is allowed already.
    /// - `others`: names or options the phone holds that aren't facts, such as a choice's other
    ///   rows. None may show.
    public static func problems(_ wording: Wording, facts: [ShownFact], allowed: [String] = [], others: [String] = [],
                                locale: Locale = .current) -> [Problem] {
        var problems: [Problem] = []
        let title = wording.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = wording.lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if !title.hasWords { problems.append(.shape(.noTitle)) }
        if lines.isEmpty { problems.append(.shape(.noLines)) }
        if lines.count > maxLines { problems.append(.shape(.tooManyLines)) }
        if !lines.allSatisfy(\.hasWords) { problems.append(.shape(.emptyLine)) }
        if title.count > maxTitle || lines.contains(where: { $0.count > maxLine }) { problems.append(.shape(.tooLong)) }

        var pieces = ([title] + lines).map(Piece.init)

        // Each fact's renderings, found at word edges; a longer match wins over one inside it.
        var spans: [Span] = []
        for (index, fact) in facts.enumerated() {
            for form in fact.renderings {
                for (number, piece) in pieces.enumerated() {
                    for range in piece.occurrences(of: form) {
                        if let existing = spans.firstIndex(where: { $0.piece == number && $0.range == range }) {
                            spans[existing].facts.append(index)
                        } else {
                            spans.append(Span(piece: number, range: range, facts: [index]))
                        }
                    }
                }
            }
        }
        spans.sort { ($0.range.count, -$0.piece, -$0.range.lowerBound) > ($1.range.count, -$1.piece, -$1.range.lowerBound) }
        var kept: [Span] = []
        for span in spans where !kept.contains(where: { $0.piece == span.piece && $0.range.overlaps(span.range) }) {
            kept.append(span)
        }
        kept.sort { ($0.piece, $0.range.lowerBound) < ($1.piece, $1.range.lowerBound) }

        // In reading order, each place goes to the first of its facts not yet shown.
        var shownAt: [Int: (piece: Int, offset: Int)] = [:]
        for span in kept {
            let candidates = Array(Set(span.facts)).sorted()
            if let fact = candidates.first(where: { shownAt[$0] == nil }) {
                shownAt[fact] = (span.piece, span.range.lowerBound)
            } else if let fact = candidates.first {
                problems.append(.shownAgain(fact: fact))
            }
            pieces[span.piece].mask(span.range)
        }
        for index in facts.indices where shownAt[index] == nil {
            problems.append(.notShown(fact: index))
        }
        for kind in ShownFact.Kind.allCases where kind.isOrdered {
            let shown = facts.indices.filter { facts[$0].kind == kind }.compactMap { index in shownAt[index].map { (index, $0) } }
            for (earlier, later) in zip(shown, shown.dropFirst()) where (later.1.piece, later.1.offset) < (earlier.1.piece, earlier.1.offset) {
                problems.append(.outOfOrder(fact: later.0))
            }
        }

        // Labels and allowed words may show; they're masked before looking for inventions.
        let free = facts.map(\.label).filter { !$0.isEmpty } + allowed
        for words in free.sorted(by: { $0.count > $1.count }) {
            for number in pieces.indices {
                for range in pieces[number].occurrences(of: words) { pieces[number].mask(range) }
            }
        }

        // What's left holds no fact. Anything of a fact's sort in it was invented.
        var invented = Set<Invented>()
        let calendarNames = Self.calendarNames(locale)
        let known = Set((facts.flatMap { $0.renderings + [$0.label] } + allowed).flatMap(Self.words).map { $0.lowercased() })
        let spelled = NumberFormatter()
        spelled.numberStyle = .spellOut
        spelled.locale = locale
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        for piece in pieces {
            let rest = piece.masked
            if rest.contains(where: \.isNumber) { invented.insert(.number) }
            if rest.unicodeScalars.contains(where: { $0.properties.generalCategory == .currencySymbol }) { invented.insert(.amount) }
            if let detector, !detector.matches(in: rest, range: NSRange(rest.startIndex..., in: rest)).isEmpty { invented.insert(.date) }
            for (word, offset) in Self.words(in: piece.characters) {
                let lower = word.lowercased()
                if calendarNames.contains(lower) {
                    invented.insert(.date)
                    continue
                }
                // A cardinal in words ("two"), not an ordinal the formatter also reads ("first").
                if let value = spelled.number(from: lower), spelled.string(from: value)?.lowercased() == lower { invented.insert(.number) }
                // A capitalised word that doesn't start a sentence is a name.
                if word.first?.isUppercase == true, word != "I", !known.contains(lower), !Self.startsSentence(at: offset, in: piece.characters) {
                    invented.insert(.name)
                }
            }
            for name in Self.taggedNames(rest) where !Self.words(name).allSatisfy({ known.contains($0.lowercased()) }) {
                invented.insert(.name)
            }
            for other in others where !Piece(rest).occurrences(of: other).isEmpty {
                invented.insert(.option)
            }
        }
        problems += Invented.allCases.filter(invented.contains).map(Problem.invented)
        return problems
    }

    /// Whether `wording` may be shown for `facts`.
    public static func passes(_ wording: Wording, facts: [ShownFact], allowed: [String] = [], others: [String] = [], locale: Locale = .current) -> Bool {
        problems(wording, facts: facts, allowed: allowed, others: others, locale: locale).isEmpty
    }

    // MARK: - Reading the text

    /// Spaces of every width as one, curly apostrophes straight, dashes as hyphens: the
    /// formatters' narrow spaces and en dashes match a model's plain ones.
    public static func normalized(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .spaceSeparator: result.unicodeScalars.append(" ")
            case .dashPunctuation: result.unicodeScalars.append("-")
            default:
                switch scalar {
                case "\u{2019}", "\u{2018}": result.unicodeScalars.append("'")
                case "\u{201C}", "\u{201D}": result.unicodeScalars.append("\"")
                default: result.unicodeScalars.append(scalar)
                }
            }
        }
        return result
    }

    /// The words of `text`: runs of letters, with apostrophes and hyphens inside them.
    static func words(_ text: String) -> [String] {
        words(in: Array(text)).map(\.0)
    }

    /// The words of `characters`, each with its offset.
    static func words(in characters: [Character]) -> [(String, Int)] {
        var words: [(String, Int)] = []
        var current = ""
        var start = 0
        for (index, character) in characters.enumerated() {
            if character.isLetter {
                if current.isEmpty { start = index }
                current.append(character)
            } else if character == "'" || character == "-", !current.isEmpty, index + 1 < characters.count, characters[index + 1].isLetter {
                current.append(character)
            } else if !current.isEmpty {
                words.append((current, start))
                current = ""
            }
        }
        if !current.isEmpty { words.append((current, start)) }
        return words
    }

    /// Whether the word at `offset` starts a sentence: nothing but spaces before it, or a full
    /// stop, a question mark, an exclamation mark or a colon.
    static func startsSentence(at offset: Int, in characters: [Character]) -> Bool {
        var index = offset - 1
        while index >= 0, characters[index] == " " { index -= 1 }
        return index < 0 || ".!?:".contains(characters[index])
    }

    /// The names the system's tagger finds: people, places and organisations.
    static func taggedNames(_ text: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var names: [String] = []
        let kinds: Set<NLTag> = [.personalName, .placeName, .organizationName]
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
            if let tag, kinds.contains(tag) { names.append(String(text[range])) }
            return true
        }
        return names
    }

    /// The locale's calendar's names of months and weekdays, in lower case: a date in words.
    static func calendarNames(_ locale: Locale) -> Set<String> {
        let calendar = locale.calendar
        let names = calendar.monthSymbols + calendar.standaloneMonthSymbols + calendar.weekdaySymbols + calendar.standaloneWeekdaySymbols
        return Set(names.map { $0.lowercased() })
    }
}

/// One fact's place in the text: the piece (the title, or a line) and its characters.
private struct Span {
    var piece: Int
    var range: Range<Int>
    var facts: [Int]
}

/// A title or a line, normalised, with what's been accounted for masked as spaces.
private struct Piece {
    var characters: [Character]
    var lower: [Character]

    init(_ text: String) {
        characters = Array(WordingCheck.normalized(text))
        lower = characters.map { Character($0.lowercased().count == 1 ? $0.lowercased() : String($0)) }
    }

    var masked: String { String(characters) }

    mutating func mask(_ range: Range<Int>) {
        for index in range {
            characters[index] = " "
            lower[index] = " "
        }
    }

    /// Where `form` is, case aside, with no letter or digit running on either side: "$60" isn't
    /// in "$600" or "$60.50", and "6" isn't in "6:00" or "$6".
    func occurrences(of form: String) -> [Range<Int>] {
        let needle = Array(WordingCheck.normalized(form)).map { Character($0.lowercased().count == 1 ? $0.lowercased() : String($0)) }
        guard !needle.isEmpty, needle.count <= lower.count else { return [] }
        var found: [Range<Int>] = []
        var start = 0
        while start + needle.count <= lower.count {
            if Array(lower[start..<(start + needle.count)]) == needle, edges(start, start + needle.count, needle) {
                found.append(start..<(start + needle.count))
                start += needle.count
            } else {
                start += 1
            }
        }
        return found
    }

    private func edges(_ start: Int, _ end: Int, _ needle: [Character]) -> Bool {
        let joiners: Set<Character> = [".", ",", ":", "/"]
        if let first = needle.first, first.isLetter || first.isNumber, start > 0 {
            let before = lower[start - 1]
            if before.isLetter || before.isNumber { return false }
            if first.isNumber {
                if before.unicodeScalars.first?.properties.generalCategory == .currencySymbol { return false }
                if joiners.contains(before), start > 1, lower[start - 2].isNumber { return false }
            }
        }
        if let last = needle.last, last.isLetter || last.isNumber, end < lower.count {
            let after = lower[end]
            if after.isLetter || after.isNumber { return false }
            if last.isNumber, joiners.contains(after), end + 1 < lower.count, lower[end + 1].isNumber { return false }
        }
        return true
    }
}
