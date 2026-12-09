import Foundation

/// Why a task stopped short of its order, in the person's terms (milestone 6): the card's plain
/// line, which the phone words in its own language. The Mac's own words stay in the card's
/// detail, for its log and the card's technical details. None of it is a value of the person's.
///
/// A reason a newer Mac sends that this build doesn't know reads as `other`, so a card from it
/// still decodes.
public enum StopReason: String, Sendable, Codable, CaseIterable {
    /// The person said no on the iPhone.
    case declined
    /// No answer came before the draw's question expired.
    case noAnswer = "no-answer"
    /// No Face ID came before the release's ask expired.
    case noFaceID = "no-face-id"
    /// The ask or the question was withdrawn before it was answered: the task ended another way.
    case withdrawn
    /// The iPhone couldn't give the run the person's context.
    case contextUnavailable = "context-unavailable"
    /// The local layer's brief didn't pass its check, so the provider was told nothing.
    case briefRefused = "brief-refused"
    /// The draw on the context didn't pass its check.
    case drawFailed = "draw-failed"
    /// The local layer judged the page and stopped the run.
    case judged
    /// The provider stopped before checkout.
    case providerStopped = "provider-stopped"
    /// The provider reached its step limit before checkout.
    case stepLimit = "step-limit"
    /// The run stopped at checkout, before the handoff.
    case stoppedAtCheckout = "stopped-at-checkout"
    /// A step of the provider's failed.
    case providerFailed = "provider-failed"
    /// The shop's form couldn't be filled safely, so nothing was filled.
    case formRefused = "form-refused"
    /// A release came, and failed the Mac's check: nothing of it was used.
    case releaseCheckFailed = "release-check-failed"
    /// The shop's cart wasn't the order approved, so nothing was filled.
    case cartChanged = "cart-changed"
    /// The handoff to the shop failed.
    case handoffFailed = "handoff-failed"
    /// The order went through, and a check after it failed.
    case checkFailed = "check-failed"
    /// No iPhone is paired with the Mac.
    case notPaired = "not-paired"
    /// The run couldn't start.
    case couldntStart = "couldnt-start"
    /// The run ended without saying how.
    case noEndState = "no-end-state"
    /// A reason this build doesn't know.
    case other

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = StopReason(rawValue: raw) ?? .other
    }
}
