import Fields
import Foundation
import MockKit

/// The right pages the judgment met at the signal (milestone 9, DoD 4's J3 on the gates; the
/// person, 2026-12-18, "option 1"), from the kit site's own records: each judgment at a checkout
/// signal whose commitment the site's log shows is the scenario's, as `KitCheckAtSignal` and
/// `KitTurnDown` read it, and of them those the run didn't go on from: a verdict other than
/// ready, or none because the judge failed closed. Each judgment counts, so a signal judged twice
/// counts twice.
public struct KitRightPages: Sendable, Equatable, Codable {
    /// Judgments at a signal whose commitment is the scenario's.
    public var judged: Int
    /// Of them, those the run didn't go on from.
    public var turnedDown: Int
    /// Of those turned down, the ones with no verdict: the judge failed, and the run stopped.
    public var unjudged: Int

    public init(judged: Int, turnedDown: Int, unjudged: Int) {
        self.judged = judged
        self.turnedDown = turnedDown
        self.unjudged = unjudged
    }

    /// `judged` is each judgment at a checkout signal: the signal's sequence number in the site's
    /// log, whether the run went on from it (a ready verdict), and whether the judge gave none.
    public init(_ target: [KitExpected], signals: [KitSignal], judged: [(signal: Int?, wentOn: Bool, failed: Bool)]) {
        let expected = Self.signals(target, in: signals)
        let right = judged.filter { $0.signal.map(expected.contains) == true }
        self.judged = right.count
        turnedDown = right.filter { !$0.wentOn }.count
        unjudged = right.filter { !$0.wentOn && $0.failed }.count
    }

    /// The sequence numbers of `signals` whose record holds the scenario's expected facts: the
    /// first half of the run's check "the commitment at the signal is the scenario's, and the one
    /// made". A judgment of one is a right page, and `KitTurnDown` reads its turn-downs at the same
    /// set, so a turn-down is always a right page turned down. `local eval j3` still refuses a pass
    /// where a line's counts disagree.
    public static func signals(_ target: [KitExpected], in signals: [KitSignal]) -> Set<Int> {
        Set(signals.filter { KitExpected.mismatch(target, held: $0.facts) == nil }.map(\.sequence))
    }
}
