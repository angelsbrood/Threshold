import Foundation

/// The rule's code half (milestone 9, B3): a decided fact against the one fact the site holds
/// that the pairing gave it, by the relation on the typed values, for a run's stop (B4) and the
/// kit's expected facts alike (`KitExpected`), so the two can't disagree. Text is equal after
/// case, accents and spacing are folded. A decided text or party that differs after that, or is
/// held as another type (a booked window, a count), is judged by meaning: the pairing judges
/// whether the page's value fits what the person said, and the run records that judgment beside
/// the verdict (the person's choice, 2026-12-17; the planner's (1): text pairs with any fact the
/// page holds). Every other type is checked here by code, a decided option or reference included;
/// one the code can't compare with a held text (a day, against a sailing the page names in words)
/// is judged by meaning there too, when the pairing offers it that text (`RuleCheck`: only a fact
/// the site's record has no typed place for, the planner's fix to (2)). A day or a time of day
/// decided against a time held reads it in the held fact's own zone, and a held window stands as
/// its start. An exclusion (`noneOf`, the planner's of 2026-12-17) is one of's mirror: it holds
/// when the held value is none of its values, by code on typed values; where only meaning can
/// tell, the judgment is asked whether the held value is one of them, and the exclusion holds only
/// below the line (`RuleCheck`). Nothing here is per kind or per site: the comparisons are the types'.
public enum Rule {
    public enum Outcome: String, Sendable, Codable, Equatable {
        /// The held value meets the relation.
        case holds
        /// It doesn't, by code.
        case fails
        /// A decided text or party whose words differ from the held value's after folding, or a
        /// held value that isn't words; or a decided value of another type held as a text the
        /// code can't compare it with: the pairing's judgment of meaning decides (`RuleCheck`),
        /// recorded beside the verdict.
        case textDiffers
        /// The types can't be compared (a count against a date): fails closed.
        case incomparable
    }

    /// `decided` against the held value `held`: by the types (`byType`), and a decided value the
    /// code can't compare with a held text, by meaning.
    public static func check(_ decided: DecidedFact, against held: Fact.Value) -> Outcome {
        let outcome = byType(decided, against: held)
        guard outcome == .incomparable, decided.problem == nil, held.problem == nil, case .text = held else { return outcome }
        return .textDiffers
    }

    /// `decided` against the fact the site holds: as `check(_:against:)` reads its value, but an
    /// amount typed into the site's form under a limit must be the limit's own number (`asHeld`).
    public static func check(_ decided: DecidedFact, against held: Fact) -> Outcome {
        check(asHeld(decided, by: held), against: held.value)
    }

    /// `decided` as the fact `held` must meet it. A price the site sets can fall anywhere under
    /// "at most $60"; an amount typed into its form can't, since nobody gave any number but the
    /// limit (the planner, 2026-12-23, after a scripted bid of $1.00 passed). So a limit on money,
    /// a number, a count or a quantity the site holds as entered is read as equal to its own
    /// number. Days and times stay as they are: any day before a deadline does what was asked.
    /// By the record's own origin and the types: no words, no kind.
    public static func asHeld(_ decided: DecidedFact, by held: Fact) -> DecidedFact {
        guard held.origin == .entered, decided.relation == .atMost || decided.relation == .atLeast else { return decided }
        switch held.value {
        case .money, .number, .count, .quantity:
            var exact = decided
            exact.relation = .equal
            return exact
        default:
            return decided
        }
    }

    /// `decided` against `held` by the two types alone, a typed decided value against a held text
    /// left incomparable: what a fact can pair with by type, and what a site's record has a place
    /// for (`RuleCheck.carried`).
    public static func byType(_ decided: DecidedFact, against held: Fact.Value) -> Outcome {
        guard decided.problem == nil, held.problem == nil,
              let held = decided.isEnd ? ending(held, by: decided.values[0]) : held else { return .incomparable }
        switch decided.relation {
        case .equal:
            return stands(held, to: decided.values[0]).map { $0 == .orderedSame ? .holds : .fails } ?? text(decided.values[0], held)
        case .atMost, .atLeast:
            guard let order = stands(held, to: decided.values[0]) else { return .incomparable }
            return (decided.relation == .atMost ? order != .orderedDescending : order != .orderedAscending) ? .holds : .fails
        case .within:
            return within(decided.values, held)
        case .oneOf:
            let outcomes = decided.values.map { value in stands(held, to: value).map { $0 == .orderedSame ? Outcome.holds : .fails } ?? text(value, held) }
            if outcomes.contains(.holds) { return .holds }
            if outcomes.contains(.textDiffers) { return .textDiffers }
            return outcomes.allSatisfy { $0 == .incomparable } ? .incomparable : .fails
        case .noneOf:
            // The mirror of one of: a held value equal to any value fails; one the code can't tell
            // from a value in words is for the judgment of meaning, read the other way round
            // (`RuleCheck`); one it can't compare with a value fails closed, as incomparable. A day of
            // the week ruled out by its name is every such day (`onDay`).
            let outcomes = decided.values.map { value in
                onDay(held, called: value) ?? stands(held, to: value).map { $0 == .orderedSame ? Outcome.holds : .fails } ?? text(value, held)
            }
            if outcomes.contains(.holds) { return .fails }
            if outcomes.contains(.textDiffers) { return .textDiffers }
            return outcomes.contains(.incomparable) ? .incomparable : .holds
        }
    }

    /// What a decided value has in common with a held one that code can't put in order with it: whether
    /// the page may still be saying something else about the same thing (review 1's finding 2, 2026-12-23:
    /// a limit in pounds read as having no place on a page in dollars). By the types and the units code knows.
    public enum Likeness: Int, Sendable, Comparable {
        /// Nothing: a count and a day.
        case none
        /// They may be one measure, and only the pairing can say: a bare number beside one with a unit, or
        /// two units of no one measure code knows ("2 weeks" and 2; "30 miles" and "3 pairs").
        case perhaps
        /// One measure with no exact conversion: two currencies, weeks and months, nights and days; and a
        /// period's end beside a booked window whose last day code can't tell (`lastDay`).
        case same
        public static func < (a: Likeness, b: Likeness) -> Bool { a.rawValue < b.rawValue }
    }

    /// The likeness of the nearest of `decided`'s values to `held`. It says nothing of whether they agree:
    /// `check` does, and where it can't, a value of the same measure isn't one that was met.
    public static func likeness(_ decided: DecidedFact, to held: Fact.Value) -> Likeness {
        if decided.isEnd, case .window(let from, let to, _) = held, to > from { return .same }
        return decided.values.map { value -> Likeness in
            guard case .held(let value) = value else { return .none }
            switch (value, held) {
            case (.money, .money): return .same
            case (.duration, .quantity(_, let unit)), (.quantity(_, let unit), .duration): return spans[folded(unit)] == nil ? .perhaps : .same
            // A booking to a midnight has nights too, though which of two numbers isn't told.
            case (.quantity(_, let unit), .window(let from, let to, _)) where to > from && spans[folded(unit)]?.scale == "night": return .same
            default:
                guard let a = numeric(value), let b = numeric(held) else { return .none }
                guard let x = a.unit, let y = b.unit else { return a.unit == b.unit ? .same : .perhaps }
                return sizes(x, y) != nil || (spans[folded(x)] != nil && spans[folded(y)] != nil) ? .same : .perhaps
            }
        }.max() ?? .none
    }

    /// What a held value says of when a period ends, for a fact that is its end: a booked window's own
    /// end, or, against a day, the day it falls on (`lastDay`). A day or a time is itself. Nil for an
    /// offered time, a start alone, which says no end.
    static func ending(_ held: Fact.Value, by decided: DecidedFact.Value) -> Fact.Value? {
        guard case .window(let from, let to, let zone) = held else { return held }
        guard to > from else { return nil }
        guard case .held(.date) = decided else { return .time(to, zone: zone) }
        return lastDay(to, zone: zone).map { .date($0) }
    }

    /// The day a booked window ends on, in its zone; nil for one that ends at midnight. Some records write
    /// a stay to the 11th as the 11th's first moment, and others mean the 10th, whole, by it: nothing on
    /// the page says which, so it fails closed (the rehearsal's kit holds one the first way).
    static func lastDay(_ to: Date, zone: String) -> CalendarDay? {
        guard let zoned = TimeZone(identifier: zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zoned
        return calendar.startOfDay(for: to) == to ? nil : day(to, zone: zone)
    }

    /// How many nights a booked window runs over, by the days it starts and ends on in its zone; nil for one
    /// that begins and ends on one day, a time and not a stay, and for one whose last day nothing says
    /// (`lastDay`). A length in days is read by the clock instead (`spans`).
    static func nights(from: Date, to: Date, zone: String) -> Int? {
        guard lastDay(to, zone: zone) != nil, let zone = TimeZone(identifier: zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let nights = calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
        return nights > 0 ? nights : nil
    }

    /// How a held value stands to a decided one: by `compare` for a held type's value; for a time
    /// of day, the held time's own time of day in its zone. A held window stands as its start, in
    /// its zone, as the kit's expectations read it (track A's A2: an appointment is when it starts),
    /// and to a decided length of time as its own length, when it has one, or its own nights: an offered
    /// time is its start alone.
    static func stands(_ held: Fact.Value, to decided: DecidedFact.Value) -> ComparisonResult? {
        if case .window(let from, let to, let zone) = held {
            switch decided {
            case .held(.duration), .held(.quantity):
                guard to > from, case .held(let length) = decided else { return nil }
                if case .quantity(_, let unit) = length, spans[folded(unit)]?.scale == "night" {
                    return nights(from: from, to: to, zone: zone).flatMap { compare(.quantity(Decimal($0), unit: unit), length) }
                }
                return compare(.duration(seconds: Int(to.timeIntervalSince(from).rounded())), length)
            default:
                return stands(.time(from, zone: zone), to: decided)
            }
        }
        switch decided {
        case .held(let value):
            return compare(held, value)
        case .clock(let clock):
            guard case .time(let at, let zone) = held, let time = Self.clock(at, zone: zone) else { return nil }
            return order(time, clock)
        }
    }

    /// Whether a held day, or a held time's or window's starting day in its own zone, is the day of the
    /// week `decided` names: "not Monday" against any Monday. By the calendar's own names, whole; nil
    /// for any other words, and for a held value with no day.
    static func onDay(_ held: Fact.Value, called decided: DecidedFact.Value) -> Outcome? {
        guard case .held(.text(let name)) = decided else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        guard let named = calendar.weekdaySymbols.firstIndex(where: { folded($0) == folded(name) }) else { return nil }
        let day: CalendarDay? = switch held {
        case .date(let day): day
        case .time(let at, let zone), .window(let at, _, let zone): Self.day(at, zone: zone)
        default: nil
        }
        guard let day, let date = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) else { return nil }
        return calendar.component(.weekday, from: date) - 1 == named ? .holds : .fails
    }

    /// Words equal after folding case, accents and spacing. A decided text or party is for the
    /// judgment of meaning against any held value whose words differ after that or that isn't
    /// words; a decided option or reference that differs fails by code, and against a value that
    /// isn't words is incomparable. A decided value that isn't words: incomparable.
    static func text(_ decided: DecidedFact.Value, _ held: Fact.Value) -> Outcome {
        guard case .held(let value) = decided, let a = value.words else { return .incomparable }
        switch value {
        case .text, .party:
            return held.words.map { folded(a) == folded($0) } == true ? .holds : .textDiffers
        default:
            guard let b = held.words else { return .incomparable }
            return folded(a) == folded(b) ? .holds : .fails
        }
    }

    /// Words with case, accents and runs of spacing folded.
    public static func folded(_ words: String) -> String {
        words.settled().folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// How `a` stands to `b`, when they're of one scale: numbers and counts; quantities in units
    /// that convert (`converted`: "14 days" against "2 weeks", 3.65 metres against 365 cm), never against a bare
    /// number or count, since a unit on one side only says nothing of the other's ("2 weeks"
    /// against a site's count under "For how many months?"); amounts in one currency, durations,
    /// a duration against a quantity of time on the clock ("90" minutes written against a site's
    /// "1.5 hours", by `seconds`), instants, days (a time read as its day in its own zone, against
    /// a date), yes or no. Nil for words, and for values of two scales.
    static func compare(_ a: Fact.Value, _ b: Fact.Value) -> ComparisonResult? {
        if let x = numeric(a), let y = numeric(b) {
            switch (x.unit, y.unit) {
            case (nil, nil): return order(x.amount, y.amount)
            case (let u?, let v?):
                guard let (from, to) = sizes(u, v) else { return nil }
                let (one, other) = (x.amount * from, y.amount * to)
                // Two weights the system's own sizes can't tell apart, 1 stone and 14 pounds, are one.
                return from != to && weights[folded(u)] != nil && abs(one - other) <= abs(other) * rounding ? .orderedSame : order(one, other)
            default: return nil
            }
        }
        switch (a, b) {
        case (.money(let x), .money(let y)): return x.currency == y.currency ? order(x.minorUnits, y.minorUnits) : nil
        case (.duration(let x), .duration(let y)): return order(x, y)
        case (.duration(let x), .quantity(let amount, let unit)): return seconds(unit).map { order(Decimal(x), amount * $0) }
        case (.quantity(let amount, let unit), .duration(let y)): return seconds(unit).map { order(amount * $0, Decimal(y)) }
        case (.time(let x, _), .time(let y, _)): return order(x, y)
        case (.date(let x), .date(let y)): return order(x, y)
        case (.date(let x), .time(let at, let zone)): return day(at, zone: zone).map { order(x, $0) }
        case (.time(let at, let zone), .date(let y)): return day(at, zone: zone).map { order($0, y) }
        case (.yesNo(let x), .yesNo(let y)): return x == y ? .orderedSame : x ? .orderedDescending : .orderedAscending
        default: return nil
        }
    }

    /// Units of time of one scale that convert exactly, each as its scale and its size in the scale's
    /// smallest: an hour is 60 minutes, a day 24 hours, a week 7 days (the clock's: a length of
    /// time, milestone 9, the planner's 20:50 of 2026-12-18), a year 12 months (milestone 9: spans
    /// are quantities). A night counts alone, since a stay's nights aren't its days, and a month is
    /// no whole number of days or weeks, so neither converts. A unit that's neither one of these nor a
    /// length or a weight (`measures`) converts only to itself.
    static let spans: [String: (scale: String, size: Decimal)] = [
        "minute": ("minute", 1), "minutes": ("minute", 1), "hour": ("minute", 60), "hours": ("minute", 60),
        "day": ("minute", 1440), "days": ("minute", 1440), "week": ("minute", 10080), "weeks": ("minute", 10080),
        "night": ("night", 1), "nights": ("night", 1),
        "month": ("month", 1), "months": ("month", 1), "year": ("month", 12), "years": ("month", 12),
    ]

    /// Lengths and weights, by the system's own names for them and its own sizes (milestone 9, the
    /// planner's of 2026-12-24): a person says 3.65 metres, and the site's form asks for centimetres. The
    /// everyday units alone, and none whose name says two sizes: a ton is one weight in the US and another
    /// in Britain, as a pint and a gallon are.
    static let lengths = measures([UnitLength.kilometers, .meters, .centimeters, .millimeters, .inches, .feet, .yards, .miles], scale: "metre")
    static let weights = measures([UnitMass.metricTons, .kilograms, .grams, .milligrams, .ounces, .pounds, .stones], scale: "kilogram")
        // How a kilogram is said, which the system's names for one leave out.
        .merging(["kilo": ("kilogram", 1), "kilos": ("kilogram", 1)]) { system, _ in system }

    /// How far apart two weights in different units may be and still be one: the system's sizes of an
    /// ounce, a pound and a stone are rounded to their sixth figure.
    static let rounding = Decimal(sign: .plus, exponent: -5, significand: 1)

    /// Each unit under every name the system writes it by, in full and short, for one and for more, as the
    /// US and Britain spell it. A sign (″, #) is left out, since it stands for other things too.
    private static func measures(_ units: [Dimension], scale: String) -> [String: (scale: String, size: Decimal)] {
        var named: [String: (scale: String, size: Decimal)] = [:]
        let formatter = MeasurementFormatter()
        formatter.unitOptions = .providedUnit
        for unit in units {
            guard let size = (unit.converter as? UnitConverterLinear).flatMap({ Decimal(string: "\($0.coefficient)", locale: Locale(identifier: "en_US_POSIX")) }) else { continue }
            for region in ["en_US", "en_GB"] {
                formatter.locale = Locale(identifier: region)
                for style in [Formatter.UnitStyle.long, .medium] {
                    formatter.unitStyle = style
                    for count in [1.0, 2.0] {
                        let name = folded(formatter.string(from: Measurement(value: count, unit: unit)).filter { $0.isLetter || $0.isWhitespace })
                        if !name.isEmpty { named[name] = (scale, size) }
                    }
                }
            }
        }
        return named
    }

    /// `amount` in `unit` as an amount in `other`, when the two convert: the same unit, its words
    /// folded, or two of one scale (`spans`, `lengths`, `weights`). Nil for units with no conversion
    /// (weeks and months), and never a guess.
    public static func converted(_ amount: Decimal, from unit: String, to other: String) -> Decimal? {
        sizes(unit, other).map { amount * $0.0 / $0.1 }
    }

    /// Each unit's size on the scale the two share, or nil when they share none: 1 and 1 for one
    /// unit, its words folded.
    static func sizes(_ unit: String, _ other: String) -> (Decimal, Decimal)? {
        let from = folded(unit), to = folded(other)
        if from == to { return (1, 1) }
        for known in [spans, lengths, weights] {
            if let a = known[from], let b = known[to] { return a.scale == b.scale ? (a.size, b.size) : nil }
        }
        return nil
    }

    /// A unit of time on the clock (`spans`' minutes to weeks) as seconds, so a duration compares
    /// with a quantity in it; nil for any other unit, a night or a month among them.
    static func seconds(_ unit: String) -> Decimal? {
        spans[folded(unit)].flatMap { $0.scale == "minute" ? $0.size * 60 : nil }
    }

    /// A number, a count or a quantity as an amount and its unit.
    static func numeric(_ value: Fact.Value) -> (amount: Decimal, unit: String?)? {
        switch value {
        case .number(let amount): (amount, nil)
        case .count(let count): (Decimal(count), nil)
        case .quantity(let amount, let unit): (amount, unit)
        default: nil
        }
    }

    /// Within: a decided window holds a held time, or a held window that starts in it; a decided
    /// day or two days hold a held time's day, a date, or a window's starting day; two values of
    /// one scale (clock times included) hold a value between them. Two times of day whose second is
    /// the earlier run past midnight: "23:00 to 01:00" holds 23:30 and 00:30 (review 1, 2026-12-23).
    static func within(_ values: [DecidedFact.Value], _ held: Fact.Value) -> Outcome {
        let bounds: (DecidedFact.Value, DecidedFact.Value)
        switch values.count {
        case 1:
            switch values[0] {
            case .held(.window(let from, let to, let zone)): bounds = (.held(.time(from, zone: zone)), .held(.time(to, zone: zone)))
            case .held(.date): bounds = (values[0], values[0])
            default: return .incomparable
            }
        case 2: bounds = (values[0], values[1])
        default: return .incomparable
        }
        guard let low = stands(held, to: bounds.0), let high = stands(held, to: bounds.1) else { return .incomparable }
        if case (.clock(let from), .clock(let to)) = bounds, to < from {
            return low == .orderedAscending && high == .orderedDescending ? .fails : .holds
        }
        return low == .orderedAscending || high == .orderedDescending ? .fails : .holds
    }

    static func order<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
    }

    /// An instant's time of day in `zone`.
    static func clock(_ at: Date, zone: String) -> ClockTime? {
        var calendar = Calendar(identifier: .gregorian)
        guard let zone = TimeZone(identifier: zone) else { return nil }
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute], from: at)
        return parts.hour.flatMap { hour in parts.minute.flatMap { ClockTime(hour: hour, minute: $0) } }
    }

    /// An instant's day in `zone`.
    static func day(_ at: Date, zone: String) -> CalendarDay? {
        var calendar = Calendar(identifier: .gregorian)
        guard let zone = TimeZone(identifier: zone) else { return nil }
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: at)
        return parts.year.flatMap { year in parts.month.flatMap { month in parts.day.flatMap { CalendarDay(year: year, month: month, day: $0) } } }
    }
}
