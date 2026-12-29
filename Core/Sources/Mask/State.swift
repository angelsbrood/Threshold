import Foundation

/// What a key holds and learns, and the two ways a text goes through it.
struct State: Sendable {
    var table = Table()
    /// What's two capital letters, a state's code or somebody's initials: "AL" isn't Al, and "WI" isn't in "Wi-fi".
    private var letters = Table()
    private(set) var details: Details
    private let home: Home
    /// The names of the person's country, where Claude may know it.
    private let theirs: [String]?
    /// The person's texts that go as they are, each with the one that stands for it.
    private var texts = Table()
    /// The facts, exchanged each with another; and words that give one away and can't be exchanged.
    private var allFacts: [(real: String, made: String, isOffered: Bool)] = []
    var facts: [(real: String, made: String)] { allFacts.filter { !isDecoy || !$0.isOffered }.map { ($0.real, $0.made) } }
    /// Of each note about somebody's safety, once it's been asked, whether Claude can't read what the danger is.
    var isUnread: [String: Bool] = [:]
    /// The notes that weren't told, nil before they've been read, and by what a page asks what was told for it.
    /// `read`: those of which the private words are known all the same.
    var read: Set<String> = [], untold: [String]?, answers: [String: [String]] = [:]
    /// More of the person's own words, as Claude is told them.
    mutating func say(_ words: String) -> String {
        said.append(shown(words, isOwn: true))
        return said.last!
    }
    /// What Claude has been told of the person's words.
    var said: [String] = []
    /// While a decoy is shown: what's exchanged with one of the site's own answers stays as the site has it.
    var isDecoy = false
    private var hiddenWords: Set<String> = []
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
    /// The page that's being learned.
    private var latest: [String] = []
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

    /// The details Claude is told of, each by what it's told it is.
    static let told = [
        ("honorific-prefix", "title"), ("name", "name"), ("given-name", "given name"), ("family-name", "family name"), ("email", "email"), ("tel", "phone"), ("bday", "born"), ("street-address", "street address"),
        ("address-line1", "address line 1"), ("address-line2", "address line 2"), ("address-level2", "town"), ("address-level1", "state or region"), ("postal-code", "postcode"), ("country-name", "country"), ("country", "country"),
    ]

    init(_ errand: Errand, draw: Draw) {
        self.draw = draw
        thisYear = Calendar(identifier: .gregorian).component(.year, from: errand.today)
        var spoken: Set<String> = []
        for text in [errand.ask, errand.site, errand.purpose] + errand.notes + errand.details.values { spoken.formUnion(text.words.map(\.folded)) }
        theirs = Regions.own(errand.details)
        home = Home.drawn(insteadOf: errand.details, by: &self.draw) { spoken.contains($0) }
        details = Details(month: Calendar(identifier: .gregorian).component(.month, from: errand.today), home: home)
        asked = Set(Day.found(in: errand.ask).map { Day(year: nil, month: $0.day.month, day: $0.day.day).key })
        own = Set(errand.site.words.map(\.folded).filter { $0.count > 2 })
        site = errand.site.words.map(\.folded)
        note([errand.ask] + errand.notes + errand.details.values)
        for (field, isFamily) in [("given-name", false), ("family-name", true), ("name", false)] {
            for (index, word) in (errand.details[field]?.words ?? []).enumerated() { add(People.Name(words: word.text, isFamily: isFamily || index > 0)) }
        }
        if let day = errand.details["bday"] { details.addBirthday(day) }
        // Where the person lives is one of the places on a page about it, so the others tell too.
        hidesPlaces = errand.details.keys.contains { $0.hasPrefix("address-") || $0.hasPrefix("street-") || $0.hasPrefix("postal-") }
        for field in ["street-address", "address-line1", "address-line2", "address-level2", "address-level1", "postal-code", "email", "tel", "country", "country-name"] {
            for line in errand.details[field]?.split(separator: "\n") ?? [] { add(String(line), as: field) }
        }
        learnTexts(in: errand.ask)
        for text in [errand.ask] + errand.notes { hear(text) }
        if let title = errand.details["honorific-prefix"] { learnKin(in: title) }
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
        regions = Regions.listed(in: texts.flatMap { $0.split(whereSeparator: \.isNewline).map(String.init) })
        for text in texts {
            learnNames(in: text)
            // "Mum" by itself is somebody in a list; within other words it may be the site's.
            for piece in text.split(separator: "\n").map(String.init) {
                if piece.first?.isUppercase == true, piece.words.count == 1 { learnKin(in: piece) }
                for (one, next) in zip(piece.words, piece.words.dropFirst()) where one.folded == "my" { learnKin(in: next.text) }
            }
        }
        // A made-up name that stands here for real: that one gets another.
        for word in Set(texts.flatMap(\.words).filter(\.isLetters).map(\.folded)) where table.pair(made: [word]).map({ $0.kind != .fact }) == true && table.pair(real: [word]) == nil {
            add(People.Name(words: word.capitalized), like: Invented.kind(of: word))
        }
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
        let cut = short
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
        for (index, piece) in pieces.enumerated() where piece.count == 2 && piece.words.count == 1 && piece.words[0].isUpper && letters.pair(real: [piece.folded]) == nil {
            let near = pieces[max(0, index - 2)...min(pieces.count - 1, index + 2)].joined(separator: "\n")
            guard let one = whole.first(where: { $0[0].prefix(1) + $0[1].prefix(1) == piece.folded && near.has($0[0]) && near.has($0[1]) }) else { continue }
            var made = letter(one[0]) + letter(one[1])
            // Where another's made-up letters are the same, or somebody's real ones, this one's are drawn.
            let real = whole.map { String($0[0].prefix(1) + $0[1].prefix(1)) }
            while letters.pair(made: [made.folded]) != nil || real.contains(made.folded) { made = letter(nil) + letter(nil) }
            letters.add(Pair(kind: .name, real: piece, made: made, marks: []))
        }
    }

    private mutating func note(_ texts: [String]) {
        for word in texts.flatMap(\.words) {
            seen.insert(word.folded)
            if word.isLetters, !word.isCapitalized { small.insert(word.folded) }
        }
    }

    private mutating func learnNames(in text: String, isAsk: Bool = false) {
        let text = Self.hidden(Details.found(in: text).map(\.range), in: text)
        for line in text.split(whereSeparator: \.isNewline).map(String.init) where !regions.contains(line) {
            let names = People.names(in: line, isAsk: isAsk, hidesPlaces: hidesPlaces, isKnown: { table.pair(real: [$0]) != nil }, isOwn: own.contains, isSmall: small.contains, isPlain: { plain.contains($0) || Regions.isWide($0) })
            for name in names.sorted(by: { ($0.isInitials ? 1 : 0, $0.words) < ($1.isInitials ? 1 : 0, $1.words) }) {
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
    private static func settling(_ name: People.Name, _ line: String) -> String { name.words.folded + (Lexicon.given.contains(name.words.folded) ? "\n" + line : "") }

    /// Settles what may be a name: those at `picks` are, the others are the site's own words.
    /// A word in a line, however the line's numbers read.
    private static func standing(_ word: String, _ line: String) -> String { ([word] + line.words.filter(\.isLetters).map(\.text)).joined(separator: " ").filter { !$0.unicodeScalars.allSatisfy(\.properties.isDefaultIgnorableCodePoint) }.folded }

    /// `asked`: what a model was asked, `unsure` as it was then. `picks`: nil where none says, and then all are names.
    mutating func settle(_ asked: [(name: People.Name, line: String)], _ picks: Set<Int>?) {
        settled.formUnion(asked.map(Self.settling))
        asks.formUnion(asked.map { Self.standing($0.name.words, $0.line) })
        for (index, (name, line)) in asked.enumerated() {
            if picks?.contains(index) == true { isThere.insert(Self.standing(name.words, line)) }
            if picks?.contains(index) != false { add(name) } else if table.pair(real: Table.key(name.words)) == nil { plain.insert(name.words.folded) }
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

    /// A quoted text of some length is the person's own, and goes as it is.
    private mutating func learnTexts(in ask: String) {
        for match in Pattern(#"[“"]([^”"]+)[”"]|(?<!\w)‘([^’]+)’(?!\w)"#).matches(in: ask) {
            guard let text = match[1] ?? match[2], text.words.count > 3 else { continue }
            let sentences = Invented.sentences(by: &draw) { sentence in texts.pairs.contains { $0.made.contains(sentence) } }
            texts.add(Pair(kind: .text, real: text, made: sentences.joined(separator: " "), marks: sentences))
        }
    }

    private mutating func learnKin(in text: String) {
        let words = Set(text.words.map(\.folded))
        for set in Kin.sets where table.pair(real: Table.key(set[0])) == nil && set.contains(where: { words.contains($0.folded) || words.contains(Facts.plural($0.folded)) || Table.key($0).count > 1 && text.has($0) }) {
            let step = Int.random(in: 1..<set.count, using: &draw)
            for (index, word) in set.enumerated() {
                let other = set[(index + step) % set.count]
                table.add(Pair(kind: .kin, real: word, made: other, isOrdinary: set == Kin.titles))
                if set != Kin.titles { table.add(Pair(kind: .kin, real: Facts.plural(word), made: Facts.plural(other))) }
            }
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
        let free = others.map { Facts.singular($0.lowercased()) }.filter { other in Table.key(other) != Table.key(real) && table.pair(real: Table.key(other)) == nil }
        let other = free.randomElement(using: &draw), made = other ?? invent(.word).lowercased()
        if !isPart { allFacts.append((real, made, isOffered && other != nil)) }
        hasInvented = hasInvented || other == nil
        for (one, two) in [(real, made), (Facts.plural(real), Facts.plural(made))] {
            table.add(Pair(kind: .fact, real: one, made: two, isOffered: isOffered))
            if other != nil { table.add(Pair(kind: .fact, real: two, made: one, isOffered: isOffered)) }
        }
    }

    /// `word` says where somebody is from: it's another people's name that stands for it, and the other way round.
    mutating func addPeople(_ word: String) {
        guard table.pair(real: [word.folded]) == nil else { return }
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
        if name.isPlace == true, Regions.names.contains(name.words.folded), let other = Regions.exchanged(name.words, among: free(Regions.countries, for: name.words), by: &draw) ?? Regions.exchanged(name.words, among: free(Regions.states, for: name.words), by: &draw) { return exchange(other) }
        let like = like ?? (kind == .place || name.isPlace == true ? .town : name.isPlace == nil ? .either : name.isFamily ? .family : .given)
        let words = name.words.folded, isShouted = name.words.count > 1 && name.words == name.words.uppercased()
        table.add(Pair(kind: kind, real: isShouted ? name.words.capitalized : name.words, made: made ?? invent(like), isOrdinary: words.count < 3 || words.words.allSatisfy { Lexicon.isOrdinary($0.folded) }))
    }

    /// A detail of the vault that isn't somebody's name.
    private mutating func add(_ value: String, as field: String) {
        let kind: Detail.Kind? = ["tel": .phone, "postal-code": .postcode][field], whole = value.startIndex..<value.endIndex
        // One with a form of its own is found by it, on a page as here.
        if var found = Details.found(in: value).first, found.could[0].key.first != "?", found.range == whole {
            if let kind { found.could = (found.could.contains { $0.kind == kind } ? [] : [Detail(kind: kind, key: value.folded)]) + found.could.filter { $0.kind == kind } + found.could.filter { $0.kind != kind } }
            _ = made(for: found, in: value)
            return
        }
        guard table.pair(real: Table.key(value)) == nil else { return }
        if let kind {
            let made = home.isInvented ? Home.unlike(value, by: &draw) : details.make(for: Details.Found(range: whole, could: [Detail(kind: kind, key: value.folded)]), real: value, names: ("", ""), by: &draw)
            return table.add(Pair(kind: .exact, real: value, made: made, marks: kind == .phone ? [made] : []))
        }
        switch field {
        case "country", "country-name":
            // Each stands for itself, so that nothing else does, and nobody takes it for a name.
            if let theirs { return theirs.forEach { name in
                let pair = Pair(kind: .place, real: name, made: name, marks: [])
                if name == theirs[1] { letters.add(pair) } else { table.add(pair) }
            } }
            guard let real = Regions.country(value) else { return table.add(Pair(kind: .place, real: value, made: home.country[0], marks: [])) }
            // "England" is how the vault says it, so that's what comes back.
            let name = real.contains { $0.folded == value.folded } ? real[0] : value
            exchange([(name, home.country[0]), (real[1], home.country[1])])
            table.add(real[0], for: name)
        case "address-level1":
            let real = (Regions.states + Regions.provinces).first { $0.contains { $0.folded == value.folded } } ?? [value]
            // Two of a list change places on it.
            if real.count == 2, home.country[1] == "US" { return exchange(Array(zip(real, home.region))) }
            for (real, made) in zip(real, home.region) { real.count == 2 ? letters.add(Pair(kind: .place, real: real, made: made, marks: [])) : table.add(Pair(kind: .place, real: real, made: made)) }
        case "address-level2": add(People.Name(words: value), as: .place, made: home.town)
        default:
            // "The Old Forge, Mill Lane" stands on a page in parts, too.
            let parts = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count > 1 { for part in parts where part.words.count > 1 { add(part, as: field) } }
            let word = home.isInvented ? Home.place(by: &draw) { [seen, table] in seen.contains($0) || table.pair(made: [$0]) != nil } : invent(.family)
            table.add(Pair(kind: .exact, real: value, made: "\(Int.random(in: 2...189, using: &draw)) \(word) Lane", marks: [word]))
        }
    }

    /// The regions nothing stands for yet, and `real` itself.
    private func free(_ regions: [[String]], for real: String) -> [[String]] {
        regions.filter { ($0 + (Regions.alsoCalled[$0[1]] ?? [])).contains { $0.folded == real.folded } || table.pair(made: Table.key($0[0])) == nil && letters.pair(made: Table.key($0[1])) == nil && $0[0] != home.country[0] }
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
        Invented.name(kind, by: &draw) { [seen, table, home] name in
            name == home.town.folded || seen.contains { $0.contains(name) } || table.pair(made: [name]) != nil || table.pairs.contains { [.name, .place].contains($0.kind) && $0.real.count > 2 && name.contains($0.real.folded) }
        }
    }

    // MARK: - Towards Claude

    /// `text` as Claude may see it. `isExchanged`: it's one of two answers that changed places, so its facts
    /// are the other's already.
    /// The person's own words (`isOwn`) have a name they gave in full: "Will has asthma" is somebody, wherever it stands.
    mutating func shown(_ text: String, isExchanged: Bool = false, isOwn: Bool = false) -> String {
        let whole = texts.places(in: text, .made)
        let pieces = Self.hidden(whole.map(\.range), in: text, from: 0xE800).split(separator: "\n", omittingEmptySubsequences: false)
        let shown = pieces.map { isCutShort($0) ? covered : firstLetter($0, beside: pieces) ?? self.shown(piece: String($0), isExchanged: isExchanged, isOwn: isOwn) }.joined(separator: "\n")
        return Self.back(shown, whole.map(\.pair.made), from: 0xE800)
    }

    /// Where the site's whole name stands. Claude knows which site it's on, so exchanged there, "Marsh Lane
    /// Pharmacy" would say what somebody called Marsh is really called.
    private func sitesName(in text: String) -> [Range<String.Index>] {
        guard site.count > 1 else { return [] }
        let words = text.words
        return words.indices.filter { words[$0...].prefix(site.count).map(\.folded) == site }.map { words[$0].range.lowerBound..<words[$0 + site.count - 1].range.upperBound }
    }

    private mutating func shown(piece: String, isExchanged: Bool, isOwn: Bool) -> String {
        var places = Details.found(in: piece).filter { isPrivate($0, in: piece) }.map { ($0.range, made(for: $0, in: piece)) }
        for range in sitesName(in: piece) where !places.contains(where: { $0.0.overlaps(range) }) { places.append((range, String(piece[range]))) }
        if !isExchanged, !facts.isEmpty || !hiddenWords.isEmpty {
            for word in piece.words where tells(word) && !places.contains(where: { $0.0.overlaps(word.range) }) { places.append((word.range, covered)) }
        }
        places.sort { $0.0.lowerBound < $1.0.lowerBound }
        let hidden = Self.hidden(places.map(\.0), in: piece)
        let swapped = table.swap(hidden, to: .made) { pair, words, at in
            if pair.kind == .fact { return isExchanged || isDecoy && pair.isOffered ? .no : .yes }
            // "Polish", and not "nail polish".
            if pair.kind == .people { return words[at.lowerBound].isCapitalized ? .yes : .no }
            guard pair.isOrdinary else { return .yes }
            let sureness = self.sureness(of: pair, words, at, in: hidden)
            return sureness == .unsure && (isOwn || isThere.contains(Self.standing(pair.real, hidden))) ? .yes : sureness
        }
        let lettered = letters.swap(swapped, to: .made) { pair, words, at in
            // "CA": a state only by itself, after a town or before a postcode.
            words[at.lowerBound].isUpper && (words.count(where: \.isLetters) == 1 || pair.kind == .place && at.lowerBound > 0 && words[at.lowerBound - 1].isCapitalized && swapped[words[at.lowerBound - 1].range.upperBound..<words[at.lowerBound].range.lowerBound] == ", " || pair.kind == .place && swapped[words[at.lowerBound].range.upperBound...].wholeMatch(of: #/\s+[\d\u{E000}-\u{E0FF}].*/#) != nil) ? .yes : .no
        }
        return Self.masked(Self.back(lettered, places.map(\.1)))
    }

    /// "H" over "Hettie Marlowe": what a site draws in the place of a face.
    private func firstLetter(_ piece: Substring, beside pieces: [Substring]) -> String? {
        guard piece.count == 1, piece.first!.isLetter else { return nil }
        let names = pieces.lazy.compactMap { table.places(in: String($0), .made).first { $0.pair.kind == .name }?.pair }
        return names.first { $0.real.folded.hasPrefix(String(piece).folded) }.map { String($0.made.prefix(1)) }
    }

    /// The beginning of one of the person's own texts, as a list shows it: "I'm at the hospital un…".
    private func isCutShort(_ piece: Substring) -> Bool {
        let words = String(piece).words.map(\.folded)
        return words.count > 2 && texts.pairs.contains { pair in
            let whole = Table.key(pair.real)
            return words.count < whole.count && words.dropLast().elementsEqual(whole.prefix(words.count - 1)) && whole[words.count - 1].hasPrefix(words.last!)
        }
    }

    /// "Friday 8 January" is a day to choose, though somebody was born on another 8 January, or is said to be.
    private func isOnACalendar(_ day: Day, in text: String) -> Bool {
        (day.year ?? thisYear) >= thisYear && text.words.contains { Lexicon.isWeekday($0.folded) } && !Day.isBirthday(in: text)
    }

    private func isPrivate(_ found: Details.Found, in text: String) -> Bool {
        if let (day, _) = found.day {
            return !isOnACalendar(day, in: text) && (details.isBirthday(day, today: thisYear, asked: asked) || Day.isBirthday(in: text) && (day.year ?? 0) < thisYear && (day.year != nil || !asked.contains(day.key)))
        }
        // "© 2026 Marsh Lane Pharmacy" is the site's own name.
        if found.could[0].kind == .street, details.made(for: found) == nil, String(text[found.range]).words.dropFirst().allSatisfy({ own.contains($0.folded) }) { return false }
        return found.could[0].key.first != "?" && !(found.could[0].kind == .handle && found.could[0].key.dropFirst().allSatisfy(\.isNumber))
    }

    private mutating func made(for found: Details.Found, in text: String) -> String {
        guard let (day, written) = found.day else {
            return details.made(for: found) ?? details.make(for: found, real: String(text[found.range]), names: (invent(.given), invent(.family)), by: &draw) { [seen] in seen.contains($0) }
        }
        // The person's own, read the other way round or without its year, is the same day.
        let whole = details.birthdays.first { $0 == day || $0 == day.turned || day.year == nil && $0.month == day.month && $0.day == day.day } ?? day
        let whom = Details.Found(range: found.range, could: [Detail(kind: .day, key: whole.key)])
        let key = details.made(for: whom) ?? details.make(for: whom, real: whole.key, names: ("", ""), by: &draw)
        var made = Day(key: key)!, form = written
        if whole == day.turned, whole != day { form.parts = form.parts.map { $0 == "d" ? "m" : $0 == "m" ? "d" : $0 } }
        if day.year == nil { made.year = nil }
        return made.written(form)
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
        text.replacing(#/\b([Aa])n(?=\s▇)/#) { $0.1 }.replacing(#/[^\s•*]*[\p{L}\p{N}@.+][•*]{2,}\S*|[•*]{2,}(?=[\p{L}@.])\S*/#, with: covered)
    }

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

    func real(_ words: String, for line: Line?) -> String {
        if let part = birthdayPart(words, for: line) { return part }
        let whole = texts.places(in: words, .real)
        let words = Self.hidden(whole.map(\.range), in: words, from: 0xE800)
        let found = Details.found(in: words).filter { one in one.day.map { !isOnACalendar($0.0, in: words) } ?? true }.compactMap { one in details.real(for: one).map { (one.range, $0) } }
        let swapped = table.swap(letters.swap(Self.hidden(found.map(\.0), in: words), to: .real) { _, words, at in words[at.lowerBound].isUpper ? .yes : .no }, to: .real) { pair, words, at in pair.kind == .people && !words[at.lowerBound].isCapitalized ? .no : .yes }
        let real = Self.back(swapped, found.map(\.1))
        return Self.back(real, whole.map(\.pair.real), from: 0xE800)
    }

    /// A birthday's day, month or year, in a box that asks for one of them alone.
    private func birthdayPart(_ words: String, for line: Line?) -> String? {
        guard let part = line?.asks.first(where: { ["bday-day", "bday-month", "bday-year"].contains($0) }) else { return nil }
        let written = words.trimmingCharacters(in: .whitespaces)
        for real in details.birthdays {
            let found = Details.Found(range: "".startIndex..<"".endIndex, could: [Detail(kind: .day, key: real.key)])
            guard let made = details.made(for: found).flatMap({ Day(key: $0) }) else { continue }
            let isPadded = written.count == 2
            func two(_ number: Int) -> String { isPadded && number < 10 ? "0\(number)" : "\(number)" }
            switch part {
            case "bday-day" where Int(written) == made.day: return two(real.day)
            case "bday-year" where Int(written) == made.year: return real.year.map(String.init)
            case "bday-month" where Int(written) == made.month: return two(real.month)
            case "bday-month" where written.count > 2 && Day.long[made.month - 1].lowercased().hasPrefix(written.lowercased()):
                return written.count == 3 && made.month != 5 ? String(Day.long[real.month - 1].prefix(3)) : Day.long[real.month - 1]
            default: continue
            }
        }
        return nil
    }

    /// What's looked for in what goes to the site: every made-up detail, but one that somebody or something
    /// has here for real, which says nothing where it's found. Ordinary words and short numbers are looked
    /// for as words, any other in whatever they stand.
    var marks: (anywhere: [String], words: [String]) {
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
