import Foundation

/// The part of a draw question Siri may ask, for a task sent by Siri (milestone 6): whether to go
/// on without a detail the vault doesn't hold, or a date the calendar didn't give. Never a note
/// marked to ask first, or notes that disagree about the time of day: Siri would say their words
/// aloud. Whose details go isn't a question any more: the person chooses on the approval sheet
/// (milestone 9). Nil for a question Siri leaves to the app: one with a note.
public struct SiriQuestion: Sendable, Equatable {
    /// The detail is a date the calendar didn't give (milestone 6 grants, item 6).
    public let missingDate: Bool

    public init?(_ question: DrawQuestion) {
        guard question.sensitive.isEmpty, question.contradictions.isEmpty, question.missing else { return nil }
        missingDate = question.missingDate
    }

    /// The answer for going on without it.
    public var answer: DrawAnswer { DrawAnswer() }
}
