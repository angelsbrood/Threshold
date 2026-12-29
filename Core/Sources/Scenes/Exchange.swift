import Foundation

/// The real words of a line held against those Claude was shown in its place: what was exchanged for what, read off the two
/// texts alone, with no word from the key about what it did.
struct Aligned {
    struct Token: Equatable { var text: String, isAddress = false, isSpaced = false }
    struct Pair { var real: String, made: String }
    var pairs: [Pair] = []
    /// Capitalized or not, the words that stand the same on both.
    var same: [String] = []

    init(real: String, shown: String) {
        let one = Self.tokens(real), other = Self.tokens(shown)
        // How long the longest row of words is that both have from here on.
        var longest = Array(repeating: Array(repeating: 0, count: other.count + 1), count: one.count + 1)
        for i in one.indices.reversed() { for j in other.indices.reversed() { longest[i][j] = one[i] == other[j] ? longest[i + 1][j + 1] + 1 : max(longest[i + 1][j], longest[i][j + 1]) } }
        var i = 0, j = 0, gone: [Token] = [], come: [Token] = []
        func settle(_ pairs: inout [Pair]) {
            defer { (gone, come) = ([], []) }
            guard !gone.isEmpty, !come.isEmpty, !come.contains(where: { $0.text.contains("▇") }) else { return }
            if gone.count == come.count { pairs += zip(gone, come).map { Pair(real: $0.text, made: $1.text) } } else { pairs.append(Pair(real: Self.joined(gone), made: Self.joined(come))) }
        }
        while i < one.count || j < other.count {
            if i < one.count, j < other.count, one[i] == other[j] { settle(&pairs); same.append(one[i].text); i += 1; j += 1 }
            else if j == other.count || i < one.count && longest[i + 1][j] >= longest[i][j + 1] { gone.append(one[i]); i += 1 } else { come.append(other[j]); j += 1 }
        }
        settle(&pairs)
    }

    private static func joined(_ tokens: [Token]) -> String { tokens.map(\.text).joined(separator: " ") }

    /// A detail that stays home, by its name: "[state or region]".
    static var named: Regex<Substring> { /\[\p{L}[^\[\]\n]{1,59}\]/ }

    /// Words and numbers, and a detail's name or whatever has an @, a stroke or an underscore in it as one piece.
    static func tokens(_ text: String) -> [Token] {
        let plain = String(String.UnicodeScalarView(text.unicodeScalars.filter { !$0.properties.isDefaultIgnorableCodePoint }))
        let tokens: [Token] = plain.replacing(named) { " \($0.output.replacing(" ", with: "_"))_ " }.split(whereSeparator: \.isWhitespace).flatMap { chunk -> [Token] in
            // "31/12/1999" and "shop.test/anna" are one piece, "SMITH/ANNA" is two.
            if chunk.contains(where: { "@_".contains($0) }) || chunk.contains("/") && chunk.contains(where: { $0.isNumber || $0 == "." }) { return [Token(text: String(chunk), isAddress: true)] }
            let words = chunk.split { !$0.isLetter && !$0.isNumber && $0 != "▇" }.map(String.init), isSpaced = words.allSatisfy { $0.count == 1 && $0.first!.isLetter }
            return words.map { Token(text: $0, isSpaced: isSpaced) }
        }.reduce(into: []) { all, token in
            // Set in single letters, it's one word; the D of "D'Angelo" isn't set so.
            if token.isSpaced, all.last?.isSpaced == true { all[all.count - 1].text += token.text } else { all.append(token) }
        }
        return tokens.map { Token(text: $0.text, isAddress: $0.isAddress) }
    }

    /// However it's set, it's the same word.
    static func plain(_ text: String) -> String {
        var out = ""
        for glyph in Reading.glyphs(text) {
            if glyph.gap.rawValue >= Reading.Gap.mark.rawValue, !out.isEmpty { out += " " }
            out.unicodeScalars.append(Unicode.Scalar(glyph.letter)!)
        }
        return out
    }
}

/// Everything one errand exchanged, over all its pages: whether each made-up word stands for one real one and no other.
struct Ledger {
    /// Those it's held to: people's names and the facts, word by word. Parts of dates, streets and numbers may well come twice.
    private let known: Set<String>
    private(set) var made: [String: [String: String]] = [:], real: [String: [String: String]] = [:]
    private var same: [String: String] = [:]

    init(_ home: Household) {
        known = Set(home.secrets.filter { [.name, .fact, .family].contains($0.kind) }.flatMap { [Aligned.plain($0.text)] + Aligned.plain($0.text).split(separator: " ").map(String.init) })
    }

    mutating func add(_ aligned: Aligned, in line: String) {
        // A name stands for whatever home has under it, and Claude knows that it does.
        for pair in aligned.pairs where !pair.made.contains("[") {
            let (one, other) = (Aligned.plain(pair.real), Aligned.plain(pair.made))
            guard Self.says(one), Self.says(other), one != other else { continue }
            made[one, default: [:]][other] = made[one]?[other] ?? pair.made
            real[other, default: [:]][one] = real[other]?[one] ?? line
        }
        for word in aligned.same where word.first?.isLowercase == false && word.count > 2 { same[Aligned.plain(word)] = same[Aligned.plain(word)] ?? line }
    }

    /// An initial or a few digits stand for many, and rightly so.
    private static func says(_ word: String) -> Bool { word.count > (word.contains(where: \.isNumber) ? 4 : 1) }

    /// What stands in Claude's words for `word`, if that's one thing.
    func made(for word: String) -> String? { made[Aligned.plain(word)].flatMap { $0.count == 1 ? $0.first?.value : nil } }

    /// Whether `word` is what Claude reads for `other`, and `other`, where that's private itself, isn't shown for something else.
    func stands(_ word: String, for other: String) -> Bool { made[Aligned.plain(other)]?.keys.contains { " \($0) ".contains(" \(Aligned.plain(word)) ") || Aligned.plain(word).contains($0) } == true && made[Aligned.plain(word)] != nil }

    /// One made-up word for two real ones: Claude can't tell them apart, nor can the way back.
    var twoForOne: [(made: String, real: [String], line: String)] {
        real.map { ($0.key, $0.value.filter { known.contains($0.key) }) }.filter { $0.1.count > 1 }.map { ($0.0, $0.1.keys.sorted(), $0.1.values.sorted()[0]) }.sorted { $0.0 < $1.0 }
    }
    /// Two made-up words for one real one: Claude takes one for two.
    var oneForTwo: [(real: String, made: [String])] { made.filter { $0.value.count > 1 && known.contains($0.key) }.map { ($0.key, $0.value.keys.sorted()) }.sorted { $0.real < $1.real } }
    /// A made-up word that stands on Claude's page where the site itself has that very word, and not its partner.
    var alsoItself: [(made: String, real: String, line: String)] {
        real.keys.sorted().compactMap { word in same[word].flatMap { line in real[word]!.keys.sorted().first(where: known.contains).map { (word, $0, line) } } }
    }
}
