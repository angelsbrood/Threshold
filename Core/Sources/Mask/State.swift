import Foundation

/// What a key holds and learns, and the two ways a text goes through it.
struct State: Sendable {
    var table = Table()
    /// What's two capital letters, a state's code or somebody's initials, which may be the same two: "AL" isn't Al, and "WI" isn't in "Wi-fi".
    private var letters = Table(), initials = Table()
    private(set) var details: Details
    /// What's chosen on the page in a list of all countries or states, by its label.
    var chosen: String?
    /// The person's texts that go as they are, each with the one that stands for it.
    private var texts = Table()
    /// Where Claude gets labels in place of made-up words: each thing's own.
    var labels: Labels?
    /// How each of somebody else's details was written first, so that another way of writing it is known for the same.
    private var called: [Detail: String] = [:]
    /// What was hidden as a whole and has been told since; and what's been offered beside something private, and judged.
    private var opened: Set<String> = [], settledBeside: Set<String> = []
    /// The facts, exchanged each with another; and words that give one away and can't be exchanged.
    private var allFacts: [(real: String, made: String, isOffered: Bool)] = []
    var facts: [(real: String, made: String)] { allFacts.filter { !isDecoy || !$0.isOffered }.map { ($0.real, $0.made) } }
    /// Of each note about somebody's safety, once it's been asked, whether one of these words, which are swapped in it, is the danger itself.
    var hidesDanger: [String: (words: Set<String>, isSo: Bool)] = [:]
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
    /// While a decoy is shown: what's exchanged with one of the site's own answers stays as the site has it.
    var isDecoy = false
    private var hiddenWords: Set<String> = []
    /// What stands somewhere as "James'", without another s.
    private var owners: Set<String> = []
    /// The words that have been asked about as `relations`.
    private var related: Set<String> = []
    /// The lines of pages that a local model has read, by what Claude would be shown, and what it's shown instead.
    var telling: [String: String] = [:]
    /// Whether a fact has a word nobody knows.
    private(set) var hasInvented = false
    /// What's about somebody's safety, in the person's own words, and which real lines would harm them.
    var guards: [String] = [], dangers: [String: [String: Bool]] = [:]
    /// Words that may be a name, each with the line it stands in, until a local model has said; and those that aren't.
    private(set) var unsure: [(name: People.Name, line: String)] = []
    private var plain: Set<String> = [], settled: Set<String> = []
    /// Where a local model was asked about a word that opens a line, and where it said it's a name there.
    private var asks: Set<String> = [], isThere: Set<String> = []
    private var hidesPlaces = false
    /// Who has stood on a page by both names, and names cut short to a letter that are still to be learned.
    private var whole: Set<[String]> = []
    private var short: [[String]] = []
    /// Made-up names that stand within a word of a real page, a Stephens in "Stephenson": they're looked for as whole words.
    private var within: Set<String> = []
    /// Whether somebody is named in the text that's being shown: "Leo, 25 Mar 2014" is when they were born.
    private var isAboutSomebody = false
    /// The page that's being learned, and its days without a year.
    private var latest: [String] = [], days: Set<Day> = []
    /// Its answers that are a list of countries or states: the site's own, whoever lives where.
    private var regions: Set<String> = []
    private var draw: Draw
    private let thisYear: Int
    /// The days the ask names, so that a birthday's day isn't taken from it.
    private let asked: Set<String>
    /// The words of the site's own name.
    private let own: Set<String>, site: [String]
    /// Every word that has stood in the ask, the notes, the details or on a real page.
    private var seen: Set<String> = []
    /// Those of them that stood in small letters.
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

    init(_ errand: Errand, labels isLabelling: Bool = false, draw: Draw) {
        self.draw = draw
        labels = isLabelling ? Labels() : nil
        thisYear = Calendar(identifier: .gregorian).component(.year, from: errand.today)
        details = Details(month: Calendar(identifier: .gregorian).component(.month, from: errand.today), home: Home.drawn(insteadOf: errand.details, by: &self.draw))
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
            labels?.call(field == "bday" ? Self.spelled(value) : kept.last!.real, name)
            switch field {
            case "honorific-prefix": break
            case "name", "given-name", "family-name":
                // One name alone, "Cher", is called by that.
                guard field != "name" || words.count == 1 else { break }
                add(People.Name(words: value, isFamily: field == "family-name"))
                table.call(value, name)
            // Each stands for itself, since a list of all of them has it too, and nobody takes it for somebody's name.
            case "country", "country-name", "address-level1":
                let its = field == "address-level1" ? (Regions.states + Regions.provinces).first { $0.contains { $0.folded == value.folded } } : Regions.country(value).map { $0 + (Regions.alsoCalled[$0[1]] ?? []) }
                for one in (its ?? []) + [value] {
                    let pair = Pair(kind: .place, real: one, made: labels?.sign("place", one, sameAs: name) ?? one, marks: [], name: labels == nil ? name : nil)
                    if one.count == 2, labels == nil || !Self.isShort(one) { letters.add(pair) } else { table.add(pair) }
                }
            case "address-level2":
                add(People.Name(words: value), as: .place)
                table.call(value, name)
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
                labels?.call(part, parts.last!.name)
                if isName { add(People.Name(words: part, isFamily: field == "family-name")); table.call(part, parts.last!.name) } else { call(part, parts.last!.name) }
            }
        }
    }

    /// The two countries that everybody calls by two letters, wherever they stand.
    private static func isShort(_ code: String) -> Bool { ["UK", "US"].contains(code) }

    /// Something of the person's that's called `name`.
    private mutating func call(_ value: String, _ name: String) {
        // One with a form of its own is found by it, on a page as here.
        if let found = Details.found(in: value).first, found.could[0].key.first != "?", found.range == value.startIndex..<value.endIndex { details.call(found, name) }
        if table.pair(real: Table.key(value)) == nil { table.add(Pair(kind: .exact, real: value, made: labels?.sign(name, value) ?? invent(.family), marks: [], name: labels == nil ? name : nil)) }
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
        // A made-up name that stands here for real: that one gets another.
        if labels == nil { for word in Set(texts.flatMap(\.words).filter(\.isLetters).map(\.folded)) where table.pair(made: [word]).map({ $0.kind != .fact }) == true && table.pair(real: [word]) == nil {
            add(People.Name(words: word.capitalized), like: Invented.kind(of: word))
        } }
        let names = table.pairs.filter { [.name, .place].contains($0.kind) }.flatMap { $0.marks ?? [$0.made] }.map(\.folded)
        for word in Set(texts.flatMap(\.words).map(\.folded)) where word.count > 5 { within.formUnion(names.filter { word != $0 && word.contains($0) }) }
        for word in texts.flatMap(\.words) where word.isLetters { learnJoined(word) }
        latest = texts
        learnInitials()
    }

    /// "H. Marlowe", "Hettie M.", "HM": the letters of a made-up name in the real one's place, those of the
    /// same person's where it's known who that is.
    private mutating func learnInitials() {
        let pieces = latest.flatMap { $0.split(whereSeparator: \.isNewline).map(String.init) }
        for piece in pieces {
            let places = table.places(in: piece, .made).filter { $0.pair.kind == .name }
            for (one, next) in zip(places, places.dropFirst()) where piece[one.range.upperBound..<next.range.lowerBound] == " " { whole.insert([one.pair.real.folded, next.pair.real.folded]) }
        }
        func letter(_ name: String?) -> String { (table.pair(real: Table.key(name ?? ""))?.made ?? invent(.given)).prefix(1).uppercased() }
        // Where there are labels, a letter beside a name is one of somebody's wherever it stands.
        let cut = labels == nil ? short : []
        short = []
        for words in cut {
            guard let at = words.firstIndex(where: { $0.count > 1 }) else { continue }
            guard let name = table.pair(real: [words[at].folded]) else { short.append(words); continue }
            let isFirst = at == 0, one = words[isFirst ? 1 : 0].folded
            let known = whole.filter { isFirst ? $0[0] == words[0].folded && $0[1].hasPrefix(one) : $0[1] == words[at].folded && $0[0].hasPrefix(one) }.sorted { $0[0] + $0[1] < $1[0] + $1[1] }.first
            let made = words.indices.map { $0 == at ? name.made : letter($0 == (isFirst ? 1 : 0) ? known?[isFirst ? 1 : 0] : nil) }
            table.add(Pair(kind: .name, real: words.joined(separator: " "), made: made.joined(separator: " "), marks: []))
        }
        // Two letters are somebody's only beside their name: "XS" is a size.
        for (index, piece) in pieces.enumerated() where piece.count == 2 && piece.words.count == 1 && piece.words[0].isUpper && initials.pair(real: [piece.folded]) == nil {
            let near = pieces[max(0, index - 2)...min(pieces.count - 1, index + 2)].joined(separator: "\n")
            guard let one = whole.first(where: { $0[0].prefix(1) + $0[1].prefix(1) == piece.folded && near.has($0[0]) && near.has($0[1]) }) else { continue }
            if let sign = labels?.sign("initials", piece, sameAs: "\(piece.prefix(1)).\(piece.suffix(1))") { initials.add(Pair(kind: .name, real: piece, made: sign, marks: [])); continue }
            var made = letter(one[0]) + letter(one[1])
            // Where another's made-up letters are the same, or somebody's real ones, this one's are drawn.
            let real = whole.map { String($0[0].prefix(1) + $0[1].prefix(1)) }
            while [letters.pair(real: [made.folded]), letters.pair(made: [made.folded]), initials.pair(made: [made.folded])].contains(where: { $0 != nil }) || real.contains(made.folded) { made = letter(nil) + letter(nil) }
            initials.add(Pair(kind: .name, real: piece, made: made, marks: []))
        }
        // "Yours, H.M.", where somebody of these letters is known.
        for match in pieces.flatMap({ Self.dotted.matches(in: $0) }) {
            let one = match[1]!, next = match[2]!
            guard table.pair(real: [one.folded, next.folded]) == nil, let known = whole.filter({ $0[0].hasPrefix(one.folded) && $0[1].hasPrefix(next.folded) }).sorted(by: { $0[0] + $0[1] < $1[0] + $1[1] }).first else { continue }
            table.add(Pair(kind: .name, real: "\(one) \(next)", made: labels?.sign("initials", "\(one).\(next)", sameAs: one + next) ?? "\(letter(known[0])) \(letter(known[1]))", marks: []))
        }
    }

    private static let dotted = Pattern(#"(?<![\p{L}\p{N}.])(\p{Lu}\p{M}*)\. ?(\p{Lu}\p{M}*)\.(?![\p{L}\p{N}])"#)

    private mutating func note(_ texts: [String]) {
        for word in texts.flatMap(\.words) {
            seen.insert(word.folded)
            if word.isLetters, !word.isCapitalized { small.insert(word.folded) }
        }
    }

    private mutating func learnNames(in text: String, isAsk: Bool = false) {
        let text = Self.hidden(Details.found(in: text).map(\.range), in: text)
        for line in text.split(whereSeparator: \.isNewline).map(String.init) where !regions.contains(line) {
            // "The Czech Republic" is one thing, and in the key already.
            let within = Set(table.places(in: line, labels == nil ? .real : .made).map { String(line[$0.range]).words.map(\.folded) }.filter { $0.count > 1 }.joined())
            let names = People.names(in: line, isAsk: isAsk, hidesPlaces: hidesPlaces, isKnown: { table.pair(real: [$0]) != nil }, isOwn: { own.contains($0) || within.contains($0) }, isSmall: small.contains, isPlain: { plain.contains($0) || Regions.isWide($0) })
            // "MN", where that's a state or somebody's letters already, is no name.
            for name in names.sorted(by: { ($0.isInitials ? 1 : 0, $0.words) < ($1.isInitials ? 1 : 0, $1.words) }) where !(name.words.count == 2 && !Regions.names.contains(name.words.folded) && name.words == name.words.uppercased() && [letters, initials].contains { $0.pair(real: [name.words.folded]) != nil }) {
                // "Bill Marlowe Books £600": who it is, or what to do.
                if isAsk, !name.isUnsure, line.words.contains(where: { $0.text == name.words && !$0.text.isEmpty && Facts.isOrdered(line, at: $0) }), !settled.contains(Self.settling(name, line)) {
                    var name = name
                    name.isOrder = true
                    unsure.append((name, line))
                    continue
                }
                if name.isInitials { short.append(name.words.words.map(\.text)) } else if name.isUnsure { if !settled.contains(Self.settling(name, line)) { unsure.append((name, line)) } } else { add(name) }
            }
            // "Riverside is open on Sundays", where Riverside is a branch: whether it's that one here, too.
            _ = table.swap(line, to: .made) { pair, words, at in
                if pair.isOrdinary, [.name, .place].contains(pair.kind), sureness(of: pair, words, at, in: line) == .unsure, !asks.contains(Self.standing(pair.real, line)), !unsure.contains(where: { $0.line == line && $0.name.words.folded == pair.real.folded }) { unsure.append((People.Name(words: String(line[words[at.lowerBound].range.lowerBound..<words[at.upperBound - 1].range.upperBound])), line)) }
                return .no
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
            if picks?.contains(index) == true { isThere.insert(Self.standing(name.words, line)) }
            if picks?.contains(index) ?? !isOpen(name) { add(name) } else if !isOpen(name), table.pair(real: Table.key(name.words)) == nil { plain.insert(name.words.folded) }
        }
        // A page may have come in the meantime.
        unsure.removeAll { asks.contains(Self.standing($0.name.words, $0.line)) }
        // Who is known now may stand in the same page another way.
        for text in latest { learnNames(in: text) }
        learnInitials()
    }

    /// "hettiemarlowe", "HettieM": a word that has somebody's name in it gets an invented one of its own.
    private mutating func learnJoined(_ word: Word) {
        guard word.folded.count > 4, table.pair(real: [word.folded]) == nil, !Lexicon.isOrdinary(word.folded) else { return }
        let holdsName = table.pairs.contains { pair in
            let name = pair.real.folded
            return pair.kind == .name && word.folded != name && word.folded.contains(name) && (name.count > 3 || word.folded.hasPrefix(name) || word.folded.hasSuffix(name))
        }
        if holdsName { add(People.Name(words: word.text, isFamily: false)) }
    }

    /// A quoted text of some length is the person's own, and goes as it is, but for those of `asked` that the site says itself.
    mutating func settle(quotes asked: [String], sites: Set<Int>) {
        for (index, text) in asked.enumerated() where quotes.contains(text) {
            quotes.removeAll { $0 == text }
            if sites.contains(index) { continue }
            if let sign = labels?.sign("text", text) { texts.add(Pair(kind: .text, real: text, made: sign, marks: [])); continue }
            let sentences = Invented.sentences(by: &draw) { sentence in texts.pairs.contains { $0.made.contains(sentence) } }
            texts.add(Pair(kind: .text, real: text, made: sentences.joined(separator: " "), marks: sentences))
        }
    }

    private mutating func learnKin(in text: String) {
        let words = Set(text.words.map(\.folded))
        for set in Kin.sets where table.pair(real: Table.key(set[0])) == nil && set.contains(where: { words.contains($0.folded) || words.contains(Facts.plural($0.folded)) || Table.key($0).count > 1 && text.has($0) }) {
            if labels != nil { for word in set { addLabelled(word, set == Kin.titles ? "title" : "person", .kin, hasMany: set != Kin.titles) }; continue }
            let step = Int.random(in: 1..<set.count, using: &draw)
            for (index, word) in set.enumerated() {
                let other = set[(index + step) % set.count]
                table.add(Pair(kind: .kin, real: word, made: other, isOrdinary: set == Kin.titles))
                if set != Kin.titles { table.add(Pair(kind: .kin, real: Facts.plural(word), made: Facts.plural(other))) }
            }
        }
    }

    /// The words of `texts` that may say who somebody is to somebody, each with its line: what "my" stands before, and what's in brackets
    /// after a name, "Kasia (flatmate)". Each word is asked about once.
    mutating func relations(in texts: [String]) -> [(word: String, line: String)] {
        var open: [(String, String)] = []
        for line in texts.flatMap({ $0.split(whereSeparator: \.isNewline).map(String.init) }) {
            let words = line.words
            var near = words.indices.filter { words[$0].folded == "my" }.flatMap { $0 + 1..<min($0 + 4, words.count) }
            if table.places(in: line, .made).contains(where: { $0.pair.kind == .name }) {
                for match in Self.brackets.matches(in: line) { near += words.indices.filter { match.range.contains(words[$0].range.lowerBound) } }
            }
            for word in near.map({ words[$0] }) where word.isLetters && word.folded.count > 2 && !Lexicon.isBetween(word, in: line) && table.pair(real: [word.folded]) == nil && !hiddenWords.contains(word.folded) && related.insert(word.folded).inserted { open.append((word.folded, line)) }
        }
        return open
    }
    private static let brackets = Pattern(#"\((?:my )?\p{Ll}[\p{L} \-]{2,30}\)"#)

    /// `word` says who somebody is to somebody: it changes places with another such, as the words of a family do.
    mutating func addRelation(_ word: String) {
        let real = Facts.singular(word)
        guard table.pair(real: [real]) == nil else { return }
        if labels != nil { return addLabelled(real, "person", .kin) }
        guard let other = Kin.others.filter({ $0 != real && table.pair(real: [$0]) == nil && !seen.contains($0) }).randomElement(using: &draw) else { return hide(real) }
        for (one, next) in [(real, other), (other, real)] {
            table.add(Pair(kind: .kin, real: one, made: next))
            table.add(Pair(kind: .kin, real: Facts.plural(one), made: Facts.plural(next)))
        }
    }

    // MARK: - Facts

    /// `word` is private: from here on it's exchanged with one of `others`, drawn. Where there's none it gets
    /// a word nobody has, so that Claude still sees where the same thing stands again. `isOffered`: the others are the
    /// site's own answers. `isPart`: it's a word of
    /// one that's a fact as a whole.
    mutating func addFact(_ word: String, others: [String], isOffered: Bool = false, isPart: Bool = false) {
        let real = Facts.singular(word.lowercased())
        guard table.pair(real: Table.key(real)) == nil, !hiddenWords.contains(real.folded) else { return }
        if labels != nil {
            if !isPart { allFacts.append((real, labels!.sign("private", real), false)) }
            return addLabelled(real, "private", .fact)
        }
        let free = others.map { Facts.singular($0.lowercased()) }.filter { other in Table.key(other) != Table.key(real) && table.pair(real: Table.key(other)) == nil }
        let other = free.randomElement(using: &draw), made = other ?? invent(.word).lowercased()
        if !isPart { allFacts.append((real, made, isOffered && other != nil)) }
        hasInvented = hasInvented || other == nil
        for (one, two) in [(real, made), (Facts.plural(real), Facts.plural(made))] {
            table.add(Pair(kind: .fact, real: one, made: two, isOffered: isOffered))
            if other != nil { table.add(Pair(kind: .fact, real: two, made: one, isOffered: isOffered)) }
        }
    }

    /// `word` and more than one of it, each with its label.
    private mutating func addLabelled(_ word: String, _ kind: String, _ its: Pair.Kind, hasMany: Bool = true) {
        table.add(Pair(kind: its, real: word, made: labels!.sign(kind, word), isOrdinary: kind == "title", marks: []))
        let many = Facts.plural(word)
        if hasMany, many != word { table.add(Pair(kind: its, real: many, made: labels!.sign(kind, many, sameAs: word, as: "plural"), marks: [])) }
    }

    /// `word` says where somebody is from: it's another people's name that stands for it, and the other way round.
    mutating func addPeople(_ word: String) {
        guard table.pair(real: [word.folded]) == nil else { return }
        if let sign = labels?.sign("private", word) { return table.add(Pair(kind: .people, real: word, made: sign, marks: [])) }
        let free = Regions.peoples.filter { $0.folded.prefix(3) != word.folded.prefix(3) && !seen.contains($0.folded) && table.pair(made: [$0.folded]) == nil }
        let other = free.randomElement(using: &draw) ?? invent(.word).capitalized
        for (real, made) in [(word, other), (other, word)] { table.add(Pair(kind: .people, real: real, made: made, marks: [])) }
    }

    /// `word` may be private and nobody can say, so it's covered.
    mutating func hide(_ word: String) { hiddenWords.insert(Facts.singular(word.lowercased()).folded) }

    /// Whether a word has a fact in it without being it: "kneecap". What it would be for the made-up one
    /// nobody knows, so it's covered.
    private func tells(_ word: Word) -> Bool {
        if hiddenWords.contains(Facts.singular(word.folded)) { return true }
        guard table.pair(real: [word.folded]) == nil else { return false }
        return (facts.map(\.real) + hiddenWords).contains { fact in
            // "diabetic" for "diabetes", but not "cancel" for "cancer".
            let stem = fact.folded.prefix(fact.count < 7 ? fact.count : fact.count - 2)
            if fact.count <= 3 { return word.folded.count > 4 && word.folded.hasPrefix(stem) && !Lexicon.isOrdinary(word.folded) }
            return word.folded.count >= fact.count - 1 && word.folded.contains(stem)
        }
    }

    /// `like`: which sort of name stands for it, where that isn't clear from the name itself.
    private mutating func add(_ name: People.Name, as kind: Pair.Kind = .name, like: Invented.Kind? = nil, made: String? = nil) {
        guard table.pair(real: Table.key(name.words)) == nil else { return }
        if labels != nil, name.isPlace == true, let its = Regions.called(name.words) {
            for one in [name.words] + its {
                let pair = Pair(kind: .place, real: one, made: labels!.sign("place", one, sameAs: name.words), marks: [])
                if one.count == 2, !Self.isShort(one) { letters.add(pair) } else { table.add(pair) }
            }
            return
        }
        if name.isPlace == true, Regions.names.contains(name.words.folded), let other = Regions.exchanged(name.words, among: free(Regions.countries, for: name.words), by: &draw) ?? Regions.exchanged(name.words, among: free(Regions.states, for: name.words), by: &draw) { return exchange(other) }
        let like = like ?? (kind == .place || name.isPlace == true ? .town : name.isPlace == nil ? .either : name.isFamily ? .family : .given)
        let words = name.words.folded, isShouted = name.words.count > 1 && name.words == name.words.uppercased()
        let real = isShouted ? name.words.capitalized : name.words, sign = labels?.sign("name", real)
        table.add(Pair(kind: kind, real: real, made: sign ?? made ?? invent(like), isOrdinary: words.count < 3 || words.words.allSatisfy { Lexicon.isOrdinary($0.folded) && ($0.text.count < 4 || !Lexicon.isMeaningless($0.folded)) }))
    }

    /// The regions nothing stands for yet, and `real` itself.
    private func free(_ regions: [[String]], for real: String) -> [[String]] {
        regions.filter { ($0 + (Regions.alsoCalled[$0[1]] ?? [])).contains { $0.folded == real.folded } || table.pair(made: Table.key($0[0])) == nil && letters.pair(made: Table.key($0[1])) == nil }
    }

    private mutating func exchange(_ pairs: [(String, String)]) {
        for (one, other) in pairs {
            for (real, made) in [(one, other), (other, one)] {
                let pair = Pair(kind: .place, real: real, made: made, marks: [])
                if real.count == 2 { letters.add(pair) } else { table.add(pair) }
            }
        }
        // "Delivery within the UK" is about the same country.
        for (name, code) in [(pairs[0].0, pairs[pairs.count - 1].0), (pairs[0].1, pairs[pairs.count - 1].1)] { for other in Regions.alsoCalled[code] ?? [] { table.add(other, for: name) } }
    }

    private mutating func invent(_ kind: Invented.Kind) -> String {
        Invented.name(kind, by: &draw) { [seen, table] name in
            seen.contains { $0.contains(name) } || table.pair(made: [name]) != nil || table.pairs.contains { [.name, .place].contains($0.kind) && $0.real.count > 2 && name.contains($0.real.folded) }
        }
    }

    // MARK: - Towards Claude

    /// `text` as Claude may see it. `isExchanged`: it's one of two answers that changed places, so its facts
    /// are the other's already.
    /// The person's own words (`isOwn`) have a name they gave in full: "Will has asthma" is somebody, wherever it stands.
    /// `isListed`: it's one of all countries, or all states. There no name stands, since the one that's missing would tell.
    mutating func shown(_ text: String, isExchanged: Bool = false, isOwn: Bool = false, isListed: Bool = false) -> String {
        isAboutSomebody = table.places(in: text, .made).contains { $0.pair.kind == .name }
        // A list of all countries stands as the site has it: there a label would say which one is somebody's.
        if labels != nil, isListed { return text }
        let whole = texts.places(in: text, .made).filter { !opened.contains($0.pair.real) }
        let pieces = Self.hidden(whole.map(\.range), in: text, from: 0xE800).split(separator: "\n", omittingEmptySubsequences: false)
        let shown = pieces.map { cutShort($0) ?? firstLetter($0, beside: pieces) ?? self.shown(piece: String($0), isExchanged: isExchanged, isOwn: isOwn, isListed: isListed) }.joined(separator: "\n")
        return read(Self.back(shown, whole.map(\.pair.made), from: 0xE800))
    }

    /// With the label in each sign's place.
    mutating func read(_ text: String) -> String {
        guard labels != nil else { return text }
        let read = labels!.read(text)
        // "[given name] [family name]" is one name, where that's all of it.
        guard let whole = kept.first(where: { $0.name == "full name" })?.real, let given = kept.first(where: { $0.name == "given name" })?.real, let family = kept.first(where: { $0.name == "family name" })?.real, whole == given + " " + family else { return read }
        return read.replacing("[given name] [family name]", with: "[full name]")
    }

    /// `text`, which nothing exchanges by itself, as something of its own: a line that gives something away, or a part that isn't told.
    /// Wherever a page has it too, it's the same.
    mutating func label(_ text: String) -> String {
        let sign = labels!.sign("private", text)
        if text.words.count > 1, texts.pair(real: Table.key(text)) == nil { texts.add(Pair(kind: .text, real: text, made: sign, marks: [])) }
        return sign
    }
    mutating func labelled(_ text: String, _ kind: String = "private") -> String { read(kind == "private" ? label(text) : labels!.sign(kind, text)) }

    /// Whether `part` holds nothing but names and who somebody is, "Kasia (my sister)": with their labels that says only whom the rest is about.
    mutating func saysWho(_ part: String) -> Bool {
        learnKin(in: part)
        let signed = shown(piece: part, isExchanged: false, isOwn: true, isListed: false), open = Set(signed.words.map(\.folded))
        return signed.unicodeScalars.contains { Labels.isSign(String($0)) } && part.words.allSatisfy { !open.contains($0.folded) || Lexicon.isBetween($0, in: part) }
    }

    /// `words` are told from here on, and what they were hidden as a whole for doesn't hide them any longer.
    mutating func open(_ words: String) { opened.formUnion(texts.pairs.filter { labels?.isPrivate($0.made) == true && words.has($0.real) }.map(\.real)) }

    /// What's private and may stand in a list of the site's, where the others beside it would say what it is.
    var besides: [String] { facts.flatMap { [$0.real, Facts.plural($0.real)] } + table.pairs.filter { $0.kind == .name || $0.kind == .place && Regions.names.contains($0.real.folded) }.map(\.real) }
    /// Whether nothing is known yet of a word that's offered beside one. What Claude has been told stays as it is on every page, since
    /// the errand may hang on it: so there's nothing to say before that.
    func isOpen(_ word: String) -> Bool { table.pair(real: Table.key(word)) == nil && !settledBeside.contains(word.folded) && !said.isEmpty && !said.contains { $0.has(word) } }
    mutating func settle(_ word: String, beside other: String, isAlike: Bool) {
        settledBeside.insert(word.folded)
        guard isAlike else { return }
        let isName = table.pair(real: Table.key(other))?.kind == .name
        if isName || Regions.names.contains(word.folded) { add(People.Name(words: word, isPlace: !isName)) } else { addFact(word, others: [], isPart: true) }
    }

    /// "CA" is a state only by itself, after a town or before a postcode.
    private static func isCode(_ words: [Word], _ at: Int, in text: String) -> Bool {
        let before = text[..<words[at].range.lowerBound], isAfterATown = before.hasSuffix(", ") && (before.hasSuffix("], ") || before.unicodeScalars.dropLast(2).last?.properties.generalCategory == .privateUse || at > 0 && words[at - 1].isCapitalized && before[words[at - 1].range.upperBound...] == ", ")
        return words.count(where: \.isLetters) == 1 || isAfterATown || text[words[at].range.upperBound...].wholeMatch(of: #/\s+[\d\u{E000}-\u{E0FF}].*/#) != nil
    }

    /// Where the site's whole name stands. Claude knows which site it's on, so exchanged there, "Marsh Lane
    /// Pharmacy" would say what somebody called Marsh is really called.
    private func sitesName(in text: String) -> [Range<String.Index>] {
        guard site.count > 1 else { return [] }
        let words = text.words
        return words.indices.filter { words[$0...].prefix(site.count).map(\.folded) == site }.map { words[$0].range.lowerBound..<words[$0 + site.count - 1].range.upperBound }
    }

    /// "My late husband", "(foster daughter)": on a page what stands before such a word can say more than the word does. A label is for both,
    /// and for "ex-wife" wherever it stands.
    private func qualifiers(in piece: String, isOwn: Bool = false) -> [Range<String.Index>] {
        let words = piece.words
        func isSomebody(_ word: Word) -> Bool { table.pair(real: [word.folded])?.kind == .kin || related.contains(word.folded) && hiddenWords.contains(Facts.singular(word.folded)) }
        return words.indices.compactMap { index in
            guard isSomebody(words[index]) else { return nil }
            if labels != nil, index > 0, words[index - 1].isLetters, piece[words[index - 1].range.upperBound..<words[index].range.lowerBound] == "-" { return words[index - 1].range.lowerBound..<words[index].range.upperBound }
            guard !isOwn else { return nil }
            var first = index
            while first > 0, index - first < 3, case let before = words[first - 1], before.isLetters, !before.isCapitalized, before.folded != "my", !Lexicon.isBetween(before, in: piece), table.pair(real: [before.folded])?.kind != .kin,
                  [" ", "-"].contains(piece[before.range.upperBound..<words[first].range.lowerBound]) { first -= 1 }
            guard first < index, first > 0 && words[first - 1].folded == "my" || piece[..<words[first].range.lowerBound].last == "(" || piece[..<words[first].range.lowerBound].hasSuffix(": ") else { return nil }
            return words[first].range.lowerBound..<words[labels == nil ? index - 1 : index].range.upperBound
        }
    }
    /// Without them, and what stands between them and the word.
    private func unqualified(_ piece: String) -> String {
        qualifiers(in: piece).reversed().reduce(into: piece) { left, range in left.removeSubrange(range.lowerBound..<left.index(after: range.upperBound)) }
    }

    private mutating func shown(piece: String, isExchanged: Bool, isOwn: Bool, isListed: Bool) -> String {
        let piece = isOwn || labels != nil ? piece : unqualified(piece)
        // A day that's nobody's stays, whoever is called May.
        var places = Details.found(in: piece).compactMap { isPrivate($0, in: piece) ? ($0.range, made(for: $0, in: piece)) : $0.day == nil ? nil : ($0.range, String(piece[$0.range])) }
        func add(_ range: Range<String.Index>, _ made: String) { if !places.contains(where: { $0.0.overlaps(range) }) { places.append((range, made)) } }
        for range in sitesName(in: piece) { add(range, String(piece[range])) }
        if labels != nil {
            // What looks like a label on the site's own page is none.
            if !isOwn { for range in Labels.found(in: piece) { add(range, labels!.sign("private", String(piece[range]))) } }
            for range in qualifiers(in: piece, isOwn: isOwn) { add(range, labels!.sign("person", String(piece[range]))) }
        }
        if !isExchanged, !facts.isEmpty || !hiddenWords.isEmpty {
            for word in piece.words where tells(word) { add(word.range, labels?.sign("private", word.text) ?? covered) }
        }
        places.sort { $0.0.lowerBound < $1.0.lowerBound }
        let hidden = Self.hidden(places.map(\.0), in: piece)
        // As the person wrote it, "Mum" and "Warfarin", but for a capital that any word has there.
        if isOwn, labels != nil { for (range, pair) in table.places(in: hidden, .made) where [.kin, .fact].contains(pair.kind) && hidden[range].first!.isUppercase && hidden[..<range.lowerBound].last(where: { !$0.isWhitespace && !"\"“‘'(".contains($0) }).map({ !".!?".contains($0) }) == true { labels!.write(String(hidden[range]), at: pair.made) } }
        let swapped = table.swap(hidden, to: .made, isNamed: !isListed) { pair, words, at in
            if pair.kind == .fact { return isExchanged || isDecoy && pair.isOffered ? .no : .yes }
            // "Polish", and not "nail polish".
            if pair.kind == .people { return words[at.lowerBound].isCapitalized ? .yes : .no }
            // "The UK", but not "contact us", or "CONTACT US".
            if labels != nil, pair.kind == .place, Self.isShort(pair.real) { return words[at.lowerBound].isUpper && !words.contains { $0.text.count > 3 && $0.isUpper } ? .yes : .no }
            guard pair.isOrdinary else { return .yes }
            // "Mobile, AL" has no Al in it.
            if at.count == 1, words[at.lowerBound].isUpper, letters.pair(real: [words[at.lowerBound].folded])?.kind == .place, Self.isCode(words, at.lowerBound, in: hidden) { return .no }
            let sureness = self.sureness(of: pair, words, at, in: hidden)
            return sureness == .unsure && (labels != nil || isOwn || isThere.contains(Self.standing(pair.real, hidden))) ? .yes : sureness
        }
        let lettered = letters.swap(swapped, to: .made, isNamed: !isListed) { pair, words, at in
            words[at.lowerBound].isUpper && (words.count(where: \.isLetters) == 1 || pair.kind == .place && Self.isCode(words, at.lowerBound, in: swapped)) ? .yes : .no
        }
        // Of two letters only one table's go: what one made isn't looked up in the other.
        let all = lettered != swapped ? lettered : initials.swap(swapped, to: .made) { _, words, at in words[at.lowerBound].isUpper && words.count(where: \.isLetters) == 1 ? .yes : .no }
        guard labels != nil else { return Self.masked(Self.whole(Self.back(all, places.map(\.1)))) }
        return initialled(owning(Self.halfHidden.matches(in: Self.back(all, places.map(\.1))).reversed().reduce(into: Self.back(all, places.map(\.1))) { text, match in
            text.replaceSubrange(match.range, with: labels!.sign("private", labels!.real(match[0]!)))
        }))
    }

    /// "James' coat": the bare apostrophe would say how the name ends, so Claude reads "[name 1]'s", and home knows how it stood.
    private mutating func owning(_ text: String) -> String {
        Self.bare.matches(in: text).reversed().reduce(into: text) { text, match in
            guard case let real = labels!.real(match[1]!), real.folded.hasSuffix("s") else { return }
            text.insert("s", at: match.range.upperBound)
            owners.insert(real.folded)
        }
    }
    private static let bare = Pattern(#"([\x{F0000}-\x{10FFFD}])['’](?!\p{L})"#)

    /// "H. Marlowe" and "Hettie M." with a label for the letter too.
    private mutating func initialled(_ text: String) -> String {
        Self.besideName.matches(in: text).reversed().reduce(into: text) { text, match in
            guard labels!.isName(match[2] ?? match[3]!) else { return }
            let range = (match.ranges[1] ?? match.ranges[4])!
            text.replaceSubrange(range, with: labels!.sign("initial", String(text[range])))
        }
    }
    private static let besideName = Pattern(#"(?<![\p{L}\p{N}])(\p{Lu}\p{M}*)(?=\.? ?([\x{F0000}-\x{10FFFD}]))|([\x{F0000}-\x{10FFFD}]) (\p{Lu}\p{M}*)(?![\p{L}\p{M}\p{N}'’])"#)

    /// "[given name] [family name]" is one name, and an address in two parts one address.
    private static func whole(_ text: String) -> String {
        text.replacing(/(\[[\p{L}\d ]+\])(?:(?:, |[ \u{A0}\-‐‑])\1)+/) { $0.1 }.replacing(/\[given name\][ \u{A0}]\[family name\]/, with: "[full name]")
    }

    /// What a box holds, as Claude may see it: what it wrote there itself, where that was a part of something.
    mutating func shown(holds text: String, in box: String) -> String { filled.last { $0.box == box && $0.holds == text }?.wrote ?? shown(text) }

    /// Gives what stands in alphabetical order its numbers in another one: numbered as they stand, they'd say who comes first.
    mutating func number(_ lines: [Line]) {
        for run in Order.sorted(in: lines) { for index in run.shuffled(using: &draw) { _ = shown(lines[index].words, isListed: isListed(lines[index])) } }
    }

    /// Whether `line` is one of a list of all countries or states, and whether it's where the person lives.
    func isListed(_ line: Line) -> Bool { line.kind == .choice && regions.contains(line.words) }
    func isHome(_ line: Line) -> Bool { [table, letters].contains { $0.pair(real: Table.key(line.words))?.name != nil } }
    /// What Claude calls what `line` of such a list says, where that's hidden anywhere else.
    mutating func called(_ line: Line) -> String? { labels == nil ? nil : [table, letters].lazy.compactMap { $0.pair(real: Table.key(line.words))?.made }.first.map { read($0) } }

    /// "H" or "HM" over "Hettie Marlowe": what a site draws in the place of a face.
    private mutating func firstLetter(_ piece: Substring, beside pieces: [Substring]) -> String? {
        if labels != nil, piece.count == 1, piece.first!.isLetter, pieces.contains(where: { table.places(in: String($0), .made).contains { $0.pair.kind == .name && $0.pair.real.folded.hasPrefix(String(piece).folded) } }) { return labels!.sign("initial", String(piece)) }
        if piece.count == 2, let pair = initials.pair(real: Table.key(String(piece))), piece == piece.uppercased() {
            // "MN" is Minnesota too, for whoever lives there.
            return letters.pair(real: [String(piece).folded]) == nil || whole.contains { one in one[0].prefix(1) + one[1].prefix(1) == String(piece).folded && pieces.contains { String($0).has(one[0]) && String($0).has(one[1]) } } ? pair.made : nil
        }
        guard piece.count == 1, piece.first!.isLetter else { return nil }
        let names = pieces.lazy.compactMap { [table] in table.places(in: String($0), .made).first { $0.pair.kind == .name }?.pair }
        return names.first { $0.real.folded.hasPrefix(String(piece).folded) }.map { String($0.made.prefix(1)) }
    }

    /// What stands for the beginning of one of the person's own texts, as a list shows it: "I'm at the hospital un…".
    private mutating func cutShort(_ piece: Substring) -> String? {
        let words = String(piece).words.map(\.folded)
        guard words.count > 2, let its = texts.pairs.first(where: { pair in
            let whole = Table.key(pair.real)
            return words.count < whole.count && words.dropLast().elementsEqual(whole.prefix(words.count - 1)) && whole[words.count - 1].hasPrefix(words.last!)
        }) else { return nil }
        return labels?.sign("text", String(piece), sameAs: its.real) ?? covered
    }

    /// "Friday 8 January" is a day to choose, though somebody was born on another 8 January, or is said to be.
    private func isOnACalendar(_ day: Day, in text: String) -> Bool {
        // One of a row of days is one too: there another in its place would tell which.
        (day.year ?? thisYear) >= thisYear && (text.words.contains { Lexicon.isWeekday($0.folded) } || day.year == nil && [-1, 1].contains { days.contains(Day(year: nil, month: day.month, day: day.day + $0)) }) && !Day.isBirthday(in: text)
    }

    private func isPrivate(_ found: Details.Found, in text: String) -> Bool {
        if let (day, _) = found.day {
            return !isOnACalendar(day, in: text) && (isAboutSomebody && day.year.map { $0 < thisYear - 1 } == true || details.isBirthday(day, today: thisYear, asked: asked) || Day.isBirthday(in: text) && (day.year ?? 0) < thisYear && (day.year != nil || !asked.contains(day.key)))
        }
        // "© 2026 Marsh Lane Pharmacy" is the site's own name.
        if found.could[0].kind == .street, details.made(for: found) == nil, String(text[found.range]).words.dropFirst().allSatisfy({ own.contains($0.folded) }) { return false }
        return found.could[0].key.first != "?" && !(found.could[0].kind == .handle && found.could[0].key.dropFirst().allSatisfy(\.isNumber))
    }

    private mutating func made(for found: Details.Found, in text: String) -> String {
        if labels != nil { return label(for: found, in: text) }
        if let name = details.name(of: found) { return "[\(name)]" }
        guard let (day, written) = found.day else {
            return details.made(for: found) ?? details.make(for: found, real: String(text[found.range]), names: (invent(.given), invent(.family)), by: &draw) { [seen] in seen.contains($0) }
        }
        // The person's own, read the other way round or without its year, is the same day.
        if let its = details.birthdays.first(where: { $0 == day || $0 == day.turned || day.year == nil && $0.month == day.month && $0.day == day.day }) {
            let stands = String(text[found.range])
            return stands == Self.spelled(its.key) ? "[birthday]" : its.sample(of: stands, written).map { "[birthday as \($0)]" } ?? "[birthday]"
        }
        var made = Day(key: details.made(for: found) ?? details.make(for: found, real: day.key, names: ("", ""), by: &draw))!
        if day.year == nil { made.year = nil }
        return made.written(written)
    }

    /// The sign for a detail with a form of its own: the same one however it's written.
    private mutating func label(for found: Details.Found, in text: String) -> String {
        let stands = String(text[found.range]), kind = switch found.could[0].kind { case .email: "other email"; case .handle: "other handle"; case .phone: "other phone"; case .number, .ending: "number"; case .postcode: "other postcode"; case .street: "other address"; case .day: "date" }
        var its = details.name(of: found) ?? found.could.lazy.compactMap { [called] in called[$0] }.first, form: String?
        if let (day, written) = found.day {
            // The person's own is known for what it is, so "07/04/1991" says which of the two is the month.
            let birthday = details.birthdays.first { $0 == day || $0 == day.turned || day.year == nil && $0.month == day.month && $0.day == day.day }
            if birthday != nil { its = "birthday" }
            form = (birthday ?? day).sample(of: stands, written)
        }
        if its == nil { for one in found.could { called[one] = stands } }
        return labels!.sign(kind, stands, sameAs: its, as: form)
    }

    /// `text` with a sign of its own in each range's place, which no word takes for a part of itself.
    private static func hidden(_ found: [Range<String.Index>], in text: String, from first: UInt32 = 0xE000) -> String {
        var hidden = "", end = text.startIndex
        for (index, one) in found.enumerated() {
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

    /// "h•••@mail.test", "07••• ••0123": half hidden by the site already, and the other half tells.
    private static func masked(_ text: String) -> String {
        let text = text.replacing(#/\b([Aa])n(?=\s▇)/#) { $0.1 }
        return halfHidden.matches(in: text).reversed().reduce(into: text) { $0.replaceSubrange($1.range, with: covered) }
    }
    private static let halfHidden = Pattern(#"[^\s•*]*[\p{L}\p{N}@.+][•*]{2,}\S*|[•*]{2,}(?=[\p{L}@.])\S*"#)

    /// Whether an ordinary word stands for the person called by it here.
    private func sureness(of pair: Pair, _ words: [Word], _ at: Range<Int>, in text: String) -> Table.Sureness {
        let first = words[at.lowerBound], last = words[at.upperBound - 1]
        let before = text[..<first.range.lowerBound].last, after = text[last.range.upperBound...].first
        let isWhole = at.count == words.count(where: \.isLetters)
        // "Miss Ford", "Mrs. Banks", and not "Don't miss it".
        if pair.kind == .kin { return isWhole || first.isCapitalized && words.indices.contains(at.upperBound) && words[at.upperBound].isCapitalized && table.pair(real: [words[at.upperBound].folded])?.kind == .name ? .yes : .no }
        func isName(_ pair: Pair?) -> Bool { pair.map { [.name, .place].contains($0.kind) } == true }
        let isAfter = at.lowerBound > 0 && isName(table.pair(real: [words[at.lowerBound - 1].folded])) && Table.isJoined(words[(at.lowerBound - 1)...at.lowerBound], in: text)
        let isBefore = at.upperBound < words.count && isName(table.longestMatch(words, from: at.upperBound, in: text, .made)?.0) && Table.isJoined(words[(at.upperBound - 1)...at.upperBound], in: text)
        let isBeside = isAfter || isBefore
        // Joined by a dot, an underscore or an at sign, it's a handle: "will.banks", "@will".
        let isHandle = [before, after].contains { $0.map { "._@/".contains($0) } == true } && text[last.range.upperBound...].first { !".".contains($0) }?.isWhitespace != true
        guard first.isCapitalized else { return isBeside || isHandle && before != "." ? .yes : .no }
        // "Will's account", "Thank you, Grace!": only somebody has a thing or is spoken to.
        let isSomebody = after.map { "'’".contains($0) } == true || before == " " && text[..<first.range.lowerBound].last { $0 != " " } == "," && text[last.range.upperBound...].allSatisfy(\.isPunctuation)
        // "Mobile" may be a town, and "Mobile: 555-0148" what a number is.
        if pair.kind == .place, !isBeside, isWhole || at.lowerBound == 0 && after == ":" { let its = Self.standing(pair.real, text); return !asks.contains(its) ? .unsure : isThere.contains(its) ? .yes : .no }
        if isBeside || isHandle || isWhole || isSomebody { return .yes }
        if Lexicon.names(in: text).people.contains(first.folded) { return .yes }
        let mark = text[..<first.range.lowerBound].last { !$0.isWhitespace }
        // "Will, are you coming?", "Will: see you there".
        if mark == nil || ".!?:".contains(mark!) { return after == "," || after == ":" ? .yes : .unsure }
        // In a line where every word has a capital, one more says nothing.
        let others = words.indices.filter { !at.contains($0) && words[$0].isLetters && words[$0].text.count > 3 }
        return !others.isEmpty && others.allSatisfy { words[$0].isCapitalized } ? .unsure : .yes
    }

    // MARK: - Towards the site

    mutating func real(_ words: String, for line: Line?) -> String {
        if labels != nil { return real(labelled: words, for: line) }
        let whole = texts.places(in: words, .real), written = words
        let own = names(in: words).filter { one in !whole.contains { $0.range.overlaps(one.range) } }.compactMap { one in home(one.name, as: one.sample, for: line).map { (one.range, $0) } }
        let places = (whole.map { ($0.range, $0.pair.real) } + own).sorted { $0.0.lowerBound < $1.0.lowerBound }
        let words = Self.hidden(places.map(\.0), in: words, from: 0xE800)
        let found = Details.found(in: words).filter { one in one.day.map { !isOnACalendar($0.0, in: words) } ?? true }.compactMap { one in details.real(for: one).map { (one.range, $0) } }
        let lettered = [letters, initials].reduce(Self.hidden(found.map(\.0), in: words)) { $1.swap($0, to: .real) { _, words, at in words[at.lowerBound].isUpper ? .yes : .no } }
        let swapped = table.swap(lettered, to: .real) { pair, words, at in pair.kind == .people && !words[at.lowerBound].isCapitalized ? .no : .yes }
        let real = Self.back(Self.back(swapped, found.map(\.1)), places.map(\.1), from: 0xE800)
        if let line, line.kind == .box, !own.isEmpty, shown(real) != written { filled.append((line.words, real, written)) }
        return real
    }

    private mutating func real(labelled words: String, for line: Line?) -> String {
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
            return labels?.names.contains(name) ?? (kept + parts).contains { $0.name == name } ? (match.range, name, said.count > 1 ? said[1...].joined(separator: " as ") : nil) : nil
        }
    }

    /// The detail called `name`, as `line` wants it. Nil where the sample says no form of it.
    private func home(_ name: String, as sample: String?, for line: Line?) -> String? {
        let part = line?.asks.compactMap { ["bday-day": "31", "bday-month": "12", "bday-year": "1999"][$0] }.first
        if let labels { return sample != nil ? labels.real(name, as: sample) : part.flatMap { labels.real(name, as: $0) } ?? labels.real(name, as: nil) }
        guard let real = (kept + parts).first(where: { $0.name == name })?.real else { return nil }
        guard name == "birthday", let day = Day.found(in: real).first?.day else { return real }
        return (sample ?? part).map { day.written(as: $0) } ?? Self.spelled(real)
    }

    /// What's looked for in what goes to the site: every made-up detail, but one that somebody or something
    /// has here for real, which says nothing where it's found. Ordinary words and short numbers are looked
    /// for as words, any other in whatever they stand.
    var marks: (anywhere: [String], words: [String]) {
        if labels != nil { return ([], []) }
        // A phone number's groups may each stand somewhere without the number doing so.
        let isReal = { (made: String) in
            let words = Table.key(made)
            return seen.isSuperset(of: words) && (words.count == 1 || words.contains { $0.first!.isLetter })
        }
        let names = (table.pairs + texts.pairs).filter { ![.fact, .kin].contains($0.kind) }.flatMap { $0.marks ?? [$0.made] } + details.entries.flatMap(\.marks)
        let ordinary = table.pairs.filter { $0.kind == .fact }.map(\.made)
        let isLong = { (made: String) in bareCount(made) > (made.first!.isLetter ? 4 : 5) && !within.contains(made.folded) }
        return (names.filter { isLong($0) && !isReal($0) }, (names.filter { !isLong($0) } + ordinary).filter { !isReal($0) })
    }

    private func bareCount(_ text: String) -> Int { text.count { $0.isLetter || $0.isNumber } }

    /// "1991-04-07" as "7 April 1991", so that nobody has to guess which is the month.
    static func spelled(_ day: String) -> String {
        guard let found = Day.found(in: day).first else { return day }
        return found.day.written(Day.Form(parts: ["d", "m", "y"], between: [" ", " "], month: 99))
    }
}
