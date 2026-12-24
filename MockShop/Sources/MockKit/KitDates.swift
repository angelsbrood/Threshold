import Facts
import Foundation

/// The days a question answered with a date takes (milestone 9): from `first` to `last` days after
/// today, on any weekday or on `weekdays` alone (1 Sunday to 7 Saturday, as an item's hours count
/// them). JSON: `{"first": 1, "last": 90, "weekdays": [2, 3, 4, 5, 6]}`; what's left out is the
/// coming year, every day.
public struct KitDays: Sendable, Codable, Equatable {
    public var first: Int?
    public var last: Int?
    public var weekdays: [Int]?

    public init(first: Int? = nil, last: Int? = nil, weekdays: [Int]? = nil) {
        self.first = first
        self.last = last
        self.weekdays = weekdays
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: ["first", "last", "weekdays"])
        first = try c.maybe("first")
        last = try c.maybe("last")
        weekdays = try c.maybe("weekdays")
    }

    /// The days after today it runs over.
    var range: ClosedRange<Int> {
        let from = first ?? 1
        return from...max(from, last ?? 365)
    }

    var isWellFormed: Bool {
        (first ?? 1) >= 0 && (last ?? 365) >= (first ?? 1) && (last ?? 365) <= 365 && weekdays.map { !$0.isEmpty && $0.allSatisfy((1...7).contains) } ?? true
    }

    func takes(_ day: CalendarDay, on calendar: KitCalendar) -> Bool {
        range.contains(calendar.offset(day)) && weekdays?.contains(calendar.weekday(day)) ?? true
    }
}

extension KitCalendar {
    /// How many days after today `day` is.
    func offset(_ day: CalendarDay) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: start(of: day)).day!
    }

    /// The day `offset` days after today, as a date.
    public func date(_ offset: Int) -> CalendarDay {
        date(at: day(offset))
    }

    /// `at`'s day, in the site's zone.
    func date(at: Date) -> CalendarDay {
        let parts = calendar.dateComponents([.year, .month, .day], from: at)
        return CalendarDay(year: parts.year!, month: parts.month!, day: parts.day!)!
    }

    /// When `day` starts, in the site's zone.
    func start(of day: CalendarDay) -> Date {
        calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day))!
    }

    func weekday(_ day: CalendarDay) -> Int {
        calendar.component(.weekday, from: start(of: day))
    }

    /// `time` on `day`.
    func at(_ time: String, on day: CalendarDay) -> Date {
        start(Time(dayOffset: offset(day), time: time))
    }
}

/// Questions answered with a date (milestone 9): which days each takes, and one that comes after
/// another's answer, a stay's leaving after its arriving.
extension KitSpec {
    /// Why the site doesn't take an answer in dates, by the question's id and in a page's words:
    /// a day the question doesn't take, or one that isn't later than the answer it comes after.
    func refusals(_ given: [String: String], of questions: [KitQuestion], on calendar: KitCalendar) -> [(id: String, words: String)] {
        questions.compactMap { question in
            guard question.style == .date, let day = given[question.id].flatMap({ CalendarDay($0) }) else { return nil }
            guard (question.days ?? KitDays()).takes(day, on: calendar) else { return (question.id, "\(question.label) can't be \(calendar.named(day)).") }
            guard let before = question.after.flatMap(self.question), let earlier = given[before.id].flatMap({ CalendarDay($0) }), day <= earlier else { return nil }
            return (question.id, "\(question.label) must be later than \(before.label).")
        }
    }

    /// The first day a walk with no expectation gives `question`: the first it takes, after the
    /// answer it comes after.
    func firstDay(_ question: KitQuestion, after given: [String: String], on calendar: KitCalendar) -> String? {
        days(question, on: calendar) { _ in true }.first { refusals(given.merging([question.id: $0]) { $1 }, of: [question], on: calendar).isEmpty }
    }

    /// The days `question` takes that `holds` allows, in order, as a page posts them.
    func days(_ question: KitQuestion, on calendar: KitCalendar, where holds: (CalendarDay) -> Bool) -> [String] {
        let days = question.days ?? KitDays()
        return days.range.map(calendar.date).filter { days.takes($0, on: calendar) && holds($0) }.map(\.description)
    }

    /// What's wrong with its questions' dates, in a few words each.
    var dateProblems: [String] {
        var found: [String] = []
        for (place, question) in questions.enumerated() {
            if question.style != .date, question.days != nil || question.after != nil { found.append("the question \(question.id) has days, or comes after another, and isn't a date") }
            if let days = question.days, !days.isWellFormed { found.append("the question \(question.id)'s days are malformed") }
            if let after = question.after, !questions.prefix(place).contains(where: { $0.id == after && $0.style == .date }) {
                found.append("the question \(question.id) comes after \(after), which isn't a date asked before it")
            }
        }
        for entry in commitment {
            guard let to = entry.to else { continue }
            let ends = [entry.from ?? "", to].map { source in source.hasPrefix("answer:") ? question(String(source.dropFirst("answer:".count))) : nil }
            if ends.contains(where: { $0?.style != .date }) || ends[1]?.after != ends[0]?.id {
                found.append("the record's \(entry.label ?? "span") runs from one date's answer to another's that comes after it")
            }
            if entry.times?.count != 2 || entry.times?.contains(where: { Kit.minutes($0) == nil }) == true || entry.times?.last == "00:00" {
                found.append("the record's \(entry.label ?? "span") needs its two times of day, such as [\"15:00\", \"10:00\"], the second not midnight")
            }
        }
        if commitment.contains(where: { $0.to == nil && $0.times != nil }) { found.append("times are a span's: they go with `from` and `to`") }
        return found
    }
}

extension KitStep {
    /// `day` as it's typed into a date box in the room's browser from its first part: its month, its
    /// day and its year in turn, each going on to the next when it's whole.
    public static func keys(_ day: CalendarDay) -> String {
        String(format: "%02d%02d%04d", day.month, day.day, day.year)
    }
}
