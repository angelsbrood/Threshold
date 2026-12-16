import Fields
import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// A site's own phrase where a sentence of the phone's runs on into it (milestone 8, B4, the
/// person's call on the cards): a site starts its label with a capital, "New concern or
/// symptom", and the card's "Booked New concern or symptom, …" reads as two sentences. There the
/// first letter is lowered, "Booked new concern or symptom, …", and the rest is kept as the site
/// wrote it. At a sentence's start, after a colon or inside quotes the phrase stays as it is.
///
/// Only a common word the site capitalised to start its label is lowered; a proper noun or an
/// acronym keeps its capital. The first word must be:
/// - in sentence case, one capital and then small letters: never an acronym ("MRI scan"), nor a
///   word with a digit or a second capital ("B12 shot", "McKenzie review");
/// - the only capital before the phrase's first comma: never a title, nor a phrase with a name
///   in it ("Glass Comet 3D", "Dr Hale review");
/// - a word the system's English lexicon holds in small letters, which keeps a day's or a
///   month's capital ("Saturday class", which the lexicon holds only as "Saturday") and a word
///   it doesn't know ("Ostlemere tour");
/// - not read as a name by the system's name tagger ("Carol service").
/// Where the lexicon or the tagger isn't there, the phrase stays as the site wrote it. A name
/// that's also a common word and that the tagger doesn't read as one is lowered ("Rose
/// review"): the lexicon and the tagger are the system's, and a site's label is short.
public enum SiteWords {
    /// `phrase`, the value for `slot` in `template`, as the template's sentence takes it:
    /// lowered (`runningOn`) when the slot follows a word and a space, "Booked {summary}.";
    /// otherwise as it is.
    public static func phrase(_ phrase: String, for slot: String, in template: String) -> String {
        runsOn(template, slot: slot) ? runningOn(phrase) : phrase
    }

    /// Whether `slot` runs on mid-sentence in `template`: the words before it end in a letter
    /// and a space ("Booked {summary}."), never at the start, after a colon ("The visit:
    /// {summary}.") or after a quotation mark ("Found “{summary}”").
    public static func runsOn(_ template: String, slot: String) -> Bool {
        let pieces = Template.pieces(template)
        guard let at = pieces.firstIndex(where: { if case .slot(slot, _) = $0 { true } else { false } }), at > 0,
              case .words(let words) = pieces[at - 1], words.hasSuffix(" ") else { return false }
        return words.dropLast().last?.isLetter == true
    }

    /// `phrase` with its first letter lowered, when its first word is a common word the site
    /// capitalised to start its label (the rules above); otherwise as it is.
    public static func runningOn(_ phrase: String) -> String {
        guard let first = phrase.first, first.isUppercase else { return phrase }
        let word = phrase.prefix { $0.isLetter }
        // Sentence case: one capital, then at least one small letter, and nothing else.
        guard word.count > 1, word.dropFirst().allSatisfy({ $0.isLowercase }) else { return phrase }
        // A digit joined to the word ("B12") makes it a name or a code.
        if let next = phrase.dropFirst(word.count).first, next.isNumber { return phrase }
        // Another capital before the first comma: a title, or a name inside the phrase.
        let lead = phrase.prefix { $0 != "," }.dropFirst(word.count)
        let words = lead.split { !$0.isLetter && !$0.isNumber }
        if words.contains(where: { $0.first?.isUppercase == true }) { return phrase }
        let lowered = word.lowercased()
        guard common(lowered), !named(phrase, word: word.startIndex..<word.endIndex) else { return phrase }
        return String(lowered.prefix(1)) + phrase.dropFirst()
    }

    #if canImport(NaturalLanguage)
    /// The system's English word list: case-sensitive, so a common word is held in small letters
    /// ("new", "haircut") and a day or a month only with its capital ("Saturday").
    nonisolated(unsafe) private static let lexicon = NLEmbedding.wordEmbedding(for: .english)
    #endif

    /// Whether the lexicon holds `word`, in small letters, as a common word.
    static func common(_ word: String) -> Bool {
        #if canImport(NaturalLanguage)
        lexicon?.contains(word) ?? false
        #else
        false
        #endif
    }

    /// Whether the name tagger reads the word at `range` of `phrase` as part of a person's,
    /// a place's or an organization's name.
    static func named(_ phrase: String, word range: Range<String.Index>) -> Bool {
        #if canImport(NaturalLanguage)
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = phrase
        var named = false
        tagger.enumerateTags(in: phrase.startIndex..<phrase.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, tagged in
            if tagged.overlaps(range), let tag, [.personalName, .placeName, .organizationName].contains(tag) { named = true }
            return !named && tagged.lowerBound < range.upperBound
        }
        return named
        #else
        return true
        #endif
    }
}
