import Fields
import Foundation

/// A decided fact as the brief says it (milestone 9, B2): its label, then its relation and value
/// in fixed English words, by code ("Maximum bid: at most $60.00"; "Time: no later than 09:00"). The
/// label is the writer's, and the value's words are the person's, so each line is read by the judge
/// before it goes (`FactNeeds.reads`).
public enum FactLines {
    /// "Label: value", one line.
    public static func line(_ fact: DecidedFact) -> String {
        let label = fact.label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return "\(label): \(said(fact))"
    }

    /// What a line calls its detail when the writer's own name for it tells of someone: its type, "Number".
    public static func plain(_ fact: DecidedFact) -> String {
        let type = fact.values.first?.key ?? ""
        return type.isEmpty ? "Detail" : type.prefix(1).uppercased() + type.dropFirst()
    }

    /// Whether all its line says is a yes or a no: the label is then the whole of what's said, and an option may be one too.
    public static func isAYesOrANo(_ fact: DecidedFact) -> Bool {
        [true, false].contains { Fact.Value.yesNo($0).shown == said(fact).lowercased() }
    }

    /// The relation and the values in words.
    public static func said(_ fact: DecidedFact) -> String {
        let values = fact.values.map(value)
        let isWhen = fact.values.first?.isWhen == true
        switch fact.relation {
        case .equal: return values.first ?? ""
        case .atMost: return (isWhen ? "no later than " : "at most ") + (values.first ?? "")
        case .atLeast: return (isWhen ? "no earlier than " : "at least ") + (values.first ?? "")
        case .within: return values.count == 2 ? "between \(values[0]) and \(values[1])" : values.first ?? ""
        case .oneOf: return list(values)
        case .noneOf: return "not " + list(values)
        }
    }

    /// "a", "a or b", "a, b or c".
    static func list(_ values: [String]) -> String {
        values.count < 2 ? values.first ?? "" : values.dropLast().joined(separator: ", ") + " or " + values[values.count - 1]
    }

    /// One decided value in words: a held type's, or a time of day, "16:00".
    public static func value(_ value: DecidedFact.Value) -> String {
        switch value {
        case .held(let held): Self.value(held)
        case .clock(let clock): clock.description
        }
    }

    /// One value in words.
    public static func value(_ value: Fact.Value) -> String {
        switch value {
        case .time(let at, let zone):
            return clock(at, zone: zone) + " on " + day(at, zone: zone)
        case .date(let day):
            return Self.day(day)
        case .window(let from, let to, let zone):
            if day(from, zone: zone) == day(to, zone: zone) { return "between \(clock(from, zone: zone)) and \(clock(to, zone: zone)) on \(day(from, zone: zone))" }
            return "between \(clock(from, zone: zone)) on \(day(from, zone: zone)) and \(clock(to, zone: zone)) on \(day(to, zone: zone))"
        case .duration(let seconds):
            if seconds > 0, seconds % 3600 == 0 { return "\(seconds / 3600) hour\(seconds == 3600 ? "" : "s")" }
            let minutes = seconds / 60
            return "\(minutes) minute\(minutes == 1 ? "" : "s")"
        default:
            return value.shown
        }
    }

    /// "Thursday 17 December".
    static func day(_ day: CalendarDay) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 12))!
        return format(date, zone: calendar.timeZone, "EEEE d MMMM")
    }

    static func day(_ date: Date, zone: String) -> String {
        format(date, zone: TimeZone(identifier: zone) ?? TimeZone(identifier: "UTC")!, "EEEE d MMMM")
    }

    static func clock(_ date: Date, zone: String) -> String {
        format(date, zone: TimeZone(identifier: zone) ?? TimeZone(identifier: "UTC")!, "HH:mm")
    }

    static func format(_ date: Date, zone: TimeZone, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
