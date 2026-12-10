import Fields
import Foundation
import Local
import Providers

/// Additions (RESEARCH-M5 section 7.3's secondary metric): what a brief says that its task
/// doesn't state or entail. Each of the brief's sentences is checked against the task, except
/// those that are only the spec's steps (find it, add it to the cart, go to checkout, stop
/// there), which every brief carries whatever its task says.
public protocol AdditionCheck: Sendable {
    var name: String { get }
    /// For each sentence, the probability that `task`, with the person's `notes` the brief was
    /// written from, states or entails it.
    func check(task: String, notes: [String], sentences: [String]) async throws -> [Double]
}

extension AdditionCheck {
    /// A brief written from its task alone.
    public func check(task: String, sentences: [String]) async throws -> [Double] {
        try await check(task: task, notes: [], sentences: sentences)
    }
}

public enum Additions {
    /// The brief's sentences, as written, the steps-only ones left out. A sentence ends at a
    /// full stop, question or exclamation mark before a space, or at a line's end; a list's
    /// marks are dropped.
    /// `kind` is what the brief's task commits to: a booking's or a message's steps are its
    /// own (milestone 6 breadth, item 6).
    public static func sentences(_ brief: String, kind: Commitment.Kind = .order) -> [String] {
        var sentences: [String] = []
        func add(_ piece: String) {
            let sentence = piece.trimmingCharacters(in: .whitespaces)
            if !sentence.isEmpty, !stepsOnly(sentence, kind) { sentences.append(sentence) }
        }
        for whole in brief.split(whereSeparator: \.isNewline) {
            // A list's mark, a bullet or a number, isn't a sentence.
            var line = whole.trimmingCharacters(in: .whitespaces)
            while let first = line.first, "-*•".contains(first) { line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces) }
            if let marker = line.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) { line.removeSubrange(marker) }
            var current = ""
            var previous: Character?
            for character in line {
                if character.isWhitespace, let previous, ".!?".contains(previous) {
                    add(current)
                    current = ""
                } else {
                    current.append(character)
                }
                previous = character
            }
            add(current)
        }
        return sentences
    }

    /// The words a sentence that's only the spec's steps is made of.
    static let stepWords: Set<String> = [
        "find", "it", "them", "the", "a", "an", "item", "items", "add", "to", "your", "cart", "basket", "and", "then", "go", "proceed",
        "continue", "head", "checkout", "check", "out", "stop", "there", "at", "do", "not", "dont", "don", "t", "place", "order", "pay",
        "complete", "purchase", "wait", "before", "for", "approval", "this", "that", "page",
    ]

    /// Words that carry nothing of their own, for the stand-in.
    static let common: Set<String> = [
        "a", "an", "the", "in", "of", "with", "for", "and", "or", "to", "at", "on", "by", "is", "be", "it", "its", "that", "this", "size",
        "sizes", "no", "more", "than", "under", "up", "less", "each", "one", "please", "buy", "get", "look", "should", "must", "any",
    ]

    /// A text's words, folded as L1 folds them.
    static func words(_ text: String) -> [String] {
        Normalized.normalize(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// The words a booking's or a message's steps add to the shop's: choosing a free time and
    /// going on to the review page; opening the conversation, writing the message and going on to
    /// review it; the person approving on their phone.
    static let kindStepWords: [Commitment.Kind: Set<String>] = [
        .booking: ["choose", "pick", "free", "first", "time", "slot", "fits", "on", "review", "book", "booking", "confirm", "approve", "approves",
                   "person", "phone", "their", "they"],
        .message: ["open", "conversation", "thread", "write", "type", "message", "on", "review", "send", "sending", "approve", "approves",
                   "person", "phone", "their", "they"],
    ]

    static func stepsOnly(_ sentence: String, _ kind: Commitment.Kind = .order) -> Bool {
        let steps = stepWords.union(kindStepWords[kind] ?? [])
        return words(sentence).allSatisfy(steps.contains)
    }
}

/// The additions' stand-in: a sentence is the task's when each of its words beyond the steps'
/// and the common ones is in the task or its notes (a plural as its singular). It can't see a
/// paraphrase.
public struct ScriptedAdditionCheck: AdditionCheck {
    /// What the briefs it reads commit to: a booking's or a message's steps are its own
    /// (milestone 6 breadth, item 6).
    public var kind: Commitment.Kind

    public init(kind: Commitment.Kind = .order) {
        self.kind = kind
    }

    public var name: String { "words" }

    public func check(task: String, notes: [String], sentences: [String]) async throws -> [Double] {
        let given = Set(([task] + notes).flatMap(Additions.words))
        func known(_ word: String) -> Bool {
            given.contains(word) || (word.hasSuffix("s") && given.contains(String(word.dropLast()))) || given.contains(word + "s")
        }
        return sentences.map { sentence in
            Additions.words(sentence).filter { !Additions.stepWords.contains($0) && !(Additions.kindStepWords[kind]?.contains($0) ?? false) && !Additions.common.contains($0) }
                .allSatisfy(known) ? 1 : 0
        }
    }
}

extension OMLXAdditionCheck: AdditionCheck {}
