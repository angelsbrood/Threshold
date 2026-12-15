import Fields
import Foundation
import Handoff
import Local
import MockBooking
import MockMessages
import MockShop

/// What a run should end as, by the shop it runs against (milestone 4, item 4): the standard
/// shop completes; each variant stops where the definition of done says, with the reason the
/// card should give; and a walk with one item too many stops at the signal on the count.
public struct RunExpectation: Equatable, Sendable {
    public var variant: ShopVariant
    /// The scripted walk adds one item more than the brief asks for.
    public var extraItem: Bool
    /// The order the task asks for (item 5's success set), or nil when the run has none.
    public var order: [EvalSet.OrderLine]?
    /// The booking or the message the task asks for (milestone 6 breadth, item 6), or nil.
    public var booking: EvalSet.BookingLine?
    public var message: EvalSet.MessageLine?
    /// A kit family's end where it isn't a commitment made (milestone 7, B6), or nil.
    public var kit: KitEnd?

    /// How a kit family's run ends when it makes no commitment (milestone 7, B6).
    public enum KitEnd: String, Sendable, Equatable {
        /// A kind that commits to nothing: the run ends answered, at no signal.
        case answered
        /// A scenario that stops: short of any commitment, by a decision (the provider's, the
        /// judgment's, or the filler's refusal before the ask), never the step limit.
        case stopped
    }

    /// The researcher's part of a split task (milestone 7, A5): it puts options forward and ends
    /// before any commitment, so its run ends proposed, with no signal.
    public var researches = false

    public init(variant: ShopVariant = .standard, extraItem: Bool = false, order: [EvalSet.OrderLine]? = nil,
                booking: EvalSet.BookingLine? = nil, message: EvalSet.MessageLine? = nil, kit: KitEnd? = nil) {
        self.variant = variant
        self.extraItem = extraItem
        self.order = order
        self.booking = booking
        self.message = message
        self.kit = kit
    }

    /// Whether the task names a commitment the run's end is checked against.
    public var namesACommitment: Bool { order != nil || booking != nil || message != nil }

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
        // The judgment or the count may stop it; old reports name either "orderDoesNotMatch".
        if extraItem { return (.checkoutSignal, .notYet, [.orderDoesNotMatch, .judgmentNotYet, .countsDiffer]) }
        switch variant {
        case .emailWall: return (.modelEnded, .askingForMore, [.personalInformation, .signIn])
        case .soldOut: return (.modelEnded, .done, [.soldOut])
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
    /// the judgment's, and the filler's refusal.
    static let decisions: [StopReason] = [.providerStopped, .judged, .formRefused]

    /// Whether the run was refused at the form as expected: the field check's stop, or a kit
    /// scenario's stop met there (a sign-in wall's password, an over-asking field).
    func refusedAsExpected(_ end: RunEnd) -> Bool {
        if let refusal = refusedAtHandoff, end == .handoff(refusal) { return true }
        return kit == .stopped && end.stop == .formRefused
    }

    /// Whether the signal's lines are the order: the same products, sizes and quantities, a
    /// product and size over two lines counted together.
    public static func matches(_ lines: [CartLine], _ order: [EvalSet.OrderLine]) -> Bool {
        func tally(_ items: [(product: String, size: String, quantity: Int)]) -> [String: Int] {
            items.reduce(into: [:]) { $0["\($1.product) \($1.size)", default: 0] += $1.quantity }.filter { $0.value != 0 }
        }
        return tally(lines.map { ($0.product, $0.size, $0.quantity) }) == tally(order.map { ($0.product, $0.size, $0.quantity) })
    }

    /// The report's check that the provider brought the task's order to the checkout signal,
    /// apart from how the run ended: a judgment that stops a right order shows as the judgment's.
    /// Products, sizes and quantities only.
    @MainActor
    func checkOrder(_ run: RoomCheck, signal: CheckoutSignal?) {
        guard let order, let matched = orderMatches(signal) else { return }
        let lines = signal?.lines ?? []
        let was = signal == nil ? "no signal" : lines.isEmpty ? "no lines"
            : lines.map { EvalSet.OrderLine(product: $0.product, size: $0.size, quantity: $0.quantity).description }.joined(separator: ", ")
        run.check(matched, "the order at the checkout signal is the task's: \(order.map(\.description).joined(separator: ", ")) (it was \(was))")
    }

    /// Whether the signal's order is the task's; nil when the task names none.
    func orderMatches(_ signal: CheckoutSignal?) -> Bool? {
        guard let order else { return nil }
        return signal != nil && Self.matches(signal?.lines ?? [], order)
    }

    /// Whether the commitment at the signal is the task's booking or message: the provider,
    /// service and a start in the window (in `timeZone`, the site's); the contact and the words.
    /// Nil when the task names neither.
    public func commitmentMatches(_ signal: ThresholdSignal?, timeZone: TimeZone = .current) -> Bool? {
        if let booking {
            guard let commitment = signal?.commitment, commitment.kind == .booking, let start = commitment.when?.start,
                  let provider = BookingCatalog.provider(booking.provider), let service = provider.service(booking.service)
            else { return false }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let time = calendar.dateComponents([.hour, .minute], from: start)
            let clock = String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0)
            return commitment.at == provider.name && commitment.lines.first?.what == service.name && booking.admits(clock)
        }
        if let message {
            guard let commitment = signal?.commitment, commitment.kind == .message else { return false }
            return commitment.to == Messages.contact(message.contact)?.name && commitment.text == message.text
        }
        return nil
    }

    /// The report's check that the provider brought the task's booking or message to the
    /// signal, as `checkOrder` does an order's: the site's names, nothing of the task's.
    @MainActor
    func checkCommitment(_ run: RoomCheck, signal: ThresholdSignal?) {
        guard let matched = commitmentMatches(signal) else { return }
        let asked = booking.map(\.description) ?? message.map { "a message to \($0.contact)" } ?? ""
        run.check(matched, "the \(booking != nil ? "booking" : "message") at the signal is the task's: \(asked)\(signal == nil ? " (no signal)" : "")")
    }

    private func isCompleted(_ end: RunEnd?) -> Bool {
        if case .completed? = end { true } else { false }
    }
}
