import Fields
import Foundation
import Link

/// The sitting's read of one driven launch (milestone 9, C4): each ask's run, in the order the
/// phone sent them, by its recorded ending (`ending.json`) against the ending the ask expects;
/// the phone's card for it, found by its task's id, ending the same way; none of the report's
/// other checks failed; and a run that completed or answered, checked against its site's records
/// as `CardsCheck` does. Its lines name no value.
public enum SittingCheck {
    /// One of the launch's asks, as `scripts/sitting.zsh` and task-sim take them: the ask, and the
    /// ending it expects (completed when it names none).
    public struct Ask: Decodable, Sendable {
        public var ask: String
        public var ends: String?

        public var expected: RunEnding.Expected? { RunEnding.Expected(ends ?? "completed") }
    }

    /// The asks in `data`, a JSON array.
    public static func asks(_ data: Data) throws -> [Ask] {
        try JSONDecoder().decode([Ask].self, from: data)
    }

    /// The runs in `folders`, oldest first, against `asks` in order, with the phone's `cards`.
    public static func check(asks: [Ask], runs folders: [URL], cards: [LinkWire.Card]) -> CardsCheck.Verdict {
        var verdict = CardsCheck.Verdict()
        verdict.check(folders.count == asks.count, "\(folders.count) run\(folders.count == 1 ? "" : "s") for \(asks.count) ask\(asks.count == 1 ? "" : "s")")
        for (index, (ask, folder)) in zip(asks, folders).enumerated() {
            verdict.note("ask \(index + 1): \(folder.lastPathComponent)")
            guard let expected = ask.expected else {
                verdict.check(false, "the ask names an ending the sitting doesn't know")
                continue
            }
            guard let ending = RunEnding.read(folder) else {
                verdict.check(false, "the run recorded no ending")
                continue
            }
            verdict.add(check(expected: expected, ending: ending, cards: cards))
            // A run that committed or answered: its card against the site's own records.
            if expected == .completed || expected == .answered, ending.is(expected) {
                verdict.add(CardsCheck.check(run: folder, cards: cards))
            }
        }
        return verdict
    }

    /// One run's ending against `expected`, and its card's.
    public static func check(expected: RunEnding.Expected, ending: RunEnding, cards: [LinkWire.Card]) -> CardsCheck.Verdict {
        var verdict = CardsCheck.Verdict()
        verdict.check(ending.is(expected), "the run ended \(ending.named), as its ask expects (\(expected))")
        verdict.check(ending.otherFailures == 0,
                      "the report's other checks: \(ending.otherFailures) FAIL" + (ending.asExpected == false ? " (its check of its end against its site's expectation, which the ask sets, isn't counted)" : ""))
        guard let id = ending.card else {
            verdict.check(false, "the run names no card: the iPhone didn't start it")
            return verdict
        }
        let matching = cards.filter { $0.id == id }
        verdict.check(matching.count == 1, "the phone keeps \(matching.count) card\(matching.count == 1 ? "" : "s") with the task's id (one expected)")
        guard matching.count == 1, let card = matching.first else { return verdict }
        let kept = RunEnding(card: id, state: card.state, stop: card.reason, answered: card.footprint?.answer != nil)
        verdict.check(kept.is(expected) && card.state == ending.state, "the card ended \(kept.named), as the run did")
        return verdict
    }
}
