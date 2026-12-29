import Mask

/// A mask that says at home which of Claude's cases the person's own words speak of, and hides what was picked by that.
public protocol PickMasking: Masking {
    /// For each of `words`, the person's own ask, answers and notes: whether it says that `thing` would be wrong for them, by one of `cases`, which
    /// Claude gave, or by one that home finds without them, such as two days that don't go together. `unsure` where only the person can say.
    func matched(_ words: [String], among cases: [String], for thing: String) async throws -> [Match]
    /// `block`, a thing by its name first and with what the page says of it, has been picked from among `others`: from here on no page may tell
    /// Claude which it was.
    func picked(_ block: [Line], among others: [[Line]]) async
}

/// How home came to pick one of the things Claude named, for the record alone.
public struct HomePick: Sendable, Codable, Equatable {
    /// One of the person's sentences, and the case it speaks of; nil where home wasn't sure.
    public struct Word: Sendable, Codable, Equatable { public var note: String, wrongFor: String? }
    public struct Thing: Sendable, Codable, Equatable {
        public var words: String, wrongFor: [String]
        /// The heading it stands under, where that isn't its name already.
        public var under: String?
        /// Nil for one that wasn't looked at, since one before it was right.
        public var against: [Word]?
        var isWrong: Bool { against?.contains { $0.wrongFor != nil } == true }
        var suits: Bool { against?.isEmpty == true }
    }
    public var things: [Thing]
    public var taken: Int?
    /// Whether the person was asked.
    public var wasAsked = false
}

extension Page {
    /// `line` with what the page says of it, its name first: what stands after it, up to the next thing there is to act on. Where others are
    /// called the same, as "Add to basket" under each dish, it's what stands before it, from the one before on.
    func block(of line: Line) -> [Line] {
        guard let at = lines.firstIndex(of: line) else { return [line] }
        let alike = lines.indices.filter { lines[$0].kind == line.kind && lines[$0].words == line.words }
        guard line.kind != .choice, alike.count > 1, let place = alike.firstIndex(of: at) else { return [line] + lines[(at + 1)...].prefix { $0.kind == .text } }
        let before = zip(alike, alike.dropFirst()).map { lines[($0 + 1)..<$1] }
        // Either each has a heading of its own, or a heading stands over several.
        let isHeaded = before.allSatisfy { $0.contains { $0.kind == .heading } }
        func own(_ lines: ArraySlice<Line>) -> [Line] {
            let from = lines.lastIndex { $0.kind == .heading }.map { isHeaded ? $0 : $0 + 1 } ?? lines.startIndex
            return lines[from...].filter { [.heading, .text, .link].contains($0.kind) && !$0.words.isEmpty }
        }
        // Before the first one stands the rest of the page too, so it gets as much as the second.
        let its = place > 0 ? own(before[place - 1]) : isHeaded ? own(lines[..<at]) : own(lines[..<at]).suffix(own(before[0]).count)
        return its + [line]
    }

    /// What stands over `line`, such as the day over its times.
    func heading(over line: Line) -> String? { lines.firstIndex(of: line).flatMap { at in lines[..<at].last { $0.kind == .heading }?.said } }

    /// `line` by its name, where it's only called "Add to basket".
    func named(_ line: Line) -> Line { var named = line; named.words = block(of: line)[0].words; return named }
}
