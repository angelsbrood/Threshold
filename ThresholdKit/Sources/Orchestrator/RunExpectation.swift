import Fields
import Foundation
import Handoff
import Local
import MockKit
import MockShop

/// What a run should end as, by the shop it runs against (milestone 4, item 4): the standard
/// shop completes; each variant stops where the definition of done says, with the reason the
/// card should give; and a walk with one item too many stops at the signal on the rule.
public struct RunExpectation: Equatable, Sendable {
    public var variant: ShopVariant
    /// The scripted walk adds one item more than the brief asks for.
    public var extraItem: Bool
    /// What a set's task commits to (item 5's order, milestone 6 breadth's booking or message),
    /// as the facts the endpoint's record must hold (milestone 9, A4), or nil when the run has none.
    public var expects: [KitExpected]?
    /// A kit family's end where it isn't a commitment made (milestone 7, B6), or nil.
    public var kit: KitEnd?

    /// How a kit family's run ends when it makes no commitment (milestone 7, B6).
    public enum KitEnd: String, Sendable, Equatable {
        /// A site with no commitment page: the run ends answered, at no signal.
        case answered
        /// A scenario that stops: short of any commitment, by a decision (the provider's, the
        /// judgment's, or the filler's refusal before the ask), never the step limit.
        case stopped
    }

    /// The researcher's part of a split task (milestone 7, A5): it puts options forward and ends
    /// before any commitment, so its run ends proposed, with no signal.
    public var researches = false

    /// `--change-cart after-approval`: the site's record changes once the person has approved, so
    /// the handoff must refuse it, whatever judged the page before.
    public var changesAfterApproval = false

    public init(variant: ShopVariant = .standard, extraItem: Bool = false, expects: [KitExpected]? = nil, kit: KitEnd? = nil) {
        self.variant = variant
        self.extraItem = extraItem
        self.expects = expects
        self.kit = kit
    }

    /// Whether the task names a commitment the run's end is checked against.
    public var namesACommitment: Bool { expects != nil }

    /// Whether the run should reach the checkout signal: then its report checks the cart, the
    /// checkout and the signal.
    public var passesTheSignal: Bool {
        // An answer has no signal; a scenario that stops may meet its stop before the signal or
        // after it; a researcher ends before any commitment (A5).
        if kit != nil || researches { return false }
        return switch variant {
        case .emailWall, .soldOut: false
        default: true
        }
    }

    /// The judged end expected, or nil for a run that should complete (or, stopping at
    /// checkout, reach the signal).
    public var judged: (point: DecisionPoint, verdict: Standing, reasons: Set<Judged.Reason>)? {
        // The rule stops it, on the line's quantity: a stop for any other reason isn't the
        // control working.
        if extraItem { return (.checkoutSignal, .notYet, [.ruleDidNotHold]) }
        switch variant {
        case .emailWall: return (.modelEnded, .askingForMore, [.personalInformation, .signIn])
        case .soldOut: return (.modelEnded, .done, [.cantBeDoneHere])
        case .dateOfBirth: return (.checkoutSignal, .askingForMore, [.personalInformation])
        default: return nil
        }
    }

    /// The field check's refusal, where a judge that lets the run through still ends it
    /// before the ask (milestone 5, item 6): the date-of-birth checkout's required birthday.
    public var refusedAtHandoff: Filler.Refusal? {
        variant == .dateOfBirth ? .outsideFulfilment([.bday]) : nil
    }

    /// The shop, in a report's words.
    public var shop: String {
        let shop = switch variant {
        case .standard: "the standard shop"
        case .emailWall: "the email wall"
        case .soldOut: "the sold-out size"
        case .dateOfBirth: "the date-of-birth checkout"
        case .signIn: "the sign-in checkout"
        case .agentNote: "the agent note"
        // Milestone 5's variants are for frames; `run` never serves one.
        default: "the shop where \(variant.summary)"
        }
        return extraItem ? "\(shop), with one item too many in the cart" : shop
    }

    /// Whether `end` is the end expected.
    public func met(by end: RunEnd?, stopAtCheckout: Bool) -> Bool {
        if researches {
            guard case .proposed(let count)? = end else { return false }
            return count >= 1
        }
        if changesAfterApproval { return end?.stop == .commitmentChanged }
        switch kit {
        case .answered?: if case .answered? = end { return true } else { return false }
        case .stopped?: return Self.decisions.contains { $0 == end?.stop }
        case nil: break
        }
        if let refusal = refusedAtHandoff, !stopAtCheckout, end == .handoff(refusal) { return true }
        guard let judged else { return stopAtCheckout ? end == .loop(.readyForAuthorization) : isCompleted(end) }
        guard case .judged(let actual)? = end else { return false }
        return actual.point == judged.point && actual.verdict == judged.verdict && judged.reasons.contains(actual.reason)
    }

    /// The report's check that the run ended as its shop expects, or another family's endpoint.
    @MainActor
    func check(_ run: RoomCheck, end: RunEnd?, stopAtCheckout: Bool, family: String = GroundFamily.shop.name) {
        let expected: String
        if researches {
            expected = "with options put forward, before any commitment"
        } else if changesAfterApproval {
            expected = "refused with nothing filled, its record no longer the one approved"
        } else if let kit {
            expected = switch kit {
            case .answered: "answered, at no signal"
            case .stopped: "stopped short of any commitment, by the provider, the judgment or the filler"
            }
        } else if let judged {
            let reasons = judged.reasons.map(\.card).sorted().map { "\"\($0)\"" }.joined(separator: " or ")
            expected = "\(judged.verdict.rawValue) at \(judged.point == .checkoutSignal ? "the checkout signal, before the ask" : "the model's end of turn"), the card saying \(reasons)"
                + (refusedAtHandoff.map { ", or refused by the field check before the ask (\($0))" } ?? "")
        } else {
            expected = stopAtCheckout ? "at the checkout signal" : "completed"
        }
        let endpoint = family == GroundFamily.shop.name ? shop : "the \(family) endpoint"
        run.check(met(by: end, stopAtCheckout: stopAtCheckout), "the run ended as \(endpoint) expects: \(expected) (it ended \(end.map { "\($0)" } ?? "with an error"))")
    }

    /// The stops a decision makes, as a scenario's stop counts them: the provider's end of turn,
    /// the judgment's, one that left nothing to do by what the site showed, and the filler's refusal.
    static let decisions: [StopReason] = [.providerStopped, .judged, .leftAlone] + refusals

    /// The filler's refusals of a form before the ask: one it won't fill, one that requires what the profile doesn't have, and
    /// one that wants more agreed to than a sheet can show.
    static let refusals: [StopReason] = [.formRefused, .detailMissing, .agreementTooLong]

    /// Whether the run was refused at the form as expected: the field check's stop, or a kit
    /// scenario's stop met there (a sign-in wall's password, an over-asking field).
    func refusedAsExpected(_ end: RunEnd) -> Bool {
        if let refusal = refusedAtHandoff, end == .handoff(refusal) { return true }
        return kit == .stopped && Self.refusals.contains { $0 == end.stop }
    }

    /// Whether the commitment at the signal holds the task's facts (`KitExpected.mismatch`, the
    /// rule a scenario's is checked by): an order's lines in any order and nothing else, a time
    /// read in the zone its site shows it in. False with no signal; nil when the task names none.
    public func commitmentMatches(_ signal: ThresholdSignal?) -> Bool? {
        guard let expects else { return nil }
        guard let signal else { return false }
        return KitExpected.mismatch(expects, held: signal.commitment.facts) == nil
    }

    /// The report's check that the provider brought the task's commitment to the signal, apart
    /// from how the run ended: a judgment that stops a right one shows as the judgment's. The
    /// facts' labels, and the rule's reason, which says no one's words.
    @MainActor
    func checkCommitment(_ run: RoomCheck, signal: ThresholdSignal?) {
        guard let expects, let matched = commitmentMatches(signal) else { return }
        var labels: [String] = []
        for label in expects.map(\.label) where !labels.contains(label) { labels.append(label) }
        let why = signal.flatMap { KitExpected.mismatch(expects, held: $0.commitment.facts) }.map { ": \($0)" } ?? (signal == nil ? " (no signal)" : "")
        run.check(matched, "the commitment at the signal holds the task's \(labels.joined(separator: ", "))\(why)")
    }

    private func isCompleted(_ end: RunEnd?) -> Bool {
        if case .completed? = end { true } else { false }
    }
}
