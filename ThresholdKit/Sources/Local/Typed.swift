import Fields
import Foundation

/// Grounded facts as A1's `DecidedFact` (milestone 9, B1): the written form's canonical value
/// read into a decided value, the relation mapped, and the source an entry's id. A time of day is a
/// decided clock time (A1's `.clock`), whatever days are decided beside it: which of them it's about
/// the written form doesn't say, and joined to the wrong one it met any later time (review 1's
/// finding 3, 2026-12-23: "after 4", next week, joined to the day of the lesson being moved). The day
/// is checked by its own fact, and the time in the held fact's own zone. Nothing here is per kind or
/// per site.
public enum Typed {
    /// What the grounded facts came to: A1's decided facts, and those that couldn't be typed (a
    /// note nothing says the source of, or a value A1 refuses). Those are lost, as one grounding
    /// drops is: the rule can't check them, so it can't hold (`RunBrief.decide`; review 1, 2026-12-23).
    public struct Facts: Sendable, Equatable {
        public var decided: [DecidedFact] = []
        public var unplaced: [WrittenFact] = []
        /// Written options typed as text: none of the routed site's option words.
        public var optionsAsText = 0
    }

    /// `kept` as decided facts. `entries[i]` is the vault entry behind the draw's note i, in the
    /// order the writer got them (`DrawRules.noteEntries`), and `granted` the notes a grant gave,
    /// which have none. A time written with its date is read in `zone`. `options`
    /// are the routed site's own option words (the planner, 2026-12-17): an option is a value
    /// from the site's own list, so a written option with a value that is none of them is typed
    /// as text, the person's words, which the rule reads by meaning; one in the site's own words
    /// stays an option, checked by code. Nil when no site is known: options stay options.
    public static func decided(_ kept: [Grounding.Kept], entries: [UUID], granted: Set<Int> = [], zone: TimeZone, options: [String]? = nil) -> Facts {
        var facts = Facts()
        let siteOptions = options.map { Set($0.map(Rule.folded)) }
        for item in kept {
            var fact = item.fact
            if fact.type == .option, let siteOptions, !optionValues(fact).allSatisfy({ siteOptions.contains(Rule.folded($0)) }) {
                fact.type = .text
                facts.optionsAsText += 1
            }
            guard let source = Self.source(item.note, entries: entries, granted: granted) else { facts.unplaced.append(fact); continue }
            guard let typed = Self.typed(fact, zone: zone) else { facts.unplaced.append(fact); continue }
            let decided = DecidedFact(fact.label, typed.relation, values: typed.values, source: source)
            if decided.problem == nil { facts.decided += fact.relation == .equal ? ends(decided) : [decided] } else { facts.unplaced.append(fact) }
        }
        return facts
    }

    /// A period the person set both ends of ("from 5 to 9 January", written as exactly that) as two
    /// plain facts, its start and its end, so each is said, filled in and checked by itself, and a page
    /// right in one end alone isn't right (milestone 9; reviews 1 and 5, 2026-12-23). Any other fact as it is.
    static func ends(_ period: DecidedFact) -> [DecidedFact] {
        guard period.relation == .within else { return [period] }
        let two: [DecidedFact.Value] = if case .held(.window(let from, let to, let zone))? = period.values.first { [.held(.time(from, zone: zone)), .held(.time(to, zone: zone))] }
            else { period.values }
        guard two.count == 2 else { return [period] }
        return [DecidedFact(period.label + ", from", .equal, values: [two[0]], source: period.source),
                DecidedFact(period.label + ", to", .equal, values: [two[1]], source: period.source, isEnd: true)]
    }

    /// Of `decided`, the ones any one of whose values will do, by index: code made them of several where
    /// the writer wrote one, as every Saturday of the window for "Saturday" (`Grounding.weekdays`). One
    /// the writer wrote as "one of" isn't among them: it may have been given all of what's wanted, and
    /// code can't tell which (milestone 9, F11).
    public static func either(_ decided: [DecidedFact], written: [WrittenFact]) -> Set<Int> {
        let listed = Set(written.filter { $0.relation == .oneOf }.map { Rule.folded($0.label) }), one = Set(written.filter { $0.relation == .equal }.map { Rule.folded($0.label) })
        return Set(decided.indices.filter { decided[$0].relation == .oneOf && one.contains(Rule.folded(decided[$0].label)) && !listed.contains(Rule.folded(decided[$0].label)) })
    }

    /// Where a fact comes from: the ask with no `note`, else the note's entry, or the grant that gave
    /// it. Nil for a note that is neither.
    static func source(_ note: Int?, entries: [UUID], granted: Set<Int>) -> DecidedFact.Source? {
        guard let note else { return .ask }
        return entries.indices.contains(note) ? .entry(entries[note]) : granted.contains(note) ? .granted : nil
    }

    /// The routed place (milestone 9; the planner, 2026-12-17, after brightwell-garage-a1): the
    /// party the routed site's record holds every commitment with, `party`, as a decided fact of its
    /// own, Place, sourced `.routed`, unless a decided party already names it (equal after
    /// folding). Nil with no party. A run's brief carries it, needed by code and never judged; the
    /// rule pass reads it the same way.
    public static func routedPlace(_ decided: [DecidedFact], party: String?) -> DecidedFact? {
        guard let party else { return nil }
        let named = decided.contains { $0.values.contains { if case .held(.party(let name)) = $0 { Rule.folded(name) == Rule.folded(party) } else { false } } }
        return named ? nil : DecidedFact("Place", .equal, [.party(party)], source: .routed)
    }

    /// The act the person asked for as a decided fact (milestone 9, B4; the planner, 2026-12-17,
    /// after ardvane-coast-rail-a1, where the act lived only in the brief's task line and a page
    /// holding another act was ready): the grounded action, a few of the ask's own words, as text
    /// from the ask, labelled "Act". Never needed and never judged: the brief says it in its task
    /// line. At the signal it pairs by meaning like any fact in words and, paired, must fit what
    /// the person said; a held fact naming the chosen offering that nothing decided pairs with
    /// stops on its own (`RuleCheck`'s offerings). Nil when no action was kept.
    public static func act(_ action: String?) -> DecidedFact? {
        guard let action, !action.isEmpty else { return nil }
        return DecidedFact("Act", .equal, [.text(action)], source: .act)
    }

    /// A written fact's values: each of a one-of's or a none-of's, or its one.
    static func optionValues(_ fact: WrittenFact) -> [String] {
        [.oneOf, .noneOf].contains(fact.relation) ? fact.value.components(separatedBy: " | ") : [fact.value]
    }

    /// One fact's relation and values, or nil when they can't be read.
    static func typed(_ fact: WrittenFact, zone: TimeZone) -> (relation: DecidedFact.Relation, values: [DecidedFact.Value])? {
        let relation: DecidedFact.Relation = switch fact.relation {
        case .equal: .equal
        case .atMost: .atMost
        case .atLeast: .atLeast
        case .within: .within
        case .oneOf: .oneOf
        case .noneOf: .noneOf
        }
        if fact.type == .window {
            let ends = fact.value.components(separatedBy: " to ")
            guard ends.count == 2 else { return nil }
            // Two days: within the first to the last, as two dates.
            if let from = calendarDay(ends[0]), let to = calendarDay(ends[1]) { return (.within, [.held(.date(from)), .held(.date(to))]) }
            // Two instants, each written with its date.
            if let from = instant(ends[0], zone: zone), let to = instant(ends[1], zone: zone) {
                return (.within, [.held(.window(from: from, to: to, zone: zone.identifier))])
            }
            // Two times of day, the second the next day's when it's the earlier (`Rule`).
            guard let from = clockTime(ends[0]), let to = clockTime(ends[1]) else { return nil }
            return (.within, [.clock(from), .clock(to)])
        }
        let raw = optionValues(fact)
        let values = raw.map { text -> DecidedFact.Value? in
            fact.type == .clock ? clockTime(text).map(DecidedFact.Value.clock) : value(fact.type, text).map(DecidedFact.Value.held)
        }
        guard values.allSatisfy({ $0 != nil }) else { return nil }
        return (relation, values.compactMap(\.self))
    }

    /// A canonical value in A1's type, or nil: a time of day and a window have none (`typed`).
    static func value(_ type: WrittenFact.ValueType, _ value: String) -> Fact.Value? {
        switch type {
        case .text: return .text(value)
        case .party: return .party(value)
        case .reference: return .reference(value)
        case .option: return .option(value)
        case .count: return Int(value).map { .count($0) }
        case .number: return Grounding.number(value).map { .number($0) }
        case .quantity:
            let parts = value.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let amount = Grounding.number(String(parts[0])) else { return nil }
            return .quantity(amount, unit: String(parts[1]))
        case .money:
            let parts = value.split(separator: " ")
            guard parts.count == 2, let amount = Grounding.number(String(parts[0])) else { return nil }
            let currency = String(parts[1])
            let minor = NSDecimalNumber(decimal: amount * pow(Decimal(10), digits(currency))).rounding(accordingToBehavior: nil).intValue
            return .money(Money(minorUnits: minor, currency: currency))
        case .date: return calendarDay(value).map { .date($0) }
        case .duration: return Int(value).map { .duration(seconds: $0 * 60) }
        case .yesNo: return .yesNo(value == "yes")
        case .clock, .window: return nil
        }
    }

    /// "09:00" as a time of day.
    static func clockTime(_ text: String) -> ClockTime? {
        Grounding.clock(text).flatMap { ClockTime(hour: $0.hour, minute: $0.minute) }
    }

    static func calendarDay(_ text: String) -> CalendarDay? {
        Grounding.date(text).flatMap { parts in parts.year.flatMap { year in parts.month.flatMap { month in parts.day.flatMap { CalendarDay(year: year, month: month, day: $0) } } } }
    }

    /// "2026-12-17 09:00" as an instant in `zone`; nil for a time with no day.
    static func instant(_ text: String, zone: TimeZone) -> Date? {
        let parts = text.split(separator: " ").map(String.init)
        guard parts.count == 2, let date = Grounding.date(parts[0]), let clock = Grounding.clock(parts[1]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: date.year, month: date.month, day: date.day, hour: clock.hour, minute: clock.minute))
    }

    /// A currency's minor digits, as Foundation knows them.
    static func digits(_ currency: String) -> Int {
        let format = NumberFormatter()
        format.numberStyle = .currency
        format.currencyCode = currency
        return format.maximumFractionDigits
    }
}
