import Foundation

/// The phone's answer to a grant: the grant's id and a typed outcome. It holds no text, so what a
/// grant gives back is proved by its type, not promised: there's nowhere for a title, a note or a
/// name to go. `GrantAnswerTests` pins its shape.
public struct GrantAnswer: Sendable, Equatable, Codable {
    public var grant: UUID
    public var outcome: GrantOutcome

    public init(grant: UUID, outcome: GrantOutcome) {
        self.grant = grant
        self.outcome = outcome
    }
}

/// How a grant ended on the phone. Dates and reasons, never a word of the calendar's.
public enum GrantOutcome: Sendable, Equatable, Hashable {
    /// The event the grant asked about: its start and end.
    case found(DateInterval)
    /// The first of the site's times the person is free for, whole. A list on the wire, since up to
    /// three went before milestone 9; `Grant.admits` takes one.
    case free([DateInterval])
    /// The journal's usual onset hours (milestone 8, C4): one typed range, never a headache.
    case hours(HourRange)
    /// The summary for the release was made, on the phone (milestone 8, C4). It isn't here: it
    /// leaves the phone only with the release.
    case summarized
    /// A trigger check marked this many advisories, on the phone (milestone 8, C4).
    case marked(Int)
    /// The broker looked, and nothing in the window was the event, or no time was free.
    case notFound
    /// The person tapped Don't Allow.
    case declined
    /// The grant couldn't be run, for `reason`.
    case unavailable(GrantUnavailable)

    /// The outcome's kind, as the card, the report and the broker's log name it.
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case found
        case free
        case hours
        case summarized
        case marked
        case notFound = "not-found"
        case declined
        case unavailable
    }

    public var kind: Kind {
        switch self {
        case .found: .found
        case .free: .free
        case .hours: .hours
        case .summarized: .summarized
        case .marked: .marked
        case .notFound: .notFound
        case .declined: .declined
        case .unavailable: .unavailable
        }
    }

    /// How many dates, or ranges of hours, it gives back.
    public var returned: Int {
        switch self {
        case .found, .hours: 1
        case .free(let times): times.count
        case .summarized, .marked, .notFound, .declined, .unavailable: 0
        }
    }

    /// It leaves the task without a date the person hasn't yet gone without: nothing matched,
    /// or no model could judge. The Mac then asks the draw's missing-detail question for a
    /// date (milestone 6 grants, item 6). Don't Allow, and the rest, go on without asking.
    public var asksForADate: Bool {
        switch self {
        case .notFound, .unavailable(.noModel): true
        default: false
        }
    }

    /// The dates it gives back, earliest first.
    public var dates: [DateInterval] {
        switch self {
        case .found(let interval): [interval]
        case .free(let times): times
        case .hours, .summarized, .marked, .notFound, .declined, .unavailable: []
        }
    }
}

extension GrantOutcome: Codable {
    // {"kind":"found","dates":[{"start":…,"end":…}]}, {"kind":"unavailable","reason":"no-model"}.
    // {"kind":"hours","hours":{"from":15,"to":19}}. Its only strings are the kind and the reason,
    // each from a fixed set.
    private enum CodingKeys: String, CodingKey { case kind, dates, reason, hours, count }

    /// One date on the wire: its start and end, as numbers.
    private struct Span: Codable {
        var start: Date
        var end: Date
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let dates = try container.decodeIfPresent([Span].self, forKey: .dates)?.map { span -> DateInterval in
            guard span.end >= span.start else {
                throw DecodingError.dataCorruptedError(forKey: .dates, in: container, debugDescription: "a date ends before it starts")
            }
            return DateInterval(start: span.start, end: span.end)
        }
        switch try container.decode(Kind.self, forKey: .kind) {
        case .found:
            guard let dates, dates.count == 1 else {
                throw DecodingError.dataCorruptedError(forKey: .dates, in: container, debugDescription: "a found outcome holds one date")
            }
            self = .found(dates[0])
        case .free:
            self = .free(dates ?? [])
        case .hours:
            self = .hours(try container.decode(HourRange.self, forKey: .hours))
        case .summarized:
            self = .summarized
        case .marked:
            self = .marked(try container.decode(Int.self, forKey: .count))
        case .notFound:
            self = .notFound
        case .declined:
            self = .declined
        case .unavailable:
            self = .unavailable(try container.decode(GrantUnavailable.self, forKey: .reason))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        switch self {
        case .found, .free:
            try container.encode(dates.map { Span(start: $0.start, end: $0.end) }, forKey: .dates)
        case .hours(let range):
            try container.encode(range, forKey: .hours)
        case .marked(let count):
            try container.encode(count, forKey: .count)
        case .summarized:
            break
        case .unavailable(let reason):
            try container.encode(reason, forKey: .reason)
        case .notFound, .declined:
            break
        }
    }
}

/// Why a grant couldn't be run. Each names a kind, never what was found.
public enum GrantUnavailable: String, Sendable, Codable, CaseIterable {
    /// No model on the iPhone can judge "about": Apple Intelligence is off or not ready. There's
    /// no fallback to a weaker match.
    case noModel = "no-model"
    /// iOS doesn't let Threshold read the calendar: denied or restricted.
    case notPermitted = "not-permitted"
    /// The person allows Threshold no calendar.
    case noCalendars = "no-calendars"
    /// The grant breaks an Always limit (`Grant.breach`), so the phone didn't run it.
    case outOfLimits = "out-of-limits"
    /// The grant was used for another task already: it lasts for its own.
    case spent
    /// The source couldn't be read.
    case unreadable
    /// The standing grant isn't on: never given, or the person stopped it (milestone 8, C4).
    case notGranted = "not-granted"
    /// A reason this build doesn't know.
    case other

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = GrantUnavailable(rawValue: raw) ?? .other
    }
}

/// What came back for a grant, as the Mac's desk hands it to the run: the outcome, and the
/// answer's frame body as it arrived, which the run's answer-shape row reads.
public struct GrantReply: Sendable, Equatable {
    public var outcome: GrantOutcome
    /// The answer frame's JSON body; nil when no frame carried it (a scripted channel's).
    public var wire: Data?

    public init(outcome: GrantOutcome, wire: Data? = nil) {
        self.outcome = outcome
        self.wire = wire
    }
}

/// The Mac's way to ask for grants: the paired iPhone over the link (`PhoneGrants`), or a scripted
/// stand-in. `sources` are the ones the phone said it offers; a run asks for nothing else.
public protocol GrantChannel: Sendable {
    /// The task the channel asks for: every grant it carries is for this task.
    var task: UUID { get }
    var sources: [GrantSource] { get async }
    /// Whether the phone can say which of a site's times the person is free for first (milestone 9):
    /// an older one can't, and isn't asked.
    var checksSiteTimes: Bool { get async }
    /// Asks for `grant`, and waits for the phone's answer, its expiry or its withdrawal.
    func ask(_ grant: Grant) async throws -> GrantReply
}
