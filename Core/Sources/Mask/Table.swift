import Foundation

/// One entry of the key: a real detail and the made-up one that stands for it.
struct Pair: Sendable {
    enum Kind: Sendable { case name }
    let kind: Kind
    let real: String
    let made: String
    /// Whether the real one is an ordinary word too ("Will", "Banks"): then it stands for the person only
    /// where the words around it say so.
    var isOrdinary = false
}

/// The key's entries, read both ways. A text is gone through once, the longest entry first, so two that
/// are exchanged never turn into each other twice.
struct Table: Sendable {
    enum Way { case made, real }
    enum Sureness { case yes, no, unsure }

    private(set) var pairs: [Pair] = []
    private var byReal: [[String]: Int] = [:]
    private var byMade: [[String]: Int] = [:]
    private var longest = 1

    static func key(_ text: String) -> [String] { text.words.map(\.folded) }

    mutating func add(_ pair: Pair) {
        let real = Self.key(pair.real), made = Self.key(pair.made)
        guard !real.isEmpty, !made.isEmpty, byReal[real] == nil, byMade[made] == nil else { return }
        pairs.append(pair)
        byReal[real] = pairs.count - 1
        byMade[made] = pairs.count - 1
        longest = max(longest, real.count, made.count)
    }

    func pair(real words: [String]) -> Pair? { byReal[words].map { pairs[$0] } }
    func pair(made words: [String]) -> Pair? { byMade[words].map { pairs[$0] } }

    /// `text` with every entry's other side in its place. `isSure` is asked about each real word found:
    /// what it says no to stays, and what it's unsure of is covered.
    func swap(_ text: String, to way: Way, isSure: (_ pair: Pair, _ words: [Word], _ at: Range<Int>) -> Sureness = { _, _, _ in .yes }) -> String {
        let words = text.words
        var swapped = "", end = text.startIndex, index = 0
        while index < words.count {
            guard let (pair, count) = longestMatch(words, from: index, in: text, way) else { index += 1; continue }
            let found = index..<(index + count)
            let sureness = way == .made ? isSure(pair, words, found) : .yes
            guard sureness != .no else { index += 1; continue }
            var before = String(text[end..<words[index].range.lowerBound])
            let entry = sureness == .unsure ? covered : Self.written(way == .made ? pair.made : pair.real, for: way == .made ? pair.real : pair.made, like: words[found], in: text)
            if index > 0 { before = Self.article(before, last: words[index - 1], end: end, in: text, before: entry) }
            swapped += before + entry
            end = words[found.upperBound - 1].range.upperBound
            index += count
            // "James' coat": the bare apostrophe would say how the name ends.
            if way == .made, sureness == .yes, words[found.upperBound - 1].folded.hasSuffix("s"), !entry.hasSuffix("s"), let mark = text[end...].first, "'’".contains(mark),
               text[text.index(after: end)...].first?.isLetter != true {
                swapped += "\(mark)s"
                end = text.index(after: end)
            }
        }
        return swapped + text[end...]
    }

    private func longestMatch(_ words: [Word], from start: Int, in text: String, _ way: Way) -> (Pair, Int)? {
        for count in stride(from: min(longest, words.count - start), through: 1, by: -1) {
            let found = words[start..<(start + count)]
            guard let at = (way == .made ? byReal : byMade)[found.map(\.folded)], Self.isJoined(found, in: text) else { continue }
            return (pairs[at], count)
        }
        return nil
    }

    /// Whether nothing but a space, a hyphen, a dot or the like stands between words.
    static func isJoined(_ words: ArraySlice<Word>, in text: String) -> Bool {
        zip(words, words.dropFirst()).allSatisfy { one, next in
            let between = text[one.range.upperBound..<next.range.lowerBound]
            return between.count <= 3 && between.allSatisfy { $0 != "\n" && ($0.isWhitespace || "-‐‑._+/".contains($0)) }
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
