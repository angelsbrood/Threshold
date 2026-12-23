import Fields
import Foundation
import Handoff
import Household

extension StopReason {
    /// Threshold stopped the task itself, a decision and no failure: no site fits it, what to do
    /// depends on something it can't weigh yet, or nothing the site offers fits what was asked.
    var turnedDown: Bool { [.noSite, .depends, .nothingFits].contains(self) }

    /// Why a run that began has no end: what stopped it; else Threshold's own check, when it
    /// refused every option a page offered (`OfferedCheck.refusedAll`); else a step of the agent's.
    static func shortOfAnEnd(_ stop: StopReason?, refusedAll: Bool) -> StopReason {
        stop ?? (refusedAll ? .nothingFits : .providerFailed)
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
