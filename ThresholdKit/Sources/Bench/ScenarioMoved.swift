import Foundation
import MockKit

extension ScenarioFile {
    /// The file with its whole world `weeks` weeks later (milestone 9): its today, every date it
    /// holds, and every day of a month it writes out, in the site, the asks and their labels alike,
    /// so what's right stays right and every weekday stands. The times a site counts from today
    /// follow by themselves.
    ///
    /// A web agent may know the real date, as Claude Code tells Claude: on a site whose own day is
    /// behind it, whatever closed in between looks closed. The file itself never changes. A month or
    /// a season with no day stays as it's written, and so does the household, birthdays and all, whose
    /// entries a run only puts in the order they were written: somebody has to have read those.
    public func moved(weeks: Int) throws -> ScenarioFile {
        guard weeks != 0 else { return self }
        let days = MovedDays(weeks: weeks, today: today)
        func moved(_ value: Any) -> Any {
            switch value {
            case let text as String: days.moved(text)
            case let list as [Any]: list.map(moved)
            case let object as [String: Any]: object.mapValues(moved)
            default: value
            }
        }
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(self))
        return try EvalFolder.decoder.decode(ScenarioFile.self, from: JSONSerialization.data(withJSONObject: moved(object)))
    }

    /// How many times it names a month and no day of it, as in "December water bill": those `moved`
    /// leaves as they're written, so a pass that moves its sites says how many it served.
    public func monthsAlone() throws -> Int {
        func count(_ value: Any) -> Int {
            switch value {
            case let text as String: MovedDays.monthsAlone(in: text)
            case let list as [Any]: list.map(count).reduce(0, +)
            case let object as [String: Any]: object.values.map(count).reduce(0, +)
            default: 0
            }
        }
        return count(try JSONSerialization.jsonObject(with: JSONEncoder().encode(self)))
    }
}

/// Days written in words and as dates, moved by whole weeks.
struct MovedDays {
    let weeks: Int
    /// The file's own day: a day with no year is the next one from about half a year before it.
    let today: String

    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    private func later(_ year: Int, _ month: Int, _ day: Int) -> DateComponents? {
        let at = DateComponents(year: year, month: month, day: day)
        guard at.isValidDate(in: Self.calendar), let date = Self.calendar.date(from: at) else { return nil }
        return Self.calendar.dateComponents([.year, .month, .day], from: Self.calendar.date(byAdding: .day, value: 7 * weeks, to: date)!)
    }

    /// The first day that `matches` from `days` days after the file's own.
    private func first(from days: Int, _ matches: DateComponents) -> DateComponents? {
        let parts = today.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let own = Self.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              let start = Self.calendar.date(byAdding: .day, value: days - 1, to: own),
              let found = Self.calendar.nextDate(after: start, matching: matches, matchingPolicy: .strict) else { return nil }
        return Self.calendar.dateComponents([.year, .month, .day], from: found)
    }

    func moved(_ text: String) -> String {
        guard text.contains(where: \.isNumber) else { return text }
        var text = text
        text.replace(/\b(20\d\d)-(\d\d)-(\d\d)/.wordBoundaryKind(.simple)) { match in
            guard let to = later(Int(match.1)!, Int(match.2)!, Int(match.3)!) else { return String(match.0) }
            return String(format: "%04d-%02d-%02d", to.year!, to.month!, to.day!)
        }
        // "12 March", "12 March 2027", and both ends of "8 to 27 March".
        text.replace(/\b(?:(\d{1,2}) (to|and|or|–) )?(\d{1,2}) (January|February|March|April|May|June|July|August|September|October|November|December)\b(?:(,? )(20\d\d)\b)?/.wordBoundaryKind(.simple)) { match in
            let month = Self.months.firstIndex(of: String(match.4))! + 1, last = Int(match.3)!
            guard let year = match.6.flatMap({ Int($0) }) ?? first(from: -180, DateComponents(month: month, day: last))?.year, let to = later(year, month, last) else { return String(match.0) }
            var from = ""
            if let first = match.1.flatMap({ Int($0) }), let word = match.2 {
                guard let start = later(year, month, first) else { return String(match.0) }
                from = "\(start.day!)" + (start.month == to.month ? "" : " \(Self.months[start.month! - 1])") + " \(word) "
            }
            return from + "\(to.day!) \(Self.months[to.month! - 1])" + (match.5.map { "\($0)\(to.year!)" } ?? "")
        }
        // "on the 19th", with nothing after it that the number could belong to ("the 19th century").
        text.replace(/\b(on|by|until|before|after|from) the (\d{1,2})(?:st|nd|rd|th)\b(?! \w)/.wordBoundaryKind(.simple)) { match in
            guard let next = first(from: 0, DateComponents(day: Int(match.2)!)), let to = later(next.year!, next.month!, next.day!) else { return String(match.0) }
            return "\(match.1) the \(to.day!)\(Self.ending(to.day!))"
        }
        return text
    }

    static func monthsAlone(in text: String) -> Int {
        text.matches(of: /\b(\d{1,2} )?(?:January|February|March|April|May|June|July|August|September|October|November|December)\b/.wordBoundaryKind(.simple)).count { $0.1 == nil }
    }

    private static func ending(_ day: Int) -> String {
        switch day {
        case 1, 21, 31: "st"
        case 2, 22: "nd"
        case 3, 23: "rd"
        default: "th"
        }
    }
}
