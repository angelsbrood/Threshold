import Foundation

/// A page as text and structure (milestone 10): what a person could see on it, in its order. The same
/// type holds the real page and the one Claude is shown, so one can be held against the other.
public struct Page: Sendable, Equatable, Codable {
    public var title: String
    public var lines: [Line]

    public init(title: String, lines: [Line]) {
        self.title = title
        self.lines = lines
    }

    /// The line Claude named by `number`.
    public func line(_ number: Int) -> Line? { lines.first { $0.number == number } }
}

/// One thing on a page.
public struct Line: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case heading, text, link, button
        /// A box to write in.
        case box
        /// A box to tick.
        case tick
        /// One answer of several, in a list or by a round button.
        case choice
        case picture
    }

    public var kind: Kind
    /// Its words: a heading's, a link's, a box's label, an answer's.
    public var words: String
    /// The question an answer belongs to, and which answers belong together.
    public var question: String?
    public var group: Int?
    /// What a box holds now.
    public var holds: String?
    /// Whether it's ticked or chosen; nil for what can't be.
    public var isOn: Bool?
    /// What Claude names it by; nil for what can't be acted on. A shown page's alone.
    public var number: Int?
    /// Where it stands on the real page. Threshold's own, as is `asks`: neither is ever told.
    public var place: Int
    /// What the page itself says a box is for, by its `autocomplete` and its type.
    public var asks: [String]

    public init(_ kind: Kind, _ words: String, question: String? = nil, group: Int? = nil, holds: String? = nil, isOn: Bool? = nil, number: Int? = nil, place: Int, asks: [String] = []) {
        self.kind = kind
        self.words = words
        self.question = question
        self.group = group
        self.holds = holds
        self.isOn = isOn
        self.number = number
        self.place = place
        self.asks = asks
    }
}
