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
}
