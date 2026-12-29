import Foundation
import NaturalLanguage

/// Words for one's own people and titles. They're of closed sets in the language, so code knows them, and
/// a whole set is moved round at once: "my sister" is "my aunt" and "my aunt" is "my cousin", all through.
enum Kin {
    static let titles = ["Mr", "Mrs", "Ms", "Miss"]
    /// "She" and "his" stand around them, so a woman is exchanged with a woman and a man with a man.
    static let sets: [[String]] = [
        titles, ["mum", "gran", "nan", "mom", "grandma", "mummy"], ["dad", "grandad", "grandpa", "daddy", "papa"], ["mother", "grandmother", "stepmother"], ["father", "grandfather", "stepfather"],
        ["sister", "aunt", "niece"], ["brother", "uncle", "nephew"], ["cousin", "sibling", "godparent"], ["son", "grandson", "stepson"], ["daughter", "granddaughter", "stepdaughter"],
        ["wife", "girlfriend", "fiancée"], ["husband", "boyfriend", "fiancé"], ["ex-wife", "ex-girlfriend"], ["ex-husband", "ex-boyfriend"],
    ]
    /// What stands for whoever else somebody is to them.
    static let others = ["neighbour", "friend", "colleague", "lodger", "tutor", "partner", "carer", "classmate"]
}

/// Other facts, and what's exchanged for each.
enum Facts {
    /// The words of a text that may say something of a person: its nouns, adjectives and verbs, without what
    /// has its own entry already.
    static func words(in text: String, isKnown: ([String]) -> Bool) -> [String] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
        tagger.string = text
        var words: [String] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            let word = String(text[range])
            if let tag, [.noun, .adjective, .verb, .otherWord].contains(tag), word.count > 2, !word.contains(where: \.isNumber), !isKnown([word.folded]), !Lexicon.isDay(word.folded), tag != .verb || !Lexicon.saysNothing(tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue ?? word), !words.contains(where: { $0.folded == word.folded }) { words.append(word) }
            return true
        }
        return words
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
        let tagger = NLTagger(tagSchemes: [.lexicalClass]), lead = "I'd like you to ", text = lead + first.folded + part[first.range.upperBound...]
        tagger.string = text
        return tagger.tag(at: text.index(text.startIndex, offsetBy: lead.count), unit: .word, scheme: .lexicalClass).0 == .verb
    }

    /// A text of such parts, with those that aren't told covered, each run of them once: "I need Thursday evening free ▇▇▇."
    /// `label`: gives such a run a label of its own, and then what joins it to the rest stands, "because [private 1]".
    static func told(_ parts: [(text: String, isTold: Bool)], label: ((String) -> String)? = nil) -> String {
        guard parts.contains(where: \.isTold) else { return covered }
        var text = ""
        if let label {
            var run = ""
            for (index, part) in parts.enumerated() {
                if part.isTold { text += part.text; continue }
                run += part.text
                guard index + 1 == parts.count || parts[index + 1].isTold else { continue }
                let words = run.words, first = words.first { !opens.contains($0.folded) } ?? words.first, last = words.last
                if let first, let last { text += run[..<first.range.lowerBound] + label(String(run[first.range.lowerBound..<last.range.upperBound])) + run[last.range.upperBound...] } else { text += run }
                run = ""
            }
            return text
        }
        for (index, part) in parts.enumerated() {
            if part.isTold { text += part.text } else if index + 1 == parts.count || parts[index + 1].isTold {
                // The last one's stop stays, for what comes after it.
                let own = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
                text += covered + own.suffix(1).filter { ".,;:!?".contains($0) } + part.text.reversed().prefix(while: \.isWhitespace).reversed()
            }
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

    /// The terms of `texts` that begin with one of `words`, which have no other of their kind: exchanged by itself in "blood
    /// pressure", the other word would tell it.
    static func terms(of words: [String], in texts: [String]) -> [[String]] {
        let own = Set(words.map(\.folded))
        return texts.flatMap { text in
            let tagger = NLTagger(tagSchemes: [.lexicalClass]), all = text.words
            tagger.string = text
            return zip(all, all.dropFirst()).compactMap { word, next -> [String]? in
                guard own.contains(word.folded), !own.contains(next.folded), !effects.contains(next.folded), text[word.range.upperBound..<next.range.lowerBound] == " ", tagger.tag(at: next.range.lowerBound, unit: .word, scheme: .lexicalClass).0 == .noun else { return nil }
                return [word.text, next.text]
            }
        }
    }

    /// Whether a word says how something is, before an allergy.
    private static func isAdjective(_ word: String) -> Bool {
        let tagger = NLTagger(tagSchemes: [.lexicalClass]), text = "It's a \(word) allergy"
        tagger.string = text
        return tagger.tag(at: text.index(text.startIndex, offsetBy: 7), unit: .word, scheme: .lexicalClass).0 == .adjective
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

    /// Ordinary words for what's private in anybody's life, by its kind. One of them stands for a word that has no like near it,
    /// so that what Claude reads still makes sense, "I get migraines", and doesn't show where something is hidden.
    static let ordinary: [(kind: String, words: [String])] = [
        ("a part of somebody's body", "knee shoulder elbow ankle wrist hip neck thumb jaw heel spine toe"),
        ("an illness or a condition somebody has", "asthma eczema arthritis glaucoma epilepsy gout anaemia psoriasis bronchitis pneumonia tinnitus insomnia"),
        ("something that comes over somebody or shows on them", "headache cramp cough rash fever dizziness nausea swelling itch blister nosebleed tremor"),
        ("a medicine or a treatment", "tablet injection inhaler ointment antibiotic painkiller vitamin physiotherapy acupuncture dialysis radiotherapy counselling"),
        ("something that helps somebody to walk, hear, see or sit", "crutch splint wheelchair brace walker cane sling bandage cushion magnifier"),
        ("something to eat or drink, or a meal", "breakfast lunch dinner egg milk celery mustard sesame walnut shrimp strawberry wheat"),
        ("a stuff that things are made of or have in them", "wool latex nickel bleach perfume dye lanolin resin feather silicone rubber solvent"),
        ("somebody of a certain age or closeness to them", "baby toddler teenager pensioner neighbour friend lodger colleague partner twin"),
        ("something that happens in a family or between two people", "wedding divorce engagement separation adoption pregnancy christening reunion funeral honeymoon"),
        ("a trouble with money, work or the law", "debt redundancy eviction bankruptcy lawsuit overdraft burglary dismissal probation strike"),
        ("what somebody believes, or how they've chosen to live", "vegan vegetarian pacifist atheist agnostic humanist teetotaller feminist"),
        ("something somebody does or leaves out", "skip miss drop forget delay shorten"),
    ].map { ($0, $1.split(separator: " ").map(String.init)) }

    /// Words of the same kind, as far as this Mac knows: the nearest in meaning that don't have the word in them.
    static func near(_ word: String) -> [String] {
        guard let embedding = NLEmbedding.wordEmbedding(for: .english) else { return [] }
        let own = singular(word.folded), stem = own.prefix(max(4, own.count - 2))
        return embedding.neighbors(for: own, maximumCount: 24).map(\.0).filter { other in
            other.allSatisfy(\.isLetter) && other.count > 2 && !other.hasPrefix(stem) && !own.hasPrefix(other.prefix(max(4, other.count - 2))) && Lexicon.isOrdinary(other) && !isPlural(other)
        }.prefix(12).map(\.self)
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

/// Two answers of a list exchanged whole: Claude reads each at the other's place, with its small print, so
/// nothing in it sounds wrong. The numbers stay where they are, since what Claude reckons with is real.
enum Answers {
    /// `lines` with the answers of each fact exchanged where the page offers both, and which lines those are.
    static func exchanged(_ lines: [Line], facts: [(real: String, made: String)]) -> (lines: [Line], done: Set<Int>) {
        var exchanged = lines, done: Set<Int> = []
        for (real, made) in facts {
            for blocks in Order.lists(in: lines) {
                func words(_ block: Range<Int>) -> String { lines[block].map(\.words).joined(separator: "\n") }
                let ours = blocks.filter { words($0).has(real) && !words($0).has(made) }, others = blocks.filter { words($0).has(made) && !words($0).has(real) }
                for block in ours where done.isDisjoint(with: block) {
                    let title = lines[block.lowerBound].words.swapping(real, for: made)
                    guard let other = others.first(where: { lines[$0.lowerBound].words.titled == title.titled }) ?? (ours.count == 1 && others.count == 1 ? others[0] : nil), done.isDisjoint(with: other) else { continue }
                    guard block.count == other.count, zip(block, other).allSatisfy({ lines[$0].kind == lines[$1].kind }), fits(piece(lines[block.lowerBound]), piece(lines[other.lowerBound])) else { continue }
                    for (one, two) in zip(block, other) {
                        exchanged[one].words = crossed(lines[one].words, lines[two].words)
                        exchanged[two].words = crossed(lines[two].words, lines[one].words)
                        done.formUnion([one, two])
                    }
                }
            }
        }
        return (exchanged, done)
    }

    private static func piece(_ line: Line) -> String { line.words.split(separator: "\n").first.map(String.init) ?? "" }

    /// `own`, piece by piece, with the words of `other` and its own numbers. A piece that has no counterpart
    /// would tell which of the two this is, so it's covered; one that's all numbers stays.
    private static func crossed(_ own: String, _ other: String) -> String {
        let theirs = other.split(separator: "\n").map(String.init)
        return own.split(separator: "\n").map(String.init).enumerated().map { index, piece in
            if theirs.indices.contains(index), fits(piece, theirs[index]) { return numbered(theirs[index], as: piece) }
            return number.matches(in: piece).count > 0 && piece.words.count(where: \.isLetters) < 3 ? piece : covered
        }.joined(separator: "\n")
    }

    private static let number = Pattern(#"([£$€]?)\d(?:[\d.,:]*\d)?\s?([\p{L}%]*)"#)
    /// Whether each number of one has one of the same sort in the other: a price for a price, minutes for minutes.
    private static func fits(_ one: String, _ other: String) -> Bool {
        let ours = number.matches(in: one), theirs = number.matches(in: other)
        return ours.count == theirs.count && zip(ours, theirs).allSatisfy { $0[1] == $1[1] && Facts.plural($0[2]!) == Facts.plural($1[2]!) }
    }

    /// `text` with the numbers of `other` in its own numbers' places.
    private static func numbered(_ text: String, as other: String) -> String {
        var numbered = "", end = text.startIndex
        for (own, its) in zip(number.matches(in: text), number.matches(in: other)) {
            numbered += text[end..<own.range.lowerBound] + its[0]!
            end = own.range.upperBound
        }
        return numbered + text[end...]
    }
}

extension String {
    /// Whether a word stands in it, by itself or as several.
    func has(_ word: String) -> Bool {
        let own = words.map(\.folded), sought = Table.key(word), many = Table.key(Facts.plural(word))
        return own.indices.contains { own[$0...].starts(with: sought) || own[$0...].starts(with: many) }
    }

    fileprivate func swapping(_ word: String, for other: String) -> String {
        var table = Table()
        table.add(Pair(kind: .fact, real: word, made: other))
        return table.swap(self, to: .made)
    }

    /// Its words up to the first number.
    fileprivate var titled: [String] { words.prefix(while: \.isLetters).map(\.folded) }
}
