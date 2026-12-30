import Foundation

/// Finding people in a text, by code and this Mac's tagger: which of its words are a person's name.
enum People {
    struct Name: Hashable {
        let words: String
        /// It may as well be something else, "French" or "Olive" by itself: a local model says, and where none does it's a name.
        var isUnsure = false
        /// It may be what to do instead: "Bill Marlowe Books £600".
        var isOrder = false
        /// Nil where it may be one or somebody: this Mac doesn't know the word.
        var isPlace: Bool? = false
        /// It's asked about in this line, whatever it was elsewhere: "Order for Mere".
        var isHere = false
        /// It stands where any word may have a capital. Without any model at home it's none.
        var isBare = false
    }

    private static let particles: Set<String> = ["van", "von", "der", "den", "de", "da", "di", "del", "della", "la", "le", "bin", "bint", "ibn", "al", "el", "ter", "ten", "dos", "du", "of"]
    /// Those that begin a surname after a first name: "Hettie of Bath" isn't called "of Bath".
    private static let joining = particles.subtracting(["of"])
    /// Those that are no words of a line by themselves.
    static let leading = particles.subtracting(["den", "bin", "ten", "of", "al", "el", "le"])
    /// And those that begin a surname in the name of a site: "Le Goff Dental".
    static let beginning = leading.union(["al", "el", "le"])

    /// The names in `text`, a word each, but a surname with its "van der" as one. `isKnown`: a word already
    /// in the key. `isOwn`: a word of the site's own name. `isSmall`: a word that stands somewhere in small
    /// letters, so it may be no name. `isPlain`: one that's known to be none. `isAsk`: the person's own words, where names may come without a capital.
    /// `hidesPlaces`: where the person is somewhere is private here, so the places around it are too.
    static func names(in text: String, isAsk: Bool = false, hidesPlaces: Bool = false, isKnown: (String) -> Bool, isTown: (String) -> Bool = { _ in false }, isOwn: (String) -> Bool, isSmall: (String) -> Bool, isPlain: (String) -> Bool, isOfAName: (String) -> Bool = { _ in false }) -> Set<Name> {
        var names: Set<Name> = []
        for piece in text.split(whereSeparator: { "\n·|•".contains($0) }).map(String.init) {
            let words = piece.words
            if !isAsk { for (index, isBare) in small(words, piece, isKnown, isOwn) { names.insert(Name(words: words[index].text, isUnsure: true, isHere: true, isBare: isBare)) } }
            // "abdulrahman bin rashid" and "F. De Luca": what stands between is of the surname, whatever a model says of it.
            for index in words.indices where isKnown(words[index].folded) {
                if let from = surname(words, piece, endingAt: index), isKnown(words[from - 1].folded) || words[from - 1].isInitial && words[from - 1].isCapitalized { names.insert(Name(words: String(piece[words[from].range.lowerBound..<words[index].range.upperBound]))) }
            }
            guard words.contains(where: { $0.isLetters && ($0.isCapitalized || isAsk) }) else { continue }
            let (people, others) = Lexicon.names(in: piece), tagged = (people: people, others: hidesPlaces || isAsk ? [] : others, hidden: hidesPlaces || isAsk ? others : [])
            // "Seo-yeon" and "al-Masri": with the other half of a name. "Kelowna-based" has none.
            func whole(_ index: Int) -> String {
                func isHalf(_ one: Int, _ next: Int) -> Bool { words.indices.contains(one) && words.indices.contains(next) && piece[words[one].range.upperBound..<words[next].range.lowerBound] == "-" }
                func isAName(_ word: Word) -> Bool { word.isLetters && !word.isCapitalized && (!Lexicon.isOrdinary(word.folded) || Lexicon.given.contains(word.folded) || word.text.count < 4 && !Lexicon.isBetween(word, in: piece)) }
                var from = isHalf(index - 1, index) && particles.contains(words[index - 1].folded) ? index - 1 : index
                // "de la Cruz, Per".
                while from == index || !words[from].isCapitalized, from > 0, leading.contains(words[from - 1].text), piece[words[from - 1].range.upperBound..<words[from].range.lowerBound] == " " { from -= 1 }
                let to = isHalf(index, index + 1) && isAName(words[index + 1]) ? index + 1 : index
                return String(piece[words[from].range.lowerBound..<words[to].range.upperBound])
            }
            for run in runs(of: words, in: piece) {
                let found = self.names(in: run, of: words, piece, tagged, isAsk, isKnown, isTown, isOwn, isSmall, isPlain)
                names.formUnion(found)
                for index in run { if let name = found.first(where: { $0.words == words[index].text }), case let whole = whole(index), whole != name.words {
                    if name.isUnsure { names.remove(name) }
                    names.insert(Name(words: whole, isUnsure: name.isUnsure, isPlace: name.isPlace))
                } }
                names.formUnion(besideInitials(in: run, of: words, piece) { word, isLast in
                    isKnown(word.folded) || found.contains { !$0.isUnsure && $0.words == word.text } || isLast && (tagged.people.contains(word.folded) || Lexicon.given.contains(word.folded) || !Lexicon.isOrdinary(word.folded) || run.count == words.count || run.upperBound == words.count && "–—-".contains(piece[..<words[run.lowerBound].range.lowerBound].last { $0 != " " } ?? " "))
                })
            }
            for word in open(words, piece, but: Set(names.flatMap { $0.words.words.map(\.folded) }), isKnown, isOwn, isPlain, isOfAName) { names.insert(Name(words: words.firstIndex { $0.range == word.word.range }.map(whole)!, isUnsure: true, isPlace: tagged.others.contains(word.word.folded) || tagged.hidden.contains(word.word.folded) ? true : nil, isHere: word.isHere, isBare: isOwn(word.word.folded) || !word.isHere && !Lexicon.isMeaningless(word.word.folded))) }
            guard isAsk else { continue }
            for word in words where word.isLetters && !word.isCapitalized && !Lexicon.isOrdinary(word.folded) && !particles.contains(word.folded) {
                let lifted = piece.replacingCharacters(in: word.range, with: word.text.capitalized)
                if Lexicon.isSpelled(word.text.capitalized) || Lexicon.given.contains(word.folded) || Lexicon.names(in: lifted).people.contains(word.folded) { names.insert(Name(words: word.text.capitalized)) }
            }
        }
        return names
    }

    /// Where a surname that ends at `index` begins, if small words lead up to it and some word stands before: at "bin" in "abdulrahman bin rashid".
    private static func surname(_ words: [Word], _ text: String, endingAt index: Int) -> Int? {
        var from = index
        while from > 0, from == index || joining.contains(words[from].folded), [" ", "-", ". "].contains(text[words[from - 1].range.upperBound..<words[from].range.lowerBound]) { from -= 1 }
        return from + 1 < index && !joining.contains(words[index].folded) ? from + 1 : nil
    }

    /// The words in small letters that may be somebody all the same: a first name or what's in no dictionary, "a parcel for leilani", who's
    /// greeted, "hi bo, all ok?", what stands beside a name, "leilani öztürk", and a line of nothing but such words, "jean-luc choi".
    private static func small(_ words: [Word], _ text: String, _ isKnown: (String) -> Bool, _ isOwn: (String) -> Bool) -> [(Int, isBare: Bool)] {
        func isStrange(_ word: Word) -> Bool { word.isLetters && word.text.count > 1 && (!Lexicon.isOrdinary(word.folded) || word.text.lowercased() != word.folded || Lexicon.given.contains(word.folded)) }
        func isBeside(_ one: Int, _ next: Int) -> Bool { words.indices.contains(one) && words.indices.contains(next) && [" ", "-"].contains(text[words[one].range.upperBound..<words[next].range.lowerBound]) }
        let isAll = 2...4 ~= words.count && words.contains(where: isStrange) && words.allSatisfy { $0.isLetters && !$0.isCapitalized && (isStrange($0) || !Lexicon.isBetween($0, in: text)) }
        return words.indices.compactMap { index in
            let word = words[index]
            guard word.isLetters, word.text.count > 1, !word.isCapitalized, !isKnown(word.folded) else { return nil }
            let isBesideSomebody = isBeside(index - 1, index) && isKnown(words[index - 1].folded) || isBeside(index, index + 1) && isKnown(words[index + 1].folded)
            if isAll || isStrange(word) && isBesideSomebody || surname(words, text, endingAt: index).map({ isKnown(words[$0 - 1].folded) }) == true { return (index, false) }
            if index == 1, isBeside(0, 1), text[word.range.upperBound...].first.map({ ",.!".contains($0) }) != false, Lexicon.isGreeting(words[0], in: text), Lexicon.isMeaningless(word.folded) || !Lexicon.isBetween(word, in: text) { return (index, false) }
            return isStrange(word) && !isOwn(word.folded) && !(Lexicon.isOrdinary(word.folded) && Lexicon.isBetween(word, in: text)) ? (index, true) : nil
        }
    }

    /// Every other word with a capital: no list has all names, so each is asked about, once. After a small word, "Order for Mere", and
    /// before what somebody does, "Mere sent", it's asked about in that line too, whatever it was elsewhere. A word of the site's own name
    /// is asked about only there.
    private static func open(_ words: [Word], _ text: String, but found: Set<String>, _ isKnown: (String) -> Bool, _ isOwn: (String) -> Bool, _ isPlain: (String) -> Bool, _ isOfAName: (String) -> Bool) -> [(word: Word, isHere: Bool)] {
        func isBeside(_ index: Int, _ next: Int) -> Bool { words.indices.contains(index) && words.indices.contains(next) && text[words[index].range.upperBound..<words[next].range.lowerBound] == " " }
        return words.indices.compactMap { index -> (word: Word, isHere: Bool)? in
            let word = words[index]
            // "Field, Dawn" and "Lincoln, June": the surname first, as in a list.
            func isListed(_ one: Int, _ other: Int) -> Bool { index == one && words.indices.contains(1) && words[other].isCapitalized && text[words[0].range.upperBound..<words[1].range.lowerBound] == ", " && (found.contains(words[other].folded) || isKnown(words[other].folded)) }
            // "The O household", and "The Mere household" at Mere Savings.
            let isLetter = (word.isInitial && !["a", "i"].contains(word.folded) || isOwn(word.folded)) && isBeside(index - 1, index) && words[index - 1].folded == "the" && isBeside(index, index + 1) && words[index + 1].isLetters && !words[index + 1].isCapitalized
            guard word.isLetters, !word.text.contains(where: { "'’".contains($0) }), word.isCapitalized, word.text.count > 1 || isLetter || !Lexicon.isOrdinary(word.folded), !Regions.isWide(word.folded), !found.contains(word.folded), !isKnown(word.folded), !Lexicon.titles.contains(word.folded), !Lexicon.isWeekday(word.folded), word.folded != "name" else { return nil }
            let begins = index == 0 || text[words[index - 1].range.upperBound..<word.range.lowerBound].contains(where: ".!?:".contains), isActing = begins && isBeside(index, index + 1) && !words[index + 1].isCapitalized && Lexicon.isVerb(words[index + 1], in: text) && !Lexicon.isBetween(word, in: text)
            let isAfterSmall = isBeside(index - 1, index) && words[index - 1].isLetters && !words[index - 1].isCapitalized && !word.isUpper
            // "How shall we reach August?" is about somebody, or not; "3 August" and "August 2027" aren't.
            // "Message August that I'm late" begins with what to do.
            let isAfterVerb = index == 1 && isBeside(0, 1) && isBeside(1, 2) && words[2].isLetters && !words[2].isCapitalized
            // Beside somebody: "Winslow Price", "Bell Hettie", "LINDQVIST/PÅL MX", "BELL-HETTIE-scan.jpg".
            func isSomebody(_ other: Int) -> Bool { words.indices.contains(other) && (found.contains(words[other].folded) || isKnown(words[other].folded) || isOfAName(words[other].folded)) }
            func stands(_ one: Int, _ next: Int, _ between: String...) -> Bool { words.indices.contains(one) && words.indices.contains(next) && between.contains(String(text[words[one].range.upperBound..<words[next].range.lowerBound])) }
            if isLetter || isSomebody(index + 1) && words[index + 1].isCapitalized && stands(index, index + 1, " ", "/", "-", "_") && !(begins && Lexicon.isVerb(word, in: text) || Lexicon.isBetween(word, in: text)) { return (word, true) }
            // "April & Hettie", "April's birthday", "May English", "No results for “August”", and "June (my foster daughter)".
            let after = text[word.range.upperBound...]
            // "Lo Presti, Jun".
            if isSomebody(index - 1), words[index - 1].isCapitalized, stands(index - 1, index, ", ") { return (word, true) }
            if Lexicon.given.contains(word.folded) || Lexicon.isDay(word.folded) || Lexicon.isMeaningless(word.folded), isSomebody(index + 1) && stands(index, index + 1, " & ") || isSomebody(index + 2) && words[index + 1].folded == "and" || after.hasPrefix(" (my ") || "\"“‘".contains(text[..<word.range.lowerBound].last ?? " ") && "\"”’".contains(after.first ?? " ") { return (word, true) }
            if Lexicon.isDay(word.folded), Lexicon.given.contains(word.folded), String(after.prefix(3)).folded == "'s " || stands(index, index + 1, " ") && words[index + 1].isCapitalized { return (word, true) }
            if Lexicon.isDay(word.folded) { return isAfterSmall && word.text.count > 2 && !(isBeside(index, index + 1) && !words[index + 1].isLetters) || isActing || isAfterVerb || isListed(1, 0) ? (word, true) : nil }
            if isAfterSmall || isActing || isListed(0, 1) || isSomebody(index - 1) && stands(index - 1, index, " ", "/", "-", "_") { return (word, true) }
            // "XS" is nobody, and "LI-MEI-scan-09.jpg" is somebody's.
            if word.isUpper, word.text.count < 4 { return [(index - 1, index), (index, index + 1)].contains { one, next in stands(one, next, "-", "_", "/") && words[one].isUpper && words[next].isUpper } ? (word, true) : nil }
            // "Your order", but not "The Nguyen", nor "How sent you a photo" or "The is ill today".
            if begins, Lexicon.openers.contains(word.folded), isBeside(index, index + 1), words[index + 1].isLetters, !words[index + 1].isCapitalized, !Lexicon.isVerb(words[index + 1], in: text) { return nil }
            return isPlain(word.folded) ? nil : (word, false)
        }.filter { $0.isHere || !isOwn($0.word.folded) }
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

    /// "Marlowe" of "H. Marlowe": what stands after a letter by itself.
    private static func besideInitials(in run: Range<Int>, of words: [Word], _ text: String, isName: (_ word: Word, _ isLast: Bool) -> Bool) -> [Name] {
        func isLetter(_ index: Int) -> Bool {
            guard words[index].isInitial else { return false }
            return text[words[index].range.upperBound...].first == "." || !["a", "i"].contains(words[index].folded)
        }
        return run.dropFirst().filter { isLetter($0 - 1) && !isLetter($0) && words[$0].isCapitalized && isName(words[$0], $0 == run.upperBound - 1) }.map { Name(words: words[$0].text) }
    }

    private static func names(in run: Range<Int>, of words: [Word], _ text: String, _ tagged: (people: Set<String>, others: Set<String>, hidden: Set<String>), _ isAsk: Bool,
                              _ isKnown: (String) -> Bool, _ isTown: (String) -> Bool, _ isOwn: (String) -> Bool, _ isSmall: (String) -> Bool, _ isPlain: (String) -> Bool) -> Set<Name> {
        /// An abbreviation, in a line that isn't all capitals.
        func isShort(_ word: Word) -> Bool { word.isUpper && word.text.count <= 5 && words.contains { $0.isLetters && !$0.isUpper } }
        func isStrange(_ word: Word) -> Bool { !word.isInitial && (!Lexicon.isOrdinary(word.folded) || isMarked(word)) && !isPlain(word.folded) && !isShort(word) }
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
        // But "Hettie Marsh" and "Dr Marsh" are somebody's, at Marsh Lane Pharmacy too, and so is "Hettie Marlowe" at Hettie & Co.
        func isSomebodys(_ word: Word) -> Bool { isGiven(word) || isStrange(word) || isKnown(word.folded) }
        var its: Set<Int> = []
        if let first = run.first, let last = run.last {
            let before = all.lowerBound..<run.lowerBound, after = run.upperBound..<all.upperBound
            if after.count == 1 || after.count == 2 && isStrange(words[after.last!]), isSomebodys(words[last]) || Lexicon.titles.contains(words[last].folded) { its.formUnion(after) }
            if 1...2 ~= before.count, before.allSatisfy({ isGiven(words[$0]) || isTagged(words[$0]) || isAsk && isStrange(words[$0]) }), isSomebodys(words[first]), isPlaces(words[first]) != true { its.formUnion(before) }
            run = (its.min().map { min($0, run.lowerBound) } ?? run.lowerBound)..<(its.max().map { max($0 + 1, run.upperBound) } ?? run.upperBound)
        }
        // "Dr Ford": whatever follows a title is a name, an ordinary word too.
        let title = run.last { Lexicon.titles.contains(words[$0].folded) && $0 + 1 < run.upperBound && words[$0].folded != "st" }
        if let title {
            // "Dear Mx O,".
            func isAll(_ index: Int) -> Bool { index == title + 1 && index == run.upperBound - 1 && !["a", "i"].contains(words[index].folded) }
            return Set(run[(title + 1)...].filter { (!words[$0].isInitial || isAll($0)) && words[$0].isCapitalized }.map { Name(words: words[$0].text) })
        }
        // "Message Hettie", "New Message From Hettie": what comes before a name.
        while let first = run.first, !its.contains(first), !isKnown(words[first].folded), !isGiven(words[first]), !isStrange(words[first]), !isPlace(words[first]), run.count > 1 || !isTagged(words[first]) { run = run.dropFirst() }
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
            // "April Marlowe", though April is a month.
            let isFirst = isGiven(word) && index + 1 < run.upperBound && words[index + 1].isCapitalized && (isKnown(words[index + 1].folded) || isStrange(words[index + 1])) && isPlaces(words[index + 1]) != true && !isTown(words[index + 1].folded)
            guard isKnown(word.folded) || isStrange(word) || isTagged(word) || isPlace(word) || taken > 0 && particle != nil || isGiven(word) && !Lexicon.isDay(word.folded) || isFirst || isSurname || its.contains(index), !isOwn(word.folded) || isKnown(word.folded) || its.contains(index), !word.isInitial else { continue }
            // "Latchkin Locks" may be a firm, and what it does is worth knowing; after a name people have, it's a surname.
            // "Hettie Price" may be somebody, though the page has a price too; "Mobile Unit" is nobody for whoever lives in Mobile.
            let isUnsure = !isKnown(word.folded) && !isTagged(word) && (isStrange(word) ? isSmall(word.folded) && !isGiven(word) : isPlace(word) || isSurname && (isSmall(word.folded) || isPlain(word.folded) || !isGiven(words[run.lowerBound]) && (!isKnown(words[run.lowerBound].folded) || isTown(words[run.lowerBound].folded))))
            names.insert(Name(words: particle.map { String(text[$0..<word.range.upperBound]) } ?? word.text, isUnsure: isUnsure, isPlace: taken > 0 && isPlaces(word) == nil ? false : isPlaces(word), isHere: isUnsure && isSurname))
            taken += 1
        }
        return names
    }
}
