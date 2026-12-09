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

    /// The longest window a grant may name: 31 days.
    public static let longestWindow: TimeInterval = 31 * 24 * 3600
    /// The most free times a grant gives back.
    public static let mostFreeTimes = 3
    /// The longest "about" a grant may carry, in characters: a phrase from the ask, not a text.
    public static let longestAbout = 120
    /// The shortest and longest free time a grant may ask for, in minutes.
    public static let freeMinutes = 5...720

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

    /// What the operation reads and gives back, as `findEvent` and `freeTime` make them.
    public static func reads(for operation: GrantOperation) -> [GrantField] {
        switch operation {
        case .findEvent: [.title, .time]
        case .freeTime: [.time]
        }
    }

    public static func givesBack(for operation: GrantOperation) -> GivesBack {
        switch operation {
        case .findEvent: .oneDate
        case .freeTime: .freeTimes
        }
    }

    /// Why the grant breaks an Always limit, or nil if it keeps them all: the window, what's read
    /// and given back for its operation, how long it lasts, the "about" words' length and the free
    /// time's. Each end checks it: the Mac before it asks, the phone before it shows the sheet.
    public var breach: String? {
        guard window.duration > 0 else { return "its window is empty" }
        guard window.duration <= Self.longestWindow else { return "its window is longer than 31 days" }
        guard reads == Self.reads(for: operation) else { return "it reads more or other than its operation needs" }
        guard givesBack == Self.givesBack(for: operation) else { return "it gives back other than its operation's answer" }
        guard lasts == .thisTask else { return "it outlasts its task" }
        switch operation {
        case .findEvent(let about):
            let words = about.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return "its \"about\" is empty" }
            guard about.count <= Self.longestAbout else { return "its \"about\" is longer than \(Self.longestAbout) characters" }
        case .freeTime(let minutes):
            guard Self.freeMinutes.contains(minutes) else { return "its free time is outside \(Self.freeMinutes.lowerBound) to \(Self.freeMinutes.upperBound) minutes" }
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
}

/// What to do with the source.
public enum GrantOperation: Sendable, Equatable, Hashable {
    /// When is the event the words name? "the dinner with Wren". The words are the ask's own.
    case findEvent(about: String)
    /// When is the person free for at least `minutes`?
    case freeTime(minutes: Int)

    /// The operation's kind, as a card and a report name it.
    public var kind: String {
        switch self {
        case .findEvent: "find"
        case .freeTime: "free"
        }
    }
}

extension GrantOperation: Codable {
    private enum CodingKeys: String, CodingKey { case find, free }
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
        }
    }
}

/// What the broker reads of an event. There is no case for notes, locations, attendees or links:
/// a grant can't name them.
public enum GrantField: String, Sendable, Codable, CaseIterable {
    case title
    case time
}

/// What a grant gives back.
public enum GivesBack: String, Sendable, Codable, CaseIterable {
    /// One date: the event's start and end.
    case oneDate = "one-date"
    /// Up to `Grant.mostFreeTimes` free times.
    case freeTimes = "free-times"
}

/// How long a grant lasts.
public enum Lasts: String, Sendable, Codable, CaseIterable {
    /// The task it names, once.
    case thisTask = "this-task"
}
