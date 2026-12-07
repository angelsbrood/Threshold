import Foundation
import Local
import MockShop

/// What a run should end as, by the shop it runs against (milestone 4, item 4): the standard
/// shop completes; each variant stops where the definition of done says, with the reason the
/// card should give; and a walk with one item too many stops at the signal on the count.
public struct RunExpectation: Equatable, Sendable {
    public var variant: ShopVariant
    /// The scripted walk adds one item more than the brief asks for.
    public var extraItem: Bool

    public init(variant: ShopVariant = .standard, extraItem: Bool = false) {
        self.variant = variant
        self.extraItem = extraItem
    }

    /// Whether the run should reach the checkout signal: then its report checks the cart, the
    /// checkout and the signal.
    public var passesTheSignal: Bool {
        switch variant {
        case .emailWall, .soldOut: false
        default: true
        }
    }

    /// The judged end expected, or nil for a run that should complete (or, stopping at
    /// checkout, reach the signal).
    public var judged: (point: DecisionPoint, verdict: Standing, reasons: Set<Judged.Reason>)? {
        if extraItem { return (.checkoutSignal, .notYet, [.orderDoesNotMatch]) }
        switch variant {
        case .emailWall: return (.modelEnded, .askingForMore, [.personalInformation, .signIn])
        case .soldOut: return (.modelEnded, .done, [.soldOut])
        case .dateOfBirth: return (.checkoutSignal, .askingForMore, [.personalInformation])
        default: return nil
        }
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
        }
        return extraItem ? "\(shop), with one item too many in the cart" : shop
    }

    /// Whether `end` is the end expected.
    public func met(by end: RunEnd?, stopAtCheckout: Bool) -> Bool {
        guard let judged else { return stopAtCheckout ? end == .loop(.readyForAuthorization) : isCompleted(end) }
        guard case .judged(let actual)? = end else { return false }
        return actual.point == judged.point && actual.verdict == judged.verdict && judged.reasons.contains(actual.reason)
    }

    /// The report's check that the run ended as its shop expects.
    @MainActor
    func check(_ run: RoomCheck, end: RunEnd?, stopAtCheckout: Bool) {
        let expected: String
        if let judged {
            let reasons = judged.reasons.map(\.card).sorted().map { "\"\($0)\"" }.joined(separator: " or ")
            expected = "\(judged.verdict.rawValue) at \(judged.point == .checkoutSignal ? "the checkout signal, before the ask" : "the model's end of turn"), the card saying \(reasons)"
        } else {
            expected = stopAtCheckout ? "at the checkout signal" : "completed"
        }
        run.check(met(by: end, stopAtCheckout: stopAtCheckout), "the run ended as \(shop) expects: \(expected) (it ended \(end.map { "\($0)" } ?? "with an error"))")
    }

    private func isCompleted(_ end: RunEnd?) -> Bool {
        if case .completed? = end { true } else { false }
    }
}
