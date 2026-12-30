import Foundation

/// What a key holds and learns, and the two ways a text goes through it.
struct State: Sendable {
    var table = Table()
    /// What's two capital letters, a state's code or somebody's initials, which may be the same two: "AL" isn't Al, and "WI" isn't in "Wi-fi".
    private var letters = Table(), initials = Table()
    private(set) var details = Details()
    /// The person's texts that go as they are.
    private var texts = Table()
    private(set) var labels = Labels()
    /// How each of somebody else's details was written first, so that another way of writing it is known for the same.
    private var called: [Detail: String] = [:]
    /// What was hidden as a whole and has been told since; and what's been offered beside something private, and judged.
    private var opened: Set<String> = [], settledBeside: Set<String> = []
    /// What's private, each with its sign.
    private(set) var facts: [(real: String, sign: String)] = []
    /// The words of what the person wrote that have been judged, and whether each is private.
    var isPrivate: [String: Bool] = [:]
    /// The notes that weren't told, nil before they've been read, and by what a page asks what was told for it.
    /// `read`: those of which the private words are known all the same.
    /// The quoted texts of the ask that nobody has said of whose they are.
    private(set) var quotes: [String] = []
    var read: Set<String> = [], untold: [String]?, answers: [String: [String]] = [:]
    /// More of the person's own words, as Claude is told them.
    mutating func say(_ words: String) -> String {
        said.append(shown(words, isOwn: true))
        return said.last!
    }
    /// What Claude has been told of the person's words, the first of them in the errand as it was told; and of each note as it stands, what's told of it, in its own words.
    var said: [String] = [], start: String?, first = 0, toldAs: [String: String] = [:]
    /// The notes about somebody's safety that stay home until something they may matter for comes up, and what's been told of one that came in so.
    var withheld: [String] = [], cameIn: [String] = []
    /// What has stood on a page that was judged for those.
    var judged: Set<String> = []
    /// What stands somewhere as "James'", without another s.
    private var owners: Set<String> = []
    /// The words that have been asked about as `relations`.
    private var related: Set<String> = []
    /// The lines of pages that a local model has read, by what Claude would be shown, and what it's shown instead.
    var telling: [String: String] = [:]
    /// What's about somebody's safety, in the person's own words.
    var guards: [String] = []
    /// Words that may be a name, each with the line it stands in, until a local model has said; and those that aren't.
    private(set) var unsure: [(name: People.Name, line: String)] = []
    private var plain: Set<String> = [], settled: Set<String> = []
    /// Where a local model was asked about a word that opens a line, and where it said it's a name there.
    private var asks: Set<String> = [], isThere: Set<String> = []
    private var hidesPlaces = false
    /// Who has stood on a page by both names.
    private var whole: Set<[String]> = []
    /// Whether somebody is named in the text that's being shown: "Leo, 25 Mar 2014" is when they were born.
    private var isAboutSomebody = false
    /// The page that's being learned, and its days without a year.
    private var latest: [String] = [], days: Set<Day> = []
    /// Its answers that are a list of countries or states: the site's own, whoever lives where.
    private var regions: Set<String> = []
    /// How many different months stand on it by themselves.
    private var months = 0
    private static func month(_ line: String) -> String? { line.words.count == 1 && Lexicon.isDay(line.words[0].folded) ? line.words[0].text : nil }
    /// What home picked from, each time; where the lines stand that are as they were for each of them; and those of them, the newest
    /// first, that are hidden in the text that's being shown.
    private(set) var offers: [Offer] = [], open: [Set<Int>] = []
    private var hiding: [Offer] = []
    /// Where the lines of the page stand that are a list of further things with their prices.
    private var priced: Set<Int> = [], isPriced = false
    /// What Claude has been asked on a page, and for each line that's only a yes or no what it answers.
    private var questions: Set<String> = [], answering: [Int: String] = [:], answered = ""
    /// What's being shown.
    private var kind: Line.Kind?
    private var draw: Draw
    private let thisYear: Int
    /// The days the ask names, so that a birthday's day isn't taken from it.
    private let asked: Set<String>
    /// The words of the site's own name.
    private let own: Set<String>, site: [String]
    /// The words that have stood in small letters in the ask, the notes, the details or on a real page.
    private var small: Set<String> = []

    /// What the person's details are called, which is all that Claude is told of them.
    static let told = [
        ("honorific-prefix", "title"), ("name", "full name"), ("given-name", "given name"), ("family-name", "family name"), ("email", "email"), ("tel", "phone"), ("bday", "birthday"), ("street-address", "street address"),
        ("address-line1", "address line 1"), ("address-line2", "address line 2"), ("address-level2", "town"), ("address-level1", "state or region"), ("postal-code", "postcode"), ("country-name", "country"), ("country", "country"),
    ]

    /// The details that stay home, by what they're called: home writes them in wherever Claude names one.
    private(set) var kept: [(name: String, real: String)] = []
    /// And a part of one, where a page has only that: "Rhys" of "ap Rhys" is no "[family name]", or home would write the whole there.
    private(set) var parts: [(name: String, real: String)] = []
    /// What home wrote in a box where Claude had named a part of one: the box, as Claude sees it, what it holds, and what Claude wrote.
    private var filled: [(box: String, holds: String, wrote: String)] = []

    init(_ errand: Errand, draw: Draw) {
        self.draw = draw
        thisYear = Calendar(identifier: .gregorian).component(.year, from: errand.today)
        asked = Set(Day.found(in: errand.ask).map { Day(year: nil, month: $0.day.month, day: $0.day.day).key })
        own = Set(errand.site.words.map(\.folded).filter { $0.count > 2 })
        site = errand.site.words.map(\.folded)
        note([errand.ask] + errand.notes + errand.details.values)
        // Where the person lives is one of the places on a page about it, so the others tell too.
        hidesPlaces = errand.details.keys.contains { $0.hasPrefix("address-") || $0.hasPrefix("street-") || $0.hasPrefix("postal-") }
        keep(errand.details)
        quotes = Self.quoted.matches(in: errand.ask).compactMap { $0[1] ?? $0[2] }.filter { $0.words.count > 3 }
        for text in [errand.ask] + errand.notes { hear(text) }
        if let title = errand.details["honorific-prefix"] { learnKin(in: title) }
    }

    private static let quoted = Pattern(#"[“"]([^”"]+)[”"]|(?<!\w)‘([^’]+)’(?!\w)"#)

    /// The vault's details stay home. Claude has them only by what they are, "[postcode]", in the errand as on every page.
    private mutating func keep(_ details: [String: String]) {
        var given = details
        // A box may ask for a part of what the vault has whole. "Ana de la Cruz" is Ana.
        let words = given["name"]?.split(separator: " ").map(String.init) ?? [], at = words.dropFirst().firstIndex { $0.first?.isLowercase == true } ?? words.count - 1
        if at > 0 { for (field, its) in [("given-name", words[..<at]), ("family-name", words[at...])] where given[field] == nil { given[field] = its.joined(separator: " ") } }
        if given["name"] == nil, let first = given["given-name"], let last = given["family-name"] { given["name"] = first + " " + last }
        if let first = given["given-name"], let last = given["family-name"] { whole.insert([first.folded, last.folded]) }
        let lines = given["street-address"]?.split(separator: "\n").map(String.init) ?? []
        if lines.count > 1 { for (field, line) in zip(["address-line1", "address-line2"], lines) where given[field] == nil { given[field] = line } }
        for (field, name) in Self.told {
            guard let value = given[field], !kept.contains(where: { $0.name == name }) else { continue }
            // "GB" is how a vault may have it, and hardly a box.
            kept.append((name, field == "country" && value.count == 2 ? Regions.country(value)?[0] ?? value : value.split(separator: "\n").joined(separator: ", ")))
            labels.call(field == "bday" ? Self.spelled(value) : kept.last!.real, name)
            switch field {
            case "honorific-prefix": break
            case "name", "given-name", "family-name":
                // One name alone, "Cher", is called by that.
                guard field != "name" || words.count == 1 else { break }
                add(People.Name(words: value))
            // Each stands for itself, since a list of all of them has it too, and nobody takes it for somebody's name.
            case "country", "country-name", "address-level1":
                let its = field == "address-level1" ? (Regions.states + Regions.provinces).first { $0.contains { $0.folded == value.folded } } : Regions.country(value).map { $0 + (Regions.alsoCalled[$0[1]] ?? []) }
                for one in (its ?? []) + [value] {
                    let pair = Pair(kind: .place, real: one, sign: labels.sign("place", one, sameAs: name))
                    if one.count == 2, !Self.isShort(one) { letters.add(pair) } else { table.add(pair) }
                }
            case "address-level2": add(People.Name(words: value), as: .place)
            case "bday": self.details.addBirthday(value)
            default: call(value, name)
            }
        }
        // "The Old Forge, Mill Lane" stands on a page in parts, too, and so may a name of several words.
        for (field, name) in Self.told {
            guard let value = given[field], ["given-name", "family-name", "street-address"].contains(field) else { continue }
            let isName = field != "street-address", its = isName ? value.words.map(\.text) : value.split { $0.isNewline || $0 == "," }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.words.count > 1 }
            for (index, part) in its.enumerated() where its.count > 1 && !(isName && part.first?.isLowercase == true) && !(kept + parts).contains(where: { $0.real.folded == part.folded }) {
                parts.append(("part \(index + 1) of \(name)", part))
                labels.call(part, parts.last!.name)
                if isName { add(People.Name(words: part)) } else { call(part, parts.last!.name) }
            }
        }
    }

    /// The two countries that everybody calls by two letters, wherever they stand.
    private static func isShort(_ code: String) -> Bool { ["UK", "US"].contains(code) }

    /// Something of the person's that's called `name`.
    private mutating func call(_ value: String, _ name: String) {
        // One with a form of its own is found by it, on a page as here.
        if let found = Details.found(in: value).first, found.could[0].key.first != "?", found.range == value.startIndex..<value.endIndex { details.call(found, name) }
        table.add(Pair(kind: .exact, real: value, sign: labels.sign(name, value)))
    }

    // MARK: - Learning

    /// The person's own words: a name in them is somebody's, wherever it stands.
    mutating func hear(_ text: String) {
        note([text])
        for country in Regions.whole(in: text) { add(People.Name(words: country, isPlace: true)) }
        learnNames(in: text, isAsk: true)
        learnKin(in: text)
    }

    /// What's new on a page joins the key, before any of it is shown.
    mutating func learn(_ texts: [String]) {
        note(texts)
        days = Set(texts.flatMap { Day.found(in: $0) }.map(\.day).filter { $0.year == nil })
        months = Set(texts.flatMap { $0.split(whereSeparator: \.isNewline).compactMap { Self.month(String($0)) } }).count
        regions = Regions.listed(in: texts.flatMap { $0.split(whereSeparator: \.isNewline).map(String.init) })
        for text in texts {
            learnNames(in: text)
            // "Mum" by itself is somebody in a list; within other words it may be the site's.
            for piece in text.split(separator: "\n").map(String.init) {
                if piece.first?.isUppercase == true, piece.words.count == 1 { learnKin(in: piece) }
                // "My late husband", "Relationship: husband".
                let words = piece.words
                for (index, word) in words.enumerated() where index > 0 && (words[index - 1].folded == "my" || [": ", " ("].contains(piece[words[index - 1].range.upperBound..<word.range.lowerBound])) { learnKin(in: words[index...].prefix(3).map(\.text).joined(separator: " ")) }
            }
        }
        for word in texts.flatMap(\.words) where word.isLetters { learnJoined(word) }
        latest = texts
        learnInitials()
    }

    /// "HM" and "Yours, H.M.", where somebody of these letters is known. A letter beside a name is one of somebody's wherever it stands.
    private mutating func learnInitials() {
        let pieces = latest.flatMap { $0.split(whereSeparator: \.isNewline).map(String.init) }
        for piece in pieces {
            let places = table.places(in: piece).filter { $0.pair.kind == .name }
            for (one, next) in zip(places, places.dropFirst()) where piece[one.range.upperBound..<next.range.lowerBound] == " " { whole.insert([one.pair.real.folded, next.pair.real.folded]) }
        }
        // Two letters are somebody's only beside their name: "XS" is a size. "芳M" is none, nor "ÇL".
        for (index, piece) in pieces.enumerated() where Self.mayBeInitials(piece) && initials.pair([piece.folded]) == nil {
            let near = pieces[max(0, index - 2)...min(pieces.count - 1, index + 2)].joined(separator: "\n"), isForeign = piece.contains { !$0.isASCII }
            guard whole.contains(where: { Self.isInitials(piece, of: $0) && (isForeign || near.has($0[0]) && near.has($0[1])) }) || isForeign && table.pairs.contains(where: { [.name, .place].contains($0.kind) && piece.folded.contains($0.real.folded.prefix(1)) }) else { continue }
            initials.add(Pair(kind: .name, real: piece, sign: labels.sign("initials", piece, sameAs: "\(piece.prefix(1)).\(piece.suffix(1))")))
        }
        for match in pieces.flatMap({ Self.dotted.matches(in: $0) }) {
            let one = match[1]!, next = match[2]!
            // "Yours, L.F." is somebody's too, whoever it is.
            let before = match.text[..<match.range.lowerBound], isRegion = Self.isShort(one + next) || (Regions.states + Regions.provinces).contains { $0.contains(one + next) }
            let isSigned = match.text[match.range.upperBound...].allSatisfy(\.isWhitespace) && before.last { !$0.isWhitespace }.map { ",-–—".contains($0) } != false && (!isRegion || String(before).words.last.map { Lexicon.isOrdinary($0.folded) } == true)
            guard isSigned || next.first!.isUppercase && match[3] != "" && whole.contains(where: { $0[0].hasPrefix(one.folded) && $0[1].hasPrefix(next.folded) }) else { continue }
            table.add(Pair(kind: .name, real: "\(one) \(next)", sign: labels.sign("initials", "\(one).\(next)", sameAs: one + next)))
        }
    }

    /// "HM", and "芳王" of 王芳, whose surname comes first.
    private static func isInitials(_ piece: String, of name: [String]) -> Bool { [name[0].prefix(1) + name[1].prefix(1), name[1].prefix(1) + name[0].prefix(1)].contains { $0 == piece.folded } }

    /// "H.M.", "A.d." and "N. Ó".
    private static let dotted = Pattern(#"(?<![\p{L}\p{N}.])([\p{Lu}\p{Lo}]\p{M}*)\. ?(\p{L}\p{M}*)(\.?)(?![\p{L}\p{N}])"#)
    private static func mayBeInitials(_ piece: some StringProtocol) -> Bool { piece.count == 2 && piece.allSatisfy(\.isLetter) && (piece == piece.uppercased() || piece.contains { !$0.isASCII }) }

    private mutating func note(_ texts: [String]) {
        small.formUnion(texts.flatMap(\.words).filter { $0.isLetters && !$0.isCapitalized }.map(\.folded))
    }

    private mutating func learnNames(in text: String, isAsk: Bool = false) {
        let text = Self.hidden(Details.found(in: text).map(\.range), in: text)
        // The site's name by itself is nobody's, nor is what home picked: "GAY HARBOUR HALL".
        for line in text.split(whereSeparator: \.isNewline).map(String.init).map({ line in Self.hidden((sitesName(in: line) + offers.flatMap { $0.places(in: line) }.filter { $0.pair.kind == .text }.map(\.range)).sorted { $0.lowerBound < $1.lowerBound }, in: line, from: 0xE800) }) where !regions.contains(line) {
            // "The Czech Republic" is one thing, and in the key already.
            let within = Set(table.places(in: line).map { String(line[$0.range]).words.map(\.folded) }.filter { $0.count > 1 }.joined())
            let ofNames = Set(table.places(in: line).filter { $0.pair.kind == .name }.flatMap { Table.key($0.pair.real) })
            let names = People.names(in: line, isAsk: isAsk, hidesPlaces: hidesPlaces, isKnown: { table.pair([$0]) != nil }, isTown: { table.pair([$0])?.kind == .place }, isOwn: { own.contains($0) || within.contains($0) }, isSmall: small.contains, isPlain: { plain.contains($0) || Regions.isWide($0) || asks.contains(Self.standing($0, line)) && !isThere.contains(Self.standing($0, line)) }, isOfAName: ofNames.contains)
            // "MN", where that's a state or somebody's letters already, is no name.
            for name in names.sorted(by: { $0.words < $1.words }) where !(name.words.count == 2 && !Regions.names.contains(name.words.folded) && name.words == name.words.uppercased() && [letters, initials].contains { $0.pair([name.words.folded]) != nil }) {
                // "Bill Marlowe Books £600": who it is, or what to do.
                if isAsk, !name.isUnsure, line.words.contains(where: { $0.text == name.words && !$0.text.isEmpty && Facts.isOrdered(line, at: $0) }), !settled.contains(Self.settling(name, line)) {
                    var name = name
                    name.isOrder = true
                    unsure.append((name, line))
                    continue
                }
                if name.isUnsure { if !settled.contains(Self.settling(name, line)) { unsure.append((name, line)) } } else { add(name) }
            }
            // "M e i", which may be somebody, and "X y z" or "S a l e".
            for match in Self.spaced.matches(in: line) where match[0]!.count > 4 && match[0]!.first!.isUppercase && !match[0]!.dropFirst().contains(where: \.isUppercase) {
                let name = People.Name(words: match[0]!.filter { $0 != " " }, isUnsure: true, isHere: true, isBare: true)
                if name.words.words.count == 1, table.pair([name.words.folded]) == nil, !settled.contains(Self.settling(name, line)) { unsure.append((name, line)) }
            }
            // "Jun" by itself, where no other month is.
            if months < 2, let name = Self.month(line), Lexicon.given.contains(name.folded), table.pair([name.folded]) == nil {
                let name = People.Name(words: name, isUnsure: true, isHere: true, isBare: true)
                if !settled.contains(Self.settling(name, line)) { unsure.append((name, line)) }
            }
            for name in namesakes(in: line) where !settled.contains(Self.settling(name, line)) { unsure.append((name, line)) }
            // "Riverside is open on Sundays", where Riverside is a branch: whether it's that one here, too.
            _ = table.signed(line) { pair, words, at in
                if pair.isOrdinary, pair.kind == .place, stands(for: pair, words, at, in: line) == nil, !asks.contains(Self.standing(pair.real, line)), !unsure.contains(where: { $0.line == line && $0.name.words.folded == pair.real.folded }) { unsure.append((People.Name(words: String(line[words[at.lowerBound].range.lowerBound..<words[at.upperBound - 1].range.upperBound])), line)) }
                return false
            }
        }
        if isAsk, !hidesPlaces { hidesPlaces = !Lexicon.names(in: text).others.isEmpty }
    }

    /// What's settled for good: a word, but one people are called by in this line alone, "Mark as read".
    private static func settling(_ name: People.Name, _ line: String) -> String { name.words.folded + (name.isHere || Lexicon.given.contains(name.words.folded) ? "\n" + line : "") }

    /// Settles what may be a name: those at `picks` are, the others are the site's own words.
    /// A word in a line, however the line's numbers read.
    private static func standing(_ word: String, _ line: String) -> String { ([word] + line.words.filter(\.isLetters).map(\.text)).joined(separator: " ").filter { !$0.unicodeScalars.allSatisfy(\.properties.isDefaultIgnorableCodePoint) }.folded }

    /// `asked`: what a model was asked, `unsure` as it was then. `picks`: nil where none says, and then all are names.
    /// `isAlone`: there is no model.
    mutating func settle(_ asked: [(name: People.Name, line: String)], _ picks: Set<Int>?, isAlone: Bool = false) {
        // With no model nothing is said of "Price $4", and so nothing of "Ines Price" on a later page.
        func isOpen(_ name: People.Name) -> Bool { isAlone && name.isBare }
        settled.formUnion(asked.filter { !isOpen($0.name) }.map(Self.settling))
        asks.formUnion(asked.map { Self.standing($0.name.words, $0.line) })
        for (index, (name, line)) in asked.enumerated() {
            if picks?.contains(index) != false { isThere.insert(Self.standing(name.words, line)) }
            if picks?.contains(index) ?? !isOpen(name) { add(name) } else if !isOpen(name), !name.isHere, table.pair(Table.key(name.words)) == nil { plain.insert(name.words.folded) }
        }
        // A page may have come in the meantime.
        unsure.removeAll { asks.contains(Self.standing($0.name.words, $0.line)) }
        // Who is known now may stand in the same page another way.
        for text in latest { learnNames(in: text) }
        learnInitials()
    }

    /// "hettiemarlowe", "HettieM": a word that has somebody's name in it gets a label of its own.
    private mutating func learnJoined(_ word: Word) {
        guard word.folded.count > 4, table.pair([word.folded]) == nil, !Lexicon.isOrdinary(word.folded) else { return }
        let holdsName = table.pairs.contains { pair in
            let name = pair.real.folded
            return pair.kind == .name && word.folded != name && word.folded.contains(name) && (name.count > 3 || word.folded.hasPrefix(name) || word.folded.hasSuffix(name))
        }
        if holdsName { add(People.Name(words: word.text)) }
    }

    /// Where somebody known stands in `text` written another way: "H e t t i e", "?user=%C3%89ric".
    private func writtenOut(in text: String) -> [Range<String.Index>] {
        (Self.spaced.matches(in: text) + (text.contains("%") ? Self.encoded.matches(in: text) : [])).filter { match in
            let stands = match[0]!, name = Table.key(stands.contains("%") ? stands.removingPercentEncoding ?? "" : stands.filter { $0 != " " })
            // "S M L" are sizes, and "Á n h" is somebody.
            let mayBe = name.count == 1 && (name[0].count > 3 || name[0].count == 3 && stands.lowercased() != stands.folded) && !stands.contains("%") && stands.dropFirst().allSatisfy { !$0.isUppercase } && stands.first!.isUppercase && !Lexicon.isOrdinary(name[0])
            // And one word of "%C3%89ric_scan" is enough.
            let its = name.count { table.pair([$0])?.kind == .name }
            return mayBe || name.joined().count > 1 && (table.pair(name)?.kind == .name || its == name.count || its > 0 && stands.contains("%"))
        }.map(\.range)
    }
    private static let spaced = Pattern(#"(?<![\p{L}\p{N}] )(?<![\p{L}\p{N}])\p{L}\p{M}*(?:(?: - | )\p{L}\p{M}*)+(?![\p{L}\p{N}\p{M}]|['’]\p{L})"#), encoded = Pattern(#"(?:[\p{L}\p{N}_-]*(?:%[0-9A-Fa-f]{2})+[\p{L}\p{N}_-]*)+"#)

    /// A quoted text of some length is the person's own, and goes as it is, but for those of `asked` that the site says itself.
    mutating func settle(quotes asked: [String], sites: Set<Int>) {
        for (index, text) in asked.enumerated() where quotes.contains(text) {
            quotes.removeAll { $0 == text }
            if !sites.contains(index) { texts.add(Pair(kind: .text, real: text, sign: labels.sign("text", text))) }
        }
    }

    private mutating func learnKin(in text: String) {
        let words = Set(text.words.map(\.folded))
        for set in Kin.sets where table.pair(Table.key(set[0])) == nil && set.contains(where: { words.contains($0.folded) || words.contains(Facts.plural($0.folded)) || Table.key($0).count > 1 && text.has($0) }) {
            for word in set { addWithMany(word, set == Kin.titles ? "title" : "person", .kin, hasMany: set != Kin.titles) }
        }
    }

    /// The words of `texts` that may say who somebody is to somebody, each with its line: what "my" stands before, and what's in brackets
    /// after a name, "Kasia (flatmate)", or after what asks for it. Each word is asked about once.
    mutating func relations(in texts: [String]) -> [(word: String, line: String)] {
        var open: [(String, String)] = []
        for line in texts.flatMap({ $0.split(whereSeparator: \.isNewline).map(String.init) }) {
            let words = line.words
            var near = words.indices.filter { words[$0].folded == "my" }.flatMap { $0 + 1..<min($0 + 4, words.count) }
            if table.places(in: line).contains(where: { $0.pair.kind == .name }) {
                for match in Self.brackets.matches(in: line) { near += words.indices.filter { match.range.contains(words[$0].range.lowerBound) } }
            }
            // "Relationship: landlady".
            if let first = words.first, first.folded.hasPrefix("relation"), let colon = line.firstIndex(of: ":") { near += words.indices.filter { words[$0].range.lowerBound > colon }.prefix(3) }
            for word in near.map({ words[$0] }) where word.isLetters && word.folded.count > 2 && (words[0].folded.hasPrefix("relation") || !Lexicon.isBetween(word, in: line) || !Lexicon.isBetween("My \(word.text) is here".words[1], in: "My \(word.text) is here")) && table.pair([word.folded]).map({ $0.isOrdinary && $0.kind != .kin }) != false && related.insert(word.folded).inserted { open.append((word.folded, line)) }
        }
        return open
    }
    private static let brackets = Pattern(#"\((?:my )?\p{Ll}[\p{L} \-]{2,30}\)"#)

    /// `word` says who somebody is to somebody, as the words of a family do.
    mutating func addRelation(_ word: String) {
        // "goddaughter" may have been taken for what somebody's called.
        table.remove(Facts.singular(word))
        addWithMany(Facts.singular(word), "person", .kin)
    }

    // MARK: - Facts

    /// `word` is private. `isPart`: it's a word of one that's a fact as a whole.
    mutating func addFact(_ word: String, isPart: Bool = false) {
        let real = Facts.singular(word.lowercased())
        guard table.pair(Table.key(real)) == nil else { return }
        if !isPart { facts.append((real, labels.sign("private", real))) }
        addWithMany(real, "private", .fact, isOrdinary: Facts.isRarelyAThing(real))
    }

    /// `word` and more than one of it, each with its label.
    private mutating func addWithMany(_ word: String, _ kind: String, _ its: Pair.Kind, hasMany: Bool = true, isOrdinary: Bool = false) {
        table.add(Pair(kind: its, real: word, sign: labels.sign(kind, word), isOrdinary: isOrdinary || kind == "title"))
        let many = Facts.plural(word)
        if hasMany, many != word { table.add(Pair(kind: its, real: many, sign: labels.sign(kind, many, sameAs: word, as: "plural"))) }
    }

    /// `word` says where somebody is from.
    mutating func addPeople(_ word: String) { table.add(Pair(kind: .people, real: word, sign: labels.sign("private", word))) }

    /// Whether a word has a fact in it without being it: "kneecap".
    private func tells(_ word: Word) -> Bool {
        guard table.pair([word.folded]) == nil else { return false }
        return facts.contains { fact, _ in
            // "diabetic" for "diabetes", but not "cancel" for "cancer".
            let stem = fact.folded.prefix(fact.count < 7 ? fact.count : fact.count - 2)
            if fact.count <= 3 { return word.folded.count > 4 && word.folded.hasPrefix(stem) && !Lexicon.isOrdinary(word.folded) }
            return word.folded.count >= fact.count - 1 && word.folded.contains(stem)
        }
    }

    private mutating func add(_ name: People.Name, as kind: Pair.Kind = .name) {
        guard table.pair(Table.key(name.words)) == nil else { return }
        if name.isPlace == true, let its = Regions.called(name.words) {
            for one in [name.words] + its {
                let pair = Pair(kind: .place, real: one, sign: labels.sign("place", one, sameAs: name.words))
                if one.count == 2, !Self.isShort(one) { letters.add(pair) } else { table.add(pair) }
            }
            return
        }
        // "Uncle", who's called nothing else on a page, is their uncle wherever he stands.
        if kind == .name, Kin.sets.joined().contains(where: { $0.folded == name.words.folded }) { return learnKin(in: name.words) }
        let words = name.words.folded, isShouted = name.words.count > 1 && name.words == name.words.uppercased(), real = isShouted ? name.words.capitalized : name.words
        table.add(Pair(kind: kind, real: real, sign: labels.sign("name", real), isOrdinary: words.count < 3 || words.words.allSatisfy { Lexicon.isOrdinary($0.folded) && ($0.text.count < 4 || !Lexicon.isMeaningless($0.folded)) }))
    }

    // MARK: - Towards Claude

    /// `text` as Claude may see it.
    /// The person's own words (`isOwn`) have a name they gave in full: "Will has asthma" is somebody, wherever it stands.
    mutating func shown(_ text: String, isOwn: Bool = false) -> String {
        isAboutSomebody = table.places(in: text).contains { $0.pair.kind == .name }
        var whole = texts.places(in: text).filter { !opened.contains($0.pair.real) }.map { place in
            // The label it had in the list would say which one was picked.
            let offer = hiding.first { !$0.places(in: place.pair.real).isEmpty }
            return (range: place.range, sign: offer.map { labels.sign("text", place.pair.real, after: $0.pick) } ?? place.pair.sign)
        }
        // What was said of the things goes before all else, or what's private in it would have another look than what isn't.
        for offer in hiding {
            whole += offer.places(in: text).filter { $0.pair.kind == .text }.map { ($0.range, $0.pair.sign) }
            whole += offer.retold(in: text).map { ($0, labels.sign("text", String(text[$0]), after: offer.pick)) }
        }
        whole.sort { text.distance(from: $0.range.lowerBound, to: $0.range.upperBound) > text.distance(from: $1.range.lowerBound, to: $1.range.upperBound) }
        whole = whole.reduce(into: []) { kept, one in if !kept.contains(where: { $0.range.overlaps(one.range) }) { kept.append(one) } }.sorted { $0.range.lowerBound < $1.range.lowerBound }
        if let pick = hiding.first?.pick { whole = joined(whole, in: text, after: pick) }
        let pieces = Self.hidden(whole.map(\.range), in: text, from: 0xE800).split(separator: "\n", omittingEmptySubsequences: false)
        let shown = pieces.map { cutShort($0) ?? firstLetter($0, beside: pieces) ?? signed(String($0), isOwn: isOwn) }.joined(separator: "\n")
        return read(Self.back(shown, whole.map(\.sign), from: 0xE800))
    }
    /// What was said of a thing in one go is one, or how many sentences it has would say whose it is.
    private mutating func joined(_ whole: [(range: Range<String.Index>, sign: String)], in text: String, after pick: Int) -> [(range: Range<String.Index>, sign: String)] {
        whole.reduce(into: []) { joined, one in
            guard let last = joined.last, labels.isText(last.sign), labels.isText(one.sign), text[last.range.upperBound..<one.range.lowerBound].allSatisfy({ " .!?;".contains($0) }) else { return joined.append(one) }
            let range = last.range.lowerBound..<one.range.upperBound
            joined[joined.count - 1] = (range, labels.sign("text", String(text[range]), after: pick))
        }
    }
    /// The words of `line`. A list of all countries stands as the site has it: there a label would say which one is somebody's.
    mutating func words(of line: Line) -> String { isListed(line) ? line.words : shown(line.words, in: line) }

    // MARK: - After home has picked

    /// The first of `blocks` was picked, and from here on no page tells Claude so.
    mutating func offer(_ blocks: [[Line]], seen pages: [Page], known: String) { if let offer = Offer(blocks, seen: pages, known: ([known] + said).joined(separator: "\n"), after: offers, labels: &labels) { offers.append(offer) } }

    /// `page` as it may be shown after that. What one of the picks leaves as it was another may still hide.
    mutating func turned(to page: Page) -> Page {
        open = []
        // Two of them at least have one in the same place, and "Pay £11.95" below them isn't another.
        priced = offers.isEmpty ? [] : Set(Order.lists(in: page.lines).flatMap { blocks in
            [Offer.amounts, Offer.counts].flatMap { numbers in
                let its = blocks.flatMap { block in block.filter { !numbers(page.lines[$0].words).isEmpty }.map { (at: $0 - block.lowerBound, line: $0) } }
                return its.filter { one in its.count { $0.at == one.at } > 1 }.map { page.lines[$0.line].place }
            }
        })
        for line in page.lines where [.box, .tick, .choice].contains(line.kind) { questions.formUnion([line.words, line.question].compactMap { $0.map(Self.question) }) }
        answering = Dictionary(zip(page.lines, page.lines.dropFirst()).map { ($1.place, $0.words) }) { one, _ in one }
        return offers.reduce(page) { page, offer in
            let again = offer.again(page)
            open.append(Set(again.open.map { page.lines[$0].place }))
            return again.page
        }
    }

    private static func question(_ text: String) -> String { text.folded.trimmingCharacters(in: CharacterSet(charactersIn: " :?*\n")) }

    /// `text` of a page, of its `line` or of its title.
    mutating func shown(_ text: String, in line: Line?) -> String {
        hiding = zip(offers, open).filter { _, open in line.map { !open.contains($0.place) } ?? true }.map(\.0).reversed()
        isPriced = line.map { priced.contains($0.place) } ?? false
        answered = line.flatMap { answering[$0.place] } ?? ""
        kind = line?.kind
        defer { hiding = [] }
        return shown(text)
    }

    /// With the label in each sign's place.
    mutating func read(_ text: String) -> String {
        let read = labels.read(text)
        // "[given name] [family name]" is one name, where that's all of it.
        func its(_ name: String) -> String? { kept.first { $0.name == name }?.real }
        guard let whole = its("full name"), let given = its("given name"), let family = its("family name"), whole == given + " " + family else { return read }
        return read.replacing("[given name] [family name]", with: "[full name]")
    }

    /// `text`, which has no entry, as something of its own: a line that gives something away, or a part that isn't told.
    /// Wherever a page has it too, it's the same.
    mutating func label(_ text: String) -> String {
        let sign = labels.sign("private", text)
        if text.words.count > 1 { texts.add(Pair(kind: .text, real: text, sign: sign)) }
        return sign
    }
    mutating func labelled(_ text: String, _ kind: String = "private") -> String { read(kind == "private" ? label(text) : labels.sign(kind, text)) }

    /// Whether `part` holds nothing but names and who somebody is, "Kasia (my sister)": with their labels that says only whom the rest is about.
    mutating func saysWho(_ part: String) -> Bool {
        learnKin(in: part)
        let signed = signed(part, isOwn: true), open = Set(signed.words.map(\.folded))
        return signed.unicodeScalars.contains { Labels.isSign(String($0)) } && part.words.allSatisfy { !open.contains($0.folded) || Lexicon.isBetween($0, in: part) }
    }

    /// `words` are told from here on, and what they were hidden as a whole for doesn't hide them any longer.
    mutating func open(_ words: String) { opened.formUnion(texts.pairs.filter { labels.isPrivate($0.sign) && words.has($0.real) }.map(\.real)) }

    /// What's private and may stand in a list of the site's, where the others beside it would say what it is.
    var besides: [String] { facts.flatMap { [$0.real, Facts.plural($0.real)] } + table.pairs.filter { $0.kind == .name || $0.kind == .place && Regions.names.contains($0.real.folded) }.map(\.real) }
    /// Whether nothing is known yet of a word that's offered beside one. What Claude has been told stays as it is on every page, since
    /// the errand may hang on it: so there's nothing to say before that.
    func isOpen(_ word: String) -> Bool {
        // "For a weekend", and the list has "Weekends".
        let last = word.words.last.map { $0.range.lowerBound } ?? word.startIndex, forms = [Facts.singular, Facts.plural].map { word[..<last] + $0(word[last...].lowercased()) } + [word]
        return table.pair(Table.key(word)) == nil && !settledBeside.contains(word.folded) && !said.isEmpty && !said.contains { said in forms.contains { said.has($0) } }
    }
    mutating func settle(_ word: String, beside other: String, isAlike: Bool) {
        settledBeside.insert(word.folded)
        guard isAlike else { return }
        let isName = table.pair(Table.key(other))?.kind == .name
        if isName || Regions.names.contains(word.folded) { add(People.Name(words: word, isPlace: !isName)) } else { addFact(word, isPart: true) }
    }

    /// "CA" is a state only by itself, after a town or before a postcode.
    private static func isCode(_ words: [Word], _ at: Int, in text: String) -> Bool {
        let before = text[..<words[at].range.lowerBound], isAfterATown = before.hasSuffix(", ") && (before.unicodeScalars.dropLast(2).last?.properties.generalCategory == .privateUse || at > 0 && words[at - 1].isCapitalized && before[words[at - 1].range.upperBound...] == ", ")
        return words.count(where: \.isLetters) == 1 || isAfterATown || text[words[at].range.upperBound...].wholeMatch(of: #/\s+[\d\u{E000}-\u{E0FF}].*/#) != nil
    }

    /// Where the site's name stands, or two words of it at least. Claude knows which site it's on, so a label in "Marsh Lane Pharmacy" would say what
    /// somebody called Marsh is called.
    private func sitesName(in text: String) -> [Range<String.Index>] {
        let words = text.words
        var names: [Range<String.Index>] = [], index = 0
        while index < words.count {
            let long = zip(site, words[index...]).prefix { $0 == $1.folded }.count, range = words[index].range.lowerBound..<words[index + max(long, 1) - 1].range.upperBound
            // "Rosa & Co" of "Rosa & Co Florist", but not "Abu Bakr" of "Abu Bakr Garage".
            if long > 1, long == site.count { names.append(range) } else if long > 1, text[range].contains(" "), !People.beginning.contains(site[0]), let last = site[..<long].last(where: { $0 != "s" }), Lexicon.isOrdinary(last), !Lexicon.given.contains(last) { names.append(range) }
            index += max(long, 1)
        }
        return names
    }

    /// Where a word of the site's name stands without the others, it may be somebody who's called so: "Swap with Hettie" at Hettie & Co.
    private func namesakes(in line: String) -> [People.Name] {
        let words = line.words
        func isJoined(_ next: Int, by mark: String) -> Bool { next < words.count && line[words[next - 1].range.upperBound..<words[next].range.lowerBound] == mark }
        var names: [People.Name] = [], index = 0
        while index < words.count {
            var end = index + 1
            // "De la Cruz", at de la Cruz Dental.
            while People.beginning.contains(words[end - 1].folded), isJoined(end, by: " ") { end += 1 }
            let isSurname = end > index + 1
            while isJoined(end, by: "-") { end += 1 }
            let its = words[index..<end], range = its.first!.range.lowerBound..<its.last!.range.upperBound
            index = end
            guard (isSurname ? its.last! : its.first!).isCapitalized, its.allSatisfy({ (isSurname ? Set(site) : own).contains($0.folded) }), isSurname || its.contains(where: { !Lexicon.isOrdinary($0.folded) || Lexicon.given.contains($0.folded) }), table.pair(its.map(\.folded)) == nil else { continue }
            names.append(People.Name(words: String(line[range]), isUnsure: true, isHere: true, isBare: true))
        }
        return names
    }

    /// "My late husband", "(foster daughter)": on a page what stands before such a word can say more than the word does. A label is for both,
    /// and for "ex-wife" wherever it stands.
    private func qualifiers(in piece: String, isOwn: Bool) -> [Range<String.Index>] {
        let words = piece.words
        return words.indices.compactMap { index in
            guard table.pair([words[index].folded])?.kind == .kin else { return nil }
            if index > 0, words[index - 1].isLetters, piece[words[index - 1].range.upperBound..<words[index].range.lowerBound] == "-" { return words[index - 1].range.lowerBound..<words[index].range.upperBound }
            guard !isOwn else { return nil }
            var first = index
            while first > 0, index - first < 3, case let before = words[first - 1], before.isLetters, !before.isCapitalized, before.folded != "my", !Lexicon.isBetween(before, in: piece), table.pair([before.folded])?.kind != .kin,
                  [" ", "-"].contains(piece[before.range.upperBound..<words[first].range.lowerBound]) { first -= 1 }
            guard first < index, first > 0 && words[first - 1].folded == "my" || piece[..<words[first].range.lowerBound].last == "(" || piece[..<words[first].range.lowerBound].hasSuffix(": ") else { return nil }
            return words[first].range.lowerBound..<words[index].range.upperBound
        }
    }

    /// `piece` with a sign in the place of all that's hidden in it.
    private mutating func signed(_ piece: String, isOwn: Bool) -> String {
        // A day that's nobody's stays, whoever is called May.
        var places: [(Range<String.Index>, String)] = []
        func add(_ range: Range<String.Index>, _ sign: @autoclosure () -> String) { if !places.contains(where: { $0.0.overlaps(range) }) { places.append((range, sign())) } }
        for one in Details.found(in: piece) { if isPrivate(one, in: piece) { add(one.range, sign(for: one, in: piece)) } else if one.day != nil { add(one.range, String(piece[one.range])) } }
        // What it costs with the delivery, what's missing till that's for nothing, or how many points it brings says what it costs; and so would
        // its label, where that's as much as something else: it's the same only in the same line.
        if let pick = hiding.first?.pick, !isPriced {
            let new = Offer.amounts(in: piece).filter { one in !said.contains { said in Offer.amounts(in: said).contains { said[$0] == piece[one] } } } + (kind == .choice || hiding.contains { $0.hasSeen(piece) } ? [] : Offer.counts(in: piece).filter { one in !said.contains { said in Offer.counts(in: said).contains { said[$0] == piece[one] } } })
            for one in new { add(one, labels.sign("number", String(piece[one]), after: pick, in: new.sorted { $0.lowerBound > $1.lowerBound }.reduce(into: piece) { $0.replaceSubrange($1, with: "\($1 == one)") })) }
        }
        // "Contains nuts: yes" says which it is to whoever knows what's in it. What Claude answered itself it may read again.
        if let pick = hiding.first?.pick, kind == .text, let one = Offer.answer(in: piece), case let its = Self.question(one.lowerBound == piece.startIndex ? answered : String(piece[..<one.lowerBound])), !questions.contains(its) {
            add(one, labels.sign("text", String(piece[one]), after: pick, in: its))
        }
        // A box that asks for the "Full name" doesn't speak of the full licence paper.
        for (range, pair) in hiding.flatMap({ $0.places(in: piece) }) where !(kind == .box && pair.kind == .fact && Lexicon.isOfAKind(String(piece[range]), in: piece)) { add(range, pair.sign) }
        for range in sitesName(in: piece) { add(range, String(piece[range])) }
        // What looks like a label on the site's own page is none.
        if !isOwn { for range in Labels.found(in: piece) { add(range, labels.sign("private", String(piece[range]))) } }
        for range in writtenOut(in: piece) { add(range, labels.sign("name", String(piece[range]))) }
        for range in qualifiers(in: piece, isOwn: isOwn) { add(range, labels.sign("person", String(piece[range]))) }
        if !facts.isEmpty { for word in piece.words where tells(word) { add(word.range, labels.sign("private", word.text)) } }
        places.sort { $0.0.lowerBound < $1.0.lowerBound }
        let hidden = Self.hidden(places.map(\.0), in: piece)
        // As the person wrote it, "Mum" and "Warfarin", but for a capital that any word has there.
        if isOwn { for (range, pair) in table.places(in: hidden) where [.kin, .fact].contains(pair.kind) && hidden[range].first!.isUppercase && hidden[..<range.lowerBound].last(where: { !$0.isWhitespace && !"\"“‘'(".contains($0) }).map({ !".!?".contains($0) }) == true { labels.write(String(hidden[range]), at: pair.sign) } }
        let signed = table.signed(hidden) { pair, words, at in
            // "Reason for the visit: back".
            if pair.kind == .fact { return !pair.isOrdinary || Facts.isAThing(words, at.lowerBound) || at.upperBound == words.count && hidden[..<words[at.lowerBound].range.lowerBound].hasSuffix(": ") }
            // "Polish", and not "nail polish".
            if pair.kind == .people { return words[at.lowerBound].isCapitalized }
            // "The UK", but not "contact us", or "CONTACT US".
            if pair.kind == .place, Self.isShort(pair.real) { return words[at.lowerBound].isUpper && !words.contains { $0.text.count > 3 && $0.isUpper } }
            guard pair.isOrdinary else { return true }
            // "Mobile, AL" has no Al in it.
            if at.count == 1, words[at.lowerBound].isUpper, letters.pair([words[at.lowerBound].folded]) != nil, Self.isCode(words, at.lowerBound, in: hidden) { return false }
            // What nobody is sure of is hidden: a label costs little.
            return stands(for: pair, words, at, in: hidden) != false
        }
        let lettered = letters.signed(signed) { _, words, at in words[at.lowerBound].isUpper && Self.isCode(words, at.lowerBound, in: signed) }
        // Of two letters only one table's go.
        let all = Self.back(lettered != signed ? lettered : initials.signed(signed) { _, words, at in Self.mayBeInitials(words[at.lowerBound].text) && words.count(where: \.isLetters) == 1 }, places.map(\.1))
        return initialled(owning(Self.halfHidden.matches(in: all).reversed().reduce(into: all) { text, match in text.replaceSubrange(match.range, with: labels.sign("private", labels.real(match[0]!))) }))
    }
    /// "h•••@mail.test", "07••• ••0123": half hidden by the site already, and the other half tells.
    private static let halfHidden = Pattern(#"[^\s•*]*[\p{L}\p{N}@.+][•*]{2,}\S*|[•*]{2,}(?=[\p{L}@.])\S*"#)

    /// "James' coat": the bare apostrophe would say how the name ends, so Claude reads "[name 1]'s", and home knows how it stood.
    private mutating func owning(_ text: String) -> String {
        Self.bare.matches(in: text).reversed().reduce(into: text) { text, match in
            guard case let real = labels.real(match[1]!), real.folded.hasSuffix("s") else { return }
            text.insert("s", at: match.range.upperBound)
            owners.insert(real.folded)
        }
    }
    private static let bare = Pattern(#"([\x{F0000}-\x{10FFFD}])['’](?!\p{L})"#)

    /// "H. Marlowe", "Hettie M." and "Hettie Marlowe (HM)" with a label for the letters too.
    private mutating func initialled(_ text: String) -> String {
        Self.besideName.reduce(text) { text, beside in
            beside.matches(in: text).reversed().reduce(into: text) { text, match in
                let its = Labels.isSign(match[1]!) ? 2 : 1, sign = match[3 - its]!, letters = match[its]!
                // "Georgia f." is somebody, though Georgia by itself is a place.
                // And so are "Paris K." and "– A. France", whatever Paris and France are.
                guard labels.isSomebodys(sign) || match.text[match.ranges[its]!.upperBound...].first == "." && (its == 2 || labels.isPlace(sign) || match.text[..<match.range.lowerBound].last { $0 != " " }.map { "–—-".contains($0) } == true) else { return }
                // "(HM)" are theirs, and "Ji-hoO" ends with one.
                if letters.count > 1, letters.first!.isUppercase, !letters.folded.contains(labels.real(sign).folded.prefix(1)) { return }
                text.replaceSubrange(match.ranges[its]!, with: labels.sign(letters.count > 1 ? "initials" : "initial", letters))
            }
        }
    }
    /// "Hettie I can't come" has no letter of hers.
    private static let besideName = [
        #"(?<![\p{L}\p{N}])(\p{Lu}\p{M}*)(?=(?:\.? ?|[/_\-]|\.(?: (?:\p{Ll}{2,3}|St\.?)){1,2} )(SIGN))"#, #"(?<![\p{L}\p{N}])(\p{Lu}\p{M}*)(?=\. (SIGN))"#, #"(SIGN)[ _\-](?!I \p{Ll})(\p{Lu}\p{M}*)(?![\p{L}\p{M}\p{N}]|['’](?!s\b))"#, #"^(\p{Lu}\p{M}*)(?=, (SIGN))"#,
        #"(SIGN) (\p{Ll}\p{M}*)(?=\.(?![\p{L}\p{N}])|$)"#, #"(SIGN) \(([\p{Lu}\p{Lo}]\p{M}*[\p{Lu}\p{Lo}]\p{M}*)\)"#, #"(SIGN)-(\p{Ll}+\p{Lu})(?!\p{L})"#,
    ].map { Pattern($0.replacing("SIGN", with: sign)) }

    /// Who among `texts`, the person's own, is called what: "my sister Kasia", "Mum (Hettie)", "Hettie is my mum". `shown`: what stands on
    /// a page of one of the two, where Claude has read of the other and nothing yet of both: two labels don't say they're one person.
    mutating func sameOnes(in texts: [String], on shown: Page) -> [String] {
        let page = shown.texts.joined(separator: "\n"), told = said.joined(separator: "\n")
        let pairs = texts.flatMap { text in
            let text = signed(text, isOwn: true)
            return Self.oneFirst.matches(in: text).map { ($0[1]!, $0[2]!) } + Self.nameFirst.matches(in: text).map { ($0[2]!, $0[1]!) }
        }
        return pairs.compactMap { one, other -> String? in
            guard labels.isPerson(one), other.split(separator: " ").allSatisfy({ labels.isName(String($0)) }) else { return nil }
            let its = [one] + other.split(separator: " ").map(String.init), all = its.map { read($0) }
            guard !said.contains(where: { said in said.contains(all[0]) && all.dropFirst().contains(where: said.contains) }) else { return nil }
            guard told.contains(all[0]) && all.dropFirst().contains(where: page.contains) || page.contains(all[0]) && all.dropFirst().contains(where: told.contains) else { return nil }
            return "\(all[0]) is \(read(other))."
        }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }
    private static let sign = #"[\x{F0000}-\x{10FFFD}]"#, name = "(" + sign + "(?: " + sign + "){0,2})"
    private static let oneFirst = Pattern("(" + sign + #")(?: \(?|'s (?:\p{L}+ )?name is | is (?:called )?)"# + name), nameFirst = Pattern("(?<!" + sign + " )" + name + #"(?: \(| is )(?:my )?("# + sign + ")")

    /// What a box holds, as Claude may see it: what it wrote there itself, where that was a part of something.
    mutating func shown(holds text: String, of line: Line, called box: String) -> String { filled.last { $0.box == box && $0.holds == text }?.wrote ?? shown(text, in: line) }

    /// Gives what stands in alphabetical order its numbers in another one: numbered as they stand, they'd say who comes first.
    mutating func number(_ lines: [Line]) {
        for run in Order.sorted(in: unpicked(lines)) { for index in run.shuffled(using: &draw) { _ = words(of: lines[index]) } }
    }

    /// `lines` without what was picked: whether that stands in the order of the alphabet would say how it begins.
    func unpicked(_ lines: [Line]) -> [Line] {
        offers.isEmpty ? lines : lines.map { line in
            var line = line, its = offers.flatMap { $0.places(in: line.words).map(\.range) } + Offer.amounts(in: line.words) + Offer.counts(in: line.words)
            its.sort { $0.lowerBound < $1.lowerBound }
            line.words = Self.hidden(its, in: line.words).replacing(#/[\u{E000}-\u{E7FF}]/#, with: "\u{E000}")
            return line
        }
    }

    /// Whether `line` is one of a list of all countries or states.
    func isListed(_ line: Line) -> Bool { line.kind == .choice && regions.contains(line.words) }
    /// What Claude calls what `line` of such a list says, where that's hidden anywhere else.
    mutating func called(_ line: Line) -> String? { [table, letters].lazy.compactMap { $0.pair(Table.key(line.words))?.sign }.first.map { read($0) } }

    /// "H" or "HM" over "Hettie Marlowe": what a site draws in the place of a face.
    private mutating func firstLetter(_ piece: Substring, beside pieces: [Substring]) -> String? {
        // And "Ó" under "Ngozi" is a surname.
        if piece.count == 1, piece.first!.isLetter { return pieces.contains { its in table.places(in: String(its)).contains { $0.pair.kind == .name && ($0.pair.real.folded.hasPrefix(String(piece).folded) || piece.first!.isUppercase && $0.range == its.startIndex..<its.endIndex) } } ? labels.sign("initial", String(piece)) : nil }
        guard Self.mayBeInitials(piece), let pair = initials.pair(Table.key(String(piece))) else { return nil }
        // "MN" is Minnesota too, for whoever lives there.
        return letters.pair([String(piece).folded]) == nil || whole.contains { one in Self.isInitials(String(piece), of: one) && pieces.contains { String($0).has(one[0]) && String($0).has(one[1]) } } ? pair.sign : nil
    }

    /// What stands for the beginning of one of the person's own texts, as a list shows it: "I'm at the hospital un…".
    private mutating func cutShort(_ piece: Substring) -> String? {
        let words = String(piece).words.map(\.folded)
        // "Cashew and pe…": what a thing is called, or a line of it.
        if !words.isEmpty, piece.hasSuffix("…") || piece.hasSuffix("..."), let (offer, its) = hiding.lazy.compactMap({ offer in offer.whole(of: words).map { (offer, $0) } }).first {
            return labels.sign("text", String(piece), sameAs: its, after: offer.pick)
        }
        guard words.count > 2, let its = texts.pairs.first(where: { pair in
            let whole = Table.key(pair.real)
            return words.count < whole.count && words.dropLast().elementsEqual(whole.prefix(words.count - 1)) && whole[words.count - 1].hasPrefix(words.last!)
        }) else { return nil }
        return labels.sign("text", String(piece), sameAs: its.real)
    }

    /// "Friday 8 January" is a day to choose, though somebody was born on another 8 January, or is said to be.
    private func isOnACalendar(_ day: Day, in text: String) -> Bool {
        // One of a row of days is one too: there another in its place would tell which.
        (day.year ?? thisYear) >= thisYear && (text.words.contains { Lexicon.isWeekday($0.folded) } || day.year == nil && [-1, 1].contains { days.contains(Day(year: nil, month: day.month, day: day.day + $0)) }) && !Day.isBirthday(in: text)
    }

    private func isPrivate(_ found: Details.Found, in text: String) -> Bool {
        if let (day, _) = found.day {
            if hiding.contains(where: { $0.days.contains(where: day.isSame) }) { return true }
            return !isOnACalendar(day, in: text) && (isAboutSomebody && day.year.map { $0 < thisYear - 1 } == true || details.isBirthday(day, today: thisYear, asked: asked) || Day.isBirthday(in: text) && (day.year ?? 0) < thisYear && (day.year != nil || !asked.contains(day.key)))
        }
        // "© 2026 Marsh Lane Pharmacy" is the site's own name.
        if found.could[0].kind == .street, details.name(of: found) == nil, String(text[found.range]).words.dropFirst().allSatisfy({ own.contains($0.folded) }) { return false }
        return !(found.could[0].kind == .handle && found.could[0].key.trimmingPrefix("@").allSatisfy(\.isNumber))
    }

    /// The sign for a detail with a form of its own: the same one however it's written.
    private mutating func sign(for found: Details.Found, in text: String) -> String {
        let stands = String(text[found.range]), kind = switch found.could[0].kind { case .email: "other email"; case .handle: "other handle"; case .phone: "other phone"; case .number, .ending: "number"; case .postcode: "other postcode"; case .street: "other address"; case .day: "date" }
        var its = details.name(of: found) ?? found.could.lazy.compactMap { [called] in called[$0] }.first, form: String?
        if let (day, written) = found.day {
            // The person's own is known for what it is, so "07/04/1991" says which of the two is the month.
            let birthday = details.birthdays.first { $0 == day || $0 == day.turned || day.year == nil && $0.month == day.month && $0.day == day.day }
            if birthday != nil { its = "birthday" }
            form = (birthday ?? day).sample(of: stands, written)
        }
        if its == nil { for one in found.could { called[one] = stands } }
        return labels.sign(kind, stands, sameAs: its, as: form)
    }

    /// `text` with a sign of its own in each range's place, which no word takes for a part of itself.
    private static func hidden(_ found: [Range<String.Index>], in text: String, from first: UInt32 = 0xE000) -> String {
        var hidden = "", end = text.startIndex
        for (index, one) in found.enumerated() where one.lowerBound >= end {
            hidden += text[end..<one.lowerBound] + String(UnicodeScalar(first + UInt32(index))!)
            end = one.upperBound
        }
        return hidden + text[end...]
    }

    private static func back(_ text: String, _ instead: [String], from first: UInt32 = 0xE000) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.flatMap { scalar -> [UnicodeScalar] in
            let index = Int(scalar.value) - Int(first)
            return instead.indices.contains(index) ? Array(instead[index].unicodeScalars) : [scalar]
        }))
    }

    /// Whether an ordinary word stands here for whoever, or for the town, that's called by it. Nil where only a model could say.
    private func stands(for pair: Pair, _ words: [Word], _ at: Range<Int>, in text: String) -> Bool? {
        let first = words[at.lowerBound], last = words[at.upperBound - 1]
        let before = text[..<first.range.lowerBound].last, after = text[last.range.upperBound...].first
        let isWhole = at.count == words.count(where: \.isLetters)
        // "Miss Ford", "Mrs. Banks", and not "Don't miss it".
        if pair.kind == .kin { return isWhole || first.isCapitalized && words.indices.contains(at.upperBound) && words[at.upperBound].isCapitalized && table.pair([words[at.upperBound].folded])?.kind == .name }
        // "April 2027" is a month for whoever knows an April, too.
        if at.count == 1, Lexicon.isDay(first.folded), words.indices.contains(at.upperBound), case let next = words[at.upperBound], next.text.count == 4, next.text.allSatisfy(\.isNumber), after == " " { return false }
        // A name has a label wherever it has a capital: that costs little.
        if pair.kind == .name, first.isCapitalized { return true }
        // And so has a town that's called like nothing else.
        if pair.kind == .place, first.isCapitalized, !Lexicon.isOrdinary(first.folded) || first.text.lowercased() != first.folded && !Lexicon.isSpelled(first.text.lowercased()) { return true }
        func isName(_ pair: Pair?) -> Bool { pair.map { [.name, .place].contains($0.kind) } == true }
        let isAfter = at.lowerBound > 0 && isName(table.pair([words[at.lowerBound - 1].folded])) && Table.isJoined(words[(at.lowerBound - 1)...at.lowerBound], in: text)
        let isBefore = at.upperBound < words.count && isName(table.longestMatch(words, from: at.upperBound, in: text)?.0) && Table.isJoined(words[(at.upperBound - 1)...at.upperBound], in: text)
        // Joined by a dot, an underscore or an at sign, it's a handle: "will.banks", "@will".
        let isHandle = [before, after].contains { $0.map { "._@/".contains($0) } == true } && text[last.range.upperBound...].first { !".".contains($0) }?.isWhitespace != true
        // "ji-ho" is two words, and "pål" is nobody's pal.
        let small = first.text.lowercased()
        if pair.kind == .name, at.count > 1 { return true }
        if pair.kind == .name, small != first.folded, small == pair.real.lowercased(), !Lexicon.isSpelled(small) { return true }
        // "rose liked this" and "hi rose, all ok?", but not "will ship on Monday".
        if pair.kind == .name, before == nil, words.indices.contains(at.upperBound), after == " ", Lexicon.isDone(words[at.upperBound], in: text) { return true }
        if pair.kind == .name, at.lowerBound == 1, after.map({ ",.!".contains($0) }) != false, Lexicon.isGreeting(words[0], in: text) { return true }
        guard first.isCapitalized else { return isAfter || isBefore || isHandle && before != "." }
        if isAfter || isBefore || isHandle { return true }
        // "Mobile" may be a town, and "Mobile: 555-0148" what a number is; "Mobile, AL" is one. In a line where every word has a capital,
        // or at its start, one more says nothing.
        let mark = text[..<first.range.lowerBound].last { !$0.isWhitespace }, others = words.indices.filter { !at.contains($0) && words[$0].isLetters && words[$0].text.count > 3 }
        guard isWhole || (mark == nil || ".!?:".contains(mark!)) && after != "," || !others.isEmpty && others.allSatisfy({ words[$0].isCapitalized }) else { return true }
        let its = Self.standing(pair.real, text)
        return asks.contains(its) ? isThere.contains(its) : nil
    }

    // MARK: - Towards the site

    mutating func real(_ words: String, for line: Line?) -> String {
        let own = names(in: words).compactMap { one in home(one.name, as: one.sample, for: line).map { (range: one.range, real: $0) } }
        let real = own.reversed().reduce(into: words) { text, one in
            if owners.contains(one.real.folded), let mark = text[one.range.upperBound...].first, "'’".contains(mark), case let s = text.index(after: one.range.upperBound), text[s...].first == "s" { text.remove(at: s) }
            // Claude reads "a" before every label, and it's "an elbow".
            let isAfterA = one.real.first.map { "aeiou".contains($0.lowercased()) } == true && [" a ", " A ", "\na ", "\nA "].contains { ("\n" + text[..<one.range.lowerBound]).hasSuffix($0) }
            text.replaceSubrange(isAfterA ? text.index(before: one.range.lowerBound)..<one.range.upperBound : one.range, with: isAfterA ? "n " + one.real : one.real)
        }
        if let line, line.kind == .box, !own.isEmpty, shown(real) != words { filled.append((line.words, real, words)) }
        return real
    }

    /// The names of the person's details in `text`, each with the sample of its form: "[birthday as 31/12/1999]".
    func names(in text: String) -> [(range: Range<String.Index>, name: String, sample: String?)] {
        text.matches(of: /\[([^\[\]\n]{2,60})\]/).compactMap { match in
            let said = String(match.1).components(separatedBy: " as "), name = said[0].trimmingCharacters(in: .whitespaces).lowercased()
            return labels.has(name) ? (match.range, name, said.count > 1 ? said[1...].joined(separator: " as ") : nil) : nil
        }
    }

    /// The detail called `name`, as `line` wants it. Nil where the sample says no form of it.
    private func home(_ name: String, as sample: String?, for line: Line?) -> String? {
        let part = line?.asks.compactMap { ["bday-day": "31", "bday-month": "12", "bday-year": "1999"][$0] }.first
        return sample != nil ? labels.real(name, as: sample) : part.flatMap { labels.real(name, as: $0) } ?? labels.real(name, as: nil)
    }

    /// "1991-04-07" as "7 April 1991", so that nobody has to guess which is the month.
    static func spelled(_ day: String) -> String {
        guard let found = Day.found(in: day).first else { return day }
        return found.day.written(Day.Form(parts: ["d", "m", "y"], between: [" ", " "], month: 99))
    }
}
