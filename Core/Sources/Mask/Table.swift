import Foundation

/// One entry of the key: a real detail and the made-up one that stands for it.
struct Pair: Sendable {
    enum Kind: Sendable {
        case name, place
        /// One of a closed set, all of them moved round at once: "sister" for "aunt", "Mr" for "Ms".
        case kin
        /// A fact, exchanged with another of its kind.
        case fact
        /// A number or code of the vault, "H91 E2K3", wherever it stands; and what a people is called, but only with its capital.
        case exact, people
        /// A text of the person's that goes as it is, swapped whole.
        case text
    }
    let kind: Kind
    let real: String
    let made: String
    /// Whether the real one is an ordinary word too ("Will", "Banks"): then it stands for the person only
    /// where the words around it say so.
    var isOrdinary = false
    /// A fact exchanged with one the site itself offers.
    var isOffered = false
    /// What of the made-up one is looked for in what goes to the site; nil for all of it.
    var marks: [String]?
    /// What it is, where Claude is only told that: "postcode".
    var name: String?
}

/// The key's entries, read both ways. A text is gone through once, the longest entry first, so two that
/// are exchanged never turn into each other twice.
struct Table: Sendable {
    enum Way { case made, real }
    enum Sureness { case yes, no, unsure }

    private(set) var pairs: [Pair] = []
    /// Each side's entries by their first word, the longest first.
    private var byReal: [String: [Side]] = [:]
    private var byMade: [String: [Side]] = [:]
    private struct Side { let words: [String]; let pair: Int }

    static func key(_ text: String) -> [String] { text.words.map(\.folded) }

    mutating func add(_ pair: Pair) {
        // A label's sign has no words, and is found by nobody.
        let real = Self.key(pair.real), made = Labels.isSign(pair.made) ? [pair.made] : Self.key(pair.made)
        guard !real.isEmpty, !made.isEmpty, self.pair(real: real) == nil, self.pair(made: made) == nil else { return }
        pairs.append(pair)
        file(real, in: &byReal)
        file(made, in: &byMade)
    }

    /// From here on Claude reads "[postcode]" where `real` stands.
    mutating func call(_ real: String, _ name: String) {
        let real = Self.key(real)
        if let at = byReal[real.first ?? ""]?.first(where: { $0.words == real })?.pair { pairs[at].name = name }
    }

    /// What else the real one of `pair` is called, "UK": it's the same made-up one that stands for it.
    mutating func add(_ other: String, for real: String) {
        let other = Self.key(other)
        guard pair(real: other) == nil, let at = byReal[Self.key(real)[0]]?.first(where: { $0.words == Self.key(real) })?.pair else { return }
        file(other, as: at, in: &byReal)
    }

    private func file(_ words: [String], as pair: Int? = nil, in sides: inout [String: [Side]]) {
        var held = sides[words[0]] ?? []
        held.insert(Side(words: words, pair: pair ?? pairs.count - 1), at: held.firstIndex { $0.words.count < words.count } ?? held.count)
        sides[words[0]] = held
    }

    func pair(real words: [String]) -> Pair? { byReal[words.first ?? ""]?.first { $0.words == words }.map { pairs[$0.pair] } }
    func pair(made words: [String]) -> Pair? { byMade[words.first ?? ""]?.first { $0.words == words }.map { pairs[$0.pair] } }

    /// Where entries stand in `text`, and which.
    func places(in text: String, _ way: Way) -> [(range: Range<String.Index>, pair: Pair)] {
        let words = text.words
        var places: [(Range<String.Index>, Pair)] = [], index = 0
        while index < words.count {
            guard let (pair, count) = longestMatch(words, from: index, in: text, way) else { index += 1; continue }
            var end = words[index + count - 1].range.upperBound
            // The mark a text ends with is part of it.
            if let last = (way == .made ? pair.real : pair.made).last, !last.isLetter, !last.isNumber, end < text.endIndex, text[end] == last { end = text.index(after: end) }
            places.append((words[index].range.lowerBound..<end, pair))
            index += count
        }
        return places
    }

    /// `text` with every entry's other side in its place. `isSure` is asked about each entry found:
    /// what it says no to stays, and what it's unsure of is covered. `isNamed`: whether a detail that has a name is called by it.
    func swap(_ text: String, to way: Way, isNamed: Bool = true, isSure: (_ pair: Pair, _ words: [Word], _ at: Range<Int>) -> Sureness = { _, _, _ in .yes }) -> String {
        let words = text.words
        var swapped = "", end = text.startIndex, index = 0
        while index < words.count {
            guard let (pair, count) = longestMatch(words, from: index, in: text, way) else { index += 1; continue }
            let found = index..<(index + count)
            let sureness = isSure(pair, words, found)
            guard sureness != .no else { index += 1; continue }
            var before = String(text[end..<words[index].range.lowerBound])
            let name = way == .made && isNamed && !Labels.isSign(pair.made) ? pair.name.map { "[\($0)]" } : nil
            let entry = sureness == .unsure ? covered : name ?? Self.written(way == .made ? pair.made : pair.real, for: way == .made ? pair.real : pair.made, like: words[found], in: text)
            if index > 0 { before = Self.article(before, last: words[index - 1], end: end, in: text, before: entry) }
            swapped += before + entry
            end = words[found.upperBound - 1].range.upperBound
            index += count
            // "James' coat": the bare apostrophe would say how the name ends.
            if way == .made, sureness == .yes, words[found.upperBound - 1].folded.hasSuffix("s"), !entry.hasSuffix("s"), !Labels.isSign(entry), let mark = text[end...].first, "'’".contains(mark),
               text[text.index(after: end)...].first?.isLetter != true {
                swapped += "\(mark)s"
                end = text.index(after: end)
            }
        }
        return swapped + text[end...]
    }

    func longestMatch(_ words: [Word], from start: Int, in text: String, _ way: Way) -> (Pair, Int)? {
        for side in (way == .made ? byReal : byMade)[words[start].folded] ?? [] where start + side.words.count <= words.count {
            let found = words[start..<(start + side.words.count)]
            if zip(found, side.words).allSatisfy({ $0.folded == $1 }), [.text, .exact].contains(pairs[side.pair].kind) || Self.isJoined(found, in: text) { return (pairs[side.pair], found.count) }
        }
        return nil
    }

    /// Whether nothing but a space, a hyphen, a dot or the like stands between words.
    static func isJoined(_ words: ArraySlice<Word>, in text: String) -> Bool {
        zip(words, words.dropFirst()).allSatisfy { one, next in
            let between = text[one.range.upperBound..<next.range.lowerBound]
            return between.count <= 3 && between.allSatisfy { $0 != "\n" && ($0.isWhitespace || "-‐‑._+/&".contains($0)) }
        }
    }

    /// `entry` written as the words it replaces are: as it stands, all in capitals, all small, or with a
    /// capital. An entry of as many words keeps what stood between them.
    private static func written(_ entry: String, for other: String, like found: ArraySlice<Word>, in text: String) -> String {
        let new = entry.words, old = other.words
        guard new.count == found.count, new.count > 1 else {
            let first = found.first!.range.lowerBound, last = found.last!.range.upperBound
            return styled(entry, for: other, like: String(text[first..<last]))
        }
        var written = "", end = found.first!.range.lowerBound
        for ((word, was), stood) in zip(zip(new, old), found) {
            written += text[end..<stood.range.lowerBound] + styled(word.text, for: was.text, like: stood.text)
            end = stood.range.upperBound
        }
        return written
    }

    private static func styled(_ entry: String, for other: String, like stood: String) -> String {
        if stood == other { return entry }
        if stood == stood.lowercased() { return entry.lowercased() }
        if stood.count > 1, stood == stood.uppercased() { return entry.uppercased() }
        return stood.first?.isUppercase == true && entry.first?.isLowercase == true ? entry.prefix(1).uppercased() + entry.dropFirst() : entry
    }

    /// `between` with its "a" or "an" as the word after it now needs it: "an elbow" for "a knee".
    private static func article(_ between: String, last: Word, end: String.Index, in text: String, before entry: String) -> String {
        guard last.range.lowerBound >= end, ["a", "an"].contains(last.folded), let first = entry.first, first.isLetter, text[last.range.upperBound...].first == " " else { return between }
        let isVowel = "aeiou".contains(first.lowercased())
        let article = isVowel ? "an" : "a"
        guard article != last.folded else { return between }
        let written = last.isCapitalized ? article.prefix(1).uppercased() + article.dropFirst() : article
        return String(text[end..<last.range.lowerBound]) + written + String(text[last.range.upperBound...].prefix(while: { $0 == " " }))
    }
}
