import Envelope
import Foundation
import Household

// The person's context on the link (milestone 5, item 2): the Mac asks for the compartment
// for each task, and asks the person a draw question when the draw can't decide. Entries and
// labels, never a profile's value: the tripwire checks these frames as it checks any other.
// The link log records each by its type and size only.

extension LinkWire {
    // MARK: - Context (65–68)

    /// Mac → phone: grant the context compartment for `task`. The phone answers on its own,
    /// with no prompt, until `expires`. Sent again on each new session while it's open.
    public struct ContextAsk: WireFrame, Equatable {
        public static let frameType = FrameType.contextAsk
        public var request: UUID
        public var task: UUID
        public var expires: Date

        public init(request: UUID, task: UUID, expires: Date) {
            self.request = request
            self.task = task
            self.expires = expires
        }
    }

    /// Phone → Mac: the compartment, or why there's none. Never both.
    public struct ContextGrant: WireFrame, Equatable {
        public static let frameType = FrameType.contextGrant
        public var request: UUID
        public var compartment: Compartment?
        public var unavailable: Unavailability?

        public init(request: UUID, compartment: Compartment) {
            self.request = request
            self.compartment = compartment
            unavailable = nil
        }

        public init(request: UUID, unavailable: Unavailability) {
            self.request = request
            compartment = nil
            self.unavailable = unavailable
        }
    }

    /// Mac → phone: a question for the person, until `expires` (DESIGN-Context decisions 3
    /// and 5). Ids only: the phone shows its own labels and words. Sent again on each new
    /// session while it's open, and withdrawn with `AuthorizationWithdrawn`.
    public struct DrawQuestion: WireFrame, Equatable {
        public static let frameType = FrameType.drawQuestion
        public var request: UUID
        public var task: UUID
        public var profiles: [UUID]
        public var sensitive: [UUID]
        public var expires: Date

        public init(request: UUID, task: UUID, question: Household.DrawQuestion, expires: Date) {
            self.request = request
            self.task = task
            profiles = question.profiles
            sensitive = question.sensitive
            self.expires = expires
        }

        public var question: Household.DrawQuestion {
            Household.DrawQuestion(profiles: profiles, sensitive: sensitive)
        }
    }

    /// Phone → Mac: the person's answer.
    public struct DrawAnswer: WireFrame, Equatable {
        public static let frameType = FrameType.drawAnswer
        public var request: UUID
        public var profile: UUID?
        public var allowed: [UUID]

        public init(request: UUID, answer: Household.DrawAnswer) {
            self.request = request
            profile = answer.profile
            allowed = answer.allowed
        }

        public var answer: Household.DrawAnswer {
            Household.DrawAnswer(profile: profile, allowed: allowed)
        }
    }

    /// The part of a phone's answer the Mac reads before it knows the request is open: a
    /// grant's entries are never decoded for a request that's closed.
    struct RequestHeader: Decodable {
        var request: UUID
    }
}
