import CryptoKit
import Foundation

/// What the approval sheet shows beside the commitment and whose details go (milestone 9, stepping in; the planner,
/// 2026-12-25): what home put in the site's forms on the way that its last page doesn't repeat, what the site wants agreed
/// to, and that the form was sent once already.
///
/// The lines hold the person's own words, so no record keeps them: the release signs `digest`, which the phone makes from
/// what it showed, and the record holds that alone. `salt` is new for each ask and goes in the ask and nowhere else, so
/// nobody can try short answers against a digest that was kept.
public struct SheetLines: Sendable, Hashable, Codable {
    /// An answer the site has that its last page doesn't show.
    public struct Entered: Sendable, Hashable, Codable {
        /// Where the answer came from.
        public enum Source: String, Sendable, Codable, CaseIterable {
            /// The person's words: the ask, or an answer to a question of the site's.
            case said
            case note
        }

        /// The site's question and what went in, in the words the site knows it by.
        public var question: String
        public var answer: String
        public var source: Source

        public init(_ question: String, _ answer: String, _ source: Source) {
            (self.question, self.answer, self.source) = (SheetLines.oneLine(question), SheetLines.oneLine(answer), source)
        }
    }

    /// What the site wants agreed to, in its own words: never agreed to beforehand.
    public struct Agreement: Sendable, Hashable, Codable {
        /// The site's sentence, whole, or its start where it's longer than a sheet can show.
        public var words: String
        /// How many characters it has on the site's page.
        public var length: Int
        /// The most of it a sheet shows.
        public static let most = 600

        public init(_ sentence: String) {
            let line = SheetLines.oneLine(sentence)
            (words, length) = (String(line.prefix(Self.most)), line.count)
        }

        /// Whether the sheet shows all of it. Where it doesn't, the sheet says how much it does.
        public var isWhole: Bool { words.count == length }
    }

    public var entered: [Entered]
    public var agreements: [Agreement]
    /// The form was sent before, and home can't tell whether the site took it.
    public var isAgain: Bool
    public private(set) var salt: Data

    /// The most lines of each kind, and the longest a line's question or answer may be: shown whole or not asked for at all.
    public static let mostEntered = 20, mostAgreements = 3, longest = 300

    public init(entered: [Entered] = [], agreements: [Agreement] = [], isAgain: Bool = false) {
        (self.entered, self.agreements, self.isAgain) = (entered, agreements, isAgain)
        salt = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    /// Words of a site's or the person's as a sheet shows them: on one line, with no mark that reorders it (`String.settled`).
    public static func oneLine(_ words: String) -> String { words.settled().split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// Whether there's nothing to show.
    public var isEmpty: Bool { entered.isEmpty && agreements.isEmpty && !isAgain }

    /// Whether a sheet can show all of it, each line whole or saying how much of it there is.
    public var isShowable: Bool {
        !isEmpty && salt.count == 32 && entered.count <= Self.mostEntered && agreements.count <= Self.mostAgreements
            && entered.allSatisfy { line in [line.question, line.answer].allSatisfy { !$0.isEmpty && $0.count <= Self.longest && $0 == Self.oneLine($0) } }
            && agreements.allSatisfy { !$0.words.allSatisfy(\.isWhitespace) && $0.words == $0.words.settled() && $0.words.count == min($0.length, Agreement.most) }
    }

    /// What the release signs of it: over the salt, then each line in order, each list after its count and each text after
    /// its length, both big-endian `UInt32`s.
    public var digest: Data {
        var bytes = Data("threshold-sheet/1".utf8) + [0]
        func number(_ value: Int) { withUnsafeBytes(of: UInt32(clamping: value).bigEndian) { bytes.append(contentsOf: $0) } }
        func text(_ words: String) { number(words.utf8.count); bytes.append(contentsOf: words.utf8) }
        number(salt.count)
        bytes.append(salt)
        number(entered.count)
        for line in entered { [line.question, line.answer, line.source.rawValue].forEach(text) }
        number(agreements.count)
        for agreement in agreements { text(agreement.words); number(agreement.length) }
        bytes.append(isAgain ? 1 : 0)
        return Data(SHA256.hash(data: bytes))
    }
}
