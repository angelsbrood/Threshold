import Foundation

/// Free times drawn a week at a time (milestone 9, `KitHours.byWeek`), as many sites draw them: a page
/// for each seven days from tomorrow, with a link to the week after and the one before.
extension KitHours {
    /// How many pages its times take.
    var weeks: Int { byWeek == true ? KitCalendar.week(span) : 1 }
}

extension KitCalendar {
    /// Which seven days from tomorrow hold the day `offset` days after today, from 1.
    static func week(_ offset: Int) -> Int { (max(1, offset) - 1) / 7 + 1 }

    /// "Thursday 10 December to Wednesday 16 December": the days of `week`, no further than `hours` offer.
    func weekName(_ week: Int, _ hours: KitHours) -> String {
        let first = week * 7 - 6, last = min(week * 7, hours.span)
        return first == last ? dayName(first) : "\(dayName(first)) to \(dayName(last))"
    }
}

extension KitSpec {
    /// Where a week after the first is, on from the first's path.
    static let week = "/week/"

    /// The page of an item's service's times in `week`: the first is the one every link leads to.
    public func weekPath(item: String, service: String, _ week: Int) -> String {
        path(.slots, item: item, service: service) + (week > 1 ? Self.week + "\(week)" : "")
    }

    /// The times a walk finds free in `window` for `item`'s service, in order.
    func free(_ item: KitItem, _ service: KitService, in window: KitWindow?, on calendar: KitCalendar) -> [KitCalendar.Time] {
        guard let hours = item.hours else { return [] }
        return calendar.times(hours, minutes: service.minutes).filter { time in
            !(item.held?.dayOffset == time.dayOffset && item.held?.time == time.time)
                && !calendar.takenAlready(time, item: item.id, service: service.id, hours: hours) && window?.admits(time, on: calendar) ?? true
        }
    }
}
