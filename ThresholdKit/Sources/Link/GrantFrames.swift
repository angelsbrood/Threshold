import Envelope
import Foundation
import Grants

// Grants on the link (milestone 6): the Mac asks the phone to run a grant for a task, and the
// phone answers with a typed outcome. The ask carries the grant, which names no calendar, and
// its "about" words are the ask's own; the answer carries dates and kinds, never a word of the
// calendar's. The tripwire checks both as it checks any other frame, and the link log records
// each by its type and size only.

extension LinkWire {
    // MARK: - Grants (70–71)

    /// Mac → phone: run `grant` for its task, until `expires`. The person answers on the grant
    /// sheet. Sent again on each new session while it's open, and withdrawn with
    /// `AuthorizationWithdrawn`.
    public struct GrantAsk: WireFrame, Equatable {
        public static let frameType = FrameType.grantAsk
        public var grant: Grant
        public var expires: Date

        public init(grant: Grant, expires: Date) {
            self.grant = grant
            self.expires = expires
        }

        /// The request is the grant's own id.
        public var request: UUID { grant.id }
        public var task: UUID { grant.task }
    }

    /// Phone → Mac: how the grant ended. Its outcome holds no text (`GrantOutcome`).
    public struct GrantAnswer: WireFrame, Equatable {
        public static let frameType = FrameType.grantAnswer
        public var request: UUID
        public var outcome: GrantOutcome

        public init(request: UUID, outcome: GrantOutcome) {
            self.request = request
            self.outcome = outcome
        }
    }
}
