import Foundation

/// One entry of the key: something real, and the sign that stands for it in the key, which Claude reads as its label.
struct Pair: Sendable {
    enum Kind: Sendable {
        case name, place
        /// Who somebody is to somebody, "sister", and a title, "Ms".
        case kin
        case fact
        /// A number or code of the vault, "H91 E2K3", wherever it stands; and what a people is called, but only with its capital.
        case exact, people
        /// A text of the person's own, hidden whole.
        case text
    }
    let kind: Kind
    let real: String, sign: String
    /// Whether the real one is an ordinary word too ("Will", "Banks"): then it stands for the person only
    /// where the words around it say so.
    var isOrdinary = false
}

/// The key's entries. A text is gone through once, the longest entry first.
struct Table: Sendable {
    private(set) var pairs: [Pair] = []
    /// The entries by their first word, the longest first.
    private var byFirst: [String: [(words: [String], pair: Int)]] = [:]

    static func key(_ text: String) -> [String] { text.words.map(\.folded) }

    mutating func add(_ pair: Pair) {
        let real = Self.key(pair.real)
        guard !real.isEmpty, self.pair(real) == nil else { return }
        pairs.append(pair)
        var held = byFirst[real[0]] ?? []
        held.insert((real, pairs.count - 1), at: held.firstIndex { $0.words.count < real.count } ?? held.count)
        byFirst[real[0]] = held
    }

    /// Of a word that turns out to be something else than it was taken for. What it was called stays its label where it stood.
    mutating func remove(_ text: String) {
        let real = Self.key(text)
        byFirst[real.first ?? ""]?.removeAll { $0.words == real }
    }

    func pair(_ words: [String]) -> Pair? { byFirst[words.first ?? ""]?.first { $0.words == words }.map { pairs[$0.pair] } }

    /// Where entries stand in `text`, and which.
    func places(in text: String) -> [(range: Range<String.Index>, pair: Pair)] {
        let words = text.words
        var places: [(Range<String.Index>, Pair)] = [], index = 0
        while index < words.count {
            guard let (pair, count) = longestMatch(words, from: index, in: text) else { index += 1; continue }
            var end = words[index + count - 1].range.upperBound
            // The mark a text ends with is part of it.
            if let last = pair.real.last, !last.isLetter, !last.isNumber, end < text.endIndex, text[end] == last { end = text.index(after: end) }
            places.append((words[index].range.lowerBound..<end, pair))
            index += count
        }
        return places
    }

    /// `text` with every entry's sign in its place, but those that `isSure` says no to.
    func signed(_ text: String, isSure: (_ pair: Pair, _ words: [Word], _ at: Range<Int>) -> Bool) -> String {
        let words = text.words
        var signed = "", end = text.startIndex, index = 0
        while index < words.count {
            guard let (pair, count) = longestMatch(words, from: index, in: text), isSure(pair, words, index..<(index + count)) else { index += 1; continue }
            signed += text[end..<words[index].range.lowerBound] + pair.sign
            index += count
            end = words[index - 1].range.upperBound
        }
        return signed + text[end...]
    }

    func longestMatch(_ words: [Word], from start: Int, in text: String) -> (Pair, Int)? {
        for its in byFirst[words[start].folded] ?? [] where start + its.words.count <= words.count {
            let found = words[start..<(start + its.words.count)]
            if zip(found, its.words).allSatisfy({ $0.folded == $1 }), [.text, .exact].contains(pairs[its.pair].kind) || Self.isJoined(found, in: text) { return (pairs[its.pair], found.count) }
        }
        return nil
    }

    /// Whether nothing but a space, a hyphen, a dot or the like stands between words.
    static func isJoined(_ words: ArraySlice<Word>, in text: String) -> Bool {
        zip(words, words.dropFirst()).allSatisfy { one, next in
            let between = text[one.range.upperBound..<next.range.lowerBound]
            return between.count <= 3 && between.allSatisfy { $0 != "\n" && ($0.isWhitespace || "-‐‑－._+/&".contains($0)) }
        }
    }
}
