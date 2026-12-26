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
        /// What it did in the task, as the card titles its block: "executor", "planner",
        /// "researcher", "buyer" (milestone 7, A2). Nil on a card from before, which had one agent.
        public var role: String?
        /// Its engine, by name: "claude", a local model's id, "pcc", "scripted". Nil before
        /// milestone 7, when `provider` named it.
        public var engine: String?
        /// Inside the trust domain (a model on the Mac, or PCC): it isn't a party that learned
        /// anything. Nil before milestone 7, when every agent was outside.
        public var inside: Bool?
        /// The seconds its own requests took (milestone 7, A2), where `seconds` is the whole
        /// run's. Nil before milestone 7.
        public var ownSeconds: Int?

        /// A brief longer than `Footprint.briefLimit` bytes is cut to its beginning, at a
        /// character, so a card with several agents stays under the link's frame cap.
        public init(provider: String, brief: String?, wroteBrief: Bool, briefWithheld: Bool = false, sawNoValue: Bool, steps: Int, seconds: Int,
                    role: String? = nil, engine: String? = nil, inside: Bool? = nil, ownSeconds: Int? = nil) {
            self.provider = provider
            self.role = role
            self.engine = engine
            self.inside = inside
            self.ownSeconds = ownSeconds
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

        private enum CodingKeys: String, CodingKey { case provider, brief, wroteBrief, briefWithheld, briefCut, sawNoValue, steps, seconds, role, engine, inside, ownSeconds }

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
            role = try container.decodeIfPresent(String.self, forKey: .role)
            engine = try container.decodeIfPresent(String.self, forKey: .engine)
            inside = try container.decodeIfPresent(Bool.self, forKey: .inside)
            ownSeconds = try container.decodeIfPresent(Int.self, forKey: .ownSeconds)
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
            try container.encodeIfPresent(role, forKey: .role)
            try container.encodeIfPresent(engine, forKey: .engine)
            try container.encodeIfPresent(inside, forKey: .inside)
            try container.encodeIfPresent(ownSeconds, forKey: .ownSeconds)
        }

        /// The brief cut to its beginning, at a character, so that it takes at most `bytes` once
        /// encoded on the wire (a quote or a line break takes two). Marked cut when it was.
        func cut(toEncoded bytes: Int) -> Agent {
            guard let brief, Footprint.encodedLength(brief) > bytes else { return self }
            var copy = self
            // The longest beginning that fits, found by halves: a character takes from one byte on
            // the wire to six (a control character) or more, so a cut guessed from the overshoot
            // could leave nothing.
            let characters = Array(brief)
            var fits = 0, over = characters.count
            while over - fits > 1 {
                let middle = (fits + over) / 2
                if Footprint.encodedLength(String(characters[..<middle])) <= bytes { fits = middle } else { over = middle }
            }
            copy.brief = String(characters[..<fits])
            copy.briefCut = true
            return copy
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
        /// How the profile the approval suggested was chosen: "drawn", "unsure" (none, so the person
        /// picks) or "defaulted"; "answered" on a card from before milestone 9's choice on the sheet.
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
    /// The releases that commit (milestone 8, C3): every one but a sign-in's, which only lets
    /// Threshold into the site.
    public var committed: [Release] {
        releases.filter { !AutofillField.isSignIn($0.fields) }
    }

    /// The sign-ins' releases (C3), each to its site before the agent's first step: told by
    /// their fields (milestone 9, A1).
    public var signIns: [Release] {
        releases.filter { AutofillField.isSignIn($0.fields) }
    }

    /// What came of a site's sign-in the person approved, for the card to tell (milestone 9).
    public struct SignInTold: Sendable, Equatable {
        public enum Use: Sendable {
            /// The site went on to a page behind it.
            case signedIn
            /// A password or a code went into the site's pages, and no page behind them came.
            case given
            case nameAlone
            case unused
        }

        public var release: Release
        public var use: Use
    }

    /// The sign-ins the card tells, one for each site: a name from one approval and a password from
    /// the next are one sign-in. A release from before, whose record says nothing of it, reads as
    /// signed in, as it did.
    public var signInsTold: [SignInTold] {
        var sites: [String] = []
        for release in signIns where !sites.contains(release.endpoint) { sites.append(release.endpoint) }
        return sites.compactMap { site in
            let its = signIns.filter { $0.endpoint == site }
            if let last = its.last(where: { $0.filled.map { AutofillField.isSignIn($0) } ?? true }) {
                return SignInTold(release: last, use: last.signedIn ?? true ? .signedIn : .given)
            }
            return its.last.map { SignInTold(release: $0, use: its.allSatisfy { $0.filled?.isEmpty ?? true } ? .unused : .nameAlone) }
        }
    }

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
        /// The kinds of the person's own content it carried (milestone 8, C5): a visit's note and
        /// headache summary. Never the words. Nil for none.
        public var content: [ReleaseContentKind]?
        /// What the person decided that the site's page had no place for, shown with the
        /// commitment and signed with it (the person's review, 2026-12-18). Nil for none.
        public var notHeld: [DecidedFact]?
        /// The places of the commitment's chosen facts nobody decided, which the sheet marked
        /// (milestone 9, C3). Nil for none.
        public var undecided: [Int]?
        /// The places a note of the person's decided, which the sheet marked as theirs (B2). Nil for none.
        public var noted: [Int]?
        /// Of a sign-in's fields, those Threshold put into the site's pages (milestone 9): a password
        /// released with the name isn't used on a site that never asks for it. Nil where it isn't
        /// known: a release before this, and any but a sign-in's.
        public var filled: [AutofillField]?
        /// Whether the site went on to a page behind its sign-in, in the run a sign-in's release was
        /// for (milestone 9): a site may refuse what it's given. Nil where `filled` is.
        public var signedIn: Bool?

        public init(endpoint: String, profile: UUID, fields: [AutofillField], fromDefault: [AutofillField], commitment: Commitment?,
                    approvedAt: Date, faceID: Bool, content: [ReleaseContentKind]? = nil, notHeld: [DecidedFact]? = nil,
                    undecided: [Int]? = nil, noted: [Int]? = nil) {
            self.noted = noted?.isEmpty == true ? nil : noted
            self.content = content?.isEmpty == true ? nil : content
            self.notHeld = notHeld?.isEmpty == true ? nil : notHeld
            self.undecided = undecided?.isEmpty == true ? nil : undecided
            self.endpoint = endpoint
            self.profile = profile
            self.fields = fields
            self.fromDefault = fromDefault
            self.commitment = commitment
            self.approvedAt = approvedAt
            self.faceID = faceID
        }

        /// As it's written. In a phone's kept file alone (`KeptCards`), a commitment this version
        /// can't read is none, and the rest of the release stays.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let commitment = Result { try container.decodeIfPresent(Commitment.self, forKey: .commitment) }
            self.init(endpoint: try container.decode(String.self, forKey: .endpoint), profile: try container.decode(UUID.self, forKey: .profile),
                      fields: try container.decode([AutofillField].self, forKey: .fields), fromDefault: try container.decode([AutofillField].self, forKey: .fromDefault),
                      commitment: decoder.userInfo[KeptCards.without] == nil ? try commitment.get() : (try? commitment.get()) ?? nil,
                      approvedAt: try container.decode(Date.self, forKey: .approvedAt), faceID: try container.decode(Bool.self, forKey: .faceID),
                      content: try container.decodeIfPresent([ReleaseContentKind].self, forKey: .content),
                      notHeld: try container.decodeIfPresent([DecidedFact].self, forKey: .notHeld),
                      undecided: try container.decodeIfPresent([Int].self, forKey: .undecided),
                      noted: try container.decodeIfPresent([Int].self, forKey: .noted))
            filled = try container.decodeIfPresent([AutofillField].self, forKey: .filled)
            signedIn = try container.decodeIfPresent(Bool.self, forKey: .signedIn)
        }

        public init(_ approval: Authorization) {
            self.init(endpoint: approval.endpoint, profile: approval.profile, fields: approval.fields, fromDefault: approval.fromDefault,
                      commitment: approval.commitment, approvedAt: approval.approvedAt, faceID: approval.method == .faceID, content: approval.content,
                      notHeld: approval.notHeld, undecided: approval.undecided, noted: approval.noted)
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
        /// The grant's source (milestone 8, C4): a line from before it reads as the calendar's.
        public var source: String
        public var operation: String
        public var outcome: String
        public var reason: String?

        public init(source: String = GrantSource.calendar.rawValue, operation: String, outcome: String, reason: String? = nil) {
            self.source = source
            self.operation = operation
            self.outcome = outcome
            self.reason = reason
        }

        public init(_ grant: Grant, outcome: GrantOutcome) {
            var reason: String?
            if case .unavailable(let why) = outcome { reason = why.rawValue }
            self.init(source: grant.source.rawValue, operation: grant.operation.kind, outcome: outcome.kind.rawValue, reason: reason)
        }

        private enum CodingKeys: String, CodingKey { case source, operation, outcome, reason }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            source = try container.decodeIfPresent(String.self, forKey: .source) ?? GrantSource.calendar.rawValue
            operation = try container.decode(String.self, forKey: .operation)
            outcome = try container.decode(String.self, forKey: .outcome)
            reason = try container.decodeIfPresent(String.self, forKey: .reason)
        }
    }

    /// The most of the site's words it carries where the ask left nothing to do.
    public static let mostShown = 6, shownLimit = 200

    /// The longest brief a footprint carries, in bytes.
    public static let briefLimit = 16 * 1024

    /// What every agent's brief on one card may take together, encoded (milestone 7, A2): a card
    /// with several agents stays under the link's frame cap, since cards are sent again on
    /// catch-up and an oversize one would end the session.
    public static let briefBudget = 40 * 1024

    /// A brief's length as the wire's JSON carries it, quotes included.
    static func encodedLength(_ text: String) -> Int {
        (try? JSONEncoder().encode(text).count) ?? text.utf8.count * 6
    }

    /// What the agents' briefs may take together beside an answer (milestone 7, A2 with B4): the
    /// budget less the answer's own encoded length, since the largest answer in characters the
    /// wire escapes takes tens of KiB, and the card holds both.
    static func briefRoom(beside answer: Answer?) -> Int {
        briefBudget - (answer.flatMap { try? JSONEncoder().encode($0).count } ?? 0)
    }

    /// The agents with their briefs sharing `budget`: briefs that fit a fair share keep their
    /// length, and what they leave is shared among the rest, each cut to its share.
    public static func sharingBriefs(_ agents: [Agent], budget: Int = briefBudget) -> [Agent] {
        let lengths = agents.map { $0.brief.map(encodedLength) ?? 0 }
        guard lengths.reduce(0, +) > budget else { return agents }
        var left = budget
        var share = [Int?](repeating: nil, count: agents.count)
        var open = Array(agents.indices)
        // Water-filling: whoever fits the fair share of what's left keeps theirs.
        while !open.isEmpty {
            let fair = left / open.count
            let fitting = open.filter { lengths[$0] <= fair }
            if fitting.isEmpty {
                for index in open { share[index] = fair }
                break
            }
            for index in fitting {
                share[index] = lengths[index]
                left -= lengths[index]
            }
            open.removeAll { fitting.contains($0) }
        }
        return agents.indices.map { agents[$0].cut(toEncoded: share[$0] ?? lengths[$0]) }
    }

    /// However they're set, the agents' briefs share `briefBudget`, less what an answer takes.
    public var agents: [Agent] {
        didSet { agents = Self.sharingBriefs(agents, budget: Self.briefRoom(beside: answer)) }
    }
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
    /// What the task found out, on a site that commits to nothing (milestone 7, B4): facts
    /// from the endpoint's records, never a model's words or a page's text. Nil otherwise.
    public var answer: Answer? {
        didSet { agents = Self.sharingBriefs(agents, budget: Self.briefRoom(beside: answer)) }
    }
    /// A choice mid-task (milestone 7, A5): by counts and a price, never a name. Nil without one.
    public var choice: Choice?
    /// The disclosure ledger's combination rules that it checked and that held, in the task and
    /// across tasks (milestone 7, A6), by id: the card's line for each ("address-and-browsing":
    /// "No one learned both your address and what you looked at."). Nil when no ledger checked.
    public var held: [String]?
    /// The facts the site's record holds after the commit (milestone 9, A1), each with the
    /// site's origin: a confirmation's reference, a state ("Leading" as an option), a reply's
    /// arrival (a time under "Replied"). Nil with none.
    public var status: [Fact]?
    /// The decided fact the rule stopped on (B3, B4 fill it): its label and relation, never a
    /// value, so a stopped card is worded from it. Nil when nothing stopped.
    public var stop: Stop?
    /// The label of the decided fact the Mac couldn't confirm on the page it stopped at (the
    /// planner, 2026-12-23): the card says that, and never that the site had it wrong. Nil otherwise.
    public var unconfirmed: String?
    /// The site's own label for what on the page it stopped at goes against a note the person keeps at home
    /// (the planner, 2026-12-25): the card says that much, and never what the note says. Nil otherwise.
    public var noted: String?
    /// Where the ask left nothing to do by what the site showed (milestone 9): the site's own words that say so, read off its
    /// pages, at most `mostShown` lines of `shownLimit` characters, for the person to read. Nil otherwise.
    public var shown: [String]? {
        didSet { shown = shown.map { $0.prefix(Self.mostShown).map { String($0.prefix(Self.shownLimit)) } } }
    }
    /// The details the site's last page requires, that the commitment needs, and the profile doesn't
    /// have (the planner, 2026-12-24): names of fields, never a value, so the card can say which.
    /// Nil otherwise, and never for one the commitment doesn't need.
    public var lacking: [AutofillField]?
    /// How far a run that didn't complete got with its site (milestone 9), so its card can say what
    /// was and wasn't done there. Nil when it completed, when the site has no last step, or when what
    /// would tell can't be read.
    public var reached: Reached?

    /// How far a run got with its site, from the least.
    public enum Reached: String, Sendable, Codable {
        /// It asked for pages and sent nothing, as the site's own log shows.
        case pages
        /// It never pressed the last page's button, as the handoff's own record shows, though it may
        /// have sent something on the way, such as a chosen time.
        case beforeTheLastStep = "before-the-last-step"
        /// It pressed that button, and no confirmation came: the site may have taken it or not.
        case lastStep = "last-step"
    }

    /// A decided fact that didn't hold, by its label and relation alone.
    public struct Stop: Sendable, Equatable, Codable {
        public var label: String
        public var relation: DecidedFact.Relation

        public init(label: String, relation: DecidedFact.Relation) {
            self.label = label
            self.relation = relation
        }
    }

    /// A reply's arrival, as a status fact's label.
    public static let repliedLabel = "Replied"

    /// When the counterparty replied to the message the task sent (milestone 7, A7), from the
    /// messenger's own log: that a reply came and when, never its words (decision 4). Nil
    /// without one. Transitional (until C2 reads `status`): the "Replied" status fact, set or read.
    public var replied: Date? {
        get {
            status?.lazy.compactMap { fact -> Date? in
                guard fact.label == Self.repliedLabel, case .time(let date, _) = fact.value else { return nil }
                return date
            }.first
        }
        set {
            var facts = (status ?? []).filter { $0.label != Self.repliedLabel }
            if let newValue { facts.append(Fact(Self.repliedLabel, .time(Date(timeIntervalSince1970: newValue.timeIntervalSince1970.rounded(.down)), zone: "UTC"), origin: .site)) }
            status = facts.isEmpty ? nil : facts
        }
    }
    /// The task this one replied on (A7), so its card can say which. Nil for a first turn.
    public var thread: UUID?

    /// What a choice mid-task put to the person, for the card's rows: how many options were shown,
    /// how many the tripwire dropped, the dearest one's price, and whether the person picked one.
    public struct Choice: Sendable, Equatable, Codable {
        public var shown: Int
        public var dropped: Int
        public var topPriceCents: Int?
        public var picked: Bool

        public init(shown: Int, dropped: Int = 0, topPriceCents: Int? = nil, picked: Bool) {
            self.shown = shown
            self.dropped = dropped
            self.topPriceCents = topPriceCents
            self.picked = picked
        }
    }

    /// The agents' briefs share `briefBudget`, less what an answer takes (milestone 7, A2).
    public init(agents: [Agent], draw: Draw? = nil, grants: [GrantAsked]? = nil, releases: [Release] = [], pushes: [Push] = [], roomErased: Bool,
                checksPassed: Bool, answer: Answer? = nil) {
        self.agents = Self.sharingBriefs(agents, budget: Self.briefRoom(beside: answer))
        self.draw = draw
        self.grants = grants
        self.releases = releases
        self.pushes = pushes
        self.roomErased = roomErased
        self.checksPassed = checksPassed
        self.answer = answer
    }

    /// On a site behind a sign-in (milestone 8, C5), how many pages the agent saw, each as an
    /// outline in listed words only; nil for a run not outlined.
    public var outlinePages: Int?

    private enum CodingKeys: String, CodingKey { case agents, draw, grants, releases, pushes, roomErased, checksPassed, answer, choice, held, status, stop, unconfirmed, noted, shown, lacking, reached, thread, outlinePages }

    /// A card kept from dialect 4: the reply's time alone.
    private enum KeptKeys: String, CodingKey { case replied }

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
        choice = try container.decodeIfPresent(Choice.self, forKey: .choice)
        held = try container.decodeIfPresent([String].self, forKey: .held)
        status = try container.decodeIfPresent([Fact].self, forKey: .status)
        stop = try container.decodeIfPresent(Stop.self, forKey: .stop)
        unconfirmed = try container.decodeIfPresent(String.self, forKey: .unconfirmed)
        noted = try container.decodeIfPresent(String.self, forKey: .noted)
        shown = try container.decodeIfPresent([String].self, forKey: .shown)
        lacking = try container.decodeIfPresent([AutofillField].self, forKey: .lacking)
        reached = try container.decodeIfPresent(String.self, forKey: .reached).flatMap(Reached.init)
        if status == nil, let replied = try decoder.container(keyedBy: KeptKeys.self).decodeIfPresent(Date.self, forKey: .replied) {
            self.replied = replied
        }
        thread = try container.decodeIfPresent(UUID.self, forKey: .thread)
        outlinePages = try container.decodeIfPresent(Int.self, forKey: .outlinePages)
    }
}
