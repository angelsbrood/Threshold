import Envelope
import Fields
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
        /// The task may need something the vault doesn't hold (item 3). Written only when true.
        public var missing: Bool
        /// With `missing`: a date the calendar couldn't give (milestone 6 grants, item 6).
        /// Written only when true.
        public var missingDate: Bool
        /// Entries that disagree about the time of day, in groups (milestone 6 breadth's
        /// follow-up). Written only when there are some.
        public var contradictions: [[UUID]]
        public var expires: Date
        /// The autocomplete fields the routed site's record will ask for, for the sheet's words on
        /// which profile to use (milestone 9, A1; the kind's id before): field names, never a
        /// value. Written only when the Mac knows them; nil reads as the shop's.
        public var fields: [AutofillField]?
        /// The routed site's name. Written only when the Mac knows it.
        public var site: String?

        public init(request: UUID, task: UUID, question: Household.DrawQuestion, expires: Date) {
            self.request = request
            self.task = task
            profiles = question.profiles
            sensitive = question.sensitive
            missing = question.missing
            missingDate = question.missingDate
            contradictions = question.contradictions
            fields = question.fields
            site = question.site
            self.expires = expires
        }

        public var question: Household.DrawQuestion {
            Household.DrawQuestion(profiles: profiles, sensitive: sensitive, missing: missing, missingDate: missingDate, contradictions: contradictions, fields: fields, site: site)
        }

        private enum CodingKeys: String, CodingKey { case request, task, profiles, sensitive, missing, date, contradictions, expires, fields, site }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            request = try container.decode(UUID.self, forKey: .request)
            task = try container.decode(UUID.self, forKey: .task)
            profiles = try container.decode([UUID].self, forKey: .profiles)
            sensitive = try container.decode([UUID].self, forKey: .sensitive)
            missingDate = try container.decodeIfPresent(Bool.self, forKey: .date) ?? false
            missing = try container.decodeIfPresent(Bool.self, forKey: .missing) ?? missingDate
            contradictions = try container.decodeIfPresent([[UUID]].self, forKey: .contradictions) ?? []
            expires = try container.decode(Date.self, forKey: .expires)
            fields = try container.decodeIfPresent([AutofillField].self, forKey: .fields)
            site = try container.decodeIfPresent(String.self, forKey: .site)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(request, forKey: .request)
            try container.encode(task, forKey: .task)
            try container.encode(profiles, forKey: .profiles)
            try container.encode(sensitive, forKey: .sensitive)
            if missing { try container.encode(true, forKey: .missing) }
            if missingDate { try container.encode(true, forKey: .date) }
            if !contradictions.isEmpty { try container.encode(contradictions, forKey: .contradictions) }
            try container.encode(expires, forKey: .expires)
            try container.encodeIfPresent(fields, forKey: .fields)
            try container.encodeIfPresent(site, forKey: .site)
        }
    }

    /// Phone → Mac: the person's answer.
    public struct DrawAnswer: WireFrame, Equatable {
        public static let frameType = FrameType.drawAnswer
        public var request: UUID
        public var profile: UUID?
        public var allowed: [UUID]
        /// The entry kept of each group that disagrees (milestone 6 breadth's follow-up).
        /// Written only when there are some.
        public var kept: [UUID]

        public init(request: UUID, answer: Household.DrawAnswer) {
            self.request = request
            profile = answer.profile
            allowed = answer.allowed
            kept = answer.kept
        }

        public var answer: Household.DrawAnswer {
            Household.DrawAnswer(profile: profile, allowed: allowed, kept: kept)
        }

        private enum CodingKeys: String, CodingKey { case request, profile, allowed, kept }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            request = try container.decode(UUID.self, forKey: .request)
            profile = try container.decodeIfPresent(UUID.self, forKey: .profile)
            allowed = try container.decode([UUID].self, forKey: .allowed)
            kept = try container.decodeIfPresent([UUID].self, forKey: .kept) ?? []
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(request, forKey: .request)
            try container.encodeIfPresent(profile, forKey: .profile)
            try container.encode(allowed, forKey: .allowed)
            if !kept.isEmpty { try container.encode(kept, forKey: .kept) }
        }
    }

    /// The part of a phone's answer the Mac reads before it knows the request is open: a
    /// grant's entries are never decoded for a request that's closed.
    struct RequestHeader: Decodable {
        var request: UUID
    }
}
