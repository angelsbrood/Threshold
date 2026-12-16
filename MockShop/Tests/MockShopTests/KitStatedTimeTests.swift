import Foundation
import MockKit
import Testing

/// Milestone 8, C3: a kit slot states its time in a `<time datetime>`, which the outline's date
/// and time handler reads, in the site's time zone; and the stated time reads back as the same
/// day after today and time, across a month's and a year's end.
struct KitStatedTimeTests {
    static func calendar(_ today: String, zone: String) -> KitCalendar {
        let format = ISO8601DateFormatter()
        return KitCalendar(today: format.date(from: today)!, timeZone: TimeZone(identifier: zone)!)
    }

    @Test("A stated time is the site's day and time, and reads back as the same time")
    func roundTrip() throws {
        let calendar = Self.calendar("2026-12-30T23:30:00Z", zone: "America/Los_Angeles")
        // Today there is the 30th: three days after, across the year's end, is 2 January.
        let time = KitCalendar.Time(dayOffset: 3, time: "09:30")
        #expect(calendar.stated(time) == "2027-01-02T09:30")
        #expect(calendar.time(stated: "2027-01-02T09:30") == time)
        // The same instant in another zone is already the 31st.
        #expect(Self.calendar("2026-12-30T23:30:00Z", zone: "Asia/Tokyo").stated(time) == "2027-01-03T09:30")
        for offset in 1...40 {
            let time = KitCalendar.Time(dayOffset: offset, time: "14:15")
            #expect(calendar.time(stated: calendar.stated(time)) == time)
        }
        // Anything `stated` doesn't write reads as nothing.
        for wrong in ["2027-01-02", "09:30", "2027-01-02T9:30", "2027-13-02T09:30x", ""] {
            #expect(calendar.time(stated: wrong) == nil)
        }
    }
}
