import AppKit
import NaturalLanguage
import Synchronization

/// One word of a text: a run of letters, or of digits. An apostrophe within a word is its own
/// ("O'Brien"); a possessive's isn't ("Hettie's").
struct Word: Sendable {
    let text: String
    let folded: String
    let range: Range<String.Index>
    var isCapitalized: Bool { text.first?.isUppercase == true }
    var isUpper: Bool { text.count > 1 && text == text.uppercased() && text != text.lowercased() }
    var isLetters: Bool { text.first?.isLetter == true }
}

extension String {
    /// Small letters without accents: what two words are held against each other by.
    var folded: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased().replacing("’", with: "'")
    }

    var words: [Word] {
        var words: [Word] = [], at = startIndex
        func isSoft(_ character: Character) -> Bool { character.unicodeScalars.allSatisfy(\.properties.isDefaultIgnorableCodePoint) }
        while at < endIndex {
            let isDigit = self[at].isNumber
            guard self[at].isLetter || isDigit else { at = index(after: at); continue }
            var end = index(after: at)
            while end < endIndex {
                if isDigit ? self[end].isNumber : self[end].isLetter || isSoft(self[end]) { end = index(after: end); continue }
                let next = index(after: end)
                guard !isDigit, "'’".contains(self[end]), next < endIndex, self[next].isLetter else { break }
                let after = index(after: next)
                if "sS".contains(self[next]), after == endIndex || !(self[after].isLetter || self[after].isNumber) { break }
                end = after
            }
            let text = String(self[at..<end])
            words.append(Word(text: text, folded: text.filter { !isSoft($0) }.folded, range: at..<end))
            at = end
        }
        return words
    }
}

/// What this Mac knows of words by itself, without a model that has to be asked: whether a word is an
/// ordinary one, and which words of a line its tagger takes for a name.
enum Lexicon {
    /// Given names, some of them ordinary words too: a capitalized "Will" may be one, "Message" isn't.
    static let given: Set<String> = {
        let listed = (try? String(contentsOfFile: "/usr/share/dict/propernames", encoding: .utf8)) ?? ""
        let more = "Amber April Ash Autumn Bay Blossom Christian Clay Daisy Dawn Destiny Faith Fern Flora Ginger Grant Harmony Harper Hazel Heather Hope Ivy Iris Jade Jasmine Jewel Joy June Lily May Melody Miles Olive Pearl Penny Poppy Reed River Rose Ruby Sage Sky Skye Summer Taylor Violet Willow"
        return Set((listed.split(separator: "\n") + more.split(separator: " ")).map { String($0).folded })
    }()

    private static let days: Set<String> = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return Set((calendar.weekdaySymbols + calendar.shortWeekdaySymbols + calendar.monthSymbols + calendar.shortMonthSymbols + ["Tues", "Thur", "Thurs", "Sept"]).map(\.folded))
    }()

    private static let titles: Set<String> = ["dr", "prof", "mr", "mrs", "ms", "mx", "st"]

    private static let known = Mutex<[String: Bool]>([:])

    /// A day's or a month's name, or its short form.
    static func isDay(_ word: String) -> Bool { days.contains(word) }

    /// Whether a word in small letters is one any page may hold. A word the person has taught this Mac
    /// may be a friend's name, so it doesn't count.
    static func isOrdinary(_ word: String) -> Bool {
        if word.count < 2 || isDay(word) || titles.contains(word) || word.contains(where: \.isNumber) { return true }
        return known.withLock { known in
            if let held = known[word] { return held }
            let checker = NSSpellChecker.shared
            let isOrdinary = isSpelled(word) && !checker.hasLearnedWord(word)
            known[word] = isOrdinary
            return isOrdinary
        }
    }

    /// Whether a word is in this Mac's dictionaries as it's written: "Priya" is, and "priya" isn't.
    static func isSpelled(_ word: String) -> Bool {
        ["en_US", "en_GB"].contains {
            NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: $0, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
    }

    /// The words of `text` that the tagger takes for a person's name, and those for a place's or a firm's,
    /// as it stands and in the middle of a sentence. It reads a short line badly, so either will do.
    static func names(in text: String) -> (people: Set<String>, others: Set<String>) {
        var people: Set<String> = [], others: Set<String> = []
        for (before, after) in [("", ""), ("I spoke to ", " yesterday.")] {
            let framed = before + text + after
            let tagger = NLTagger(tagSchemes: [.nameType])
            tagger.string = framed
            tagger.enumerateTags(in: framed.startIndex..<framed.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
                let words = String(framed[range]).words.map(\.folded)
                if tag == .personalName { people.formUnion(words) }
                if tag == .placeName || tag == .organizationName { others.formUnion(words) }
                return true
            }
        }
        return (people, others.subtracting(people))
    }
}
