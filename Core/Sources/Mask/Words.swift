import AppKit
import NaturalLanguage
import Synchronization

/// One word of a text: a run of letters, or of digits. An apostrophe within a word is its own
/// ("O'Brien"); a possessive's isn't ("Hettie's").
struct Word: Sendable {
    let text: String
    let folded: String
    let range: Range<String.Index>
    /// "d’Isère" is too, and "秀英", whose letters are neither.
    var isCapitalized: Bool { text.first.map { $0.isUppercase || $0.isLetter && !$0.isLowercase } == true || text.dropFirst().first.map("'’".contains) == true && text.dropFirst(2).first?.isUppercase == true }
    var isUpper: Bool { text.count > 1 && text == text.uppercased() && text != text.lowercased() }
    var isLetters: Bool { text.first?.isLetter == true }
    /// "H", but not "芳", which is a name as it stands.
    var isInitial: Bool { text.count == 1 && text.first!.isUppercase }
}

extension String {
    /// Small letters without accents: what two words are held against each other by.
    var folded: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).replacing("’", with: "'")
    }

    var words: [Word] {
        var words: [Word] = [], at = startIndex
        func isSoft(_ character: Character) -> Bool { character.unicodeScalars.allSatisfy { $0.value > 0x7F && $0.properties.isDefaultIgnorableCodePoint } }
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
    /// Given names. This Mac's list has "No", "Price" and "Page" in it too, so of its ordinary words only those stay
    /// that people are really called by: a capitalized "Will" may be a name, "Message" isn't.
    static let given: Set<String> = {
        func lines(_ name: String) -> [Substring] { ((try? String(contentsOfFile: "/usr/share/dict/" + name, encoding: .utf8)) ?? "").split(separator: "\n") }
        let both = "Al Alf Ben Bert Bud Cal Deb Dee Del Eve Gus Ida Ira Jan Jay Jo Kim Lea Len Les Lou Mel Nat Pam Ron Roy Sal Sid Tad Tim Vi Vic Amber April Art Ash Autumn Bay Bill Blossom Bob Carol Chip Christian Clay Daisy Dale Dan Dawn Dean Destiny Dick Don Drew Earl Ed Faith Fay Fern Flora Frank Gene Ginger Grace Grant Guy Harmony Harper Harry Hazel Heather Herb Holly Hope Hunter Ivy Iris Jack Jade Jasmine Jean Jenny Jess Jewel Jill Joe John Josh Joy June Kay Ken Kit Lance Laurel Lee Lily Mac Mark Martin Mason Matt Max May Melody Mick Mike Miles Molly Nan Ned Nick Norm Olive Pat Pearl Peg Penny Perry Pete Pierce Polly Poppy Ray Reed Rex Rich Rob Robin Rod Rose Ross Ruby Russ Ruth Sage Sally Sam Sandy Sky Skye Sorrel Sue Summer Taylor Ted Terry Timothy Toby Tom Tommy Tony Tracy Val Victor Violet Wade Warren Will Willow Willy Woody"
        let small = Set(lines("words").filter { $0.first?.isLowercase == true })
        return Set(lines("propernames").filter { !small.contains(Substring($0.lowercased())) }.map { String($0).folded } + both.split(separator: " ").map { String($0).folded })
    }()

    private static let days: Set<String> = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return Set((calendar.weekdaySymbols + calendar.shortWeekdaySymbols + calendar.monthSymbols + calendar.shortMonthSymbols + ["Tues", "Thur", "Thurs", "Sept"]).map(\.folded))
    }()

    /// Verbs that say nothing without what they're about: in "take tablets" it's the tablets.
    static func saysNothing(_ verb: String) -> Bool { bare.contains(verb.folded) }
    private static let bare = Set("be have do can will need want get take give go come make put let keep use find know think say tell ask see look try bring like".split(separator: " ").map(String.init))

    static let titles: Set<String> = ["dr", "prof", "mr", "mrs", "ms", "mx", "st"]

    /// What a sentence may begin with and nobody is called. "Will", "May", "An", "My", "You", "Do", "Can" and "See" are somebody's names too.
    static let openers = Set("what your how the from for with without when where which whose why this that these those there every each nothing please thank two three four five six seven eight nine ten".split(separator: " ").map(String.init))

    private static let known = Mutex<[String: Bool]>([:])

    /// A day's or a month's name, or its short form.
    static func isDay(_ word: String) -> Bool { days.contains(word) || word.hasSuffix("s") && days.contains(String(word.dropLast())) }

    static func isWeekday(_ word: String) -> Bool { weekdays.contains(word) || word.hasSuffix("s") && weekdays.contains(String(word.dropLast())) }
    private static let weekdays: Set<String> = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        return Set((calendar.weekdaySymbols + calendar.shortWeekdaySymbols + ["Tues", "Thur", "Thurs"]).map(\.folded))
    }()

    /// Whether a word in small letters is one any page may hold. A word the person has taught this Mac
    /// may be a friend's name, so it doesn't count.
    static func isOrdinary(_ word: String) -> Bool {
        // What's in other letters isn't ordinary here: "Оксана".
        if word.unicodeScalars.contains(where: { $0.properties.isAlphabetic && $0.value > 0x24F && !(0x1E00...0x1EFF ~= $0.value) }) { return false }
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

    /// Whether this Mac spells a word and knows no meaning of it: "li", "bo" and "dev".
    static func isMeaningless(_ word: String) -> Bool { isOrdinary(word) && !isDay(word) && !titles.contains(word) && NLEmbedding.wordEmbedding(for: .english)?.contains(word) == false }

    /// "Full": what a thing is like, and no thing.
    static func isOfAKind(_ word: String, in text: String) -> Bool { text.words.first { $0.text == word }.map { kind(of: $0, in: text) == .adjective } == true }
    static func isVerb(_ word: Word, in text: String) -> Bool { kind(of: word, in: text) == .verb }
    /// "You", "this", "and": what stands for or between others, and is nobody's name.
    static func isBetween(_ word: Word, in text: String) -> Bool { [.pronoun, .determiner, .preposition, .conjunction, .particle, .interjection].contains(kind(of: word, in: text)) }
    /// "liked", "sends": a verb that somebody did or does, and not "ship".
    static func isDone(_ word: Word, in text: String) -> Bool {
        isVerb(word, in: text) && Tagger.read(text, [.lemma]) { $0.tag(at: word.range.lowerBound, unit: .word, scheme: .lemma).0 }.map { $0.rawValue.folded != word.folded } == true
    }
    static func isGreeting(_ word: Word, in text: String) -> Bool { kind(of: word, in: text) == .interjection }
    private static func kind(of word: Word, in text: String) -> NLTag? {
        Tagger.read(text, [.lexicalClass]) { $0.tag(at: word.range.lowerBound, unit: .word, scheme: .lexicalClass).0 }
    }

    /// The words of `text` that the tagger takes for a person's name, and those for a place's or a firm's,
    /// as it stands and in the middle of a sentence. It reads a short line badly, so either will do.
    static func names(in text: String) -> (people: Set<String>, others: Set<String>) {
        var people: Set<String> = [], others: Set<String> = []
        for (before, after) in [("", ""), ("I spoke to ", " yesterday.")] {
            let framed = before + text + after
            Tagger.read(framed, [.nameType]) { tagger in
                tagger.enumerateTags(in: framed.startIndex..<framed.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
                    let words = String(framed[range]).words.map(\.folded)
                    if tag == .personalName { people.formUnion(words) }
                    if tag == .placeName || tag == .organizationName { others.formUnion(words) }
                    return true
                }
            }
        }
        return (people, others.subtracting(people))
    }
}

/// This Mac's tagger. It's slow to start, so one that's done with a text reads the next.
struct Tagger: @unchecked Sendable {
    private let tagger: NLTagger
    private static let free = Mutex<[[NLTagScheme]: [Tagger]]>([:])

    static func read<Its>(_ text: String, _ schemes: [NLTagScheme], _ read: (NLTagger) -> Its) -> Its {
        let its = free.withLock { $0[schemes]?.popLast() } ?? Tagger(tagger: NLTagger(tagSchemes: schemes))
        its.tagger.string = text
        // One foreign name, and it takes "Jürgen is my friend" for another language and "friend" for no noun.
        its.tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
        // Nothing of a text stays in it.
        defer { its.tagger.string = nil; free.withLock { $0[schemes, default: []].append(its) } }
        return read(its.tagger)
    }
}
