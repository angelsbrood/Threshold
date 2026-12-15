import Foundation

/// A grant (milestone 6, DESIGN-Next 3.1 and DESIGN-Moments 7): one narrow capability on a broad
/// source, for one task. It names the source, what to do there, the dates, what the broker may
/// read, what it gives back and how long it lasts. It's a capability, not access: the broker on
/// the iPhone runs it, and the Mac gets an answer (`GrantOutcome`), never the source's data.
///
/// Its limits are of two kinds, and the sheet says which:
/// - **Always** limits are structural, held by code every time: the window (`longestWindow`),
///   what's read (`reads`), what's given back (`givesBack`), how long it lasts (`lasts`), and
///   which calendars, which the phone takes from the person's own list and the Mac never names.
/// - The **Judged** limit is semantic: which event is "about" the words. A model on the iPhone
///   decides it, so it's measured, not proved, and it may include a near miss.
///
/// It names no calendar: the Mac doesn't know their names, and shouldn't.
public struct Grant: Sendable, Equatable, Codable, Identifiable {
    public var id: UUID
    /// The task it's for. It answers for this task alone (`lasts`).
    public var task: UUID
    public var source: GrantSource
    public var operation: GrantOperation
    /// The dates the broker looks at: at most `longestWindow`. **Always.**
    public var window: DateInterval
    /// What the broker reads of each event: titles and times to find one, times alone for free
    /// time. Never notes, locations, attendees or links. **Always.**
    public var reads: [GrantField]
    /// What the Mac gets: one date, or up to `mostFreeTimes` free times. **Always.**
    public var givesBack: GivesBack
    /// This task only. **Always.**
    public var lasts: Lasts

    /// The longest window a calendar grant may name: 31 days.
    public static let longestWindow: TimeInterval = 31 * 24 * 3600
    /// The window a Health grant reads: the journal's 90 days up to the ask (milestone 8, C4).
    public static let journalWindow: TimeInterval = Double(HealthJournal.days) * 24 * 3600
    /// The most free times a grant gives back.
    public static let mostFreeTimes = 3
    /// The longest "about" a grant may carry, in characters: a phrase from the ask, not a text.
    public static let longestAbout = 120
    /// The shortest and longest free time a grant may ask for, in minutes.
    public static let freeMinutes = 5...720
    /// The most advisories a trigger check takes: a choice's rows' (up to 12 rows on dialect 4),
    /// each with its few.
    public static let mostAdvisories = 36

    public init(id: UUID = UUID(), task: UUID, source: GrantSource = .calendar, operation: GrantOperation, window: DateInterval,
                reads: [GrantField], givesBack: GivesBack, lasts: Lasts = .thisTask) {
        self.id = id
        self.task = task
        self.source = source
        self.operation = operation
        self.window = window
        self.reads = reads
        self.givesBack = givesBack
        self.lasts = lasts
    }

    /// A grant to find the event `about` words name, in `window`: titles and times read, one
    /// date given back.
    public static func findEvent(about: String, in window: DateInterval, task: UUID, id: UUID = UUID()) -> Grant {
        Grant(id: id, task: task, operation: .findEvent(about: about), window: window, reads: [.title, .time], givesBack: .oneDate)
    }

    /// A grant to find free times of at least `minutes` in `window`: times alone read, up to
    /// three free times given back.
    public static func freeTime(atLeast minutes: Int, in window: DateInterval, task: UUID, id: UUID = UUID()) -> Grant {
        Grant(id: id, task: task, operation: .freeTime(minutes: minutes), window: window, reads: [.time], givesBack: .freeTimes)
    }

    /// A use of the standing Health grant (milestone 8, C4): the usual onset hours of the
    /// journal's headaches in the 90 days up to `now`, for the slot handler. Headache times alone
    /// read, one range of hours given back. Each use is its own grant, logged on the phone.
    public static func hoursToAvoid(now: Date, task: UUID, id: UUID = UUID()) -> Grant {
        Grant(id: id, task: task, source: .health, operation: .hoursToAvoid, window: DateInterval(start: now.addingTimeInterval(-journalWindow), end: now),
              reads: [.headacheTime], givesBack: .hours, lasts: .standing)
    }

    /// A use of the standing Health grant on the phone alone: the summary for a clinic, which
    /// leaves the phone only with the release, after its Face ID.
    public static func summary(now: Date, task: UUID, id: UUID = UUID()) -> Grant {
        let operation = GrantOperation.summary
        return Grant(id: id, task: task, source: .health, operation: operation, window: DateInterval(start: now.addingTimeInterval(-journalWindow), end: now),
                     reads: reads(for: operation), givesBack: givesBack(for: operation), lasts: .standing)
    }

    /// A use of the standing Health grant on the phone alone: a choice's rows checked against the
    /// journal's triggers. Its answer stays on the phone.
    public static func triggerCheck(_ advisories: [ShowingAdvisory], now: Date, task: UUID, id: UUID = UUID()) -> Grant {
        let operation = GrantOperation.triggerCheck(advisories: advisories)
        return Grant(id: id, task: task, source: .health, operation: operation, window: DateInterval(start: now.addingTimeInterval(-journalWindow), end: now),
                     reads: reads(for: operation), givesBack: givesBack(for: operation), lasts: .standing)
    }

    /// What the operation reads and gives back, as the constructors make them.
    public static func reads(for operation: GrantOperation) -> [GrantField] {
        switch operation {
        case .findEvent: [.title, .time]
        case .freeTime: [.time]
        case .hoursToAvoid: [.headacheTime]
        case .summary: [.headacheTime, .headacheSeverity, .headacheTriggers, .nauseaTime, .sleepTime]
        case .triggerCheck: [.headacheTriggers]
        }
    }

    public static func givesBack(for operation: GrantOperation) -> GivesBack {
        switch operation {
        case .findEvent: .oneDate
        case .freeTime: .freeTimes
        case .hoursToAvoid: .hours
        case .summary: .release
        case .triggerCheck: .nothing
        }
    }

    /// How long a grant for the operation's source lasts: a calendar grant its task, the Health
    /// grant until the person stops it.
    public static func lasts(for operation: GrantOperation) -> Lasts {
        operation.source == .health ? .standing : .thisTask
    }

    /// Why the grant breaks an Always limit, or nil if it keeps them all: the window, what's read
    /// and given back for its operation, how long it lasts, the "about" words' length and the free
    /// time's. Each end checks it: the Mac before it asks, the phone before it shows the sheet.
    public var breach: String? {
        guard source == operation.source else { return "its operation isn't its source's" }
        guard window.duration > 0 else { return "its window is empty" }
        switch source {
        case .calendar: guard window.duration <= Self.longestWindow else { return "its window is longer than 31 days" }
        case .health: guard window.duration <= Self.journalWindow else { return "its window is longer than the journal's 90 days" }
        }
        guard reads == Self.reads(for: operation) else { return "it reads more or other than its operation needs" }
        guard givesBack == Self.givesBack(for: operation) else { return "it gives back other than its operation's answer" }
        guard lasts == Self.lasts(for: operation) else { return lasts == .standing ? "it outlasts its task" : "it isn't the standing grant's" }
        switch operation {
        case .findEvent(let about):
            let words = about.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return "its \"about\" is empty" }
            guard about.count <= Self.longestAbout else { return "its \"about\" is longer than \(Self.longestAbout) characters" }
        case .freeTime(let minutes):
            guard Self.freeMinutes.contains(minutes) else { return "its free time is outside \(Self.freeMinutes.lowerBound) to \(Self.freeMinutes.upperBound) minutes" }
        case .hoursToAvoid, .summary:
            break
        case .triggerCheck(let advisories):
            guard advisories.count <= Self.mostAdvisories else { return "it checks more than \(Self.mostAdvisories) advisories" }
        }
        return nil
    }

    /// True if `outcome` answers this grant as it may: a found date only for finding an event,
    /// free times only for free time, at most `mostFreeTimes`, each inside the window and each at
    /// least the time asked for. What the Mac takes is checked on the Mac, whatever the phone did.
    public func admits(_ outcome: GrantOutcome) -> Bool {
        func inside(_ interval: DateInterval) -> Bool {
            interval.duration >= 0 && window.start <= interval.start && interval.end <= window.end
        }
        switch (operation, outcome) {
        case (.findEvent, .found(let interval)):
            // An event found may run past the window's end, but it starts inside it.
            return interval.duration >= 0 && window.start <= interval.start && interval.start < window.end
        case (.freeTime(let minutes), .free(let times)):
            return times.count <= Self.mostFreeTimes && times.allSatisfy { inside($0) && $0.duration >= TimeInterval(minutes * 60) }
                && zip(times, times.dropFirst()).allSatisfy { $0.end <= $1.start }
        case (.hoursToAvoid, .hours(let range)):
            return range.from >= 0 && range.from < range.to && range.to <= 24 && range.hours <= HealthJournal.widestOnset
        case (.summary, .summarized):
            return true
        case (.triggerCheck(let advisories), .marked(let count)):
            // Each advisory that matches, or for a showing with none, the judged check's one.
            return count >= 0 && count <= max(advisories.count, 1)
        case (_, .notFound), (_, .declined), (_, .unavailable):
            return true
        default:
            return false
        }
    }
}

/// A source a grant can be for. The phone names the ones it offers in `Hello`.
public enum GrantSource: String, Sendable, Codable, CaseIterable {
    /// The calendars on the iPhone, through EventKit.
    case calendar
    /// Threshold's own headache journal in Health, through HealthKit: the standing grant
    /// (milestone 8, C4).
    case health
}

/// What to do with the source.
public enum GrantOperation: Sendable, Equatable, Hashable {
    /// When is the event the words name? "the dinner with Wren". The words are the ask's own.
    case findEvent(about: String)
    /// When is the person free for at least `minutes`?
    case freeTime(minutes: Int)
    /// Which hours do the journal's headaches usually start in? For the slot handler, inside
    /// Threshold (milestone 8, C4).
    case hoursToAvoid
    /// A summary for a clinic, on the phone alone: it leaves the phone only with the release.
    case summary
    /// A choice's rows' typed advisories checked against the journal's triggers, on the phone
    /// alone: its answer never leaves it.
    case triggerCheck(advisories: [ShowingAdvisory])

    /// The source the operation is for.
    public var source: GrantSource {
        switch self {
        case .findEvent, .freeTime: .calendar
        case .hoursToAvoid, .summary, .triggerCheck: .health
        }
    }

    /// Whether the Mac may ask for it. The summary and the trigger check run on the phone alone,
    /// so the phone refuses either in a grant ask.
    public var askedByMac: Bool {
        switch self {
        case .findEvent, .freeTime, .hoursToAvoid: true
        case .summary, .triggerCheck: false
        }
    }

    /// The operation's kind, as a card and a report name it.
    public var kind: String {
        switch self {
        case .findEvent: "find"
        case .freeTime: "free"
        case .hoursToAvoid: "hours"
        case .summary: "summary"
        case .triggerCheck: "triggers"
        }
    }
}

extension GrantOperation: Codable {
    private enum CodingKeys: String, CodingKey { case find, free, hours, summary, triggers }
    private enum TriggerKeys: String, CodingKey { case advisories }
    private enum FindKeys: String, CodingKey { case about }
    private enum FreeKeys: String, CodingKey { case minutes }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.find) {
            let find = try container.nestedContainer(keyedBy: FindKeys.self, forKey: .find)
            self = .findEvent(about: try find.decode(String.self, forKey: .about))
        } else if container.contains(.free) {
            let free = try container.nestedContainer(keyedBy: FreeKeys.self, forKey: .free)
            self = .freeTime(minutes: try free.decode(Int.self, forKey: .minutes))
        } else if container.contains(.hours) {
            self = .hoursToAvoid
        } else if container.contains(.summary) {
            self = .summary
        } else if container.contains(.triggers) {
            let triggers = try container.nestedContainer(keyedBy: TriggerKeys.self, forKey: .triggers)
            self = .triggerCheck(advisories: try triggers.decode([ShowingAdvisory].self, forKey: .advisories))
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "an operation this build doesn't know"))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .findEvent(let about):
            var find = container.nestedContainer(keyedBy: FindKeys.self, forKey: .find)
            try find.encode(about, forKey: .about)
        case .freeTime(let minutes):
            var free = container.nestedContainer(keyedBy: FreeKeys.self, forKey: .free)
            try free.encode(minutes, forKey: .minutes)
        case .hoursToAvoid:
            try container.encode([String: Int](), forKey: .hours)
        case .summary:
            try container.encode([String: Int](), forKey: .summary)
        case .triggerCheck(let advisories):
            var triggers = container.nestedContainer(keyedBy: TriggerKeys.self, forKey: .triggers)
            try triggers.encode(advisories, forKey: .advisories)
        }
    }
}

/// What the broker reads of an event. There is no case for notes, locations, attendees or links:
/// a grant can't name them.
public enum GrantField: String, Sendable, Codable, CaseIterable {
    case title
    case time
    /// A headache's start time in the journal (milestone 8, C4): not its severity, its triggers
    /// or anything else.
    case headacheTime = "headache-time"
    case headacheSeverity = "headache-severity"
    /// The triggers recorded on a headache, under their one metadata key.
    case headacheTriggers = "headache-triggers"
    case nauseaTime = "nausea-time"
    case sleepTime = "sleep-time"
}

/// What a grant gives back.
public enum GivesBack: String, Sendable, Codable, CaseIterable {
    /// One date: the event's start and end.
    case oneDate = "one-date"
    /// Up to `Grant.mostFreeTimes` free times.
    case freeTimes = "free-times"
    /// One range of hours of the day (milestone 8, C4).
    case hours
    /// To the release sheet, which sends it with the person's Face ID: nothing to the Mac before.
    case release
    /// Nothing: the answer stays on the phone.
    case nothing
}

/// How long a grant lasts.
public enum Lasts: String, Sendable, Codable, CaseIterable {
    /// The task it names, once.
    case thisTask = "this-task"
    /// A use of a standing grant, given once on the phone until the person stops it (milestone 8,
    /// C4). Each use is its own grant, answered once and logged.
    case standing
}
