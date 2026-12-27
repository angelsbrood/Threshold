import CryptoKit
import Foundation

/// What the approval sheet shows beside the commitment and whose details go (milestone 9, stepping in; the planner,
/// 2026-12-25): what went with the site's forms on the way that its last page doesn't repeat, what the site wants agreed
/// to, and that the form was sent once already.
///
/// The lines hold the person's own words, so no record keeps them: the release signs `digest`, which the phone makes from
/// what it showed, and the record holds that alone. `salt` is new for each ask and goes in the ask and nowhere else, so
/// nobody can try short answers against a digest that was kept.
public struct SheetLines: Sendable, Hashable, Codable {
    /// An answer the site has that its last page doesn't show.
    public struct Entered: Sendable, Hashable, Codable {
        /// Whose the answer is. One that isn't known here was still sent, so a sheet shows it as it shows the site's own.
        public struct Source: RawRepresentable, Sendable, Hashable, Codable {
            public var rawValue: String

            public init(rawValue: String) { self.rawValue = rawValue }

            /// The person's words: the ask, or an answer to a question of the site's.
            public static let said = Source(rawValue: "said")
            public static let note = Source(rawValue: "note")
            /// The person's agent's, or home's: nothing the person said or wrote says it in those words.
            public static let chosen = Source(rawValue: "chosen")
            /// The site had it set, nobody touched it, and it went with the form.
            public static let site = Source(rawValue: "site")
            /// The same, where nobody asked for it, or nobody knows: at the top of the sheet.
            public static let unasked = Source(rawValue: "unasked")
            /// The site had something set that nobody asked for, and home took it out (`Entered.was`).
            public static let takenOut = Source(rawValue: "taken-out")
            /// The same on the last page, where what came out had a price and no amount there changed with it.
            public static let takenOutSameTotal = Source(rawValue: "taken-out-same-total")
            /// A line of the site's own on its last page, such as a price, that's another since home put something else there right (`Entered.was`).
            public static let changed = Source(rawValue: "changed")
            /// Home took it out: the line says what the site had.
            public var isTakenOut: Bool { self == .takenOut || self == .takenOutSameTotal }
            /// Whether the line says what was there before.
            public var saysBefore: Bool { isTakenOut || self == .changed }
            /// At the top of the sheet, before anything else.
            public var standsFirst: Bool { self == .unasked || self == .takenOutSameTotal || self == .changed }

            /// Whether it's the person's side's: anything else stands under the site's heading.
            public var isOurs: Bool { [.said, .note, .chosen].contains(self) }
        }

        /// The site's question and what went in, in the words the site knows it by.
        public var question: String
        public var answer: String
        public var source: Source
        /// What was there before home took it out, or put something else right; nil for any other line.
        public var was: String?

        public init(_ question: String, _ answer: String, _ source: Source, was: String? = nil) {
            (self.question, self.answer, self.source, self.was) = (SheetLines.oneLine(question), SheetLines.oneLine(answer), source, was.map(SheetLines.oneLine))
        }

        /// Every word it shows.
        var words: [String] { [question, answer] + (was.map { [$0] } ?? []) }
    }

    /// What the site wants agreed to, in its own words and whole: never agreed to beforehand.
    public struct Agreement: Sendable, Hashable, Codable {
        public var words: String

        public init(_ sentence: String) { words = SheetLines.oneLine(sentence) }

        /// Its words in pieces a screen can draw, however many there are: each ends with a sentence, or with a word where a
        /// sentence is longer than `most` characters. One after the other they're the words, to the letter.
        public func pieces(of most: Int = 500) -> [String] {
            var ends: [String.Index] = []
            words.enumerateSubstrings(in: words.startIndex..., options: [.bySentences, .substringNotRequired]) { _, _, whole, _ in ends.append(whole.upperBound) }
            var pieces: [String] = [], start = words.startIndex
            while let limit = words.index(start, offsetBy: most, limitedBy: words.endIndex), limit < words.endIndex {
                let end = ends.last { $0 > start && $0 <= limit } ?? words[start..<limit].lastIndex(of: " ").map(words.index(after:)) ?? limit
                pieces.append(String(words[start..<end]))
                start = end
            }
            return pieces + [String(words[start...])]
        }
    }

    public var entered: [Entered]
    public var agreements: [Agreement]
    /// The form was sent before, and home can't tell whether the site took it.
    public var isAgain: Bool
    public private(set) var salt: Data

    /// The most lines of the person's side and of agreements, and the longest a line's question or answer may be: shown whole or not
    /// asked for at all. The site's own aren't counted, since how many it sets says nothing of the ask: they stand below, every one
    /// (the planner, 2026-12-26). `heaviest` holds for them all.
    public static let mostEntered = 20, mostAgreements = 3, longest = 300
    /// The most characters there may be to agree to, in all: what a page may hold that home reads. Nobody's asked to agree to more.
    public static let longestAgreed = 12_000
    /// The most the lines may weigh as they're sent, so an ask with them always fits a frame of the link's, whatever the letters.
    static let heaviest = 48 * 1024

    public init(entered: [Entered] = [], agreements: [Agreement] = [], isAgain: Bool = false) {
        (self.entered, self.agreements, self.isAgain) = (entered, agreements, isAgain)
        salt = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    /// These with `lines` after them, and what stands first before anything else.
    public func adding(_ lines: [Entered]) -> SheetLines {
        var all = self
        all.entered += lines
        all.entered = all.entered.filter(\.source.standsFirst) + all.entered.filter { !$0.source.standsFirst }
        return all
    }

    /// Words of a site's or the person's as a sheet shows them: on one line, with no mark that reorders it (`String.settled`).
    /// Words with no letter and no number anybody could see are none (`String.hasWords`).
    public static func oneLine(_ words: String) -> String {
        words.hasWords ? words.settled().split(whereSeparator: \.isWhitespace).joined(separator: " ") : ""
    }

    /// Whether there's nothing to show.
    public var isEmpty: Bool { entered.isEmpty && agreements.isEmpty && !isAgain }

    /// Whether a sheet can show all of it, each line whole.
    public var isShowable: Bool {
        !isEmpty && salt.count == 32 && entered.count { $0.source.isOurs } <= Self.mostEntered && agreements.count <= Self.mostAgreements
            && entered.allSatisfy { line in (line.was != nil) == line.source.saysBefore && line.words.allSatisfy { !$0.isEmpty && $0.count <= Self.longest && $0 == Self.oneLine($0) } }
            && agreements.allSatisfy { !$0.words.isEmpty && $0.words == Self.oneLine($0.words) } && agreements.map(\.words.count).reduce(0, +) <= Self.longestAgreed
            && (try? JSONEncoder().encode(self).count).map { $0 <= Self.heaviest } == true
    }

    /// How many things the site had set, where any of them names an amount of money: a sheet says so beside its approve button, which is in
    /// reach before their lines have been on the screen (the planner, 2026-12-26). All of them count, since that's what it says. Nil
    /// where none names one.
    public var setWithAPrice: Int? {
        let sites = entered.filter { !$0.source.isOurs && !$0.source.saysBefore }
        return sites.contains { Self.namesMoney("\($0.question) \($0.answer)") } ? sites.count : nil
    }

    /// Whether `words` hold an amount of money, by how Unicode and the currencies' standard write one, whatever the words: a number with
    /// a currency's sign, or beside a currency's code.
    public static func namesMoney(_ words: String) -> Bool {
        let parts = words.matches(of: /\p{L}+|\p{N}+/).map { String($0.output) }, isNumber = { (part: String) in part.first?.isNumber == true }
        if words.unicodeScalars.contains(where: { $0.properties.generalCategory == .currencySymbol }) { return parts.contains(where: isNumber) }
        let isCode = Set(Locale.commonISOCurrencyCodes).contains
        return zip(parts, parts.dropFirst()).contains { isCode($0) && isNumber($1) || isNumber($0) && isCode($1) }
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
        // What came out has one text more, which its source tells of before it comes.
        for line in entered { ([line.question, line.answer, line.source.rawValue] + (line.source.saysBefore ? [line.was ?? ""] : [])).forEach(text) }
        number(agreements.count)
        for agreement in agreements { text(agreement.words) }
        bytes.append(isAgain ? 1 : 0)
        return Data(SHA256.hash(data: bytes))
    }
}
