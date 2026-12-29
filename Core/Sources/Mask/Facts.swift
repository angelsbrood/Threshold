import Foundation
import NaturalLanguage

/// Words for one's own people and titles. They're of closed sets in the language, so code knows them. One of a set in the key brings
/// the others in, so that none of them stands open beside a label.
enum Kin {
    static let titles = ["Mr", "Mrs", "Ms", "Miss"]
    static let sets: [[String]] = [
        titles, ["mum", "gran", "nan", "mom", "grandma", "mummy"], ["dad", "grandad", "grandpa", "daddy", "papa"], ["mother", "grandmother", "stepmother"], ["father", "grandfather", "stepfather"],
        ["sister", "aunt", "niece"], ["brother", "uncle", "nephew"], ["cousin", "sibling", "godparent"], ["son", "grandson", "stepson"], ["daughter", "granddaughter", "stepdaughter"],
        ["wife", "girlfriend", "fiancée"], ["husband", "boyfriend", "fiancé"], ["ex-wife", "ex-girlfriend"], ["ex-husband", "ex-boyfriend"],
    ]
}

/// Other facts.
enum Facts {
    /// The words of a text that may say something of a person: its nouns, adjectives and verbs, without what
    /// has its own entry already.
    static func words(in text: String, isKnown: ([String]) -> Bool) -> [String] {
        var words: [String] = [], before: NLTag?
        Tagger.read(text, [.lexicalClass, .lemma]) { tagger in tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            let word = String(text[range])
            defer { before = tag }
            // "Operations on the back", whatever else "back" is.
            if let tag, [.noun, .adjective, .verb, .otherWord].contains(tag) || before == .determiner && [.adverb, .particle, .preposition].contains(tag), word.count > 2, !word.contains(where: \.isNumber), !isKnown([word.folded]), !Lexicon.isDay(word.folded), tag != .verb || !Lexicon.saysNothing(tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue ?? word), !words.contains(where: { $0.folded == word.folded }) { words.append(word) }
            return true
        } }
        return words
    }

    /// "Back" and "down", which mostly stand for no thing: "send them back today".
    static func isRarelyAThing(_ word: String) -> Bool { classes(of: "Send them \(word) today").first { $0.at == 10 }?.its == .particle }

    /// Whether such a word at `at` does stand for a thing there: "your bad back" and "back pain", but not "get it back" or "back to results".
    static func isAThing(_ words: [Word], _ at: Int) -> Bool {
        let classes = classes(of: words.map(\.text).joined(separator: " "))
        guard let its = classes.firstIndex(where: { $0.at == words[..<at].reduce(0) { $0 + $1.text.count + 1 } }) else { return true }
        let before = its > 0 ? classes[its - 1].its : nil, after = its + 1 < classes.count ? classes[its + 1].its : nil
        if after == .noun, before != .noun { return true }
        return before.map { ![.verb, .pronoun, .noun].contains($0) } ?? (after == .conjunction)
    }
    /// What each word is, by where it begins.
    private static func classes(of text: String) -> [(at: Int, its: NLTag)] {
        Tagger.read(text, [.lexicalClass]) { tagger in tagger.tags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]).map { (text.distance(from: text.startIndex, to: $0.1.lowerBound), $0.0 ?? .otherWord) } }
    }

    private static let opens: Set<String> = ["and", "but", "so", "or", "for", "because", "since", "as", "while", "though", "although", "if", "when", "unless", "until", "which", "who"]

    /// A text in parts, each a thing said for itself: up to a stop, and from a word that opens a reason or another clause.
    /// Together they're the whole text, in its order.
    static func parts(of text: String) -> [Range<String.Index>] {
        var parts: [Range<String.Index>] = [], start = text.startIndex, end = start, said = 0
        for word in text.words {
            let between = text[end..<word.range.lowerBound], isStop = between.contains(where: \.isWhitespace) && between.contains(where: { ".,;:!?()–\n".contains($0) }) || between.contains("—")
            if said > 0, isStop || opens.contains(word.folded) { parts.append(start..<word.range.lowerBound); (start, said) = (word.range.lowerBound, 0) }
            if !opens.contains(word.folded) { said += 1 }
            end = word.range.upperBound
        }
        return parts + (start < text.endIndex ? [start..<text.endIndex] : [])
    }

    /// Whether a part of an ask is what's asked for: a question, a wish, or one that begins with what to do, "get her on the insurance".
    static func isRequest(_ part: String) -> Bool {
        let own = part.words.drop { ["and", "but", "so", "or", "please", "then", "also"].contains($0.folded) }
        guard let first = own.first else { return true }
        if ["i", "i'd", "we", "we'd"].contains(first.folded), let next = own.dropFirst().first, ["need", "want", "like", "love"].contains(next.folded) { return true }
        if ["can", "could", "would", "will", "when", "where", "what", "which", "who", "how", "is", "are", "do", "does", "did", "should"].contains(first.folded) { return true }
        return isVerb(first, in: part)
    }

    /// Which of an ask's `parts` are. One that goes on with "and" does so with what's before it: "I've got diabetes and inject before
    /// meals" asks for nothing.
    static func requests(among parts: [String]) -> [Bool] {
        parts.enumerated().reduce(into: []) { all, one in
            let goesOn = ["and", "or", "but"].contains(one.element.words.first?.folded) && one.offset > 0 && parts[one.offset - 1].last { !$0.isWhitespace }.map { !".;:!?".contains($0) } == true
            all.append(isRequest(one.element) && (!goesOn || all[one.offset - 1]))
        }
    }

    /// Whether `word` begins a part of an ask as what to do, though it's a name too: "Bill Marlowe Books £600".
    static func isOrdered(_ ask: String, at word: Word) -> Bool {
        guard Lexicon.given.contains(word.folded), Lexicon.isOrdinary(word.folded), let part = parts(of: ask).first(where: { $0.contains(word.range.lowerBound) }), String(ask[part]).words.first?.text == word.text else { return false }
        return isVerb(String(ask[part]).words[0], in: String(ask[part]))
    }

    /// The tagger knows a verb by where it stands: "Book" by itself may be a book.
    private static func isVerb(_ first: Word, in part: String) -> Bool {
        let lead = "I'd like you to ", text = lead + first.folded + part[first.range.upperBound...]
        return Tagger.read(text, [.lexicalClass]) { $0.tag(at: text.index(text.startIndex, offsetBy: lead.count), unit: .word, scheme: .lexicalClass).0 } == .verb
    }

    /// A text of such parts, with a label of its own for each run of those that aren't told. What joins it to the rest stands: "because
    /// [private 1]".
    static func told(_ parts: [(text: String, isTold: Bool)], label: (String) -> String) -> String {
        var text = "", run = ""
        for (index, part) in parts.enumerated() {
            if part.isTold { text += part.text; continue }
            run += part.text
            guard index + 1 == parts.count || parts[index + 1].isTold else { continue }
            let words = run.words, first = words.first { !opens.contains($0.folded) } ?? words.first
            if let first, let last = words.last { text += run[..<first.range.lowerBound] + label(String(run[first.range.lowerBound..<last.range.upperBound])) + run[last.range.upperBound...] } else { text += run }
            run = ""
        }
        return text
    }

    /// Those of `words` that stand next to each other in `text`, two or more with nothing but a space between.
    static func phrases(of words: [String], in text: String) -> [[String]] {
        var phrases: [[String]] = [], run: [String] = [], end = text.startIndex
        for word in text.words {
            let own = words.first { $0.folded == word.folded }
            if own == nil || text[end..<word.range.lowerBound] != " " { phrases.append(run); run = [] }
            if let own { run.append(own) }
            end = word.range.upperBound
        }
        return (phrases + [run]).filter { $0.count > 1 }
    }

    /// What a thing does to somebody, said after the thing itself: "a walnut allergy".
    private static let effects: Set<String> = ["allergy", "allergies", "intolerance", "intolerances", "sensitivity"]

    /// The terms of `texts` that begin with one of `words`, where in "blood pressure" the other word would tell the one.
    static func terms(of words: [String], in texts: [String]) -> [[String]] {
        let own = Set(words.map(\.folded))
        return texts.flatMap { text in
            let all = text.words
            return Tagger.read(text, [.lexicalClass]) { tagger in zip(all, all.dropFirst()).compactMap { word, next -> [String]? in
                guard own.contains(word.folded), !own.contains(next.folded), !effects.contains(next.folded), text[word.range.upperBound..<next.range.lowerBound] == " ", tagger.tag(at: next.range.lowerBound, unit: .word, scheme: .lexicalClass).0 == .noun else { return nil }
                return [word.text, next.text]
            } }
        }
    }

    /// Whether a word says how something is, before an allergy.
    private static func isAdjective(_ word: String) -> Bool {
        let text = "It's a \(word) allergy"
        return Tagger.read(text, [.lexicalClass]) { $0.tag(at: text.index(text.startIndex, offsetBy: 7), unit: .word, scheme: .lexicalClass).0 } == .adjective
    }

    /// `facts`, of the `words` that could be, as a note about somebody's safety has them: in "allergic to walnuts" what
    /// a thing does to them stays, or nobody would know any longer that it's a danger, and the thing is the fact.
    /// What they can't do or need to do stays too: "can't stand for long".
    static func withoutEffects(_ facts: [String], of words: [String], in guards: [String]) -> [String] {
        var facts = facts
        for own in guards.map({ $0.words.map(\.folded) }) {
            for at in own.indices.dropFirst() where ["can't", "cannot", "must", "mustn't", "shouldn't"].contains(own[at - 1]) || at > 1 && own[at - 1] == "to" && ["need", "needs", "have", "has"].contains(own[at - 2]) { facts.removeAll { $0.folded == own[at] } }
            for at in own.indices.dropFirst() where effects.contains(own[at]) {
                guard let thing = words.first(where: { $0.folded == own[at - 1] }) else { continue }
                facts.removeAll { $0.folded == own[at] }
                // "A walnut allergy", and not "a bad allergy".
                if !facts.contains(thing), !isAdjective(own[at - 1]) { facts.append(thing) }
            }
            for at in own.indices where at + 1 < own.count && own[at + 1] == "to" && facts.contains(where: { $0.folded == own[at] }) {
                guard let thing = own[(at + 2)...].prefix(3).compactMap({ next in words.first { $0.folded == next } }).last else { continue }
                facts.removeAll { $0.folded == own[at] }
                if !facts.contains(thing) { facts.append(thing) }
            }
        }
        return facts
    }

    /// What `word`, or a thing of several words, could be in the lists of `pages`: where one answer has it and another is the same
    /// but for it, what stands there.
    static func offered(for word: String, in pages: [Page]) -> [String] {
        var offered: [String] = []
        let its = word.words.map(\.folded)
        for page in pages {
            for blocks in Order.lists(in: page.lines) {
                let titles = blocks.map { page.lines[$0.lowerBound].words.split(separator: "\n").first.map(String.init) ?? "" }
                for title in titles {
                    let own = title.words
                    guard let at = own.indices.first(where: { own[$0...].prefix(its.count).map(\.folded) == its }) else { continue }
                    for other in titles where other != title {
                        let words = other.words, after = own.count - at - its.count
                        guard words.count > at + after, zip(words.prefix(at), own).allSatisfy({ $0.folded == $1.folded }), zip(words.suffix(after), own.suffix(after)).allSatisfy({ $0.folded == $1.folded }) else { continue }
                        let middle = words[at..<(words.count - after)]
                        guard middle.count <= 3, middle.allSatisfy(\.isLetters) else { continue }
                        offered.append(String(other[middle.first!.range.lowerBound..<middle.last!.range.upperBound]))
                    }
                }
            }
        }
        return offered.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    static func isPlural(_ word: String) -> Bool { word.count > 3 && word.hasSuffix("s") && !["ss", "us", "is"].contains { word.hasSuffix($0) } }

    static func singular(_ word: String) -> String {
        guard isPlural(word) else { return word }
        let ways = [word.hasSuffix("ies") ? word.dropLast(3) + "y" : word, word.hasSuffix("es") ? String(word.dropLast(2)) : word, String(word.dropLast())]
        return ways.first { $0 != word && Lexicon.isOrdinary($0) && plural($0) == word } ?? word
    }

    static func plural(_ word: String) -> String {
        if isPlural(word) { return word }
        if ["s", "x", "ch", "sh"].contains(where: { word.hasSuffix($0) }) { return word + "es" }
        if word.hasSuffix("y"), let before = word.dropLast().last, !"aeiou".contains(before) { return word.dropLast() + "ies" }
        return word + "s"
    }
}

extension String {
    /// Whether a word stands in it, by itself or as several.
    func has(_ word: String) -> Bool {
        let own = words.map(\.folded), sought = Table.key(word), many = Table.key(Facts.plural(word))
        return own.indices.contains { own[$0...].starts(with: sought) || own[$0...].starts(with: many) }
    }
}
