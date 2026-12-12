import Fields
import Foundation
import Grants
import Household

/// Who learned what in a task (remit item 7; milestone 6, DESIGN-Moments 6.2): the facts the Mac
/// checked, typed, for the phone to word in its own language. It names ids, field names and
/// counts, never a value. One part is text: each agent's brief, word for word as it was sent.
/// The link's tripwire leaves exactly that key path to the phone, which checks the brief itself
/// and, if it holds one of the person's details, drops it and says so (`briefWithheld`) without
/// ending the session.
///
/// It rides on the card (`LinkWire.Card.footprint`), so it's sent again on catch-up and kept in
/// the phone's `cards.json`. Every field but `agents` and `releases` is optional or defaults, so
/// a later footprint with more parts still decodes here.
public struct Footprint: Sendable, Equatable, Codable {
    /// An agent that worked on the task. One today; a list so a card for several agents needs no
    /// new frame (DESIGN-Moments 6.3).
    public struct Agent: Sendable, Equatable, Codable {
        /// As the card names it: "claude", "scripted".
        public var provider: String
        /// What it was told, word for word: every request's brief. Nil only when an end dropped
        /// it (`briefWithheld`).
        public var brief: String?
        /// Threshold's local layer wrote the brief; without it, the brief is the task as the
        /// person wrote it, with where the browser starts.
        public var wroteBrief: Bool
        /// The phone found one of the person's details in the brief, and dropped it.
        public var briefWithheld: Bool
        /// The brief was longer than `Footprint.briefLimit`, and is its beginning.
        public var briefCut: Bool
        /// Every request to it was scanned and held no value the vault could release (section 6,
        /// rows 1 and 2).
        public var sawNoValue: Bool
        public var steps: Int
        /// Its run, from the room's start to its deletion, in whole seconds.
        public var seconds: Int

        /// A brief longer than `Footprint.briefLimit` bytes is cut to its beginning, at a
        /// character, so a card with several agents stays under the link's frame cap.
        public init(provider: String, brief: String?, wroteBrief: Bool, briefWithheld: Bool = false, sawNoValue: Bool, steps: Int, seconds: Int) {
            self.provider = provider
            if let brief, brief.utf8.count > Footprint.briefLimit {
                var cut = Substring(brief)
                while cut.utf8.count > Footprint.briefLimit { cut = cut.dropLast() }
                self.brief = String(cut)
                briefCut = true
            } else {
                self.brief = brief
                briefCut = false
            }
            self.wroteBrief = wroteBrief
            self.briefWithheld = briefWithheld
            self.sawNoValue = sawNoValue
            self.steps = steps
            self.seconds = seconds
        }

        private enum CodingKeys: String, CodingKey { case provider, brief, wroteBrief, briefWithheld, briefCut, sawNoValue, steps, seconds }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            provider = try container.decode(String.self, forKey: .provider)
            brief = try container.decodeIfPresent(String.self, forKey: .brief)
            wroteBrief = try container.decodeIfPresent(Bool.self, forKey: .wroteBrief) ?? false
            briefWithheld = try container.decodeIfPresent(Bool.self, forKey: .briefWithheld) ?? false
            briefCut = try container.decodeIfPresent(Bool.self, forKey: .briefCut) ?? false
            sawNoValue = try container.decode(Bool.self, forKey: .sawNoValue)
            steps = try container.decode(Int.self, forKey: .steps)
            seconds = try container.decode(Int.self, forKey: .seconds)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(provider, forKey: .provider)
            try container.encodeIfPresent(brief, forKey: .brief)
            if wroteBrief { try container.encode(true, forKey: .wroteBrief) }
            if briefWithheld { try container.encode(true, forKey: .briefWithheld) }
            if briefCut { try container.encode(true, forKey: .briefCut) }
            try container.encode(sawNoValue, forKey: .sawNoValue)
            try container.encode(steps, forKey: .steps)
            try container.encode(seconds, forKey: .seconds)
        }
    }

    /// What the Mac's draw did with the person's context, beyond the card's line.
    public struct Draw: Sendable, Equatable, Codable {
        /// The entries drawn into the brief, and those that went to the last mile alone.
        public var brief: [UUID]
        public var lastMile: [UUID]
        /// Ask-first entries the person allowed, and those they kept back.
        public var allowed: [UUID]
        public var keptBack: [UUID]
        /// How the release's profile was chosen: "drawn", "answered" or "defaulted".
        public var profileSource: String

        public init(brief: [UUID] = [], lastMile: [UUID] = [], allowed: [UUID] = [], keptBack: [UUID] = [], profileSource: String) {
            self.brief = brief
            self.lastMile = lastMile
            self.allowed = allowed
            self.keptBack = keptBack
            self.profileSource = profileSource
        }
    }

    /// A release to the endpoint, as the phone approved and signed it (rule 7): the same profile,
    /// fields, default's fields and commitment.
    public struct Release: Sendable, Equatable, Codable {
        public var endpoint: String
        public var profile: UUID
        public var fields: [AutofillField]
        public var fromDefault: [AutofillField]
        public var commitment: Commitment?
        /// When the person sent it: with the rest, what the release's signature covers.
        public var approvedAt: Date
        /// With Face ID on the paired iPhone; false for the stub.
        public var faceID: Bool

        public init(endpoint: String, profile: UUID, fields: [AutofillField], fromDefault: [AutofillField], commitment: Commitment?,
                    approvedAt: Date, faceID: Bool) {
            self.endpoint = endpoint
            self.profile = profile
            self.fields = fields
            self.fromDefault = fromDefault
            self.commitment = commitment
            self.approvedAt = approvedAt
            self.faceID = faceID
        }

        public init(_ approval: Authorization) {
            self.init(endpoint: approval.endpoint, profile: approval.profile, fields: approval.fields, fromDefault: approval.fromDefault,
                      commitment: approval.commitment, approvedAt: approval.approvedAt, faceID: approval.method == .faceID)
        }
    }

    /// What Apple's push service carried for the task: notices that a request waited, never
    /// what it held (`PushSummary`).
    public enum Push: String, Sendable, Codable, CaseIterable {
        case authorization
        case question
        /// The task's Live Activity's updates: its phase alone (milestone 6, item 7).
        case progress
    }

    /// A grant the run asked for: the operation's kind ("find", "free"), the outcome's
    /// ("found", "not-found", …) and, when it couldn't run, the reason's. Strings from fixed sets,
    /// kept as strings so a kind this build doesn't know still decodes.
    public struct GrantAsked: Sendable, Equatable, Codable {
        public var operation: String
        public var outcome: String
        public var reason: String?

        public init(operation: String, outcome: String, reason: String? = nil) {
            self.operation = operation
            self.outcome = outcome
            self.reason = reason
        }

        public init(_ grant: Grant, outcome: GrantOutcome) {
            var reason: String?
            if case .unavailable(let why) = outcome { reason = why.rawValue }
            self.init(operation: grant.operation.kind, outcome: outcome.kind.rawValue, reason: reason)
        }
    }

    /// The longest brief a footprint carries, in bytes.
    public static let briefLimit = 16 * 1024

    public var agents: [Agent]
    public var draw: Draw?
    /// The grants the run asked the phone for (milestone 6 grants, item 6): each one's kind and
    /// its outcome's, never a date. Nil when none was asked. The counts stay on the phone.
    public var grants: [GrantAsked]?
    public var releases: [Release]
    public var pushes: [Push]
    /// The browser's room was stopped, and its folder and disk clone deleted.
    public var roomErased: Bool
    /// Every one of the run's checks passed.
    public var checksPassed: Bool
    /// What the task found out, for a kind that commits to nothing (milestone 7, B4): typed rows
    /// from the endpoint's records, never a model's words or a page's text. Nil otherwise.
    public var answer: Answer?

    public init(agents: [Agent], draw: Draw? = nil, grants: [GrantAsked]? = nil, releases: [Release] = [], pushes: [Push] = [], roomErased: Bool,
                checksPassed: Bool, answer: Answer? = nil) {
        self.agents = agents
        self.draw = draw
        self.grants = grants
        self.releases = releases
        self.pushes = pushes
        self.roomErased = roomErased
        self.checksPassed = checksPassed
        self.answer = answer
    }

    private enum CodingKeys: String, CodingKey { case agents, draw, grants, releases, pushes, roomErased, checksPassed, answer }

    /// A kind of push this build doesn't know is left out, not a card that fails to decode: the
    /// phone keeps a card a newer Mac sends.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        agents = try container.decode([Agent].self, forKey: .agents)
        draw = try container.decodeIfPresent(Draw.self, forKey: .draw)
        grants = try container.decodeIfPresent([GrantAsked].self, forKey: .grants)
        releases = try container.decodeIfPresent([Release].self, forKey: .releases) ?? []
        pushes = try (container.decodeIfPresent([String].self, forKey: .pushes) ?? []).compactMap(Push.init(rawValue:))
        roomErased = try container.decode(Bool.self, forKey: .roomErased)
        checksPassed = try container.decode(Bool.self, forKey: .checksPassed)
        answer = try container.decodeIfPresent(Answer.self, forKey: .answer)
    }
}
