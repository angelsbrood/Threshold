import Foundation
@testable import Mask
import Testing

/// A draw that gives the same names each time it's started with the same number.
struct Seeded: RandomNumberGenerator, Sendable {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 &+ 1 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// People nobody is, for the pages. Some have ordinary words for names, some names that aren't English,
/// some have two parts, some share a surname with another.
enum Folk {
    static let given = ["Hettie", "Henrietta", "Tom", "Priya", "Will", "Grace", "Osei", "Siobhán", "Jo", "Xanthe", "Dana", "Mei", "Lars", "Rose", "Amara", "Bjørn", "Ines", "Mark", "Yusuf", "Bartholomew", "Al", "Zoë", "Nkechi", "Dmitri", "Faith"]
    static let family = ["Marlowe", "Banks", "Okonkwo", "O'Brien", "van der Berg", "Oyelaran-Smith", "Raman", "Field", "Lindqvist", "Watanabe", "García", "Baxter", "Ng", "Fairweather", "Kowalczyk", "Marsh", "Haddad", "Price", "Jones", "Petrov"]

    static func people(_ count: Int, _ draw: inout Seeded) -> [(given: String, family: String)] {
        var people: [(String, String)] = []
        while people.count < count {
            let one = (given.randomElement(using: &draw)!, family.randomElement(using: &draw)!)
            if !people.contains(where: { $0 == one }) { people.append(one) }
        }
        return people
    }
}

/// Letters and digits alone, small and without accents: a real detail is looked for in this, so nothing
/// it's written with can hide it.
func bare(_ text: String) -> String { String(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased().filter { $0.isLetter || $0.isNumber }) }

extension String {
    /// Whether a real detail stands in it in any way: within what stands together, or over as many words
    /// as it has itself.
    func holds(_ secret: String) -> Bool {
        let parts = split(whereSeparator: \.isWhitespace).map { bare(String($0)) }, count = secret.split(separator: " ").count
        return parts.indices.contains { parts[$0..<min($0 + count, parts.count)].joined().contains(bare(secret)) }
    }
}

extension Page {
    /// Everything of it Claude would get.
    var told: [String] { [title] + lines.flatMap { [$0.words, $0.question, $0.holds].compactMap(\.self) } }
}
