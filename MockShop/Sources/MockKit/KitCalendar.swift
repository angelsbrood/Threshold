import Facts
import Foundation

/// A kit site's days and times (milestone 7, B2): the days after today it offers, in its own
/// time zone, each item's times on them, and which are taken before anyone looks, the same
/// ones every run. A time's id is `d3-0930`: three days after today, at 09:30. Ids never look
/// like a phone number or a date.
public struct KitCalendar: Sendable {
    public let today: Date
    /// How the site spells a time.
    public let ids: KitTimeIDs
    let calendar: Calendar
    /// The coming year's days as `monthDay` spells them ("dec10"), the day after today first.
    private let monthDays: [String]

    /// The site's own time zone, in which its pages state their times.
    public var timeZone: TimeZone { calendar.timeZone }

    public init(today: Date, timeZone: TimeZone, ids: KitTimeIDs = .dayOffset) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        self.calendar = calendar
        self.today = today
        self.ids = ids
        if ids == .monthDay {
            let format = DateFormatter()
            format.calendar = calendar
            format.timeZone = timeZone
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "MMMd"
            let start = calendar.startOfDay(for: today)
            monthDays = (1...366).map { format.string(from: calendar.date(byAdding: .day, value: $0, to: start)!).lowercased() }
        } else {
            monthDays = []
        }
    }

    /// `time` as the site spells it: `d3-0930`, or `dec10-0930`.
    public func id(_ time: Time) -> String {
        switch ids {
        case .dayOffset: time.id
        case .monthDay: monthDays[min(max(time.dayOffset, 1), monthDays.count) - 1] + "-" + time.time.replacingOccurrences(of: ":", with: "")
        }
    }

    /// `time` as a page states it in a `<time datetime>` (milestone 8, C3): the day in the
    /// site's time zone and the time, `2026-12-18T09:30`, which the outline's date and time
    /// handler reads. Never drawn: the agent sees the time's own text.
    public func stated(_ time: Time) -> String {
        let day = calendar.date(byAdding: .day, value: time.dayOffset, to: calendar.startOfDay(for: today))!
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02dT", parts.year!, parts.month!, parts.day!) + time.time
    }

    /// The days after today a stated time is, and its time, if it's one `stated` writes.
    public func time(stated: String) -> Time? {
        let pieces = stated.split(separator: "T")
        guard pieces.count == 2, pieces[1].count == 5 else { return nil }
        let date = pieces[0].split(separator: "-").compactMap { Int($0) }
        guard date.count == 3, let day = calendar.date(from: DateComponents(year: date[0], month: date[1], day: date[2])) else { return nil }
        guard let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: day).day else { return nil }
        return Time(dayOffset: offset, time: String(pieces[1]))
    }

    /// The time the site's spelling `id` names, if it's well formed (and, spelled by month and
    /// day, within the coming year).
    public func time(id: String) -> Time? {
        switch ids {
        case .dayOffset:
            return Time(id: id)
        case .monthDay:
            guard let dash = id.lastIndex(of: "-"), let index = monthDays.firstIndex(of: String(id[..<dash])) else { return nil }
            let time = Time(id: "d\(index + 1)" + id[dash...])
            return time.flatMap { self.id($0) == id ? $0 : nil }
        }
    }

    /// One time an item offers: days after today, and "HH:mm".
    public struct Time: Sendable, Hashable, Comparable {
        public var dayOffset: Int
        public var time: String

        public init(dayOffset: Int, time: String) {
            self.dayOffset = dayOffset
            self.time = time
        }

        /// "d3-0930".
        public var id: String { "d\(dayOffset)-\(time.replacingOccurrences(of: ":", with: ""))" }

        /// The time named by `id`, or nil.
        public init?(id: String) {
            let parts = id.split(separator: "-")
            guard parts.count == 2, parts[0].first == "d", let offset = Int(parts[0].dropFirst()), offset >= 1, parts[1].count == 4,
                  parts[1].allSatisfy(\.isNumber) else { return nil }
            let digits = parts[1]
            let time = "\(digits.prefix(2)):\(digits.suffix(2))"
            guard Kit.minutes(time) != nil else { return nil }
            self.init(dayOffset: offset, time: time)
        }

        public static func < (lhs: Time, rhs: Time) -> Bool {
            (lhs.dayOffset, lhs.time) < (rhs.dayOffset, rhs.time)
        }
    }

    /// The day `offset` days after today, at midnight.
    public func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: today))!
    }

    /// When `time` starts.
    public func start(_ time: Time) -> Date {
        let minutes = Kit.minutes(time.time) ?? 0
        return day(time.dayOffset).addingTimeInterval(TimeInterval(minutes * 60))
    }

    /// "Saturday 12 December".
    public func dayName(_ offset: Int) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_GB")
        format.timeZone = calendar.timeZone
        format.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return format.string(from: day(offset))
    }

    /// An instant as the site's pages state it: "Thursday 10 December, 10:00", in its zone.
    public func named(_ at: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_GB")
        format.timeZone = calendar.timeZone
        format.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = calendar.timeZone
        clock.dateFormat = "HH:mm"
        return format.string(from: at) + ", " + clock.string(from: at)
    }

    /// A day as the site's pages state it: "Thursday 10 December".
    public func named(_ day: CalendarDay) -> String {
        guard let at = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) else { return day.description }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_GB")
        format.timeZone = calendar.timeZone
        format.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return format.string(from: at)
    }

    /// Every time `hours` offers for a service of `minutes`, open or taken, in order: each one
    /// starting before closing, or where the hours say so, ending by it.
    public func times(_ hours: KitHours, minutes: Int) -> [Time] {
        guard let opens = Kit.minutes(hours.opens), let closes = Kit.minutes(hours.closes), hours.every > 0 else { return [] }
        let last = hours.endsByClosing == true ? closes - max(minutes, 1) : closes - 1
        return (1...max(1, hours.span)).flatMap { offset -> [Time] in
            guard hours.days.contains(calendar.component(.weekday, from: day(offset))) else { return [] }
            return stride(from: opens, through: last, by: hours.every).map { Time(dayOffset: offset, time: String(format: "%02d:%02d", $0 / 60, $0 % 60)) }
        }
    }

    /// Whether `time` was taken before anyone looked: one in `takenOneIn`, picked from the
    /// item's and the service's ids and the time as the site spells it, so it's the same every
    /// run (and, spelled as the booking site spells it, the same times as it takes).
    public func takenAlready(_ time: Time, item: String, service: String, hours: KitHours) -> Bool {
        guard hours.takenOneIn > 1 else { return false }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in "\(item)/\(service)/\(id(time))".utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash % UInt64(hours.takenOneIn) == 0
    }
}

/// The site's simulated clock: the time of day it is after `requests` requests.
extension KitClock {
    public func now(after requests: Int) -> String {
        let minutes = (Kit.minutes(startsAt) ?? 0) + requests * minutesPerRequest
        let clamped = min(minutes, 23 * 60 + 59)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }
}
