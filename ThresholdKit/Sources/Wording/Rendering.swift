import Fields
import Foundation

/// The canonical renderings of each type of value, in the phone's locale and time zone
/// (milestone 9, C1). Code makes them, from the typed value alone; the model is given the first
/// and told to copy it, and the check accepts any of them. Each list is short on purpose: a
/// text that words a value some other way falls back to "label: value" lines.
public struct Rendering: Sendable {
    public var locale: Locale
    /// The phone's own zone. A time in another zone is said with its zone's name.
    public var timeZone: TimeZone
    /// Now, for whether a date says its year.
    public var now: Date

    public init(locale: Locale = .current, timeZone: TimeZone = .current, now: Date = Date()) {
        self.locale = locale
        self.timeZone = timeZone
        self.now = now
    }

    // MARK: - Facts

    public func money(_ label: String, minorUnits: Int, currency: String) -> ShownFact {
        ShownFact(label: label, kind: .money, renderings: money(minorUnits: minorUnits, currency: currency))
    }

    public func count(_ label: String, _ value: Int) -> ShownFact {
        ShownFact(label: label, kind: .count, renderings: count(value))
    }

    public func number(_ label: String, _ value: Decimal) -> ShownFact {
        ShownFact(label: label, kind: .number, renderings: number(value))
    }

    public func quantity(_ label: String, _ value: Decimal, unit: String) -> ShownFact {
        ShownFact(label: label, kind: .quantity, renderings: quantity(value, unit: unit))
    }

    public func time(_ label: String, _ instant: Date, zone: TimeZone? = nil) -> ShownFact {
        ShownFact(label: label, kind: .time, renderings: time(instant, zone: zone))
    }

    public func date(_ label: String, year: Int, month: Int, day: Int) -> ShownFact {
        ShownFact(label: label, kind: .date, renderings: date(year: year, month: month, day: day))
    }

    public func window(_ label: String, from: Date, to: Date, zone: TimeZone? = nil) -> ShownFact {
        ShownFact(label: label, kind: .window, renderings: window(from: from, to: to, zone: zone))
    }

    public func duration(_ label: String, seconds: Int) -> ShownFact {
        ShownFact(label: label, kind: .duration, renderings: duration(seconds: seconds))
    }

    /// Text, a party, a reference or an option: its words as they are.
    public func words(_ label: String, _ words: String, kind: ShownFact.Kind = .text) -> ShownFact {
        ShownFact(label: label, kind: kind, renderings: [words.trimmingCharacters(in: .whitespacesAndNewlines)])
    }

    /// Yes or no, said with its label, since "yes" alone says nothing: "Gift wrap: yes". The
    /// phone passes its own words for yes and no.
    public func yesNo(_ label: String, _ value: Bool, yes: String = "yes", no: String = "no") -> ShownFact {
        ShownFact(label: label, kind: .yesNo, renderings: ["\(label): \(value ? yes : no)"])
    }

    // MARK: - Renderings

    /// "$60.00", and "$60" when there are no minor units.
    public func money(minorUnits: Int, currency: String) -> [String] {
        let digits = Self.fractionDigits(currency)
        let scale = (0..<digits).reduce(1) { value, _ in value * 10 }
        let amount = Decimal(minorUnits) / Decimal(scale)
        let style = Decimal.FormatStyle.Currency(code: currency, locale: locale)
        var forms = [amount.formatted(style)]
        if digits > 0, minorUnits % scale == 0 {
            forms.append(amount.formatted(style.precision(.fractionLength(0))))
        }
        return Self.unique(forms)
    }

    /// "1,250", "1250", and its words: "two".
    public func count(_ value: Int) -> [String] {
        let spelled = NumberFormatter()
        spelled.numberStyle = .spellOut
        spelled.locale = locale
        return Self.unique([value.formatted(.number.locale(locale)), String(value), spelled.string(from: NSNumber(value: value))].compactMap { $0 })
    }

    /// "1,250.5" and "1250.5".
    public func number(_ value: Decimal) -> [String] {
        Self.unique([value.formatted(.number.locale(locale)), "\(value)"])
    }

    /// "3 kg" and "3kg", the unit as the site gives it.
    public func quantity(_ value: Decimal, unit: String) -> [String] {
        Self.unique(number(value).flatMap { ["\($0) \(unit)", "\($0)\(unit)"] })
    }

    /// "Friday, December 18 at 6:00 PM", and the same without the weekday; the year when it
    /// isn't this year, and the zone's name when it isn't the phone's.
    public func time(_ instant: Date, zone: TimeZone? = nil) -> [String] {
        let style = timeStyle(instant, zone: zone)
        return Self.unique([instant.formatted(style.withWeekday), instant.formatted(style.withoutWeekday)])
    }

    /// "Friday, December 18", and "December 18"; the year when it isn't this year.
    public func date(year: Int, month: Int, day: Int) -> [String] {
        var calendar = locale.calendar
        calendar.timeZone = timeZone
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) else {
            return [String(format: "%04d-%02d-%02d", year, month, day)]
        }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: timeZone).month(.wide).day()
        if calendar.component(.year, from: now) != year { style = style.year() }
        return Self.unique([date.formatted(style.weekday(.wide)), date.formatted(style)])
    }

    /// "Friday, December 18, 6:00 – 8:30 PM" as the locale gives an interval, and "Friday,
    /// December 18 at 6:00 PM to 8:30 PM".
    public func window(from: Date, to: Date, zone: TimeZone? = nil) -> [String] {
        let zone = zone ?? timeZone
        var calendar = locale.calendar
        calendar.timeZone = zone
        var interval = Date.IntervalFormatStyle(locale: locale, calendar: calendar, timeZone: zone).weekday(.wide).month(.wide).day().hour().minute()
        if calendar.component(.year, from: from) != calendar.component(.year, from: now) { interval = interval.year() }
        if !sameZone(zone, at: from) { interval = interval.timeZone() }
        let start = timeStyle(from, zone: zone)
        let end = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: zone).hour().minute()
        let endShown = sameZone(zone, at: to) ? to.formatted(end) : to.formatted(end.timeZone(.specificName(.short)))
        return Self.unique([(from..<max(from, to)).formatted(interval), "\(from.formatted(start.withWeekday)) to \(endShown)"])
    }

    /// "1 hour, 30 minutes", "1 hr, 30 min", and "90 minutes"; its seconds too when it has any:
    /// "45 seconds".
    public func duration(seconds: Int) -> [String] {
        var calendar = locale.calendar
        calendar.locale = locale
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.allowedUnits = seconds % 60 == 0 ? [.day, .hour, .minute] : [.day, .hour, .minute, .second]
        var forms: [String?] = []
        for style in [DateComponentsFormatter.UnitsStyle.full, .short] {
            formatter.unitsStyle = style
            forms.append(formatter.string(from: TimeInterval(seconds)))
        }
        if seconds >= 3600, seconds % 60 == 0 {
            formatter.unitsStyle = .full
            formatter.allowedUnits = [.minute]
            forms.append(formatter.string(from: TimeInterval(seconds)))
        }
        return Self.unique(forms.compactMap { $0 })
    }

    // MARK: - Helpers

    private struct TimeStyles {
        var withWeekday: Date.FormatStyle
        var withoutWeekday: Date.FormatStyle
    }

    private func timeStyle(_ instant: Date, zone: TimeZone?) -> TimeStyles {
        let zone = zone ?? timeZone
        var calendar = locale.calendar
        calendar.timeZone = zone
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: zone).month(.wide).day().hour().minute()
        if calendar.component(.year, from: instant) != calendar.component(.year, from: now) { style = style.year() }
        if !sameZone(zone, at: instant) { style = style.timeZone(.specificName(.short)) }
        return TimeStyles(withWeekday: style.weekday(.wide), withoutWeekday: style)
    }

    private func sameZone(_ zone: TimeZone, at instant: Date) -> Bool {
        zone.secondsFromGMT(for: instant) == timeZone.secondsFromGMT(for: instant)
    }

    /// A currency's minor digits: 2 for USD, 0 for JPY.
    static func fractionDigits(_ currency: String) -> Int {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        return formatter.maximumFractionDigits
    }

    static func unique(_ forms: [String]) -> [String] {
        var seen = Set<String>()
        return forms.filter { !$0.isEmpty && seen.insert(WordingCheck.normalized($0)).inserted }
    }
}
