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

/// What a task found out (milestone 7, B4): an answer's result, read from the endpoint's records
/// of the page the judge found it on. Nothing is committed, nothing released, and nothing asked
/// of Face ID: the card shows its facts.
///
/// Since dialect 5 (milestone 9, A1) it is the endpoint's host, what the page is about, and the
/// facts the page showed, each under the endpoint's own label with the site's origin, and no
/// kind. JSON: `{"host", "subject", "facts"}`, any other key refused; an answer kept from
/// before, with its kind and rows, reads as the same facts, each row's value as a text.
public struct Answer: Sendable, Equatable, Codable {
    /// The endpoint it was read from.
    public var host: String
    /// What the page it was found on is about, by the endpoint's own name for it: "Direct debit".
    public var subject: String
    /// Each fact the page showed, under the endpoint's own label: the site's, never released.
    public var facts: [Fact]

    /// The first `rowLimit` facts, each with its label and words cut to `textLimit` bytes, and
    /// a subject cut too: the largest answer is a few KiB, and a card with three agents' longest
    /// briefs and one stays under the link's frame cap.
    public init(host: String, subject: String, facts: [Fact]) {
        self.host = host
        self.subject = Self.cut(subject)
        self.facts = facts.prefix(Self.rowLimit).map { $0.cut(to: Self.textLimit) }
    }

    /// Transitional (until C2 and A5): an answer from rows of words, each a text fact of the site's.
    public init(kind: Commitment.Kind = .answer, host: String, subject: String, rows: [TypedRow]) {
        self.init(host: host, subject: subject, facts: rows.map { Fact($0.label, .text($0.value), origin: .site) })
    }

    /// Transitional (until C2 and A5): the answer's kind, whose descriptor gives the phone its
    /// words. An answer has no other.
    public var kind: Commitment.Kind { .answer }

    /// Transitional (until C2 and A5): each fact as a row of words, its value as a report shows it.
    public var rows: [TypedRow] {
        facts.map { TypedRow(label: $0.label, value: $0.value.shown) }
    }

    /// The most facts an answer keeps.
    public static let rowLimit = 12
    /// The most UTF-8 bytes a subject, a fact's label or a fact's words keep.
    public static let textLimit = 240

    static func cut(_ text: String) -> String {
        var cut = Substring(text)
        while cut.utf8.count > textLimit { cut = cut.dropLast() }
        return String(cut)
    }

    /// A report's words: what it's about and how many facts, never a fact's value.
    public var description: String {
        "\(subject), \(facts.count) \(facts.count == 1 ? "row" : "rows") from \(host)"
    }

    // MARK: Coding

    private static let keys: Set<String> = ["host", "subject", "facts"]

    private struct Kept: Decodable {
        var host: String
        var subject: String
        var rows: [TypedRow]
    }

    public init(from decoder: any Decoder) throws {
        if try decoder.container(keyedBy: AnyKey.self).contains(AnyKey("facts")) {
            let container = try Strict.container(decoder, known: Self.keys)
            let facts = try container.decode([Fact].self, forKey: AnyKey("facts"))
            if let index = facts.firstIndex(where: { $0.origin != .site }) {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath + [AnyKey("facts")],
                                                        debugDescription: "facts[\(index)] isn't the site's: an answer holds only what the site showed"))
            }
            self.init(host: try container.decode(String.self, forKey: AnyKey("host")), subject: try container.decode(String.self, forKey: AnyKey("subject")),
                      facts: facts)
            return
        }
        let kept = try Kept(from: decoder)
        self.init(host: kept.host, subject: kept.subject, rows: kept.rows)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        try container.encode(host, forKey: AnyKey("host"))
        try container.encode(subject, forKey: AnyKey("subject"))
        try container.encode(facts, forKey: AnyKey("facts"))
    }
}
