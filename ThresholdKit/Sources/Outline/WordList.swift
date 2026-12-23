import CryptoKit
import Foundation

/// A committed word list (DESIGN-Outline, section 3): one word per line, a word's number its line.
/// Only words on it ever reach an agent through an outline. It's changed only with the person's
/// yes, and its hash is part of a run's configuration.
public struct WordList: Sendable {
    /// Which list: an outline names its list by this, never by text.
    public enum ID: UInt8, Codable, Hashable, Sendable, CaseIterable {
        /// A small list for tests and probes, never a run's.
        case probe = 0
        /// List A: interface words.
        case interface = 1
        /// List B: list A and the words bookings share. Retired for runs (milestone 9, C3); kept
        /// for the probes that measured it and its pin.
        case booking = 2
        /// A run's list (milestone 9, C3; decision 9): list A, then the words of the brief as it
        /// was sent to the agent in this run, numbered after list A. Made per run, never committed.
        case run = 3
    }

    public struct Refusal: Error, CustomStringConvertible, Equatable {
        public var description: String
    }

    public let id: ID
    /// The words, in order: word `n` is `words[n - 1]`.
    public let words: [String]
    /// The text's SHA-256, in hex: what a renderer checks the list it was given by.
    public let sha256: String
    private let numbers: [String: UInt16]

    /// The most words a list may hold: a number is a `UInt16`, and 0 is never one.
    public static let most = Int(UInt16.max)

    /// Reads a list: one word per line, each lower case letters and apostrophes, at least two
    /// letters long except "a" and "i", none twice. A blank last line is allowed.
    public init(id: ID, text: String) throws {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        guard !lines.isEmpty, lines.count <= Self.most else { throw Refusal(description: "a list holds 1 to \(Self.most) words, not \(lines.count)") }
        var numbers: [String: UInt16] = [:]
        for (index, word) in lines.enumerated() {
            guard Self.isWord(word) else { throw Refusal(description: "line \(index + 1) isn't one lower-case word") }
            guard numbers[word] == nil else { throw Refusal(description: "line \(index + 1) repeats a word") }
            numbers[word] = UInt16(index + 1)
        }
        self.id = id
        words = lines
        self.numbers = numbers
        sha256 = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func isWord(_ word: String) -> Bool {
        guard !word.isEmpty, word.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || $0 == "'" }),
              word.first != "'", word.last != "'" else { return false }
        return word.count >= 2 || word == "a" || word == "i"
    }

    /// A run's list (milestone 9, C3; decision 9, the person's: option (a)): list A's words at
    /// their numbers, then each word of `brief`, the brief as sent to the agent, in the order it
    /// first comes, that list A doesn't hold. A word is read as a label's are: lower case, letters
    /// and apostrophes, two letters at least but "a" and "i"; a run holding a digit is never one,
    /// so no digit reaches an outline. Nothing new crosses: the agent already holds the brief.
    /// `without`: words of the brief it doesn't take, for what they'd say beside a person's own page
    /// (the planner, 2026-12-23). List A's words stay whatever it names.
    public static func run(brief: String, without: Set<String> = []) -> WordList {
        let interface = WordList.interface
        var words = interface.words
        var seen = Set(words)
        for run in runs(brief) where isWord(run) && !without.contains(run) && seen.insert(run).inserted && words.count < most {
            words.append(run)
        }
        return (try? WordList(id: .run, text: words.joined(separator: "\n") + "\n")) ?? interface
    }

    /// The word numbered `number`, or nil for none.
    public func word(_ number: UInt16) -> String? {
        let index = Int(number) - 1
        return words.indices.contains(index) ? words[index] : nil
    }

    /// The number of `word` as `tokens` reads it, or nil when it's not on the list.
    public func number(_ word: String) -> UInt16? {
        numbers[word]
    }

    /// A label's tokens (DESIGN-Outline, 3.1): lower case; runs of letters, digits and
    /// apostrophes; a run holding a digit, a one-letter run other than "a" or "i", or a word not
    /// on the list is unlisted, and a run of unlisted words is one token. Text with something
    /// in it but no run (a symbol alone) is one unlisted token.
    public func tokens(_ text: String) -> [OutlineToken] {
        var tokens: [OutlineToken] = []
        func add(_ token: OutlineToken) {
            if token == .unlisted, tokens.last == .unlisted { return }
            tokens.append(token)
        }
        for run in Self.runs(text) {
            if let number = numbers[run], Self.isWord(run) { add(.word(number)) } else { add(.unlisted) }
        }
        if tokens.isEmpty, text.contains(where: { !$0.isWhitespace }) { tokens = [.unlisted] }
        return tokens
    }

    /// The runs of letters, digits and apostrophes in `text`, lower case, apostrophes at either
    /// end taken off; a curly apostrophe reads as a straight one.
    public static func runs(_ text: String) -> [String] {
        var runs: [String] = []
        var current = ""
        func close() {
            let trimmed = current.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            if !trimmed.isEmpty { runs.append(trimmed) }
            current = ""
        }
        for character in text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'") {
            if character.isLetter || character.isNumber || character == "'" { current.append(character) } else { close() }
        }
        close()
        return runs
    }

    /// A label as the renderer draws it: listed words, "▢" for an unlisted run, the first word
    /// capitalised, and "i" always as "I".
    public func text(_ label: [OutlineToken]) -> String {
        var parts: [String] = []
        for token in label {
            switch token {
            case .word(let number):
                var word = word(number) ?? "▢"
                if word == "i" { word = "I" }
                if parts.isEmpty { word = word.prefix(1).uppercased() + word.dropFirst() }
                parts.append(word)
            case .unlisted:
                parts.append("▢")
            }
        }
        return parts.joined(separator: " ")
    }
}
