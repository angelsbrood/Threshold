import Foundation

// The checks a run made at the checkout signal before milestone 9's rule took their place (DoD 3).
// No run makes them now, and nothing here is on a run's path: they read the stored passes of
// milestones 4 to 8 as those runs read them, for the development tools.

/// The day and recipient checks a stored pass had on (milestone 8, A3).
public struct SignalChecks: Sendable, Equatable {
    /// The commitment's day against the brief's day words (`DayCheck`).
    public var day: Bool
    /// A message's recipient against the brief's words (`RecipientCheck`).
    public var recipient: Bool

    public init(day: Bool = false, recipient: Bool = false) {
        self.day = day
        self.recipient = recipient
    }
}

/// At the checkout signal, the count without a model (milestone 4, item 4): a ready stands only
/// when the brief's count is the commitment's. A rejudge of a stored run's frames reads it
/// (milestone 8, A2).
public enum CountCheck: Sendable, Equatable {
    case equal
    /// The brief didn't say how many.
    case noBriefCount
    /// The commitment lists nothing to count.
    case noOrderLines
    case differs

    public init(brief: Int?, order: Int?) {
        if brief == nil {
            self = .noBriefCount
        } else if order == nil {
            self = .noOrderLines
        } else if order != brief {
            self = .differs
        } else {
            self = .equal
        }
    }
}

/// At the checkout signal, the day without a model (milestone 8, A3's day check): a ready stands
/// only when the commitment's day is one the brief names. Clef reads "Friday 11 December" on a
/// review page and "tomorrow" in a brief, told the day is Wednesday 9 December, and still finds
/// the page ready; code reads the brief's day words against the site's own record of the
/// commitment, as `CountCheck` reads the count. It only ever stops: a brief whose days it can't
/// read for certain names none, and a commitment with no day (an order, a form) isn't checked.
public enum DayCheck: Sendable, Equatable {
    /// The commitment's day is one the brief names.
    case inTheBrief
    /// The brief names no day this reads for certain: nothing to check.
    case noBriefDay
    /// The commitment has no day.
    case noDay
    /// The commitment's day isn't one the brief names.
    case differs

    /// `offset` is the commitment's day as days after the task's day, nil when it has none;
    /// `weekday` is the task's day of the week as `Calendar` numbers it (1 Sunday … 7 Saturday).
    public init(brief: String, offset: Int?, weekday: Int) {
        guard let offset else { self = .noDay; return }
        guard let days = Self.days(in: brief, weekday: weekday) else { self = .noBriefDay; return }
        self = days.contains(offset) ? .inTheBrief : .differs
    }

    /// The commitment's day as days after `today`, both read in `timeZone` (the site's).
    public static func offset(of start: Date, after today: Date, in timeZone: TimeZone) -> Int? {
        let calendar = calendar(timeZone)
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: start)).day
    }

    /// `today`'s day of the week in `timeZone`, as `Calendar` numbers it.
    public static func weekday(of today: Date, in timeZone: TimeZone) -> Int {
        calendar(timeZone).component(.weekday, from: today)
    }

    /// The days the brief names, as days after the task's day: the union of every phrase read,
    /// so "tomorrow or the day after" is both. Nil when it names none, or names a day in words
    /// this doesn't read for certain ("by Friday", "Friday" alone, "the 14th", "in three days",
    /// "the weekend" said any other way): then nothing is checked.
    public static func days(in brief: String, weekday: Int) -> Set<Int>? {
        if case .days(let days) = reading(brief, weekday: weekday) { days } else { nil }
    }

    /// What a brief says of the day: the days it names, none, or day words this doesn't read
    /// for certain.
    public enum Reading: Sendable, Equatable {
        case days(Set<Int>)
        case none
        case uncertain
    }

    /// The brief's day words read: as `days(in:weekday:)`, telling a brief that names no day from
    /// one that names a day this can't read.
    public static func reading(_ brief: String, weekday: Int) -> Reading {
        var text = " " + brief.lowercased().replacingOccurrences(of: "’", with: "'") + " "
        var days = Set<Int>()
        // Days after today to the coming Monday (7 on a Monday), and to the coming Saturday.
        let toMonday = (2 - weekday + 7) % 7 == 0 ? 7 : (2 - weekday + 7) % 7
        let saturday = (7 - weekday) % 7
        let weekend: Set<Int> = weekday == 1 ? [0] : [saturday, saturday + 1]
        // Simple word boundaries: Unicode's keep "monday's" one word.
        func regex(_ pattern: String) -> Regex<AnyRegexOutput> { try! Regex(pattern).wordBoundaryKind(.simple) }
        func take(_ pattern: String, _ named: (Substring) -> Set<Int>) {
            let regex = regex(pattern)
            for match in text.matches(of: regex) { days.formUnion(named(text[match.range])) }
            text = text.replacing(regex, with: " ")
        }
        take(#"\bthe day after tomorrow\b"#) { _ in [2] }
        take(#"\btomorrow\b"#) { _ in [1] }
        take(#"\b(today|tonight|this (morning|afternoon|evening))\b"#) { _ in [0] }
        take(#"\bnext week\b"#) { _ in Set(toMonday...(toMonday + 6)) }
        take(#"\bthis week\b"#) { _ in Set(0...(toMonday - 1)) }
        take(#"\b(this|the) weekend\b"#) { _ in weekend }
        take(#"\bnext weekend\b"#) { _ in weekend.union(weekend.map { $0 + 7 }) }
        take(#"\b(on|this|next) (sunday|monday|tuesday|wednesday|thursday|friday|saturday)\b(?!s|')"#) { phrase in
            let words = phrase.split(separator: " ")
            let day = Self.weekdays.firstIndex(of: String(words[1]))! + 1
            let ahead = (day - weekday + 7) % 7
            switch words[0] {
            case "next": return ahead == 0 ? [7] : [ahead, ahead + 7]
            default: return ahead == 0 ? [0, 7] : [ahead]
            }
        }
        // Any other day words left: the brief's days aren't certain.
        let unread = [#"\b(sunday|monday|tuesday|wednesday|thursday|friday|saturday)s?\b"#, #"\bweek(end)?s?\b"#, #"\bweekdays?\b"#,
                      #"\bdays?\b"#, #"\bfortnight\b"#, #"\bmonth\b"#,
                      #"\b(january|february|april|june|july|august|september|october|november|december)\b"#,
                      #"\b\d{1,2}(st|nd|rd|th)\b"#, #"\b\d{1,2}\s*(may|mar|march|jan|feb|apr|jun|jul|aug|sep|sept|oct|nov|dec)\b"#,
                      #"\b(may|mar|march|jan|feb|apr|jun|jul|aug|sep|sept|oct|nov|dec)\s*\d{1,2}\b"#, #"\b\d{1,2}/\d{1,2}\b"#]
        if unread.contains(where: { text.contains(regex($0)) }) { return .uncertain }
        return days.isEmpty ? .none : .days(days)
    }

    static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

/// At the checkout signal, a message's recipient without a model (milestone 8, A3's recipient
/// check): a ready stands only when a word of the recipient's name, as the site's record gives
/// it, is a whole word of the brief. "Open the conversation with Ash" doesn't name "Ashby
/// Quint", though the judge read it as the same; "Write to Rowan" names "Rowan Hale". It only
/// ever stops, and a commitment with no recipient isn't checked.
public enum RecipientCheck: Sendable, Equatable {
    case inTheBrief
    /// The commitment has no recipient.
    case noRecipient
    case differs

    public init(brief: String, recipient: String?) {
        guard let recipient else { self = .noRecipient; return }
        let words = Set(Self.words(brief))
        self = Self.words(recipient).filter { $0.count > 1 }.contains(where: words.contains) ? .inTheBrief : .differs
    }

    /// Its words, lowercased: runs of letters, apostrophes and hyphens kept inside a name.
    static func words(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0 == "'" || $0 == "’" || $0 == "-") }.map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "'’-")) }.filter { !$0.isEmpty }
    }
}
