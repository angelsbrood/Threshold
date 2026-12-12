import Foundation

/// A row of words read from an endpoint's own records (milestone 7, decision 4): the
/// endpoint's own label and its value, never a model's words or a page's text. An answer's
/// facts are rows of this kind.
public struct TypedRow: Sendable, Equatable, Hashable, Codable {
    public var label: String
    public var value: String

    /// A label or value longer than `Answer.textLimit` bytes is cut to its beginning.
    public init(label: String, value: String) {
        self.label = Answer.cut(label)
        self.value = Answer.cut(value)
    }
}

/// What a task found out (milestone 7, B4): an answer kind's result, read from the endpoint's
/// records of the page the judge found it on. Nothing is committed, nothing released, and
/// nothing asked of Face ID: the card shows the rows.
public struct Answer: Sendable, Equatable, Codable {
    /// Its kind, whose descriptor gives the phone its words.
    public var kind: Commitment.Kind
    /// The endpoint it was read from.
    public var host: String
    /// What the page it was found on is about, by the endpoint's own name for it: "Direct debit".
    public var subject: String
    /// Each fact the page showed, under the endpoint's own label.
    public var rows: [TypedRow]

    /// The first `rowLimit` rows, and a subject cut to `textLimit` bytes: with the rows' own
    /// cuts, the largest answer is a few KiB, and a card with three agents' longest briefs and
    /// one stays under the link's frame cap.
    public init(kind: Commitment.Kind, host: String, subject: String, rows: [TypedRow]) {
        self.kind = kind
        self.host = host
        self.subject = Self.cut(subject)
        self.rows = Array(rows.prefix(Self.rowLimit))
    }

    /// The most rows an answer keeps.
    public static let rowLimit = 12
    /// The most UTF-8 bytes a subject, a row's label or a row's value keeps.
    public static let textLimit = 240

    static func cut(_ text: String) -> String {
        var cut = Substring(text)
        while cut.utf8.count > textLimit { cut = cut.dropLast() }
        return String(cut)
    }

    /// A report's words: what it's about and how many rows, never a row's value.
    public var description: String {
        "\(subject), \(rows.count) \(rows.count == 1 ? "row" : "rows") from \(host)"
    }
}
