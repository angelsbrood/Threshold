import Foundation

/// What a task found out (milestone 7, B4): an answer's result, read from the endpoint's records
/// of the page the judge found it on. Nothing is committed, nothing released, and nothing asked
/// of Face ID: the card shows its facts.
///
/// It is the endpoint's host, what the page is about, and the facts the page showed (milestone 9),
/// each under the endpoint's own label with the site's origin. JSON: `{"host", "subject",
/// "facts"}`, any other key refused. A decoder that reads what an earlier version kept
/// (`CodingUserInfoKey.keptCommitments`) reads an answer of rows of words as the same facts, each
/// row's value as a text.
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
        self.subject = Self.cut(subject.settled())
        self.facts = facts.prefix(Self.rowLimit).map { $0.cut(to: Self.textLimit) }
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

    /// An answer as it was kept before its facts were typed: rows of words.
    private struct Kept: Decodable {
        struct Row: Decodable {
            var label: String
            var value: String
        }
        var host: String
        var subject: String
        var rows: [Row]
    }

    public init(from decoder: any Decoder) throws {
        if decoder.userInfo[.keptCommitments] as? Bool == true, try !decoder.container(keyedBy: AnyKey.self).contains(AnyKey("facts")) {
            let kept = try Kept(from: decoder)
            self.init(host: kept.host, subject: kept.subject, facts: kept.rows.map { Fact($0.label, .text($0.value), origin: .site) })
            return
        }
        let container = try Strict.container(decoder, known: Self.keys)
        let facts = try container.decode([Fact].self, forKey: AnyKey("facts"))
        if let index = facts.firstIndex(where: { $0.origin != .site }) {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath + [AnyKey("facts")],
                                                    debugDescription: "facts[\(index)] isn't the site's: an answer holds only what the site showed"))
        }
        self.init(host: try container.decode(String.self, forKey: AnyKey("host")), subject: try container.decode(String.self, forKey: AnyKey("subject")),
                  facts: facts)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        try container.encode(host, forKey: AnyKey("host"))
        try container.encode(subject, forKey: AnyKey("subject"))
        try container.encode(facts, forKey: AnyKey("facts"))
    }
}
