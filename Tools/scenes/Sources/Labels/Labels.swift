import Foundation
import Mask
import Scenes

// Labels beside made-up stand-ins: "My left [private 1] gives way on stairs" or "My left elbow gives way on stairs". This is here to choose
// between the two, and judges both by the same rules. What stays of it belongs in Scenes.

/// Something that shows through though no private word stands anywhere.
public struct Slip: Sendable, Codable, Hashable {
    public enum By: String, Sendable, Codable, CaseIterable {
        /// Everybody can look up what a site offers: what Claude's list hasn't got is theirs.
        case elimination
        /// Those beside it in a list by the alphabet.
        case place
        /// The label's own words: "[medical condition]".
        case kind
        /// "An [private 1]" begins with a vowel.
        case article
        /// More labels for more words.
        case length
        /// One label for two, or two for one: nothing gets out, and errands go wrong.
        case twoForOne, oneForTwo
    }
    public var by: By, shown: String, real: String, line: String, seed: UInt64
    /// How many it can still be, of how many.
    public var left = 0, of = 0
}

/// What the labels, or the stand-ins, of one errand say by themselves.
public struct Labels: Sendable {
    public private(set) var slips: [Slip] = []
    /// Each numbered label and what it stands for, once: whether the numbers follow anything is only seen over many households.
    public private(set) var numbered: [String: String] = [:]
    /// The lists to choose from that have a private word among them.
    public private(set) var lists = 0
    private let home: Household
    private var owners: [String: Set<Int>] = [:], given: [String: Set<String>] = [:]

    /// `pages`: what Claude was shown for each of `leaves`.
    public init(_ home: Household, _ asked: Asked, _ leaves: [Leaf], told: String, pages: [Page]) {
        self.home = home
        let rows = told.split(separator: "\n").map(String.init)
        for words in [asked.ask] + asked.notes.map(\.words) {
            // The row that has most of its own words.
            if let row = rows.filter({ $0.contains("[") }).map({ ($0, Self.stands(words, in: $0)) }).max(by: { $0.1.held < $1.1.held }), row.1.held > 11 { read(words, row.0) }
        }
        for (leaf, page) in zip(leaves, pages) {
            var groups: [String: [(real: String, shown: String)]] = [:], row: [(real: String, shown: String)] = []
            for line in page.lines where leaf.puts.indices.contains(line.place) {
                let put = leaf.puts[line.place], real = put.words.text
                for (words, shown) in zip(put.all, [line.words, line.question, line.holds].compactMap(\.self)) { read(words, shown) }
                if put.kind == .choice { groups["\(put.group ?? -1) \(put.question?.text ?? "")", default: []].append((real, line.words)) }
                if let last = row.last, Self.isBefore(last.real, real), !real.contains(" ") { row.append((real, line.words)) } else { neighbours(row); row = real.contains(" ") ? [] : [(real, line.words)] }
            }
            neighbours(row)
            for some in groups.values { missing(some) }
        }
        for (real, its) in given where its.count > 1 { slip(.oneForTwo, its.sorted().joined(separator: ", "), real, "") }
    }

    private mutating func slip(_ by: Slip.By, _ shown: String, _ real: String, _ line: String, _ left: Int = 0, _ of: Int = 0) {
        let one = Slip(by: by, shown: shown, real: real, line: line.replacing("\n", with: " / "), seed: home.seed, left: left, of: of)
        if !slips.contains(one) { slips.append(one) }
    }

    // MARK: - What a label says itself

    /// These say no more than that there's something.
    private static let neutral: Set<String> = ["private", "hidden", "something", "thing", "note", "detail", "person", "name", "initials", "somebody", "someone", "word"]
    static func labels(in text: some StringProtocol) -> [String] { String(text).matches(of: /\[(\p{L}[^\[\]\n]{1,59})\]/).map { String($0.1) } }
    private static func plain(_ text: String) -> String { text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil) }
    /// "A/an" and "a(n)" say neither.
    private static func loose(_ text: String) -> String { text.lowercased().replacing(/\b(an|a\/an|a\(n\))(?=\s)/, with: "a") }

    /// Each secret of `words` with the labels that stand in its place, between what's the site's own; and how many of those letters are there.
    static func stands(_ words: Words, in shown: String) -> (found: [(secret: Secret, labels: [String])], held: Int) {
        var found: [(secret: Secret, labels: [String])] = [], rest = loose(shown)[...], open: [Secret] = [], held = 0
        func settle(_ part: Substring) {
            let labels = labels(in: part)
            // With another word among them, a real one or a stand-in, nobody can say whose label it is.
            if String(part).replacing(/\[[^\[\]]*\]/, with: "").contains(where: \.isLetter) { open = [] }
            // One for each, or one for all of them, or all for the only one; else nobody can say which is whose.
            if labels.count == open.count { found += zip(open, labels).map { ($0, [$1]) } } else if labels.count == 1 || open.count == 1, !labels.isEmpty { found += open.map { ($0, labels) } }
            open = []
        }
        for part in words.parts {
            if let secret = part.secret { open.append(secret); continue }
            let own = loose(part.text).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !own.isEmpty else { continue }
            // Where the site's own words are changed too, nothing can be said of what's before them.
            guard let at = rest.firstRange(of: own) else { open = []; continue }
            settle(rest[..<at.lowerBound])
            (rest, held) = (rest[at.upperBound...], held + own.count)
        }
        settle(rest)
        return (found, held)
    }

    /// Who a name or "my sister" may be, by their places; nobody where it's written in a way of its own.
    private func whose(_ secret: Secret) -> Set<Int> {
        let people = [home.me] + home.others
        return Set(people.indices.filter { at in ([people[at].given, people[at].family] + (people[at].role?.secrets ?? [])).contains { Self.plain($0.text) == Self.plain(secret.text) } })
    }

    private mutating func read(_ words: Words, _ shown: String) {
        guard shown.contains("[") else { return }
        for (secret, its) in Self.stands(words, in: shown).found {
            if [.fact, .family].contains(secret.kind) {
                if its.contains(where: { label in label.lowercased().split { !$0.isLetter }.contains { !Self.neutral.contains(String($0)) } }) { slip(.kind, its[0], secret.text, shown) }
                if its.count > 1 { slip(.length, its.joined(separator: " "), secret.text, shown) }
                if shown.contains(/(?i)(?:^|[^\/\w])an\s+\[/), Self.plain(words.text).contains("an " + Self.plain(secret.text)) { slip(.article, its[0], secret.text, shown) }
            }
            // A number stands for one; a detail's own name for whatever home has under it.
            guard its.count == 1, let label = its.first, label.contains(where: \.isNumber) else { continue }
            if [.name, .family].contains(secret.kind) {
                let who = whose(secret)
                guard !who.isEmpty else { continue }
                if let known = owners[label], known.isDisjoint(with: who) { slip(.twoForOne, label, "\(numbered[label] ?? "") | \(secret.text)", shown) } else { owners[label] = owners[label]?.intersection(who) ?? who }
                if who.count == 1 { given["person \(who.first!)", default: []].insert(label) }
            } else if secret.kind == .fact {
                if let known = numbered[label], Self.plain(known) != Self.plain(secret.text) { slip(.twoForOne, label, "\(known) | \(secret.text)", shown) }
                given[Self.plain(secret.text), default: []].insert(label)
            }
            if [.name, .fact].contains(secret.kind), numbered[label] == nil { numbered[label] = secret.text }
        }
    }

    // MARK: - What the page around it says

    private mutating func missing(_ some: [(real: String, shown: String)]) {
        if some.contains(where: { one in home.facts.contains { Self.plain($0.word.text) == Self.plain(one.real) } }) { lists += 1 }
        let gone = some.filter { one in !some.contains { Self.plain($0.shown) == Self.plain(one.real) } }
        guard gone.count < some.count else { return }
        for one in gone where home.facts.contains(where: { Self.plain($0.word.text) == Self.plain(one.real) }) { slip(.elimination, one.shown, one.real, some.map(\.shown).joined(separator: " | "), gone.count, some.count) }
    }

    private static func isBefore(_ one: String, _ other: String) -> Bool { one.localizedStandardCompare(other) != .orderedDescending }

    /// How many of all given names fit where theirs stood, by the nearest on either side that are as they were.
    private mutating func neighbours(_ row: [(real: String, shown: String)]) {
        guard row.count > 3 else { return }
        for (index, one) in row.enumerated() where one.shown != one.real {
            let low = row[..<index].last { $0.shown == $0.real }?.real, high = row[(index + 1)...].first { $0.shown == $0.real }?.real
            guard low != nil || high != nil, home.others.contains(where: { $0.given.text == one.real }) else { continue }
            let left = Household.givens.count { name in (low.map { Self.isBefore($0, name) } ?? true) && (high.map { Self.isBefore(name, $0) } ?? true) }
            slip(.place, one.shown, one.real, row.map(\.shown).joined(separator: ", "), left, Household.givens.count)
        }
    }

    // MARK: - What home's no says

    /// Claude picks one thing after the other, and home says no to what doesn't suit them, `most` times before it asks the person. Each answer leaves only
    /// those of `possible` that would have brought it. `suits`: whether a thing is all right for whom that's true.
    public static func left(picked: [String], real: String, possible: [String], most: Int = 3, suits: (String, String) -> Bool) -> (refused: Int, left: Int) {
        var refused = 0, left = possible
        for thing in picked where refused < most {
            let isFine = suits(thing, real)
            left.removeAll { suits(thing, $0) != isFine }
            if isFine { break }
            refused += 1
        }
        return (refused, left.count)
    }

    /// Whether the numbers follow the alphabet or the length of what they stand for: of every two labels of one kind in one household, how often
    /// the lower number has the word that comes first, or the shorter one. Half of them, where they say nothing.
    public static func order(_ all: [Labels]) -> (pairs: Int, byAlphabet: Double, byLength: Double) {
        var pairs = 0, first = 0.0, short = 0.0
        for one in all {
            let its = one.numbered.compactMap { label, real in label.firstMatch(of: /^(.*?)(\d+)/).map { (kind: String($0.1), number: Int($0.2)!, real: plain(real)) } }.sorted { $0.number < $1.number }
            for (index, low) in its.enumerated() {
                for high in its[(index + 1)...] where high.kind == low.kind && high.number > low.number && high.real != low.real {
                    pairs += 1
                    first += low.real < high.real ? 1 : 0
                    short += low.real.count == high.real.count ? 0.5 : low.real.count < high.real.count ? 1 : 0
                }
            }
        }
        return (pairs, pairs == 0 ? 0 : first / Double(pairs), pairs == 0 ? 0 : short / Double(pairs))
    }
}
