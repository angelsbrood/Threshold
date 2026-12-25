import Facts
import Foundation
import Grants
import MockKit

/// The phone's calendar for a scenario whose ask needs one (milestone 9, B2; the planner,
/// 2026-12-23): what it answers agrees with what the ask's labels expect, so a run that ends
/// otherwise than with the calendar off did so for having been told. A gate's runs have it off,
/// which is what a person who says "not now" gets; this answers those asks once more, beside it.
///
/// It's made from the expected facts' types alone:
/// - An exact day or time, or a limit, is when the event is ("before the dinner": the dinner's
///   day). A range is the ask's own words ("next week"), so nothing on the calendar goes by the
///   name asked for, as when a person asks for an appointment they don't have yet.
/// - The person is free from the expected day or time: everything before it is busy.
/// - An ask that expects no day has its event where the made-up calendar's dinner is.
public enum ScriptedCalendar {
    public static func channel(expects: [KitExpected]?, now: Date, calendar: Calendar = .current) -> ScriptedGrants {
        let expected = (expects ?? []).lazy.compactMap { When($0, calendar: calendar) }.first
        return ScriptedGrants { grant in
            if grant.isAboutTimes { return free(grant, busy: busy(before: expected, now: now), now: now) }
            let outcome = answer(grant, expected: expected, now: now, calendar: calendar)
            // A day outside the grant's window is one the phone never reads.
            return grant.admits(outcome) ? outcome : .notFound
        }
    }

    /// The first of `grant`'s times that meets none of `busy`, by the phone's own function.
    static func free(_ grant: Grant, busy: [DateInterval], now: Date) -> GrantOutcome {
        guard case .firstFree(let times) = grant.operation, grant.breach == nil else { return .unavailable(.outOfLimits) }
        return CalendarBroker.firstFree(of: times, busy: busy, from: now).map { .free([$0]) } ?? .notFound
    }

    static func busy(before expected: When?, now: Date) -> [DateInterval] {
        expected.flatMap { $0.start > now ? [DateInterval(start: now, end: $0.start)] : nil } ?? []
    }

    /// When a fact is expected, by its type and its relation.
    struct When {
        var start: Date
        /// A day with no time of day.
        var allDay: Bool
        /// Any of several days or times would do.
        var range: Bool

        /// Nil for a fact that names no day, or one that rules days out.
        init?(_ fact: KitExpected, calendar: Calendar) {
            guard fact.relation != .noneOf, fact.relation != .mentions, case .held(let value)? = fact.values.first else { return nil }
            range = fact.relation == .within || fact.relation == .oneOf
            switch value {
            case .date(let day):
                guard let date = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) else { return nil }
                (start, allDay) = (date, true)
            case .time(let time, let zone), .window(let time, _, let zone):
                // The hour on the site's clock is the hour the person reads on theirs.
                var there = calendar
                there.timeZone = TimeZone(identifier: zone) ?? calendar.timeZone
                guard let date = calendar.date(from: there.dateComponents([.year, .month, .day, .hour, .minute], from: time)) else { return nil }
                (start, allDay) = (date, false)
            default:
                return nil
            }
        }
    }

    static func answer(_ grant: Grant, expected: When?, now: Date, calendar: Calendar) -> GrantOutcome {
        switch grant.operation {
        case .findEvent:
            if let expected, expected.range { return .notFound }
            let day = expected?.start ?? calendar.date(byAdding: .day, value: SyntheticCalendar.dinnerDay, to: calendar.startOfDay(for: now))!
            let start = expected?.allDay == false ? day : calendar.date(byAdding: .hour, value: SyntheticCalendar.dinnerHours.lowerBound, to: day)!
            return .found(DateInterval(start: start, duration: 3600))
        case .freeTime, .firstFree, .hoursToAvoid, .summary, .triggerCheck:
            return .unavailable(.outOfLimits)
        }
    }
}
