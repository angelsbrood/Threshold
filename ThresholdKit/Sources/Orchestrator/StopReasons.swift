import Fields
import Foundation
import Handoff
import Household
import Outlined

extension StopReason {
    /// The stop was a decision and no failure, so the card is Refused and titled "Stopped"
    /// (DESIGN-Moments 6.1): Threshold's own, as no site fits the task, what to do depends on
    /// something it can't weigh yet, nothing the site offers fits what was asked, or the site
    /// requires a number or a date nothing decided gives; or the person's, who said no, gave no answer in time or closed a choice without a pick (the
    /// planner, 2026-12-23). A run's record and its card both read it here.
    var turnedDown: Bool { [.noSite, .depends, .leftAlone, .nothingFits, .numberMissing, .dateMissing, .declined, .noAnswer, .noPick].contains(self) }

    /// Why a run that reached its room has no end, from the error that stopped it there:
    /// Threshold's own check, when it refused every option a page offered; the person, who closed a choice or a sign-in (`turnedDown`) or
    /// gave no Face ID; a page Threshold couldn't go on from, by what it lacked where the page
    /// requires a number or a date nothing decided gives; a question no answer came to; else a step of the agent's, which is
    /// blamed only once it was asked for one (the planner, 2026-12-23).
    static func inTheRoom(_ error: (any Error)?, turnedDown: StopReason? = nil, agentBegan: Bool) -> StopReason {
        if let error = error as? OutlineHandlers.Stop, error.nothingFits { return .nothingFits }
        if let turnedDown { return turnedDown }
        switch error {
        case let error as AuthorizationError: return error.stop
        // A question about the site's times that no answer came to in time, or that was withdrawn
        // (milestone 9).
        case let error as ContextError where error == .expired: return .noAnswer
        case let error as ContextError where error == .withdrawn: return .withdrawn
        case let error as OutlineHandlers.Stop:
            return switch error.missing {
            case .count?: .numberMissing
            case .dateAndTime?: .dateMissing
            default: .pageStopped
            }
        default: return agentBegan ? .providerFailed : .beforeTheAgent
        }
    }

    /// Why a run stopped before its room, from the error that stopped it: a question or a
    /// release that went unanswered, was withdrawn or declined, a draw that failed its check,
    /// a brief refused, or `otherwise`, the step's own kind. Nil when the person cancelled.
    static func beforeTheRoom(_ error: any Error, otherwise: StopReason) -> StopReason? {
        switch error {
        case is CancellationError: return nil
        case let error as ContextError:
            switch error {
            case .cancelled: return nil
            case .expired: return .noAnswer
            case .withdrawn: return .withdrawn
            case .declined: return .declined
            case .unavailable, .malformed: return .contextUnavailable
            case .answerOutOfRange, .unscripted: return .drawFailed
            }
        case let error as AuthorizationError: return error.stop
        case is RunDraw.Breach: return .drawFailed
        case is RunBrief.Refusal: return .briefRefused
        case is NoAnswer: return .noPick
        default: return otherwise
        }
    }
}
