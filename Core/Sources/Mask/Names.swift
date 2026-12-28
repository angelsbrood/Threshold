import Foundation

/// Names that are nobody's: put together from pieces, so there are always more of them, and none says
/// anything of the one it stands for. The same pieces for everybody.
enum Invented {
    private static func pieces(_ text: String) -> [String] { text.split(separator: " ").map(String.init) }
    private static let given = (pieces("Tar Cor Mar Bren Dar Lor Hal Fen Jas Kel Mer Nor Per Quil Ros Sor Tal Wen Yar Zel El Is Or Av Ned Ril Sel Tov Ul Vel"),
                                pieces("len win rin dan ley vin sen mer lis ren don nis lan ric wen som"))
    private static let family = (pieces("Ash Bram Cald Dray Elm Fair Garn Hax Ing Kest Lang Mort Nett Oak Pem Rack Sel Thorn Under Wex Brock Corn Dun Eld Fos Gris Hol Ketter"),
                                 pieces("combe wick mere thwaite bourne cott erby ington ersley enham astow ingdon erton ulme"))

    /// A name that `isTaken` doesn't know, and that this Mac's dictionaries don't either. No ending is a
    /// surname by itself: "Grisfield" would hold a real Field.
    static func name(isFamily: Bool, by draw: inout some RandomNumberGenerator, isTaken: (String) -> Bool) -> String {
        let (starts, ends) = isFamily ? family : given
        var middle = ""
        for turn in 1... {
            let name = starts.randomElement(using: &draw)! + middle + ends.randomElement(using: &draw)!
            if name.count >= 6, !Lexicon.isOrdinary(name.folded), !Lexicon.isOrdinary(name), !Lexicon.given.contains(name.folded), !isTaken(name.folded) { return name }
            // The pieces run out on a page with hundreds of people: then one more goes between.
            if turn % 200 == 0 { middle += ["a", "e", "o"].randomElement(using: &draw)! + ["l", "n", "r", "v"].randomElement(using: &draw)! }
        }
        fatalError("there's always another name")
    }
}

extension Invented {
    private static let sayings = [
        "The blue folder is on the second shelf.", "Bring the long ladder when you can.", "The lamp in the hall is working again.", "I've left the parcel by the back stairs.", "There's soup in the green pot.",
        "The spare chairs are in the shed.", "Take the wide path round the pond.", "The kettle needs a new lid.", "Your umbrella is still in our cupboard.", "The tall window sticks a little.",
        "I found the missing jigsaw piece.", "The library shelf is finished at last.", "Please keep the wooden crate.", "The radio only plays one station.", "The curtains came out well.",
    ]

    /// Something to say that means nothing: one sentence to three, whatever the real text's length.
    static func sentences(by draw: inout some RandomNumberGenerator, isTaken: (String) -> Bool) -> [String] {
        Array(sayings.filter { !isTaken($0) }.shuffled(using: &draw).prefix(Int.random(in: 1...3, using: &draw)))
    }
}

/// Finding people in a text, by code and this Mac's tagger: which of its words are a person's name.
enum People {
    struct Name: Hashable {
        let words: String
        var isFamily = false
        /// It may as well be something else, "French" or "Olive" by itself: a local model says, and where none does it's a name.
        var isUnsure = false
        /// "H Marlowe", "Hettie M": a letter of it is all that stands of a name.
        var isInitials = false
    }

    private static let particles: Set<String> = ["van", "von", "der", "den", "de", "da", "di", "del", "della", "la", "le", "bin", "bint", "ibn", "al", "el", "ter", "ten", "dos", "du", "of"]

    /// The names in `text`, a word each, but a surname with its "van der" as one. `isKnown`: a word already
    /// in the key. `isOwn`: a word of the site's own name. `isSmall`: a word that stands somewhere in small
    /// letters, so it's no name. `isAsk`: the person's own words, where names may come without a capital.
    /// `hidesPlaces`: where the person is somewhere is private here, so the places around it are too.
    static func names(in text: String, isAsk: Bool = false, hidesPlaces: Bool = false, isKnown: (String) -> Bool, isOwn: (String) -> Bool, isSmall: (String) -> Bool) -> Set<Name> {
        var names: Set<Name> = []
        for piece in text.split(whereSeparator: { "\n·|•".contains($0) }).map(String.init) {
            let words = piece.words
            guard words.contains(where: { $0.isLetters && ($0.isCapitalized || isAsk) }) else { continue }
            let (people, others) = Lexicon.names(in: piece), tagged = (people: people, others: hidesPlaces ? [] : others, hidden: hidesPlaces ? others : [])
            for run in runs(of: words, in: piece) {
                let found = self.names(in: run, of: words, piece, tagged, isAsk, isKnown, isOwn, isSmall)
                names.formUnion(found)
                names.formUnion(initials(in: run, of: words, piece) { word, isLast in
                    isKnown(word.folded) || found.contains { !$0.isUnsure && $0.words == word.text } || isLast && (tagged.people.contains(word.folded) || Lexicon.given.contains(word.folded) || !Lexicon.isOrdinary(word.folded) || run.count == words.count)
                })
            }
            guard isAsk else { continue }
            for word in words where word.isLetters && !word.isCapitalized && !Lexicon.isOrdinary(word.folded) && !particles.contains(word.folded) {
                let lifted = piece.replacingCharacters(in: word.range, with: word.text.capitalized)
                if Lexicon.isSpelled(word.text.capitalized) || Lexicon.given.contains(word.folded) || Lexicon.names(in: lifted).people.contains(word.folded) { names.insert(Name(words: word.text.capitalized, isFamily: false)) }
            }
        }
        return names
    }

    /// Words with a capital that stand side by side, and the "van der" between two of them.
    private static func runs(of words: [Word], in text: String) -> [Range<Int>] {
        var runs: [Range<Int>] = [], index = 0
        while index < words.count {
            guard words[index].isLetters, words[index].isCapitalized else { index += 1; continue }
            var end = index + 1
            while end < words.count, words[end].isLetters {
                let between = text[words[end - 1].range.upperBound..<words[end].range.lowerBound]
                let isInitial = words[end - 1].text.count == 1 && between == ". "
                guard between == " " || between == "-" || between == "\u{a0}" || isInitial else { break }
                if words[end].isCapitalized { end += 1; continue }
                let ahead = words[end...].prefix { particles.contains($0.folded) }.count
                guard ahead > 0, end + ahead < words.count, words[end + ahead].isCapitalized else { break }
                end += ahead
            }
            runs.append(index..<end)
            index = end
        }
        return runs
    }

    /// "H. Marlowe", "Hettie M.": a letter beside a name begins one too.
    private static func initials(in run: Range<Int>, of words: [Word], _ text: String, isName: (_ word: Word, _ isLast: Bool) -> Bool) -> [Name] {
        func isLetter(_ index: Int) -> Bool {
            guard words[index].isCapitalized, words[index].text.count == 1 else { return false }
            return text[words[index].range.upperBound...].first == "." || !["a", "i"].contains(words[index].folded)
        }
        var names: [Name] = []
        for index in run where !isLetter(index) && words[index].isCapitalized {
            let before = run[..<index].reversed().prefix(while: isLetter).count, isLast = index == run.upperBound - 1
            if before > 0, isName(words[index], isLast) {
                names.append(Name(words: words[index].text, isFamily: true))
                names.append(Name(words: words[(index - before)...index].map(\.text).joined(separator: " "), isFamily: true, isInitials: true))
            } else if index + 2 == run.upperBound, isLetter(index + 1), isName(words[index], false) {
                names.append(Name(words: "\(words[index].text) \(words[index + 1].text)", isInitials: true))
            }
        }
        return names
    }

    private static func names(in run: Range<Int>, of words: [Word], _ text: String, _ tagged: (people: Set<String>, others: Set<String>, hidden: Set<String>), _ isAsk: Bool,
                              _ isKnown: (String) -> Bool, _ isOwn: (String) -> Bool, _ isSmall: (String) -> Bool) -> Set<Name> {
        /// An abbreviation, in a line that isn't all capitals.
        func isShort(_ word: Word) -> Bool { word.isUpper && word.text.count <= 5 && words.contains { $0.isLetters && !$0.isUpper } }
        func isStrange(_ word: Word) -> Bool { word.text.count > 1 && !Lexicon.isOrdinary(word.folded) && !isSmall(word.folded) && !isShort(word) }
        /// "Bath", where the places around the person are private.
        func isPlace(_ word: Word) -> Bool { tagged.hidden.contains(word.folded) && !isSmall(word.folded) }
        func isGiven(_ word: Word) -> Bool { Lexicon.given.contains(word.folded) }
        func isTagged(_ word: Word) -> Bool { tagged.people.contains(word.folded) }
        var run = run
        // The site's own name isn't anybody's, wherever it stands.
        let all = run
        while let first = run.first, isOwn(words[first].folded), !isKnown(words[first].folded) { run = run.dropFirst() }
        while let last = run.last, isOwn(words[last].folded), !isKnown(words[last].folded) { run = run.dropLast() }
        // But "Hettie Marsh" and "Dr Marsh" are somebody's, at Marsh Lane Pharmacy too.
        var surname: Int?
        if let last = run.last, run.upperBound + 1 == all.upperBound, isGiven(words[last]) || isStrange(words[last]) || isKnown(words[last].folded) || Lexicon.titles.contains(words[last].folded) {
            surname = run.upperBound
            run = run.lowerBound..<all.upperBound
        }
        // "Dr Ford": whatever follows a title is a name, an ordinary word too.
        let title = run.last { Lexicon.titles.contains(words[$0].folded) && $0 + 1 < run.upperBound && words[$0].folded != "st" }
        if let title {
            return Set(run[(title + 1)...].filter { words[$0].text.count > 1 && words[$0].isCapitalized }.enumerated().map { Name(words: words[$1].text, isFamily: $0 > 0 || title + 2 == run.upperBound) })
        }
        // "Message Hettie", "New Message From Hettie": what comes before a name.
        while let first = run.first, !isKnown(words[first].folded), !isGiven(words[first]), !isStrange(words[first]), !isPlace(words[first]), run.count > 1 || !isTagged(words[first]) { run = run.dropFirst() }
        guard let first = run.first else { return [] }
        let isWhole = run.lowerBound == 0 && run.upperBound == words.count
        let begins = run.lowerBound == 0 || ".!?:".contains(text[..<words[run.lowerBound].range.lowerBound].last { !$0.isWhitespace } ?? ".")
        let after = text[words[run.upperBound - 1].range.upperBound...]

        if run.count == 1 {
            let word = words[first], isSpelled = Lexicon.isSpelled(word.text)
            // Whether it's a name, or nil where it may be.
            let isName: Bool? = if isKnown(word.folded) { true }
                else if Lexicon.isDay(word.folded) && !isTagged(word) { false }
                // "Will you come?", "Will sent you a photo", "Mark as read": at the start it may be either.
                else if isGiven(word) && Lexicon.isOrdinary(word.folded) { isWhole ? (isTagged(word) ? true : nil) : !begins || ",:!".contains(after.first ?? " ") ? true : nil }
                else if isPlace(word) && !isStrange(word) { isWhole || !begins ? nil : false }
                else if !isStrange(word) { false }
                else if isGiven(word) || isTagged(word) { true }
                // A place or a firm in the middle of other words stays the site's. In the ask it's as private as a name.
                else if !isAsk && !isWhole && tagged.others.contains(word.folded) { false }
                // "XS", "VIP".
                else { isSpelled || word.isUpper && word.text.count < 4 ? nil : true }
            return isName == false ? [] : [Name(words: word.text, isUnsure: isName == nil)]
        }
        var names: Set<Name> = [], taken = 0, particle: String.Index?
        for index in run {
            let word = words[index]
            if !word.isCapitalized { particle = particle ?? word.range.lowerBound; continue }
            defer { particle = nil }
            let isSurname = taken == 1 && index == run.upperBound - 1 && run.count == 2 && !isShort(word)
            guard isKnown(word.folded) || isStrange(word) || isTagged(word) || isPlace(word) || taken > 0 && particle != nil || isGiven(word) && !Lexicon.isDay(word.folded) || isSurname || index == surname, !isOwn(word.folded) || isKnown(word.folded) || index == surname, word.text.count > 1 else { continue }
            // "Latchkin Locks" may be a firm, and what it does is worth knowing; after a name people have, it's a surname.
            // "Hettie Price" may be somebody, though the page has a price too.
            let isUnsure = !isKnown(word.folded) && !isStrange(word) && !isTagged(word) && (isPlace(word) || isSurname && (isSmall(word.folded) || !isGiven(words[run.lowerBound]) && !isKnown(words[run.lowerBound].folded)))
            names.insert(Name(words: particle.map { String(text[$0..<word.range.upperBound]) } ?? word.text, isFamily: taken > 0, isUnsure: isUnsure))
            taken += 1
        }
        return names
    }
}
