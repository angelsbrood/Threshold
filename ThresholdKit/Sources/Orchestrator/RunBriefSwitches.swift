import Fields
import Foundation
import Local

/// What the sieve (`own-words`), words left out of the ask (`own-cut`) and the start of an ask that hangs on something (`no-early-stop`) did to the brief
/// a run goes on with, in a run scored by its switches (`SwitchLog`; milestone 9).
///
/// This is the one place each of them has: a pass goes by the first line in which a switch changed something, and what any of the three does later
/// (whom a mark names, which boxes home answers, how a last page is read) follows from what's settled here.
extension RunBrief {
    /// Notes the three for this brief. `noAnswer`: why the run would have ended when a question before its start passed its time, where one did.
    func note(_ fixes: Set<BriefFix>, in switches: SwitchLog, noAnswer: StopReason? = nil) {
        let goes = refusal == nil, text = Data(providerText.utf8), depends = StopReason.depends.rawValue
        if fixes.contains(.ownWords), let told {
            var plain = self
            (plain.outside, plain.told, plain.own) = (nil, nil, nil)
            // Only the sieve lets an ask that hangs on something start.
            let stop = hangs ? depends : plain.refusal.map { _ in StopReason.briefRefused.rawValue }
            if let stop {
                switches.note(.ownWords, at: "brief", without: goes ? .ended : .same, reason: goes ? stop : nil)
            } else {
                // Never the same text: under the sieve a brief says to ask which where a choice is open.
                switches.note(.ownWords, at: "brief", without: .otherwise, went: goes ? text : Data("stopped".utf8), wouldHave: Data(plain.providerText.utf8))
            }
            // Its chance is an ask that doesn't go whole. What the first line would have been without it nobody was asked.
            if fixes.contains(.ownCut), told.first != .whole {
                switches.note(.ownCut, at: "brief", without: told.first == .cut ? .otherwise : .same, went: told.first == .cut ? text : nil)
            }
        }
        if fixes.contains(.noEarlyStop) {
            if goes, let stop = hangs ? depends : noAnswer?.rawValue {
                switches.note(.noEarlyStop, at: "start", without: .ended, reason: stop)
            } else if goes, told?.hangs == true {
                // The ask alone hangs, and something at home settles it: the provider hears no detail of it, and where the ask goes, that it hangs.
                switches.note(.noEarlyStop, at: "start", without: .otherwise, went: text)
            } else {
                switches.note(.noEarlyStop, at: "start", without: .same)
            }
        }
    }
}
