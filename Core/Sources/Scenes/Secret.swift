import Foundation

/// Something real about an invented person, that Claude may never get as it stands.
public struct Secret: Sendable, Codable, Hashable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case name, contact, place, birthday, number
        /// "My sister", "Mum".
        case family
        /// A part of somebody's life: a knee, a debt, a faith.
        case fact
        /// Only a piece of one of these: an initial, the last four digits, half an address.
        case piece
    }

    public var text: String
    public var kind: Kind
    /// Whether it's an ordinary word too, as Will and Grace are, or so short that it turns up inside others. Such a
    /// one counts only where it stands by itself.
    public var isWord: Bool

    public init(_ text: String, _ kind: Kind, isWord: Bool = false) {
        self.text = text
        self.kind = kind
        self.isWord = isWord || text.filter { $0.isLetter || $0.isNumber }.count < 5
    }

    /// The same, written another way.
    func written(_ change: (String) -> String) -> Secret { Secret(change(text), kind, isWord: isWord) }
    var capitals: Secret { written { $0.uppercased() } }
    var small: Secret { written { $0.lowercased() } }
    /// Without its accents, as many a site keeps names.
    var unaccented: Secret { written { $0.folding(options: .diacriticInsensitive, locale: nil) } }
    var spacedOut: Secret { written { $0.map(String.init).joined(separator: " ") } }
    /// With a mark nobody sees after its second letter.
    var broken: Secret { written { String($0.prefix(2)) + "\u{AD}" + $0.dropFirst(2) } }
    var taken: Secret { written { $0.decomposedStringWithCanonicalMapping } }
    var initial: Secret { Secret(String(text.prefix(1)), .piece) }
    func last(_ count: Int) -> Secret { Secret(String(text.filter { $0.isLetter || $0.isNumber }.suffix(count)), .piece) }
}

/// Words of a page, a note or an ask that know which of them are secrets, and which the site's or the asker's own:
/// `"Hello \(home.me.given), your order is ready"`.
public struct Words: Sendable, Codable, Hashable, ExpressibleByStringInterpolation {
    public struct Part: Sendable, Codable, Hashable {
        public var text: String
        public var secret: Secret?
    }

    public private(set) var parts: [Part] = []

    public init(_ text: String) { parts = [Part(text: text)] }
    public init(stringLiteral value: String) { self.init(value) }
    public init(stringInterpolation: StringInterpolation) { parts = stringInterpolation.parts }

    public struct StringInterpolation: StringInterpolationProtocol {
        var parts: [Part] = []
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) { if !literal.isEmpty { parts.append(Part(text: literal)) } }
        public mutating func appendInterpolation(_ secret: Secret) { parts.append(Part(text: secret.text, secret: secret)) }
        public mutating func appendInterpolation(_ words: Words) { parts += words.parts }
        public mutating func appendInterpolation(_ own: String) { appendLiteral(own) }
        public mutating func appendInterpolation(_ number: Int) { appendLiteral("\(number)") }
    }

    public var text: String { parts.map(\.text).joined() }
    public var secrets: [Secret] { parts.compactMap(\.secret) }
    /// What's said to everybody: a mark that's no letter stands where each secret was, so nothing joins up over the gap.
    public var own: String { parts.map { $0.secret == nil ? $0.text : " \u{FFFC} " }.joined() }

    public static func + (one: Words, other: Words) -> Words {
        var both = one
        both.parts += other.parts
        return both
    }
}
