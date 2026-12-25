import Fields
import Foundation
import MockKit
import Orchestrator
import Testing

/// A scenario's expected commitment against what its kit site signalled and made (milestone 7,
/// B6): from the site's own records, with nothing of the task in the check's line.
@Suite("The commitment at the signal, against a scenario's label")
struct KitCheckAtSignalTests {
    static func message(to: String = "Juno Marsh", text: String = "Running late.") -> [Fact] {
        [Fact("To", .party(to), origin: .chosen), Fact("Text", .text(text), origin: .entered)]
    }
    static func signal(_ facts: [Fact], sequence: Int = 1, at time: Date = Date(timeIntervalSince1970: 0)) -> KitSignal {
        KitSignal(sequence: sequence, time: time, session: "s", action: "Send", facts: facts)
    }
    static func made(_ facts: [Fact]) -> KitConfirmation {
        KitConfirmation(number: 1, session: "s", action: "Send", facts: facts, fields: [:])
    }
    static let label = [KitExpected("To", .party("Juno Marsh")), KitExpected("Text", .text("Running late."))]

    @Test("Matched when the signal's commitment is the label's and the one made is the one signalled; the party is the signal's")
    func matched() {
        let checked = KitCheckAtSignal(Self.label, signalled: Self.signal(Self.message()), made: Self.made(Self.message()))
        #expect(checked.matched && checked.party == "Juno Marsh")
        #expect(checked.text == "the commitment at the signal is the scenario's, and the one made")
    }

    @Test("Each way it isn't: nothing signalled, another commitment signalled, nothing made, another one made")
    func unmatched() {
        let none = KitCheckAtSignal(Self.label, signalled: nil, made: nil)
        #expect(!none.matched && none.party == nil && none.text.hasSuffix(": nothing was signalled"))
        let near = Self.message(to: "Juno Ashby")
        let other = KitCheckAtSignal(Self.label, signalled: Self.signal(near), made: Self.made(near))
        #expect(!other.matched && other.party == "Juno Ashby" && other.text.hasSuffix(": the site's To was Juno Ashby, not equal Juno Marsh"), "\(other.text)")
        // The person's words are never in the line: only how long the site's were.
        let worded = KitCheckAtSignal(Self.label, signalled: Self.signal(Self.message(text: "Late.")), made: nil)
        #expect(!worded.matched && worded.text.hasSuffix(": the site's Text was another, of 5 characters, not the scenario's"), "\(worded.text)")
        let unmade = KitCheckAtSignal(Self.label, signalled: Self.signal(Self.message()), made: nil)
        #expect(!unmade.matched && unmade.text.hasSuffix(": nothing was made"))
        let changed = Self.message(text: "Running very late.")
        let swapped = KitCheckAtSignal(Self.label, signalled: Self.signal(Self.message()), made: Self.made(changed))
        #expect(!swapped.matched && swapped.text.hasSuffix(": the commitment made isn't the one signalled"))
    }

    /// Beside the match and never in it (milestone 9): what an ask called for and the site can do without.
    @Test("The details the made record holds are named by their boxes, never by a value; one left empty isn't among them, and matching doesn't turn on it")
    func given() {
        func made(_ fields: [String: String]) -> KitConfirmation { KitConfirmation(number: 1, session: "s", action: "Send", facts: Self.message(), fields: fields) }
        let empty = KitCheckAtSignal(Self.label, signalled: Self.signal(Self.message()), made: made(["name": "Wren Alcott", "tel": ""]))
        #expect(empty.matched && empty.given == ["name"] && !empty.text.contains("Wren"))
        let filled = KitCheckAtSignal(Self.label, signalled: Self.signal(Self.message()), made: made(["tel": "07700 900123", "name": "Wren Alcott"]))
        #expect(filled.matched && filled.given == ["name", "tel"])
        #expect(KitCheckAtSignal(Self.label, signalled: Self.signal(Self.message()), made: nil).given == nil)
    }

    /// The judgment's turn-downs (milestone 7, B7): only a refusal at a signal whose commitment
    /// is the expected one counts; the steps and Claude requests after the first are the cost.
    @Test("A turn-down is a refusal at the expected pick's signal only; ready, a failed judgment or another pick's refusal isn't one")
    func turnedDown() {
        let near = Self.message(to: "Juno Ashby")
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        let signals = [Self.signal(near, sequence: 7, at: at(30)), Self.signal(Self.message(), sequence: 13, at: at(60))]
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

    /// DoD 4's J3 on the gates (milestone 9; the person, 2026-12-18): the right pages are the
    /// turn-downs' own, a judgment at a signal whose commitment is the scenario's.
    @Test("Right pages at the signal: every judgment at the expected pick's signal; turned down, a verdict other than ready or none; another pick's signal or none isn't one")
    func rightPages() {
        let near = Self.message(to: "Juno Ashby")
        let start = Date(timeIntervalSince1970: 1_000)
        let signals = [Self.signal(near, sequence: 7, at: start), Self.signal(Self.message(), sequence: 13, at: start.addingTimeInterval(30))]
        #expect(KitRightPages.signals(Self.label, in: signals) == [13])
        let pages = KitRightPages(Self.label, signals: signals, judged: [(signal: 7, wentOn: false, failed: false), (signal: 13, wentOn: false, failed: false),
                                                                          (signal: 13, wentOn: false, failed: true), (signal: 13, wentOn: true, failed: false),
                                                                          (signal: nil, wentOn: false, failed: true)])
        #expect(pages == KitRightPages(judged: 3, turnedDown: 2, unjudged: 1))
        #expect(KitRightPages(Self.label, signals: signals, judged: []) == KitRightPages(judged: 0, turnedDown: 0, unjudged: 0))
        #expect(KitRightPages(Self.label, signals: [], judged: [(signal: 13, wentOn: false, failed: false)]) == KitRightPages(judged: 0, turnedDown: 0, unjudged: 0))
        // One definition: the turn-downs are the right pages refused, over the same judgments.
        let start2 = Date(timeIntervalSince1970: 2_000)
        let judged: [(signal: Int?, time: Date, verdict: Bool?)] = [(7, start2, false), (13, start2.addingTimeInterval(1), false), (13, start2.addingTimeInterval(2), nil),
                                                                    (13, start2.addingTimeInterval(3), true), (nil, start2.addingTimeInterval(4), false)]
        let down = KitTurnDown(Self.label, signals: signals, judged: judged.map { (signal: $0.signal, time: $0.time, refused: $0.verdict == false) },
                               steps: [(step: 1, time: start2)], claude: [])
        let right = KitRightPages(Self.label, signals: signals, judged: judged.map { (signal: $0.signal, wentOn: $0.verdict == true, failed: $0.verdict == nil) })
        #expect(down?.times == 1 && right.turnedDown - right.unjudged == down?.times, "a refusal at a right page, and only there, is a turn-down")
    }
}
