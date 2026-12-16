import Foundation
import Grants
@testable import Orchestrator
import Testing

/// Milestone 8, C3: the date and time handler's pick by code: the earliest slot inside the
/// calendar's free time and outside the hours to avoid, and none when nothing fits.
struct OutlineSlotsTests {
    static let zone = TimeZone(identifier: "America/Los_Angeles")!

    static func date(_ text: String) -> Date {
        let format = DateFormatter()
        format.timeZone = zone
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return format.date(from: text)!
    }

    static let whens: [String?] = ["2026-12-18T15:00", "2026-12-18T09:00", nil, "2026-12-18T13:45", "2026-12-19T10:00"]

    @Test("The earliest slot is picked; the hours to avoid and the free time each rule slots out, and a mutation of either changes the pick")
    func pick() {
        #expect(OutlineSlots.pick(Self.whens, free: nil, avoid: nil, timeZone: Self.zone) == 1)
        // Morning headaches: 8 to 11 avoided, so 13:45 is next.
        let mornings = HourRange(from: 8, to: 11)
        #expect(OutlineSlots.pick(Self.whens, free: nil, avoid: mornings, timeZone: Self.zone) == 3)
        // A slot that runs into the hours to avoid is out: 13:45 to 14:15 overlaps 14.
        #expect(OutlineSlots.pick(Self.whens, free: nil, avoid: HourRange(from: 8, to: 11), timeZone: Self.zone, minutes: 30) == 3)
        #expect(OutlineSlots.pick(Self.whens, free: nil, avoid: HourRange(from: 14, to: 16), timeZone: Self.zone) == 1)
        #expect(OutlineSlots.pick(["2026-12-18T13:45"], free: nil, avoid: HourRange(from: 14, to: 16), timeZone: Self.zone) == nil)
        // Free only the afternoon of the 18th, and mornings avoided: 13:45 fits, 15:00 too, the earlier wins.
        let afternoon = [DateInterval(start: Self.date("2026-12-18T12:00"), end: Self.date("2026-12-18T18:00"))]
        #expect(OutlineSlots.pick(Self.whens, free: afternoon, avoid: mornings, timeZone: Self.zone) == 3)
        // Free only the 19th: its 10:00 is the one left, unless mornings are avoided.
        let nineteenth = [DateInterval(start: Self.date("2026-12-19T09:00"), end: Self.date("2026-12-19T12:00"))]
        #expect(OutlineSlots.pick(Self.whens, free: nineteenth, avoid: nil, timeZone: Self.zone) == 4)
        #expect(OutlineSlots.pick(Self.whens, free: nineteenth, avoid: mornings, timeZone: Self.zone) == nil)
        // Nothing stated, nothing picked.
        #expect(OutlineSlots.pick([nil, "half past nine"], free: nil, avoid: nil, timeZone: Self.zone) == nil)
    }
}
