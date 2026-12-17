import Fields
import Foundation

/// The part of a draw question Siri may ask, for a task sent by Siri (milestone 6; the person,
/// 2026-12-09: Siri may show and say the profiles' labels). Which profile, with or without a
/// missing detail beside it, or a missing detail alone. Never a note marked to ask first, or
/// notes that disagree about the time of day: Siri would say their words aloud. Nil for a
/// question Siri leaves to the app: one with a note, one with a profile this iPhone holds no
/// label for, or two profiles with the same label, which a spoken answer couldn't tell apart.
public struct SiriQuestion: Sendable, Equatable {
    /// A profile Siri offers: its id, and the label it shows and says.
    public struct Choice: Sendable, Equatable {
        public let profile: UUID
        public let label: String
    }

    /// The profiles, in the question's order; empty for a missing detail alone.
    public let choices: [Choice]
    /// The task may need a detail the vault doesn't hold: answering goes on without it.
    public let missing: Bool
    /// The detail is a date the calendar didn't give (milestone 6 grants, item 6).
    public let missingDate: Bool
    /// The fields the routed site will ask for, for the words of which profile to use (milestone
    /// 9, A1; the kind's id before).
    public let fields: [AutofillField]?

    /// `labels` are this iPhone's, by profile id.
    public init?(_ question: DrawQuestion, labels: [UUID: String]) {
        guard question.sensitive.isEmpty, question.contradictions.isEmpty, !question.isEmpty else { return nil }
        var choices: [Choice] = []
        for id in question.profiles {
            let label = labels[id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !label.isEmpty else { return nil }
            choices.append(Choice(profile: id, label: label))
        }
        let spoken = Set(choices.map { $0.label.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) })
        guard spoken.count == choices.count else { return nil }
        self.choices = choices
        missing = question.missing
        missingDate = question.missingDate
        fields = question.fields
    }

    /// The answer for choosing `choice`, or, for a missing detail alone, for going on without it.
    public func answer(_ choice: Choice? = nil) -> DrawAnswer {
        DrawAnswer(profile: choice?.profile)
    }
}
