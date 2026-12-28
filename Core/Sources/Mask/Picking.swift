import Foundation

/// A local model that picks among numbered things, for what no lookup can know. It never writes a word that
/// is used: code reads its numbers, and does the rest.
public protocol Picking: Sendable {
    /// The places in `things` of those that `question` asks for. Throws when it can't say, and then the key covers.
    func picks(_ question: String, from things: [String]) async throws -> Set<Int>
}

/// What it's asked. Each question is one sentence for every kind of errand: none names a site or an errand's kind.
enum Question {
    static func isPrivate(in text: String) -> String {
        """
        Somebody wrote this to their assistant:
        \(text)

        A stranger will carry it out on a website. Which of these words from it tell the stranger something about a person's own life that they may want to keep to themselves: \
        their body or health, what they believe, whom they love or live with, their money, their troubles, their habits? \
        Pick only the words that say what the private thing is. Don't pick what is simply being bought, booked or done, nor days, times, places or amounts.
        """
    }

    static func bears(on ask: String) -> String {
        """
        Somebody asks: \(ask)

        Which of these notes about them does one need to know to do exactly that well? Leave out every note that makes no difference to it.
        """
    }

    static func isLike(_ word: String, in text: String) -> String {
        """
        In this sentence, the word "\(word)" will be replaced by another of the same kind, so that nobody learns the real one:
        \(text)

        Which of these words are the same kind of thing as "\(word)", about as common, and make just as much sense in its place?
        """
    }

    static func givesAway(_ facts: [(real: String, made: String)]) -> String {
        let secrets = facts.map { "\"\($0.real)\"" }.joined(separator: ", "), swaps = facts.map { "\"\($0.made)\" stands where it really says \"\($0.real)\"" }.joined(separator: ", and ")
        return """
        A web page is shown to a stranger who must not find out this about a person: \(secrets). On it, \(swaps).

        Which of these lines of the page could still make the stranger think of \(secrets), because they say something that goes with it and not with what now stands there?
        """
    }
}
