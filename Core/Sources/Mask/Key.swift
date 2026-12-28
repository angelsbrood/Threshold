import Foundation
import Synchronization

/// One errand's key (DESIGN-The-Loop, "The key"). It's in memory alone: it can't be written to a file,
/// and printed it says nothing.
public final class Key: Masking {
    /// Why something Claude wrote isn't let through. It names nothing real, so Claude may be told it.
    public enum Refusal: Error, Equatable, CustomStringConvertible {
        case holdsCover, holdsHalf

        public var description: String {
            switch self {
            case .holdsCover: "\(covered) stands for something that can't be told, so it can't be written either."
            case .holdsHalf: "A name or a detail in it isn't written as it was given. Write it whole and exactly."
            }
        }
    }

    private let errand: Errand
    private let state: Mutex<State>

    public init(_ errand: Errand, draw: any RandomNumberGenerator & Sendable = SystemRandomNumberGenerator()) {
        self.errand = errand
        state = Mutex(State(errand, draw: Draw(source: draw)))
    }

    public func told() async throws -> String {
        state.withLock { state in
            let details = state.details.compactMap { label, value in errand.details[value].map { "\(label): \(state.shown($0))" } }
            return ([state.shown(errand.ask)] + (details.isEmpty ? [] : ["", "The person's details, for a box that asks:"] + details)).joined(separator: "\n")
        }
    }

    public func shown(_ page: Page) async throws -> Page {
        state.withLock { state in
            state.learn(page.texts)
            var page = page
            page.title = state.shown(page.title)
            var number = 0
            for index in page.lines.indices {
                page.lines[index].words = state.shown(page.lines[index].words)
                page.lines[index].question = page.lines[index].question.map { state.shown($0) }
                page.lines[index].holds = page.lines[index].holds.map { state.shown($0) }
                let isNamed = [.link, .button, .box, .tick, .choice].contains(page.lines[index].kind)
                if isNamed { number += 1 }
                page.lines[index].number = isNamed ? number : nil
            }
            return page
        }
    }

    public func real(_ words: String, for line: Line?) async throws -> String {
        guard !words.contains(covered.first!) else { throw Refusal.holdsCover }
        let real = state.withLock { $0.table.swap(words, to: .real) }
        guard madeUp(in: real).isEmpty else { throw Refusal.holdsHalf }
        return real
    }

    public func madeUp(in sent: String) -> [String] {
        let made = state.withLock { state in state.table.pairs.map(\.made).filter { !state.standsForReal($0) } }
        return Sent(sent).holds(made)
    }
}

extension Key: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "a key of \(state.withLock { $0.table.pairs.count }) entries" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

extension Page {
    var texts: [String] { [title] + lines.flatMap { [$0.words, $0.question, $0.holds].compactMap(\.self) } }
}

struct Draw: RandomNumberGenerator, Sendable {
    var source: any RandomNumberGenerator & Sendable
    mutating func next() -> UInt64 { source.next() }
}

/// What a key holds and learns.
struct State: Sendable {
    var table = Table()
    var draw: Draw
    /// The words of the site's own name.
    private let own: Set<String>
    /// Every word that has stood in the ask, the notes, the details or on a real page.
    private var seen: Set<String> = []
    /// Those of them that stood in small letters.
    private var small: Set<String> = []

    /// The details Claude is told of, by what it's told they are.
    let details = [("name", "name"), ("given name", "given-name"), ("family name", "family-name")]

    init(_ errand: Errand, draw: Draw) {
        self.draw = draw
        own = Set(errand.site.words.map(\.folded).filter { $0.count > 2 })
        note([errand.ask] + errand.notes + errand.details.values)
        for (kind, isFamily) in [("given-name", false), ("family-name", true), ("name", false)] {
            guard let value = errand.details[kind] else { continue }
            let words = value.words
            for (index, word) in words.enumerated() { add(People.Name(words: word.text, isFamily: isFamily || index > 0)) }
        }
        for text in [errand.ask] + errand.notes { learnNames(in: text, isAsk: true) }
    }

    /// What's new on a page joins the key, before any of it is shown.
    mutating func learn(_ texts: [String]) {
        note(texts)
        for text in texts { learnNames(in: text) }
        // A made-up name that stands here for real: that one gets another.
        for word in Set(texts.flatMap(\.words).filter(\.isLetters).map(\.folded)) where table.pair(made: [word]) != nil && table.pair(real: [word]) == nil {
            add(People.Name(words: word.capitalized, isFamily: false))
        }
        for word in texts.flatMap(\.words) where word.isLetters { learnJoined(word) }
    }

    private mutating func note(_ texts: [String]) {
        for word in texts.flatMap(\.words) where word.isLetters {
            seen.insert(word.folded)
            if !word.isCapitalized { small.insert(word.folded) }
        }
    }

    private mutating func learnNames(in text: String, isAsk: Bool = false) {
        let names = People.names(in: text, isAsk: isAsk, isKnown: { table.pair(real: [$0]) != nil }, isOwn: own.contains, isSmall: small.contains)
        for name in names.sorted(by: { $0.words < $1.words }) { add(name) }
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

    private mutating func add(_ name: People.Name) {
        guard table.pair(real: Table.key(name.words)) == nil else { return }
        let made = Invented.name(isFamily: name.isFamily, by: &draw) { [seen, table] name in
            seen.contains(name) || table.pair(made: [name]) != nil || table.pairs.contains { $0.kind == .name && $0.real.count > 2 && name.contains($0.real.folded) }
        }
        table.add(Pair(kind: .name, real: name.words, made: made, isOrdinary: name.words.folded.count < 3 || Lexicon.isOrdinary(name.words.folded)))
    }

    /// Whether a made-up detail is somebody's real one here too, so that it says nothing where it's found.
    func standsForReal(_ made: String) -> Bool { table.pair(real: Table.key(made)) != nil }

    // MARK: - Towards Claude

    func shown(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { shown(piece: String($0)) }.joined(separator: "\n")
    }

    private func shown(piece: String) -> String {
        table.swap(piece, to: .made) { pair, words, at in
            guard pair.isOrdinary else { return .yes }
            return sureness(of: pair, words, at, in: piece)
        }
    }

    /// Whether an ordinary word stands for the person called by it here.
    private func sureness(of pair: Pair, _ words: [Word], _ at: Range<Int>, in text: String) -> Table.Sureness {
        let first = words[at.lowerBound], last = words[at.upperBound - 1]
        func isName(_ index: Int, beside other: Int) -> Bool {
            words.indices.contains(index) && table.pair(real: [words[index].folded]) != nil && Table.isJoined(words[min(index, other)...max(index, other)], in: text)
        }
        let isBeside = isName(at.lowerBound - 1, beside: at.lowerBound) || isName(at.upperBound, beside: at.upperBound - 1)
        let before = text[..<first.range.lowerBound].last, after = text[last.range.upperBound...].first
        // Joined by a dot, an underscore or an at sign, it's a handle: "will.banks", "@will".
        let isHandle = [before, after].contains { $0.map { "._@/".contains($0) } == true } && text[last.range.upperBound...].first { !".".contains($0) }?.isWhitespace != true
        guard first.isCapitalized else { return isBeside || isHandle && before != "." ? .yes : .no }
        if isBeside || isHandle || at.count == words.count(where: \.isLetters) { return .yes }
        if Lexicon.names(in: text).people.contains(first.folded) { return .yes }
        let mark = text[..<first.range.lowerBound].last { !$0.isWhitespace }
        let begins = mark == nil || ".!?:".contains(mark!)
        // "Will, are you coming?", "Will: see you there".
        if begins { return after == "," || after == ":" ? .yes : .unsure }
        // In a line where every word has a capital, one more says nothing.
        let others = words.indices.filter { !at.contains($0) && words[$0].isLetters && words[$0].text.count > 3 }
        return !others.isEmpty && others.allSatisfy { words[$0].isCapitalized } ? .unsure : .yes
    }
}
