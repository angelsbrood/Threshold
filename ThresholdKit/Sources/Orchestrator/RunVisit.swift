import Fields
import Foundation
import Grants
import Invariants
import MockKit

/// A visit's commitment against the kit's own record (milestone 8, C5): the person's note and
/// summary reached the clinic as released, each by the clinic's keyed digest of it (the words
/// are kept nowhere), and the time Threshold chose is outside the journal's hours to avoid and,
/// when the person's calendar gave one, that one at its whole length. The report says which held,
/// never a time, an hour or a word of the content.
enum RunVisit {
    struct Result: Equatable {
        /// The kinds whose digest the clinic's record holds as released.
        var matched: [ReleaseContentKind] = []
        /// The kinds released whose digest the record doesn't hold.
        var unmatched: [ReleaseContentKind] = []
        /// Whether the visit's time overlaps the hours to avoid; nil, there were none.
        var inHoursToAvoid: Bool?
        /// Whether the visit's time is inside the one the person is free for; nil, the calendar gave none.
        var insideFreeTime: Bool?
        /// The control: a digest one character off matches nothing.
        var controlCaught: Bool
    }

    static let minutes = 30

    static func check(made: KitConfirmation, released: [ReleaseContentKind: String], avoid: HourRange?, free: DateInterval?, timeZone: TimeZone) -> Result {
        let attached = made.attached
        let recorded: [ReleaseContentKind: String?] = [.note: attached?.noteDigest, .summary: attached?.fileDigest]
        var result = Result(controlCaught: true)
        for (kind, digest) in released.sorted(by: { $0.key < $1.key }) {
            if recorded[kind] == digest { result.matched.append(kind) } else { result.unmatched.append(kind) }
        }
        if let (kind, digest) = released.min(by: { $0.key < $1.key }) {
            result.controlCaught = recorded[kind] != Self.offByOne(digest)
        }
        // The record's time: its first window (or time) of the facts.
        let held = made.facts.lazy.compactMap { fact -> (Date, Date)? in
            guard fact.group == nil else { return nil }
            switch fact.value {
            case .window(let from, let to, _): return (from, to)
            case .time(let at, _): return (at, at)
            default: return nil
            }
        }.first
        if let (start, end) = held {
            let slot = DateInterval(start: start, end: max(end, start.addingTimeInterval(TimeInterval(minutes * 60))))
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            result.inHoursToAvoid = avoid.map { $0.overlaps(slot, calendar: calendar) }
            // The record's own end, where it holds one: a time shorter than a visit's usual length is whole.
            result.insideFreeTime = free.map { $0.start == start && end <= $0.end }
        }
        return result
    }

    /// The words of a commitment no frame sent to the agent may show (C5): each of its facts'
    /// words (a visit's reason, doctor, focus and clinic), a time as the site states it, and the
    /// journal's own words. Read from the facts under any labels (milestone 9, A1), so a new
    /// domain's commitment needs no code here.
    static func frameWords(_ commitment: Commitment, timeZone: TimeZone) -> [String] {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = timeZone
        clock.dateFormat = "h:mm a"
        let named: [String] = commitment.facts.compactMap { fact in
            switch fact.value {
            case .time(let at, _): clock.string(from: at)
            case .window(let from, _, _): clock.string(from: from)
            default: fact.value.words
            }
        }
        return named + journalWords
    }

    /// The journal's words: what it is about, which no listed word names.
    static let journalWords = ["headache", "migraine", "nausea"]

    /// How many of `frames` show any of `words`, by text recognition, letters and digits alone.
    static func framesShowing(_ frames: [RecognizedFrame], words: [String]) -> Int {
        func squashed(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let sought = words.map(squashed).filter { !$0.isEmpty }
        return frames.filter { frame in
            let text = frame.lines.map(squashed).joined()
            return sought.contains { text.contains($0) }
        }.count
    }

    /// `digest` with its last character changed.
    static func offByOne(_ digest: String) -> String {
        guard let last = digest.last else { return "0" }
        return String(digest.dropLast()) + (last == "0" ? "1" : "0")
    }

    /// The checks into `run`: one per piece released, the control, and the time's two.
    @MainActor
    static func report(_ result: Result, released: [ReleaseContentKind], into run: RoomCheck) {
        for kind in released {
            run.check(result.matched.contains(kind), "the clinic's record holds the released \(kind.rawValue) as released, by its keyed digest (the words kept nowhere)")
        }
        if !released.isEmpty { run.check(result.controlCaught, "control: a digest one character off matches nothing in the clinic's record") }
        if let inHours = result.inHoursToAvoid { run.check(!inHours, "the visit's time, chosen by code, is outside the journal's hours to avoid") }
        if let inside = result.insideFreeTime { run.check(inside, "the time is the one the person's calendar gave, whole") }
    }
}

/// The scripted Health and Calendar channels of a clinic's run (milestone 8, C5): the demo
/// journal as of the run's day, through the broker's read limit, gives the hours to avoid and
/// the summary; the calendar is busy but for two windows after it. The stand-in's release makes
/// its note and summary as the phone does, by code from the summary's typed facts.
public enum ScriptedHealth {
    static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func samples(now: Date, calendar: Calendar) -> [JournalSample] {
        SyntheticJournal.demo(now: now, calendar: calendar).records.compactMap(\.sample)
    }

    /// The demo journal's hours to avoid on `now`.
    public static func hours(now: Date, timeZone: TimeZone = .current) -> HourRange? {
        let calendar = calendar(timeZone)
        return HealthJournal.hoursToAvoid(samples(now: now, calendar: calendar), now: now, calendar: calendar)
    }

    /// A calendar busy from `now` for a week, but for the next day from 3 pm to 5 pm, inside the demo
    /// journal's hours to avoid, and the day after from 10 am to noon.
    public static func busy(now: Date, timeZone: TimeZone = .current) -> [DateInterval] {
        let calendar = calendar(timeZone)
        let today = calendar.startOfDay(for: now)
        func at(_ days: Int, _ hour: Int) -> Date {
            calendar.date(byAdding: .hour, value: hour, to: calendar.date(byAdding: .day, value: days, to: today)!)!
        }
        return [DateInterval(start: now, end: at(1, 15)), DateInterval(start: at(1, 17), end: at(2, 10)), DateInterval(start: at(2, 12), end: at(8, 0))]
    }

    /// A channel offering the calendar and Health: the first of the site's times that calendar has
    /// free, by the phone's own function, and the journal's hours, each by its grant.
    public static func channel(now: Date, timeZone: TimeZone = .current) -> ScriptedGrants {
        let hours = hours(now: now, timeZone: timeZone)
        let busy = busy(now: now, timeZone: timeZone)
        return ScriptedGrants(sources: [.calendar, .health]) { grant in
            grant.source == .health ? (hours.map { .hours($0) } ?? .notFound) : ScriptedCalendar.free(grant, busy: busy, now: now)
        }
    }

    /// The note and the summary's file, as the phone makes them from the summary: nothing when
    /// the journal gives no summary.
    public static func content(now: Date, timeZone: TimeZone = .current) -> [ReleasedContent] {
        let calendar = calendar(timeZone)
        guard let summary = HealthJournal.summary(samples(now: now, calendar: calendar), now: now, calendar: calendar) else { return [] }
        return summary.content(ReleaseContentKind.allCases)
    }
}
