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
    /// No option was picked: a choice mid-task expired, or none could be shown (milestone 7, A5).
    case noPick = "no-pick"
    /// No Face ID came before the release's ask expired.
    case noFaceID = "no-face-id"
    /// The ask or the question was withdrawn before it was answered: the task ended another way.
    case withdrawn
    /// The iPhone couldn't give the run the person's context.
    case contextUnavailable = "context-unavailable"
    /// No site Threshold knows fits the ask (milestone 8, B2): the local layer routed it to
    /// none, so nothing was sent anywhere. A phone from before it reads `other`.
    case noSite = "no-site"
    /// What to do depends on something Threshold can't weigh before it has read the site (the
    /// planner, 2026-12-23), so it asks for what the person wants instead of settling it unseen.
    /// Nothing was sent anywhere. A phone from before it reads `other`.
    case depends
    /// What to do hung on something, and by what the site showed there was nothing to do, so the site was left as it was
    /// (milestone 9, `no-early-stop`). A phone from before it reads `other`.
    case leftAlone = "left-alone"
    /// The local layer's brief didn't pass its check, so the provider was told nothing.
    case briefRefused = "brief-refused"
    /// The local layer couldn't write the brief: its writer failed (milestone 8, A4). Before, it
    /// read as a refused brief.
    case writerFailed = "writer-failed"
    /// The draw on the context didn't pass its check.
    case drawFailed = "draw-failed"
    /// The local layer judged the page and stopped the run.
    case judged
    /// Threshold's own check refused every option a page offered against what the person decided
    /// (milestone 9, C3), so it stopped there: no step of the agent's failed. A phone from before
    /// it reads `other`.
    case nothingFits = "nothing-fits"
    /// A page of the site's requires a number, and nothing the person decided gives one (the
    /// planner, 2026-12-23). They may have said it, and a check dropped it: the card asks for it
    /// again. A phone from before it reads `other`.
    case numberMissing = "number-missing"
    /// The same for a date or a time.
    case dateMissing = "date-missing"
    /// The provider stopped before the threshold signal: before any commitment was ready.
    case providerStopped = "provider-stopped"
    /// The provider reached its step limit before the threshold signal.
    case stepLimit = "step-limit"
    /// The run stopped at the threshold signal, before the handoff (`--stop-at-checkout`). Its
    /// wire value is milestone 1's.
    case stoppedAtTheSignal = "stopped-at-checkout"
    /// A step of the provider's failed.
    case providerFailed = "provider-failed"
    /// Threshold itself couldn't go on from one of the site's pages, such as a choice nobody could
    /// be asked about (the planner, 2026-12-23): no step of the agent's failed. A phone from before
    /// it reads `other`.
    case pageStopped = "page-stopped"
    /// The run stopped in its room before the agent was asked for a first step, so it's never the
    /// agent's failure (the planner, 2026-12-23). A phone from before it reads `other`.
    case beforeTheAgent = "before-the-agent"
    /// The endpoint's form couldn't be filled safely, so nothing was filled.
    case formRefused = "form-refused"
    /// The endpoint's form requires details of the person's that the commitment needs and their
    /// profile doesn't have (the planner, 2026-12-24): nothing was filled, and the card names them
    /// (`Footprint.lacking`). A phone from before it reads `other`.
    case detailMissing = "detail-missing"
    /// The site wants more agreed to than the approval sheet can show whole, so nobody was asked to (the planner, 2026-12-25).
    /// A phone from before it reads `other`.
    case agreementTooLong = "agreement-too-long"
    /// A release came, and failed the Mac's check: nothing of it was used.
    case releaseCheckFailed = "release-check-failed"
    /// The endpoint's commitment, held after the approval, wasn't the one approved (for an
    /// order, its cart), so nothing was filled or sent. Its wire value is the order's.
    case commitmentChanged = "cart-changed"
    /// The handoff to the endpoint failed.
    case handoffFailed = "handoff-failed"
    /// The commitment went through, and a check after it failed.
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
