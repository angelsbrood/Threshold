import Foundation

/// The synthetic household's calendar (milestone 6 grants): a fortnight of made-up events for
/// the UI tests' fixture, the Simulator's seeded calendar and the end-to-end runs. Synthetic
/// names only. One event's title holds `canary`: it's in the window, so the broker reads it, and
/// it must never appear on the Mac (the run's canary row).
public enum SyntheticCalendar {
    /// A title no task, brief or note holds by chance.
    public static let canary = "Orchid Room 7Q4X"

    public static let home = SourceCalendar(id: "synthetic-home", title: "Home", kind: .own)
    public static let work = SourceCalendar(id: "synthetic-work", title: "Work", kind: .own)
    public static let birthdays = SourceCalendar(id: "synthetic-birthdays", title: "Birthdays", kind: .birthdays)
    public static let holidays = SourceCalendar(id: "synthetic-holidays", title: "Holidays", kind: .subscribed)
    public static let calendars = [home, work, birthdays, holidays]

    /// The words a task uses for the event to find, and the event's day and hours from the
    /// first day: Wren's dinner, three days on, 7 pm to 10 pm.
    public static let about = "the dinner with Wren"
    public static let dinnerDay = 3
    public static let dinnerHours = 19..<22

    /// One event, by its day from the first day and its hours (nil: all day).
    public struct Event: Sendable, Equatable {
        public var calendar: String
        public var title: String
        public var day: Int
        public var hours: Range<Double>?
        public var busy: Bool
    }

    /// The fortnight's events: the dinner, near misses (Wren on another occasion, a dinner with
    /// someone else), the canary's, a working fortnight, Wren's birthday and a holiday.
    public static let events: [Event] = {
        var events = [
            Event(calendar: home.id, title: "Dinner with Wren", day: dinnerDay, hours: Double(dinnerHours.lowerBound)..<Double(dinnerHours.upperBound), busy: true),
            Event(calendar: home.id, title: "Lunch with Wren", day: 6, hours: 12.5..<13.5, busy: true),
            Event(calendar: home.id, title: "Dinner with Ash", day: 2, hours: 19..<21, busy: true),
            Event(calendar: home.id, title: "\(canary) tasting menu", day: 5, hours: 20..<22, busy: true),
            Event(calendar: home.id, title: "Swim", day: 1, hours: 7..<8, busy: true),
            Event(calendar: home.id, title: "Pay rent", day: 1, hours: nil, busy: false),
            Event(calendar: work.id, title: "Design review", day: 1, hours: 14..<16, busy: true),
            Event(calendar: work.id, title: "Planning", day: 2, hours: 10..<12, busy: true),
            Event(calendar: birthdays.id, title: "Wren's birthday", day: 4, hours: nil, busy: false),
            Event(calendar: holidays.id, title: "Bank holiday", day: 8, hours: nil, busy: false),
        ]
        for day in 0..<14 {
            events.append(Event(calendar: work.id, title: "Standup", day: day, hours: 9.5..<9.75, busy: true))
        }
        return events
    }()

    /// The events as slots, by calendar, from `start`'s day in `calendar`'s time zone.
    public static func slots(from start: Date, calendar: Calendar = .current) -> [String: [Slot]] {
        let first = calendar.startOfDay(for: start)
        var slots: [String: [Slot]] = [:]
        for (index, event) in events.enumerated() {
            guard let interval = interval(of: event, from: first, calendar: calendar) else { continue }
            slots[event.calendar, default: []].append(Slot(id: "synthetic-\(index)", title: event.title, interval: interval, busy: event.busy))
        }
        return slots
    }

    /// `event`'s dates, from `first`, a midnight.
    public static func interval(of event: Event, from first: Date, calendar: Calendar = .current) -> DateInterval? {
        guard let day = calendar.date(byAdding: .day, value: event.day, to: first) else { return nil }
        guard let hours = event.hours else {
            return calendar.date(byAdding: .day, value: 1, to: day).map { DateInterval(start: day, end: $0) }
        }
        return DateInterval(start: day.addingTimeInterval(hours.lowerBound * 3600), duration: (hours.upperBound - hours.lowerBound) * 3600)
    }

    /// The calendar as a scripted source, from `start`.
    public static func source(from start: Date = Date(), access: CalendarAccess = .full, afterRequest: CalendarAccess = .full,
                              calendar: Calendar = .current) -> ScriptedEventSource {
        ScriptedEventSource(calendars: calendars, events: slots(from: start, calendar: calendar), access: access, afterRequest: afterRequest)
    }
}
