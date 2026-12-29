import Foundation
import Mask
import Scenes

/// Whether Claude's view holds all that the real page does: with what every label stands for in its place, it's the real page again, word for word.
/// Nothing of the key is asked. What a label stands for is read off the real page, and one label may stand for one thing only, in the whole errand.
public struct Back: Sendable {
    public struct Loss: Sendable, Codable, Hashable {
        public enum By: String, Sendable, Codable, CaseIterable {
            /// Covered, with nothing that could be turned back; another word than the real one, with no label; one label for two things; two for the same words.
            case covered, changed, twoThings, twoLabels
            /// "My sister" and "Marta" with a label each: nothing is lost at home, but Claude doesn't know that they're one.
            case twoForOneThing
        }
        public var by: By, shown: String, real: String, seed: UInt64
    }
    public private(set) var losses: [Loss] = []
    /// The texts with something hidden in them, and how many of them are whole again. An answer on a list that changed places with another there is whole.
    public private(set) var texts = 0, whole = 0, exchanged = 0
    /// Labels that stand for one thing written in several ways, "Marta" and "my sister": home has to know the place too, and not only the label.
    public var inSeveralWays: Int { ways.values.count { $0.count > 1 } }

    private let home: Household
    private var things: [String: [String: String]] = [:], names: [String: [String: String]] = [:], ways: [String: Set<String>] = [:]

    public init(_ home: Household, _ asked: Asked, _ leaves: [Leaf], told: String, pages: [Page]) {
        self.home = home
        let rows = told.split(separator: "\n").map(String.init)
        // A note that isn't told has nothing to be turned back. The ask always is.
        for (index, words) in ([asked.ask] + asked.notes.map(\.words)).enumerated() {
            // The row that fits with most words of its own: one that's nearly all label fits everything.
            let fit = rows.filter { $0 == words.text || Self.pieces(of: $0, in: words.text) != nil }.map { ($0, $0.replacing(/\[[^\[\]]*\]/, with: "").count(where: \.isLetter)) }.max { $0.1 < $1.1 }
            if let fit, fit.1 > 11 { read(words, fit.0) } else if index == 0 { read(words, rows.first ?? "") }
        }
        for (leaf, page) in zip(leaves, pages) {
            read(leaf.title, page.title)
            let answers = Dictionary(grouping: page.lines.filter { $0.kind == .choice && leaf.puts.indices.contains($0.place) }) { "\($0.group ?? -1)" }
            for line in page.lines where leaf.puts.indices.contains(line.place) {
                let put = leaf.puts[line.place]
                // Two answers of one list that stand in each other's places say all that was there.
                if line.kind == .choice, line.words != put.words.text, let its = answers["\(line.group ?? -1)"], Set(its.map(\.words)) == Set(its.map { leaf.puts[$0.place].words.text }) { (texts, whole, exchanged) = (texts + 1, whole + 1, exchanged + 1) } else { read(put.words, line.words) }
                if let words = put.question { read(words, line.question ?? "") }
                if let words = put.holds { read(words, line.holds ?? "") }
            }
        }
        for (label, its) in things.sorted(by: { $0.key < $1.key }) where its.count > 1 { losses.append(Loss(by: .twoThings, shown: label, real: its.sorted { $0.key < $1.key }.map { "\($0.key), in: \($0.value)" }.joined(separator: " | "), seed: home.seed)) }
        for (thing, its) in names.sorted(by: { $0.key < $1.key }) where its.count > 1 {
            let byWords = Dictionary(grouping: its.sorted { $0.key < $1.key }) { Self.plain($0.value) }
            for (_, same) in byWords where same.count > 1 { losses.append(Loss(by: .twoLabels, shown: same.map(\.key).joined(separator: " | "), real: same[0].value, seed: home.seed)) }
            if byWords.count > 1 { losses.append(Loss(by: .twoForOneThing, shown: its.keys.sorted().joined(separator: " | "), real: its.values.sorted().joined(separator: " | "), seed: home.seed)) }
        }
    }

    /// What stands in `real` where `shown` has its labels, in order; nil where the words around them aren't the same.
    static func pieces(of shown: String, in real: String) -> [(label: String, real: String)]? {
        let labels = shown.matches(of: /\[(\p{L}[^\[\]\n]{0,59})\]/)
        guard !labels.isEmpty else { return shown == real ? [] : nil }
        var pattern = "^", at = shown.startIndex
        // "a/an" says neither, so home has to look which it was.
        func own(_ text: Substring) -> String { NSRegularExpression.escapedPattern(for: String(text)).replacingOccurrences(of: "a\\/an", with: "an?").replacingOccurrences(of: "a/an", with: "an?").replacingOccurrences(of: "A\\/an", with: "An?").replacingOccurrences(of: "A/an", with: "An?") }
        for label in labels {
            // Before a label the key always writes "a", since "an" would say how what's hidden begins. The way back mends it: Trial's wrongAtSite sees whether it does.
            let before = shown[at..<label.range.lowerBound], hasArticle = before.contains(/(^|[^\p{L}])[aA] $/)
            pattern += (hasArticle ? own(before.dropLast()) + "n? " : own(before)) + "(.+?)"; at = label.range.upperBound
        }
        pattern += own(shown[at...]) + "$"
        guard let reads = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]), let match = reads.firstMatch(in: real, range: NSRange(real.startIndex..., in: real)) else { return nil }
        return labels.enumerated().compactMap { index, label in Range(match.range(at: index + 1), in: real).map { (String(label.1), String(real[$0])) } }
    }

    /// With nothing between two labels, or only what may stand inside a name too, nobody can say where the one ends.
    private static func touch(_ shown: String) -> Bool { shown.contains(/\][\s\-._+]*\[/) }

    private static func plain(_ text: String) -> String { text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber } }

    /// What it is, however it's written: whoever goes by it, "Marta Fischer" or "my sister"; whose birthday; or else its own letters. Nil where it may
    /// be two people's, or is a name in a way of its own.
    private func thing(_ words: String, of secrets: [Secret]) -> String? {
        let people = [home.me] + home.others, kinds = Set(secrets.filter { words.contains($0.text) && ($0.text.count > 3 || [.name, .family].contains($0.kind)) }.map(\.kind)).subtracting([.piece])
        // First of all, since somebody called August may be born in August.
        if kinds.contains(.birthday) { return people.firstIndex { $0.born.forms.contains { $0.contains(words) } }.map { "birthday \($0)" } ?? Self.plain(words) }
        guard kinds.contains(.name) || kinds.contains(.family) else { return Self.plain(words) }
        let its = Self.words(of: words).subtracting(["my", "the", "our"])
        let who = people.indices.filter { at in its.isSubset(of: ([people[at].given, people[at].family] + (people[at].role?.secrets ?? [])).reduce(into: []) { $0.formUnion(Self.words(of: $1.text)) }) }
        return who.count == 1 && !its.isEmpty ? "person \(who[0])" : who.isEmpty && !kinds.isSubset(of: [.name, .family]) ? Self.plain(words) : nil
    }
    private static func words(of text: String) -> Set<String> { Set(text.split { !$0.isLetter && !$0.isNumber }.map { plain(String($0)) }) }

    private mutating func read(_ words: Words, _ shown: String) {
        let real = words.text
        guard shown != real || words.parts.contains(where: { $0.secret != nil }) else { return }
        texts += 1
        guard let pieces = Self.pieces(of: shown, in: real) else {
            let isCovered = shown.contains(/▇|█|\(something|\(covered|\(hidden/)
            losses.append(Loss(by: isCovered ? .covered : .changed, shown: shown, real: real, seed: home.seed))
            return
        }
        whole += 1
        for (label, its) in pieces where !Self.touch(shown) {
            ways[label, default: []].insert(its)
            // A family name alone may be two people's: then nothing is said of whose label it is.
            guard let one = thing(its, of: words.parts.compactMap(\.secret)) else { continue }
            things[label, default: [:]][one] = things[label]?[one] ?? String(real.prefix(90)).replacing("\n", with: " / ")
            // Somebody's own details have names of their own, and one person a label besides.
            // "[place 3 as form 2]" is [place 3] in another form.
            let bare = label.components(separatedBy: " as ")[0]
            if bare.contains(where: \.isNumber) { names[one, default: [:]][bare] = names[one]?[bare] ?? its }
        }
    }
}
