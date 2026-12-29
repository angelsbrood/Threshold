import Foundation

/// What stands for a real name: a common one, drawn from the same pool for everybody, so it says nothing of the one
/// it stands for, and a real one that slips through doesn't stand out among them.
enum Invented {
    /// `either`: somebody's as well as a place's, "a train from Clayton" and "Clayton sent you a photo".
    enum Kind: CaseIterable { case given, family, town, either, word }

    private static func pieces(_ text: String) -> [String] { text.split(separator: " ").map(String.init) }
    /// Of many languages, and none that's an ordinary word too or stands within one, so that one is found wherever it's sent.
    static let common: [Kind: [String]] = [
        .given: pieces("""
        Karen Kevin Gavin Janet Trevor Stuart Brenda Dennis Sandra Gerald Denise Keith Nigel Yvonne Bernard Conrad Desmond Edmund Heidi Joanna Kirsten Jerome Julian Kenneth Leonard Malcolm Norman \
        Sabrina Patrick Quentin Ursula Raymond Valerie Samuel Wanda Theodore Audrey Beatrice Cecilia Deborah Alistair Eleanor Frances Cedric Harriet Edgar Ingrid Jacqueline Geoffrey \
        Katherine Harold Isaac Margaret Jonathan Natalie Laurence Marcus Rebecca Rosalind Stephanie Christine Wesley Dorothy Emily Gillian Duncan Hannah Frederick Jessica Kathleen Miriam Naomi \
        Roberta Maurice Virginia Wendy Zelda Bernadette Derek Ernest Hilda Floyd Judith Kristin Jeremy Louise Mitchell Priscilla Nicholas Tabitha Rupert Sidney Wilma Tobias Carlos Miguel Diego Lucia \
        Rafael Giovanni Chiara Pierre Jacques Yvette Natasha Tatiana Ahmed Fatima Hassan Leila Khalid Aisha Sanjay Indira Deepak Akira Kenji Hiroshi Naoko Kwame
        """),
        .family: pieces("""
        Peterson Anderson Johnson Robinson Thompson Harrison Stevenson Richardson Henderson Patterson Simpson Morrison Nicholson Donaldson Gibson Jackson Mathews Parkinson Watson \
        Wilson Edwards Roberts Stephens Hopkins Jenkins Watkins Dawkins Hawkins Perkins Rollins Griffiths Hughes Lloyd Pritchard Vaughan MacDonald McKenzie McCarthy McBride McGregor Sinclair \
        Drummond Gallagher Kennedy Sullivan Donovan Callahan Flanagan Brennan Doherty Gilmore Lombardi Ferrari Gonzales Hernandez Rodriguez Martinez Fernandez Lopez Sanchez Ramirez Torres Alvarez \
        Mendoza Castillo Schmidt Hoffman Zimmerman Schultz Krueger Lehmann Kaufman Andersen Jensen Hansen Olsen Petersen Nielsen Johansson Lefebvre Fournier Moreau Laurent Novak Ivanov Rahman \
        Hussain Chaudhry Sharma Kapoor Nakamura Yamamoto Suzuki Kobayashi Nguyen Zhang Atkinson Barnett Bartlett Bradshaw Cunningham Dempsey Elliott Emerson Farrell Garrett Goodwin Humphrey \
        Lindsay Newman Norris Osborne Pearson Randolph Reynolds Townsend Wallace Whitaker Wyatt
        """),
        .town: pieces("""
        Georgetown Newport Manchester Lexington Arlington Bristol Cambridge Canterbury Cleveland Exeter Glasgow Marlborough Norwich Nottingham Plymouth Portland Princeton Rochester Southampton \
        Belfast Aberdeen Berwick Brighton Dunedin Hobart Napier Fremantle Geelong Kelowna Moncton Bedford Burlington Winchester Lancaster Stockton Richmond Hartford
        """),
        .either: pieces("""
        Clayton Lincoln Preston Kendall Stafford Sheldon Hartley Langley Dayton Sutton Trenton Winslow Kingston Milford Carlisle Douglas Prescott Hamilton Crawford Holloway Thornton Baldwin Sheridan \
        Montgomery Madison
        """),
    ]
    private static let starts = pieces("Tar Cor Mar Bren Dar Lor Hal Fen Jas Kel Mer Nor Per Quil Ros Sor Tal Wen Yar Zel El Is Or Av Ned Ril Sel Tov Ul Vel"),
                       ends = pieces("len win rin dan ley vin sen mer lin ren don nor lan ric wen som")

    /// Which pool a name is from.
    static func kind(of name: String) -> Kind? { common.first { $0.value.contains { $0.folded == name.folded } }?.key }

    /// A name that `isTaken` doesn't know. A word nobody has, put together from pieces, stands for a thing no like
    /// word is known for, and for names where a page has hundreds of people and the pool runs out.
    static func name(_ kind: Kind, by draw: inout some RandomNumberGenerator, isTaken: (String) -> Bool) -> String {
        for kind in kind == .either ? [.either, .given] : [kind] {
            if let name = common[kind]?.shuffled(using: &draw).first(where: { !isTaken($0.folded) }) { return name }
        }
        var middle = ""
        for turn in 1... {
            let name = starts.randomElement(using: &draw)! + middle + ends.randomElement(using: &draw)!
            if name.count >= 6, !Lexicon.isOrdinary(name.folded), !Lexicon.isOrdinary(name), !Lexicon.given.contains(name.folded), !isTaken(name.folded) { return name }
            // The pieces run out too: then one more goes between.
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
        /// It may be what to do instead: "Bill Marlowe Books £600".
        var isOrder = false
        /// Nil where it may be one or somebody: this Mac doesn't know the word.
        var isPlace: Bool? = false
        /// "H Marlowe", "Hettie M": a letter of it is all that stands of a name.
        var isInitials = false
        /// It's asked about in this line, whatever it was elsewhere: "Order for Mere".
        var isHere = false
        /// It stands where any word may have a capital. Without any model at home it's none.
        var isBare = false
    }

    private static let particles: Set<String> = ["van", "von", "der", "den", "de", "da", "di", "del", "della", "la", "le", "bin", "bint", "ibn", "al", "el", "ter", "ten", "dos", "du", "of"]

    /// The names in `text`, a word each, but a surname with its "van der" as one. `isKnown`: a word already
    /// in the key. `isOwn`: a word of the site's own name. `isSmall`: a word that stands somewhere in small
    /// letters, so it may be no name. `isPlain`: one that's known to be none. `isAsk`: the person's own words, where names may come without a capital.
    /// `hidesPlaces`: where the person is somewhere is private here, so the places around it are too.
    static func names(in text: String, isAsk: Bool = false, hidesPlaces: Bool = false, isKnown: (String) -> Bool, isOwn: (String) -> Bool, isSmall: (String) -> Bool, isPlain: (String) -> Bool) -> Set<Name> {
        var names: Set<Name> = []
        for piece in text.split(whereSeparator: { "\n·|•".contains($0) }).map(String.init) {
            let words = piece.words
            guard words.contains(where: { $0.isLetters && ($0.isCapitalized || isAsk) }) else { continue }
            let (people, others) = Lexicon.names(in: piece), tagged = (people: people, others: hidesPlaces || isAsk ? [] : others, hidden: hidesPlaces || isAsk ? others : [])
            for run in runs(of: words, in: piece) {
                let found = self.names(in: run, of: words, piece, tagged, isAsk, isKnown, isOwn, isSmall, isPlain)
                names.formUnion(found)
                // "Seo-yeon" and "al-Masri": the other half of a name. "Kelowna-based" has none.
                for index in run { if let name = found.first(where: { $0.words == words[index].text }) {
                    func isHalf(_ one: Int, _ next: Int) -> Bool { words.indices.contains(one) && words.indices.contains(next) && piece[words[one].range.upperBound..<words[next].range.lowerBound] == "-" }
                    let from = isHalf(index - 1, index) && particles.contains(words[index - 1].folded) ? index - 1 : index, to = isHalf(index, index + 1) && words[index + 1].isLetters && !words[index + 1].isCapitalized && (!Lexicon.isOrdinary(words[index + 1].folded) || Lexicon.given.contains(words[index + 1].folded)) ? index + 1 : index
                    if from < to, name.isUnsure { names.remove(name) }
                    if from < to { names.insert(Name(words: String(piece[words[from].range.lowerBound..<words[to].range.upperBound]), isFamily: name.isFamily, isUnsure: name.isUnsure, isPlace: name.isPlace)) }
                } }
                names.formUnion(initials(in: run, of: words, piece) { word, isLast in
                    isKnown(word.folded) || found.contains { !$0.isUnsure && $0.words == word.text } || isLast && (tagged.people.contains(word.folded) || Lexicon.given.contains(word.folded) || !Lexicon.isOrdinary(word.folded) || run.count == words.count)
                })
            }
            for word in open(words, piece, but: Set(names.flatMap { $0.words.words.map(\.folded) }), isKnown, isOwn, isPlain) { names.insert(Name(words: word.word.text, isUnsure: true, isPlace: tagged.others.contains(word.word.folded) || tagged.hidden.contains(word.word.folded) ? true : nil, isHere: word.isHere, isBare: !word.isHere && !Lexicon.isMeaningless(word.word.folded))) }
            guard isAsk else { continue }
            for word in words where word.isLetters && !word.isCapitalized && !Lexicon.isOrdinary(word.folded) && !particles.contains(word.folded) {
                let lifted = piece.replacingCharacters(in: word.range, with: word.text.capitalized)
                if Lexicon.isSpelled(word.text.capitalized) || Lexicon.given.contains(word.folded) || Lexicon.names(in: lifted).people.contains(word.folded) { names.insert(Name(words: word.text.capitalized, isFamily: false)) }
            }
        }
        return names
    }

    /// Every other word with a capital: no list has all names, so each is asked about, once. After a small word, "Order for Mere", and
    /// before what somebody does, "Mere sent", it's asked about in that line too, whatever it was elsewhere.
    private static func open(_ words: [Word], _ text: String, but found: Set<String>, _ isKnown: (String) -> Bool, _ isOwn: (String) -> Bool, _ isPlain: (String) -> Bool) -> [(word: Word, isHere: Bool)] {
        func isBeside(_ index: Int, _ next: Int) -> Bool { words.indices.contains(index) && words.indices.contains(next) && text[words[index].range.upperBound..<words[next].range.lowerBound] == " " }
        return words.indices.compactMap { index in
            let word = words[index]
            guard word.isLetters, !word.text.contains(where: { "'’".contains($0) }), word.isCapitalized, word.text.count > 1 || !Lexicon.isOrdinary(word.folded), !Regions.isWide(word.folded), !found.contains(word.folded), !isKnown(word.folded), !isOwn(word.folded), !Lexicon.titles.contains(word.folded), !Lexicon.isWeekday(word.folded) else { return nil }
            let begins = index == 0 || text[words[index - 1].range.upperBound..<word.range.lowerBound].contains(where: ".!?:".contains), isActing = begins && isBeside(index, index + 1) && !words[index + 1].isCapitalized && Lexicon.isVerb(words[index + 1], in: text) && !Lexicon.isBetween(word, in: text)
            let isAfterSmall = isBeside(index - 1, index) && words[index - 1].isLetters && !words[index - 1].isCapitalized && !word.isUpper
            // "How shall we reach August?" is about somebody, or not; "3 August" and "August 2027" aren't.
            if Lexicon.isDay(word.folded) { return isAfterSmall && word.text.count > 2 && !(isBeside(index, index + 1) && !words[index + 1].isLetters) || isActing ? (word, true) : nil }
            // And so it is after a name: "Winslow Price".
            if isAfterSmall || isActing || isBeside(index - 1, index) && (found.contains(words[index - 1].folded) || isKnown(words[index - 1].folded)) { return (word, true) }
            return isPlain(word.folded) || word.isUpper && word.text.count < 4 ? nil : (word, false)
        }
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
                              _ isKnown: (String) -> Bool, _ isOwn: (String) -> Bool, _ isSmall: (String) -> Bool, _ isPlain: (String) -> Bool) -> Set<Name> {
        /// An abbreviation, in a line that isn't all capitals.
        func isShort(_ word: Word) -> Bool { word.isUpper && word.text.count <= 5 && words.contains { $0.isLetters && !$0.isUpper } }
        func isStrange(_ word: Word) -> Bool { (word.text.count > 1 || !word.text.first!.isUppercase) && (!Lexicon.isOrdinary(word.folded) || isMarked(word)) && !isPlain(word.folded) && !isShort(word) }
        /// "Müller", which without its marks is a word: "muller".
        func isMarked(_ word: Word) -> Bool { word.text.lowercased() != word.folded && word.text.count > 1 && Lexicon.isOrdinary(word.folded) && !Lexicon.isSpelled(word.text.lowercased()) }
        /// "Bath", where the places around the person are private.
        func isPlace(_ word: Word) -> Bool { tagged.hidden.contains(word.folded) && !isSmall(word.folded) && !isPlain(word.folded) }
        func isGiven(_ word: Word) -> Bool { Lexicon.given.contains(word.folded) }
        func isTagged(_ word: Word) -> Bool { tagged.people.contains(word.folded) }
        func isPlaces(_ word: Word) -> Bool? { !isTagged(word) && (tagged.others.contains(word.folded) || isPlace(word)) ? true : isGiven(word) ? false : nil }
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
                // "Will you come?", "Will sent you a photo", "Mark as read", "Summer, 14 June": at the start it may be either.
                else if isGiven(word) && Lexicon.isOrdinary(word.folded) { isWhole ? (isTagged(word) ? true : nil) : !begins || isAsk && ",:!".contains(after.first ?? " ") ? true : nil }
                else if isPlace(word) && !isStrange(word) { isWhole || !begins ? nil : false }
                else if !isStrange(word) { false }
                else if isGiven(word) || isAsk && isTagged(word) { true }
                // "Daubenton's bat" is called after somebody, and is nobody's.
                else if !isAsk, String(after.prefix(3)).folded == "'s ", after.dropFirst(3).first?.isLowercase == true { nil }
                else if isTagged(word) { nil }
                // "Santiago" is a place, and somebody. In the ask it's as private as a name.
                else if !isAsk && !isWhole && tagged.others.contains(word.folded) { nil }
                // "XS", "VIP".
                else { isSpelled || isMarked(word) || isSmall(word.folded) || word.isUpper && word.text.count < 4 ? nil : true }
            return isName == false ? [] : [Name(words: word.text, isUnsure: isName == nil, isPlace: isPlaces(word))]
        }
        var names: Set<Name> = [], taken = 0, particle: String.Index?
        for index in run {
            let word = words[index]
            if !word.isCapitalized { particle = particle ?? word.range.lowerBound; continue }
            defer { particle = nil }
            // "Tell Bohdan I'm late."
            if word.folded == "i" || word.folded.hasPrefix("i'") { continue }
            let isSurname = taken == 1 && index == run.upperBound - 1 && run.count == 2 && !isShort(word)
            guard isKnown(word.folded) || isStrange(word) || isTagged(word) || isPlace(word) || taken > 0 && particle != nil || isGiven(word) && !Lexicon.isDay(word.folded) || isSurname || index == surname, !isOwn(word.folded) || isKnown(word.folded) || index == surname, word.text.count > 1 else { continue }
            // "Latchkin Locks" may be a firm, and what it does is worth knowing; after a name people have, it's a surname.
            // "Hettie Price" may be somebody, though the page has a price too.
            let isUnsure = !isKnown(word.folded) && !isTagged(word) && (isStrange(word) ? isSmall(word.folded) && !isGiven(word) : isPlace(word) || isSurname && (isSmall(word.folded) || isPlain(word.folded) || !isGiven(words[run.lowerBound]) && !isKnown(words[run.lowerBound].folded)))
            names.insert(Name(words: particle.map { String(text[$0..<word.range.upperBound]) } ?? word.text, isFamily: taken > 0, isUnsure: isUnsure, isPlace: taken > 0 && isPlaces(word) == nil ? false : isPlaces(word)))
            taken += 1
        }
        return names
    }
}
