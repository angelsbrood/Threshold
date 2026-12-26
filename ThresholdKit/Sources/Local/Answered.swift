import Fields
import Foundation

/// What a pick among the site's own options says of a fact that was lost (milestone 9; the fourth
/// unseen set, 2026-12-24). A writer puts "this summer" as days, June to August; code can't find those
/// days in the words, so grounding drops the fact and the rule can't hold. But the same words were
/// read once more, against what the site offers ("Summer, 14 June to 3 July"), and the page has that
/// answer. Where every day the option names falls inside the lost window, the page meets the window
/// too, by code. Never by the words' likeness, and only where the pick follows from the same text, the
/// ask or that note.
///
/// The same days may be about something else: "a course this summer, and the books sent in June". So
/// only with one date about (the planner, 2026-12-24): nothing else that says when was lost, decided,
/// picked or in the words the writer had, and no other line of the page has a date (`isAnswered`).
/// With a second one, code can't tell which the lost one was, and it stays open.
extension SiteChoices.Decided {
    /// The pick, by its place in `facts`, whose option says `lost` is met; nil when none does, or when
    /// code can't tell. `all`: everything that was lost, `lost` among it. `decided`: the facts decided
    /// beside the picks. `texts`: the ask and the notes the writer was given.
    public func answer(to lost: WrittenFact, among all: [WrittenFact], decided: [DecidedFact], texts: [String], today: Date, calendar: Calendar) -> Int? {
        func says(_ words: String) -> Bool { Grounding.saysWhen(words, today: today, calendar: calendar) }
        guard facts.count == options.count, all.count(where: { [.date, .window, .clock].contains($0.type) }) == 1,
              !decided.contains(where: { $0.values.contains { $0.saysWhen(says) } }), !texts.contains(where: says) else { return nil }
        let dated = facts.indices.filter { says(options[$0].words) }
        guard dated.count == 1, let place = dated.first, options[place].note == Grounding.note(lost.source),
              Grounding.isInside(options[place].words, lost, today: today, calendar: calendar) else { return nil }
        return place
    }
}

extension RuleCheck {
    /// Whether the page answers a fact that was lost: the pick that says it too is what the page holds,
    /// by code, and no other line of it has a date that nothing decided meets and the person didn't
    /// pick. An answer among the site's own counts as one, whatever it says: "Autumn" is a time no
    /// calendar of the system's knows. Where the page holds another answer, or none, nothing checks
    /// what was lost.
    static func isAnswered(_ lost: Dropped, _ pairs: [Pair], held: [Fact], picked: Set<Int> = []) -> Bool {
        let met = pairs.filter { $0.outcome == .holds && !$0.excludes }
        guard let answer = lost.answer, met.contains(where: { $0.decided == answer }) else { return false }
        let settled = Set(met.compactMap(\.held)).union(picked)
        // Any day will do for today: only whether the words name one is asked.
        return !held.indices.contains { !settled.contains($0) && ((held[$0].value.type == .option && held[$0].origin != .site) || held[$0].value.saysWhen { Grounding.saysWhen($0, today: Date(timeIntervalSinceReferenceDate: 0), calendar: Grounding.calendar) }) }
    }
}

extension Fact {
    /// Whether it's a day or a time, or words that name one: "Thursday 21 January, at the price shown".
    public var saysWhen: Bool { value.saysWhen { Grounding.saysWhen($0, today: Date(timeIntervalSinceReferenceDate: 0), calendar: Grounding.calendar) } }
}

extension DecidedFact {
    /// Whether it gives the very day or time `held` holds: a typed value does what its relation says, and words
    /// do only where they name one, an hour for a time and a day for a day. "First thing, before work" names no hour.
    public func names(_ held: Fact.Value) -> Bool {
        let today = Date(timeIntervalSinceReferenceDate: 0)
        return values.contains { value in
            guard case .held(let value) = value, let words = value.words else { return true }
            guard case .date = held else { return !Said(words, today: today, calendar: Grounding.calendar).times.isEmpty }
            return Grounding.saysWhen(words, today: today, calendar: Grounding.calendar)
        }
    }
}

private extension DecidedFact.Value {
    func saysWhen(_ says: (String) -> Bool) -> Bool {
        switch self {
        case .held(let value): value.saysWhen(says)
        case .clock: true
        }
    }
}

private extension Fact.Value {
    /// Whether it's a day, a time or a span of them, or words that name one.
    func saysWhen(_ says: (String) -> Bool) -> Bool {
        switch self {
        case .time, .date, .window: true
        case .text(let words), .option(let words), .party(let words), .reference(let words): says(words)
        case .number, .quantity, .money, .count, .duration, .yesNo: false
        }
    }
}

extension Grounding {
    /// Whether `text` names a day, a month, or a week, month or year beside this one, as the system's
    /// calendar and its formatters call them, or has a date or a time in digits its own detector reads.
    /// Said too often rather than too seldom: "may" is a month's name.
    static func saysWhen(_ text: String, today: Date, calendar: Calendar) -> Bool {
        let format = DateFormatter(), relative = RelativeDateTimeFormatter(), said = folded(text)
        (format.calendar, format.locale) = (calendar, Locale(identifier: "en_US"))
        (relative.locale, relative.dateTimeStyle) = (Locale(identifier: "en_US"), .named)
        if (format.monthSymbols + format.weekdaySymbols).contains(where: { hasName($0, in: said) || hasName($0 + "s", in: said) }) { return true }
        let near: [DateComponents] = (-1...1).flatMap { [DateComponents(year: $0), DateComponents(month: $0), DateComponents(weekOfMonth: $0), DateComponents(day: $0)] }
        if near.contains(where: { has(folded(relative.localizedString(from: $0)), in: said) }) || !Said(text, today: today, calendar: calendar).days.isEmpty { return true }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        return detector.map { $0.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil } ?? true
    }

    /// Whether `option` names days, and every one of them falls inside the window of whole days `lost`
    /// says anything within is right. A day with no year is the next such from `today`. An option that
    /// also has a number no day of its own accounts for ("8 to 27 March") is read day by day all the
    /// same, since a number beside a month's name is that month's day.
    static func isInside(_ option: String, _ lost: WrittenFact, today: Date, calendar: Calendar) -> Bool {
        guard lost.type == .window, lost.relation == .within, let value = read(lost) else { return false }
        let ends = value.components(separatedBy: " to ").compactMap { date($0).flatMap(calendar.date(from:)) }
        guard ends.count == 2, ends[0] <= ends[1] else { return false }
        let start = calendar.startOfDay(for: today), said = Said(option, today: today, calendar: calendar), text = folded(option), spelled = Set(spoken(in: text).map(\.value))
        // A day is said by its number, in digits or in words, or by a name of its own; `dated` needn't read the others.
        let days = (0..<366).compactMap { ahead -> Date? in
            guard let date = calendar.date(byAdding: .day, value: ahead, to: start) else { return nil }
            let day = calendar.component(.day, from: date)
            guard ahead < 2 || text.contains("\(day)") || spelled.contains(day) || said.days.contains(date) else { return nil }
            return dated(calendar.dateComponents([.year, .month, .day], from: date), in: said) ? date : nil
        }
        return !days.isEmpty && days.allSatisfy { (ends[0]...ends[1]).contains($0) }
    }
}
