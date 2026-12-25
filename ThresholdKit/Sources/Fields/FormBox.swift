/// One thing a site's form asks (milestone 9, stepping in; the planner, 2026-12-25): the site's own words for it and
/// the kind of its box, by the page's structure alone. It never says what the box holds.
public struct FormBox: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case words, number, day, time
        /// One box to tick.
        case tick
        /// One of the site's own answers: a menu, or a group of round buttons.
        case list
    }

    public var question: String
    public var kind: Kind
    /// The site's answers, in its order; empty but for a list.
    public var answers: [String]
    public var isRequired: Bool

    public init(_ question: String, _ kind: Kind, answers: [String] = [], isRequired: Bool = false) {
        self.question = question
        self.kind = kind
        self.answers = answers
        self.isRequired = isRequired
    }
}

/// What goes in a box.
public enum BoxValue: Sendable, Equatable {
    /// As the box holds it: words, a number ("340"), a day ("2026-12-28") or a time ("09:30").
    case text(String)
    case tick
    /// One of a list's answers, by its place.
    case answer(Int)
}
