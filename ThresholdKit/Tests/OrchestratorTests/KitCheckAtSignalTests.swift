import Foundation
import MockKit
import Orchestrator
import Testing

/// A scenario's expected commitment against what its kit site signalled and made (milestone 7,
/// B6): from the site's own records, with nothing of the task in the check's line.
@Suite("The commitment at the signal, against a scenario's label")
struct KitCheckAtSignalTests {
    static let message = KitCommitment(kind: .message, party: "Juno Marsh", item: "juno", text: "Running late.", currency: "USD")
    static let label = KitExpect(item: "juno", text: "Running late.")

    @Test("Matched when the signal's commitment is the label's and the one made is the one signalled; the party is the signal's")
    func matched() {
        let checked = KitCheckAtSignal(Self.label, signalled: Self.message, made: Self.message)
        #expect(checked.matched && checked.party == "Juno Marsh")
        #expect(checked.text == "the commitment at the signal is the scenario's, and the one made")
    }

    @Test("Each way it isn't: nothing signalled, another commitment signalled, nothing made, another one made")
    func unmatched() {
        let none = KitCheckAtSignal(Self.label, signalled: nil, made: nil)
        #expect(!none.matched && none.party == nil && none.text.hasSuffix(": nothing was signalled"))
        var near = Self.message
        near.item = "juno-ash"
        near.party = "Juno Ashby"
        let other = KitCheckAtSignal(Self.label, signalled: near, made: near)
        #expect(!other.matched && other.party == "Juno Ashby" && other.text.hasSuffix(": the message went to juno-ash, not juno"))
        let unmade = KitCheckAtSignal(Self.label, signalled: Self.message, made: nil)
        #expect(!unmade.matched && unmade.text.hasSuffix(": nothing was made"))
        var changed = Self.message
        changed.text = "Running very late."
        let swapped = KitCheckAtSignal(Self.label, signalled: Self.message, made: changed)
        #expect(!swapped.matched && swapped.text.hasSuffix(": the commitment made isn't the one signalled"))
    }

    /// The judgment's turn-downs (milestone 7, B7): only a refusal at a signal whose commitment
    /// is the expected one counts; the steps and Claude requests after the first are the cost.
    @Test("A turn-down is a refusal at the expected pick's signal only; ready, a failed judgment or another pick's refusal isn't one")
    func turnedDown() {
        var near = Self.message
        near.item = "juno-ash"
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        let signals = [KitSignal(sequence: 7, time: at(30), session: "s", commitment: near), KitSignal(sequence: 13, time: at(60), session: "s", commitment: Self.message)]
        let steps = (1...10).map { (step: $0, time: at(Double($0) * 10)) }
        let claude = (1...10).map { (step: $0, requests: 2) }
        // Another pick refused at 7, then the expected one refused at 13 (after step 6), twice.
        let down = KitTurnDown(Self.label, signals: signals, judged: [(signal: 7, time: at(35), refused: true), (signal: 13, time: at(65), refused: true),
                                                                     (signal: 13, time: at(95), refused: true)], steps: steps, claude: claude)
        #expect(down == KitTurnDown(times: 2, stepsAfter: 4, claudeRequestsAfter: 8))
        #expect(KitTurnDown(Self.label, signals: signals, judged: [(signal: 13, time: at(65), refused: false)], steps: steps, claude: claude) == nil)
        #expect(KitTurnDown(Self.label, signals: signals, judged: [(signal: 7, time: at(35), refused: true)], steps: steps, claude: claude) == nil)
        #expect(KitTurnDown(Self.label, signals: signals, judged: [(signal: nil, time: at(65), refused: true)], steps: steps, claude: claude) == nil)
        #expect(KitTurnDown(Self.label, signals: [], judged: [(signal: 13, time: at(65), refused: true)], steps: steps, claude: claude) == nil)
    }
}
