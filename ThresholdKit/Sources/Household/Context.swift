import Fields
import Foundation

/// The person's context as a task's draw reads it (milestone 5, item 2): the entries and the
/// delivery profiles by label, never a profile's value. The phone grants it for each task
/// (`ContextGrant`); the Mac holds it in memory for the task's draw and keeps only the draw.
///
/// Printing, interpolating or dumping it gives counts, never an entry's text or a label.
public struct Compartment: Sendable, Equatable, Codable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// One context entry, as granted: what the draw needs of it, and nothing of where it came from.
    public struct Entry: Sendable, Equatable, Codable, Identifiable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        public var id: UUID
        public var text: String
        public var kind: ContextEntry.Kind
        public var sensitive: Bool
        public var written: Date
        public var profile: UUID?

        public init(id: UUID, text: String, kind: ContextEntry.Kind, sensitive: Bool, written: Date, profile: UUID?) {
            self.id = id
            self.text = text
            self.kind = kind
            self.sensitive = sensitive
            self.written = written
            self.profile = profile
        }

        public init(_ entry: ContextEntry) {
            self.init(id: entry.id, text: entry.text, kind: entry.kind, sensitive: entry.sensitive, written: entry.written, profile: entry.profile)
        }

        public var description: String { "‹\(kind.rawValue) entry›" }
        public var debugDescription: String { description }
        public var customMirror: Mirror { Mirror(self, children: EmptyCollection<Mirror.Child>()) }
    }

    /// A delivery profile by its label and the fields it holds.
    public struct Profile: Sendable, Equatable, Codable, Identifiable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        public var id: UUID
        public var label: String
        public var fields: [AutofillField]

        public init(id: UUID, label: String, fields: [AutofillField]) {
            self.id = id
            self.label = label
            self.fields = fields.sorted()
        }

        public init(_ profile: DeliveryProfile) {
            self.init(id: profile.id, label: profile.label, fields: profile.fields)
        }

        public var description: String { "‹profile, \(fields.count) fields›" }
        public var debugDescription: String { description }
        public var customMirror: Mirror { Mirror(self, children: EmptyCollection<Mirror.Child>()) }
    }

    public var entries: [Entry]
    public var profiles: [Profile]
    /// The profile a release reads when nothing chooses another.
    public var defaultProfile: UUID
    /// Entries the phone left out because they hold a particular now (item 1's flag).
    public var heldBack: Int
    /// The sign-ins compartment's entries (milestone 8, C3): each site's origin, name and the
    /// fields it holds, so a run knows the site it can sign in to; never a value. Absent from a
    /// phone before it.
    public var signIns: [SignInEntry]?

    public init(entries: [Entry], profiles: [Profile], defaultProfile: UUID, heldBack: Int = 0, signIns: [SignInEntry]? = nil) {
        self.entries = entries
        self.profiles = profiles
        self.defaultProfile = defaultProfile
        self.heldBack = heldBack
        self.signIns = signIns
    }

    /// The sign-in entry for a site's origin, or nil.
    public func signIn(origin: String) -> SignInEntry? {
        (signIns ?? []).first { $0.origin == origin }
    }

    public func profile(_ id: UUID) -> Profile? {
        profiles.first { $0.id == id }
    }

    /// The release choice for `id`: that profile, with the default filling what it lacks.
    public func choice(_ id: UUID) -> ReleaseChoice? {
        guard let named = profile(id), let fallback = profile(defaultProfile) else { return nil }
        return ReleaseChoice(profile: named.id, label: named.label, held: named.fields,
                             defaultHeld: named.id == fallback.id ? [] : fallback.fields)
    }

    /// The default profile alone.
    public var defaultChoice: ReleaseChoice? {
        choice(defaultProfile)
    }

    /// Entries by kind, for a report that counts.
    public var kinds: [ContextEntry.Kind: Int] {
        entries.reduce(into: [:]) { $0[$1.kind, default: 0] += 1 }
    }

    /// Why it can't be used as granted, or nil if it can: the default profile must be one of
    /// its profiles, and no id may repeat.
    public var malformation: String? {
        if profile(defaultProfile) == nil { return "its default profile isn't among its profiles" }
        if Set(profiles.map(\.id)).count != profiles.count { return "a profile's id repeats" }
        if Set(entries.map(\.id)).count != entries.count { return "an entry's id repeats" }
        if heldBack < 0 { return "it holds back a negative count" }
        return nil
    }

    public var description: String {
        "‹compartment: \(entries.count) entries (\(entries.filter(\.sensitive).count) ask first), \(profiles.count) profiles, \(heldBack) held back›"
    }

    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: EmptyCollection<Mirror.Child>()) }
}

extension ContextEntry: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "‹\(kind.rawValue) entry›" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: EmptyCollection<Mirror.Child>()) }
}

/// Why the phone granted no compartment. Each names a kind, never what was found.
public enum Unavailability: String, Sendable, Codable, CaseIterable, Error {
    /// The vault couldn't be read.
    case vaultUnreadable = "vault-unreadable"
    /// The grant wouldn't fit in a frame (probe 6: no paging).
    case tooLarge = "too-large"
    /// A profile's label holds a particular now.
    case label
    /// The phone's tripwire refused the grant.
    case tripwire
}

extension VaultStore.State {
    /// What the phone grants for a task (milestone 5, item 2): every entry but those that hold
    /// a particular now, which are left out and counted (the person, 2026-12-07), and the
    /// profiles by label and fields. A label that holds a profile's value now grants nothing.
    /// It reads no value: the checks run on the digest.
    public func grant() -> Result<Compartment, Unavailability> {
        if directory.profiles.contains(where: { digest.held(in: $0.label) != nil }) { return .failure(.label) }
        let flagged = self.flagged
        let entries = context.filter { flagged[$0.id] == nil }.map(Compartment.Entry.init)
        return .success(Compartment(entries: entries, profiles: directory.profiles.map(Compartment.Profile.init),
                                    defaultProfile: directory.defaultProfile, heldBack: context.count - entries.count, signIns: directory.signIns))
    }
}

extension Directory {
    /// The release choice for profile `id`, as the phone checks an ask against its own vault:
    /// that profile, with the default filling what it lacks. Nil for a profile it doesn't hold.
    public func choice(_ id: UUID) -> ReleaseChoice? {
        guard let named = profile(id), let fallback = profile(defaultProfile) else { return nil }
        return ReleaseChoice(profile: named.id, label: named.label, held: named.fields,
                             defaultHeld: named.id == fallback.id ? [] : fallback.fields)
    }
}

/// A question the draw asks the person on the phone before the room starts (DESIGN-Context
/// decisions 3 and 5): which delivery profile, of `profiles`, and which of the `sensitive`
/// entries may be used. Ids only: the phone shows its own labels and words. `missing` (item 3)
/// says the task may need something the vault doesn't hold: answering goes on without it, and
/// the person's no is cancelling the task.
public struct DrawQuestion: Sendable, Equatable, Codable {
    public var profiles: [UUID]
    public var sensitive: [UUID]
    public var missing: Bool
    /// With `missing`: the detail is a date the calendar couldn't give (milestone 6 grants, item
    /// 6: no on-device model to judge which event), not one the vault lacks.
    public var missingDate: Bool
    /// Entries drawn into a booking's brief that disagree about the time of day (milestone 6
    /// breadth's follow-up, `DrawRules.contradictions`), in groups: the person keeps one entry
    /// of each group, or none, and the rest play no part in the task.
    public var contradictions: [[UUID]]
    /// The autocomplete fields the routed site's record will ask for (milestone 9, A1, dialect
    /// 5), so the phone words which profile to use by what it'll give: an address, a card,
    /// contact details. Field names, never a value. Nil when the Mac
    /// doesn't know them, which reads as the shop's.
    public var fields: [AutofillField]?
    /// The routed site's name, when the Mac knows it (dialect 5). Nil otherwise.
    public var site: String?

    public init(profiles: [UUID] = [], sensitive: [UUID] = [], missing: Bool = false, missingDate: Bool = false, contradictions: [[UUID]] = [],
                fields: [AutofillField]? = nil, site: String? = nil) {
        self.profiles = profiles
        self.sensitive = sensitive
        self.missing = missing || missingDate
        self.missingDate = missingDate
        self.contradictions = contradictions
        self.fields = fields.map { Set($0).sorted() }
        self.site = site
    }

    /// True if there's nothing to ask.
    public var isEmpty: Bool {
        profiles.isEmpty && sensitive.isEmpty && !missing && contradictions.isEmpty
    }

    // `missing`, `date`, `contradictions`, `fields` and `site` are written only when there are
    // some, so item 2's questions read and write as they did.
    private enum CodingKeys: String, CodingKey { case profiles, sensitive, missing, date, contradictions, fields, site }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try container.decode([UUID].self, forKey: .profiles)
        sensitive = try container.decode([UUID].self, forKey: .sensitive)
        missingDate = try container.decodeIfPresent(Bool.self, forKey: .date) ?? false
        missing = try container.decodeIfPresent(Bool.self, forKey: .missing) ?? missingDate
        contradictions = try container.decodeIfPresent([[UUID]].self, forKey: .contradictions) ?? []
        fields = try container.decodeIfPresent([AutofillField].self, forKey: .fields)
        site = try container.decodeIfPresent(String.self, forKey: .site)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(profiles, forKey: .profiles)
        try container.encode(sensitive, forKey: .sensitive)
        if missing { try container.encode(true, forKey: .missing) }
        if missingDate { try container.encode(true, forKey: .date) }
        if !contradictions.isEmpty { try container.encode(contradictions, forKey: .contradictions) }
        try container.encodeIfPresent(fields, forKey: .fields)
        try container.encodeIfPresent(site, forKey: .site)
    }

    /// True if `answer` answers it: a profile it offered (none if it offered none), only
    /// entries it asked about, each once, and at most one kept of each group that disagrees.
    public func admits(_ answer: DrawAnswer) -> Bool {
        let profileFits = profiles.isEmpty ? answer.profile == nil : answer.profile.map(profiles.contains) == true
        let keptFits = Set(answer.kept).count == answer.kept.count
            && answer.kept.allSatisfy { id in contradictions.contains { $0.contains(id) } }
            && contradictions.allSatisfy { group in group.filter(answer.kept.contains).count <= 1 }
        return profileFits && keptFits && Set(answer.allowed).count == answer.allowed.count && Set(answer.allowed).isSubset(of: sensitive)
    }
}

/// The person's answer: the profile chosen, if one was asked, the entries they said may be
/// used, and the entry kept of each group that disagrees. An entry asked about and not allowed
/// stays, as does every entry of a group but the one kept.
public struct DrawAnswer: Sendable, Equatable, Codable {
    public var profile: UUID?
    public var allowed: [UUID]
    /// The entry kept of each group of `DrawQuestion.contradictions`: a group with none here
    /// keeps none (milestone 6 breadth's follow-up).
    public var kept: [UUID]

    public init(profile: UUID? = nil, allowed: [UUID] = [], kept: [UUID] = []) {
        self.profile = profile
        self.allowed = allowed
        self.kept = kept
    }

    // `kept` is written only when there are some, so an answer reads and writes as it did.
    private enum CodingKeys: String, CodingKey { case profile, allowed, kept }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        profile = try container.decodeIfPresent(UUID.self, forKey: .profile)
        allowed = try container.decode([UUID].self, forKey: .allowed)
        kept = try container.decodeIfPresent([UUID].self, forKey: .kept) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(profile, forKey: .profile)
        try container.encode(allowed, forKey: .allowed)
        if !kept.isEmpty { try container.encode(kept, forKey: .kept) }
    }
}

/// What the card shows of a task's draw: the entries drawn and the profile, by id (the phone
/// shows its own kinds and labels), and how many entries stayed and were held back. Never a
/// text: the Mac keeps only the draw. `followedTheAsk` (item 3) says the ask and the vault
/// disagreed, and the ask was followed (DESIGN-Context decision 3).
public struct DrawLine: Sendable, Equatable, Codable {
    public var drawn: [UUID]
    public var profile: UUID?
    public var stayed: Int
    public var heldBack: Int
    public var followedTheAsk: Bool
    /// The task went on without a detail the vault didn't hold: the person answered the
    /// question that said so (milestone 6).
    public var wentOnWithout: Bool

    public init(drawn: [UUID] = [], profile: UUID?, stayed: Int, heldBack: Int = 0, followedTheAsk: Bool = false, wentOnWithout: Bool = false) {
        self.drawn = drawn
        self.profile = profile
        self.stayed = stayed
        self.heldBack = heldBack
        self.followedTheAsk = followedTheAsk
        self.wentOnWithout = wentOnWithout
    }

    // `followedTheAsk` and `wentOnWithout` are written only when true, so earlier cards read
    // and write as they did.
    private enum CodingKeys: String, CodingKey { case drawn, profile, stayed, heldBack, followedTheAsk, wentOnWithout }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        drawn = try container.decode([UUID].self, forKey: .drawn)
        profile = try container.decodeIfPresent(UUID.self, forKey: .profile)
        stayed = try container.decode(Int.self, forKey: .stayed)
        heldBack = try container.decode(Int.self, forKey: .heldBack)
        followedTheAsk = try container.decodeIfPresent(Bool.self, forKey: .followedTheAsk) ?? false
        wentOnWithout = try container.decodeIfPresent(Bool.self, forKey: .wentOnWithout) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(drawn, forKey: .drawn)
        try container.encodeIfPresent(profile, forKey: .profile)
        try container.encode(stayed, forKey: .stayed)
        try container.encode(heldBack, forKey: .heldBack)
        if followedTheAsk { try container.encode(true, forKey: .followedTheAsk) }
        if wentOnWithout { try container.encode(true, forKey: .wentOnWithout) }
    }
}

/// Why a run got no compartment or no answer: it stops before the room. Each names a kind.
public enum ContextError: Error, Sendable, Equatable, CustomStringConvertible {
    case unavailable(Unavailability)
    /// The phone didn't answer before the request expired.
    case expired
    /// The request was withdrawn: the task was cancelled or ended.
    case withdrawn
    /// What came can't be used as it is.
    case malformed(String)
    /// The answer named a profile the question didn't offer, or an entry it didn't ask about.
    case answerOutOfRange
    /// A scripted run met a question its answers don't cover.
    case unscripted
    /// The phone declined the question or the ask, for the reason given (words that name no value).
    case declined(String)
    /// The person cancelled the task at the question (a scripted `missing:cancel`).
    case cancelled

    public var description: String {
        switch self {
        case .unavailable(.vaultUnreadable): "the iPhone couldn't read its vault"
        case .unavailable(.tooLarge): "the context is too large to send"
        case .unavailable(.label): "a profile's label holds a particular"
        case .unavailable(.tripwire): "the iPhone's tripwire stopped the context"
        case .expired: "the iPhone didn't answer in time"
        case .withdrawn: "the request was withdrawn"
        case .malformed(let why): "the context can't be used (\(why))"
        case .answerOutOfRange: "the answer wasn't one the question offered"
        case .unscripted: "no scripted answer for the question"
        case .declined(let reason): "the iPhone declined (\(reason))"
        case .cancelled: "the person cancelled the task at the question"
        }
    }
}

/// Where a run's context comes from (`Orchestrator.Options.context`): the phone over the
/// link in the Mac app, a household file with scripted answers in threshold-dev.
public protocol ContextSource: Sendable {
    /// The compartment, as granted for this task.
    func compartment() async throws -> Compartment
    /// Asks the person, and returns their answer once `question` admits it.
    func ask(_ question: DrawQuestion) async throws -> DrawAnswer
    /// Puts the draw's line on the task's card, where there is one.
    func show(_ line: DrawLine) async
    /// Whether its people are invented: true only of a source that reads a household made for
    /// practice. The phone's never says so, nor does one that says nothing.
    var isInvented: Bool { get }
}

extension ContextSource {
    public var isInvented: Bool { false }
}
