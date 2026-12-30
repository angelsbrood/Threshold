import Foundation

/// The things home picked one of, and what the pages said of each. Claude knows them all, so from then on no page may tell it which it
/// was: each has a label, and so has whatever only some of them have, a word, a price or a day.
struct Offer: Sendable {
    /// What the picked one is called.
    let name: String
    /// Which of home's picks it was.
    let pick: Int
    /// All of the things' names, and what else says which is which, each with its sign.
    private(set) var table = Table()
    private(set) var days: Set<Day> = []
    /// The pages Claude saw before, but for those about one of the things alone.
    private let seen: [Page]
    /// Where on such a page they stand, by the words of their lines.
    private let own: Set<String>, titles: [String]
    /// Every line of those pages.
    private let common: Set<String>
    /// The words that say something of each thing, but for its name and what's said of all of them.
    private let said: [Set<String>]

    /// `blocks`: each thing with what the page said of it, the picked one first. `known`: what Claude knows without any page.
    init?(_ blocks: [[Line]], seen pages: [Page], known: String, after earlier: [Offer], labels: inout Labels) {
        let pick = earlier.count + 1
        func sign(_ kind: String, _ text: String, sameAs other: String? = nil) -> String { labels.sign(kind, text, sameAs: other, after: pick) }
        self.pick = pick
        let texts = blocks.map { $0.flatMap { $0.words.split(whereSeparator: \.isNewline).map(String.init) } }
        // What it's called is the first that not each of them says: "Add to basket" stands with all.
        let names = texts.map { its in its.first { text in !texts.allSatisfy { $0.contains(text) } } }
        guard let first = names[0] else { return nil }
        // Of "Thursday 21 January, 10:00" and "Thursday 21 January, 14:30" it's all of it.
        let short = names.map { $0.map(Self.title) }
        func title(_ name: String) -> String { let title = Self.title(name); return short.count { $0?.folded == title.folded } > 1 ? name : title }
        name = Self.unpriced(first)
        let order = blocks.indices.filter { names[$0] != nil }, titles = order.map { title(names[$0]!) }
        let lines = Set(blocks.joined().map(\.words))
        func isAboutOne(_ page: Page) -> Bool { let heads = ([page.title] + page.lines.filter { $0.kind == .heading }.map(\.words)); return titles.contains { title in heads.contains { $0.has(title) } } && !titles.allSatisfy { title in page.texts.contains { $0.has(title) } } }
        (seen, own, self.titles) = (pages.filter { !isAboutOne($0) }, lines, titles)
        common = Set(seen.flatMap { $0.texts.flatMap { $0.split(whereSeparator: \.isNewline).map(String.init) } })

        // "Tap", "Tap 3" and "Tap 3, $20.00".
        for (index, title) in zip(order, titles) { for text in [title, Self.unpriced(names[index]!), names[index]!] { table.add(Pair(kind: .text, real: text, sign: sign("thing", text, sameAs: title))) } }
        // Whatever stands elsewhere on the site too says nothing of them: "delivery".
        var elsewhere = Set(Self.tokens(in: known).map(\.folded))
        for page in seen {
            let at = page.lines.indices.filter { lines.contains(page.lines[$0].words) }
            // But the others in their list are of their kind, and what one of those has too still tells one of these from another.
            let list = Set(at.min().map { Array($0...at.max()!) } ?? []).union(Order.lists(in: page.lines).filter { $0.contains { lines.contains(page.lines[$0.lowerBound].words) } }.joined().joined())
            for index in page.lines.indices where !list.contains(index) && !titles.contains(where: page.lines[index].words.has) { elsewhere.formUnion(Self.tokens(in: page.lines[index].words).map(\.folded)) }
        }
        // But what an earlier pick has hidden says something of these here, by its label.
        elsewhere = elsewhere.filter { word in !earlier.contains { !$0.places(in: word).isEmpty } }
        let tokens = texts.map { Set(Self.tokens(in: $0.joined(separator: "\n")).map(\.folded)) }
        said = order.map { index in tokens[index].filter { word in !names[index]!.has(word) && !word.first!.isNumber && !tokens.allSatisfy { $0.contains(word) } } }
        for index in order {
            for text in texts[index] {
                // A line as a whole and each of its sentences, or how many words it has would say whose it is.
                for part in [text] + Self.sentence.matches(in: text).map({ String(text[$0.range]) }) where part.words.count > 1 && part.contains(where: \.isLetter) && !texts.allSatisfy({ $0.contains { $0.contains(part) } }) {
                    table.add(Pair(kind: .text, real: part, sign: sign("text", part)))
                }
                days.formUnion(Day.found(in: text).map(\.day).filter { day in !texts.allSatisfy { $0.contains { Day.found(in: $0).contains { $0.day.isSame(as: day) } } } })
                // A price is one of theirs wherever it stands, though something else costs as much.
                for token in Self.tokens(in: text) where (token.first!.isNumber || !elsewhere.contains(token.folded)) && !tokens.allSatisfy({ $0.contains(token.folded) }) {
                    guard !token.first!.isNumber else { table.add(Pair(kind: .exact, real: token, sign: sign("number", token))); continue }
                    // A word of its name isn't called a part of it: in "Choose this workshop" that would say whether it's the one with a workshop.
                    table.add(Pair(kind: .fact, real: token, sign: sign("text", token)))
                    // "Contains cashews" on the page of the one with cashew cream.
                    for form in [Facts.singular(token.folded), Facts.plural(token.folded)] where form != token.folded && !elsewhere.contains(form) && !tokens.contains(where: { $0.contains(form) }) {
                        table.add(Pair(kind: .fact, real: form, sign: sign("text", form, sameAs: token)))
                    }
                }
            }
        }
        // What stood on a page about one of them and nowhere else.
        let read = Set(seen.flatMap { $0.lines.map(\.words) })
        for page in pages where isAboutOne(page) {
            for line in page.lines where [.text, .heading, .picture].contains(line.kind) && !read.contains(line.words) && line.words.words.count > 2 { table.add(Pair(kind: .text, real: line.words, sign: sign("text", line.words))) }
        }
    }

    /// "Vegetable korma" of "Vegetable korma (large), $9.50"; all of it where it begins with a number.
    private static func title(_ text: String) -> String {
        let title = text.prefix { !",(|;:$£€–—".contains($0) && !$0.isNumber }.trimmingCharacters(in: .whitespaces)
        return title.words.isEmpty ? text : title
    }

    /// "Tap 3" of "Tap 3, $20.00".
    private static func unpriced(_ text: String) -> String {
        guard let price = money.matches(in: text).first else { return text }
        let name = String(text[..<price.range.lowerBound].reversed().drop { !$0.isLetter && !$0.isNumber }.reversed())
        return name.isEmpty ? text : name
    }

    /// Words that say something, and numbers as they're written, "9.50", "10:00" and "5 pm".
    private static func tokens(in text: String) -> [String] {
        text.words.filter { $0.isLetters && $0.folded.count > 2 && !Lexicon.isBetween($0, in: text) }.map(\.text) + number.matches(in: text).map { $0[0]! }.filter { $0.count > 1 }
    }
    private static let number = Pattern(#"(?<![\p{L}\p{N}.,:])\d+(?:[.,:]\d+)*(?i: ?[ap]\.?m\b)?(?![\p{L}\p{N}]|[.,:]\d)"#)

    /// Where in `text` something of them stands.
    func places(in text: String) -> [(range: Range<String.Index>, pair: Pair)] {
        table.places(in: text).filter { place in place.pair.kind != .exact || text[place.range] == place.pair.real && Self.number.matches(in: text).contains(where: { $0.range == place.range }) }
    }

    /// The sentences of `text` with two things a page said of one of them: "In a tomato and ginger sauce." A label for the ginger alone
    /// would leave the tomato to guess by.
    func retold(in text: String) -> [Range<String.Index>] {
        Self.sentence.matches(in: text).map(\.range).filter { range in
            let words = Set(Self.tokens(in: String(text[range])).map(\.folded))
            return said.contains { its in
                let shared = words.intersection(its)
                return shared.count > 1 && shared.contains { table.pair([$0]) != nil }
            }
        }
    }
    private static let sentence = Pattern(#"[^\s.!?;·|](?:(?:[^.!?;·|\n]|[.!?;](?!\s|$))*[^\s.!?;·|])?"#)

    /// Where in `text` numbers say how much something costs, and where they may say it in other ways: "37 points", but not "1 x", or "5 pm".
    static func amounts(in text: String) -> [Range<String.Index>] { money.matches(in: text).map { $0.ranges[1]! } }
    static func counts(in text: String) -> [Range<String.Index>] {
        let amounts = amounts(in: text)
        return number.matches(in: text).filter { one in one[0] != "1" && !one[0]!.contains(":") && !amounts.contains { $0.overlaps(one.range) } && one[0]!.last!.isNumber }.map(\.range)
    }

    /// The yes or no that `text` is, or that stands at its end after what it answers.
    static func answer(in text: String) -> Range<String.Index>? { yesOrNo.matches(in: text).first?.ranges[1] }
    private static let yesOrNo = Pattern(#"(?i)(?:^\s*|:\s+)((?:yes|no|none)[.!]?|[✓✔✗✘])\s*$"#)

    /// An amount of money, and the number in it.
    private static let money = Pattern(#"\p{Sc}\s?(\d+(?:[.,]\d+)*)"#)

    /// The name or line of theirs that begins with `words`, the last of which may be cut short.
    func whole(of words: [String]) -> String? {
        table.pairs.first { pair in
            let whole = Table.key(pair.real)
            return pair.kind == .text && words.count <= whole.count && words.dropLast().elementsEqual(whole.prefix(words.count - 1)) && whole[words.count - 1].hasPrefix(words.last!)
        }?.real
    }

    /// `page` as Claude may see it, and which of its lines stand as they are: those it saw before, and a list that has all of the things. What's
    /// new has labels, but one of the things that has changed stands as it was: "Added" in its place would say which it is.
    func again(_ page: Page) -> (page: Page, open: Set<Int>) {
        var best = (page: page, open: Set<Int>())
        func key(_ line: Line) -> [String?] { [line.kind.rawValue, line.words, line.question] }
        for before in seen where before.title == page.title {
            let old = before.lines.map(key), new = page.lines.map(key), changes = new.difference(from: old)
            func places(_ changes: [CollectionDifference<[String?]>.Change]) -> Set<Int> { Set(changes.map { switch $0 { case .insert(let at, _, _), .remove(let at, _, _): at } }) }
            let gone = places(changes.removals), come = places(changes.insertions)
            guard (old.count - gone.count) * 2 > old.count, new.count - come.count > best.open.count else { continue }
            best = (page, Set(new.indices).subtracting(come))
            var one = 0, other = 0
            while one < old.count || other < new.count {
                let from = (one, other)
                while gone.contains(one) { one += 1 }
                while come.contains(other) { other += 1 }
                if one - from.0 == other - from.1, before.lines[from.0..<one].contains(where: { own.contains($0.words) }), zip(before.lines[from.0..<one], page.lines[from.1..<other]).allSatisfy({ $0.kind == $1.kind }) {
                    for index in 0..<(one - from.0) { best.page.lines[from.1 + index].words = before.lines[from.0 + index].words; best.open.insert(from.1 + index) }
                }
                (one, other) = (one + 1, other + 1)
            }
        }
        for blocks in Order.lists(in: page.lines) where titles.allSatisfy({ title in blocks.contains { page.lines[$0].contains { $0.words.has(title) } } }) { best.open.formUnion(blocks.joined()) }
        // Which one is chosen isn't said either.
        for index in page.lines.indices where page.lines[index].isOn == true && titles.contains(where: page.lines[index].words.has) { best.page.lines[index].isOn = false }
        return best
    }
    /// Whether Claude has read `text` on a page before.
    func hasSeen(_ text: String) -> Bool { common.contains(text) }
}

extension Day {
    /// Whether it's the same day, where one of them says no year.
    func isSame(as other: Day) -> Bool { month == other.month && day == other.day && (year == nil || other.year == nil || year == other.year) }
}
