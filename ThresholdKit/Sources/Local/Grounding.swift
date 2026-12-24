import Foundation

/// Code reads each decided fact and grounds it (milestone 9, B1): its value, read in its type's
/// written form, must be in the ask or in a note the draw sent, by value. A number, an amount, a
/// count, a date, a clock time or a duration is found as one of its renderings (digits, its
/// spelled-out words, a date's weekday, month and relative day, a whole week's or month's
/// relative name, in the calendar's and the formatter's own words); a
/// text, party, reference or option is found by every one of its words. A fact that doesn't read
/// or isn't found is dropped and counted. Nothing here is per kind or per site: the renderings
/// come from the value's type and Foundation's formatters, never a list of a domain's words.
public enum Grounding {
    /// A decided fact that grounded: its value in its canonical form, and the note it was
    /// found in (0-based), or nil for the ask.
    public struct Kept: Sendable, Equatable, Codable {
        public var fact: WrittenFact
        public var note: Int?

        public init(fact: WrittenFact, note: Int?) {
            self.fact = fact
            self.note = note
        }
    }

    /// Why a written fact was dropped.
    public enum Why: String, Sendable, Codable, CaseIterable {
        /// Its value doesn't read in its type's form.
        case unread
        /// Its value is in neither the ask nor any note sent.
        case ungrounded
    }

    public struct Dropped: Sendable, Equatable, Codable {
        public var fact: WrittenFact
        public var why: Why
    }

    /// `facts` read and grounded against `ask` and `notes`, `today` in `calendar`'s zone; then a day
    /// of the week the ask names, written as text, typed as a date (`weekdays`).
    public static func ground(_ facts: [WrittenFact], ask: String, notes: [String], today: Date,
                              calendar: Calendar = Grounding.calendar) -> (kept: [Kept], dropped: [Dropped]) {
        var kept: [Kept] = [], dropped: [Dropped] = []
        let said = Said(ask, today: today, calendar: calendar), noted = notes.map { Said($0, today: today, calendar: calendar) }
        /// The text a value is found in: the stated source first, then the ask and every note.
        func place(_ fact: WrittenFact, counted: [Int?: Set<Int>] = [:]) -> Int?? {
            var order: [Int?] = []
            if let stated = Self.note(fact.source), notes.indices.contains(stated) { order.append(stated) }
            order += [nil] + notes.indices.map { Optional($0) }
            return order.first { grounded(fact, in: $0.map { noted[$0] } ?? said, label: fact.label, counted: counted[$0] ?? []) }
        }
        // The numbers the facts that count something are, by the text each is from.
        var counted: [Int?: Set<Int>] = [:]
        for fact in facts {
            guard let value = read(fact), let number = counts(fact.type, value) else { continue }
            var read = fact
            read.value = value
            if let place = place(read) { counted[place, default: []].insert(number) }
        }
        for fact in facts {
            guard let value = read(fact) else {
                dropped.append(Dropped(fact: fact, why: .unread))
                continue
            }
            var read = fact
            read.value = value
            // Where it's found is kept.
            if let found = place(read, counted: counted) {
                read = byWeekday(read, in: found.map { noted[$0] } ?? said)
                // "This week" is any day of it, however it was written: the person set no ends.
                if read.type == .window, isNamed(read.value, in: found.map { noted[$0] } ?? said) { read.relation = .within }
                read.source = found.map { "note \($0 + 1)" } ?? "ask"
                kept.append(Kept(fact: read, note: found))
            } else {
                dropped.append(Dropped(fact: fact, why: .ungrounded))
            }
        }
        return (weekdays(kept, today: today, calendar: calendar), dropped)
    }

    /// The whole number that `value` is of something: a count's, a measure's, an amount's, or an option's that is a number.
    private static func counts(_ type: WrittenFact.ValueType, _ value: String) -> Int? {
        switch type {
        case .count, .option, .reference, .text: Int(value)
        case .number, .quantity, .money: value.split(separator: " ").first.flatMap { number(String($0)) }.flatMap { Int(exactly: NSDecimalNumber(decimal: $0)) }
        case .date, .clock, .window, .duration, .party, .yesNo: nil
        }
    }

    /// An exclusion written as dates that `text` says only by their weekday's names, as those names
    /// (`weekdays` reads them in the ask's window): the writer picks one Monday for "not Monday", and
    /// the person ruled out them all. One said as a date itself, "not Monday the 14th", stays that day.
    static func byWeekday(_ fact: WrittenFact, in said: Said) -> WrittenFact {
        guard fact.type == .date, fact.relation == .noneOf else { return fact }
        let format = DateFormatter()
        format.calendar = said.calendar
        format.locale = Locale(identifier: "en_US")
        let names = fact.value.components(separatedBy: " | ").map { value -> String? in
            guard let parts = date(value), let day = said.calendar.date(from: parts), !dated(parts, in: said) else { return nil }
            let weekday = said.calendar.component(.weekday, from: day) - 1
            return hasName(format.weekdaySymbols[weekday], in: said.rest) ? format.weekdaySymbols[weekday] : nil
        }
        guard names.allSatisfy({ $0 != nil }) else { return fact }
        var named = fact
        (named.type, named.value) = (.text, names.compactMap(\.self).joined(separator: " | "))
        return named
    }

    /// A day of the week the ask names, written as text, typed as a date (milestone 9, B4; the
    /// planner, 2026-12-18, after track C's counted 12, where a day written as text could only be
    /// read by meaning and never proved anything). A grounded text that is only weekday names, the
    /// date formatter's own full names, becomes the dates with those weekdays within the ask's
    /// window (the first window of whole days kept), or the next one from today, today counting,
    /// when none is kept. "is" with one date stays "is", with several becomes "one of"; "one of" and
    /// "none of" take every such date ("not Monday" is none of the window's Mondays); a limit stays a
    /// limit only with one date. With no window, "none of" stays the day's name, and the rule reads it
    /// against any day the site holds: "any day but Monday" rules out every Monday, not the next one.
    /// A text with any other word (a recurrence, "Saturdays"; a time of day with no clock), or with no
    /// such date in the window, stays text: no hand-written words.
    static func weekdays(_ kept: [Kept], today: Date, calendar: Calendar) -> [Kept] {
        let format = DateFormatter()
        format.calendar = calendar
        format.locale = Locale(identifier: "en_US")
        let names = format.weekdaySymbols.map(folded)  // Sunday first, as the calendar's weekday less one
        let window = kept.lazy.compactMap { kept -> (from: Date, to: Date)? in
            guard kept.fact.type == .window else { return nil }
            let ends = kept.fact.value.components(separatedBy: " to ")
            guard ends.count == 2, let from = date(String(ends[0].prefix(10))).flatMap(calendar.date(from:)),
                  let to = date(String(ends[1].prefix(10))).flatMap(calendar.date(from:)), from <= to else { return nil }
            return (from, to)
        }.first
        let start = calendar.startOfDay(for: today)
        let span = window ?? (from: start, to: calendar.date(byAdding: .day, value: 6, to: start)!)
        return kept.map { kept in
            guard kept.fact.type == .text, window != nil || kept.fact.relation != .noneOf else { return kept }
            let days = kept.fact.value.components(separatedBy: " | ").map { names.firstIndex(of: folded($0)) }
            guard !days.isEmpty, days.allSatisfy({ $0 != nil }) else { return kept }
            let wanted = Set(days.compactMap { $0 })
            var dates: [String] = [], day = span.from
            while day <= span.to {
                if wanted.contains(calendar.component(.weekday, from: day) - 1) {
                    let parts = calendar.dateComponents([.year, .month, .day], from: day)
                    dates.append(String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!))
                }
                day = calendar.date(byAdding: .day, value: 1, to: day)!
            }
            guard !dates.isEmpty else { return kept }
            var typed = kept
            switch kept.fact.relation {
            case .equal: typed.fact.relation = dates.count == 1 ? .equal : .oneOf
            case .oneOf, .noneOf: break
            case .atMost, .atLeast: guard dates.count == 1 else { return kept }
            case .within: return kept
            }
            typed.fact.type = .date
            typed.fact.value = dates.joined(separator: " | ")
            return typed
        }
    }

    /// The action, when every one of its words is the ask's and there are at most five; nil when
    /// it isn't (the brief then names none). Never a note's: what's done is the ask's alone.
    public static func action(_ action: String?, ask: String) -> String? { said(action, ask: ask, atMost: 5) }

    /// What to find out on a site that commits to nothing, under the action's rule with room for a
    /// question: every one of its words the ask's, and at most `longest`; nil when it isn't, and then
    /// there's no brief to send (milestone 9, before G2; the planner, 2026-12-22). Its own closing
    /// mark is dropped: the brief's line ends it.
    public static func question(_ question: String?, ask: String) -> String? {
        said(question.map(unmarked), ask: ask, atMost: longest)
    }

    /// The most words a question may have, articles apart: room for an ask of two parts, since a
    /// shorter one loses one of them (the planner, 2026-12-23; twelve before).
    static let longest = 24

    private static func unmarked(_ question: String) -> String { question.trimmingCharacters(in: CharacterSet(charactersIn: " \n\t?.!")) }

    /// Why `question` wasn't kept, for the writer's second try: its words the ask doesn't say, as
    /// folded, and how many it has.
    public struct QuestionFault: Sendable, Equatable {
        public var foreign: [String]
        public var words: Int
    }

    public static func fault(_ question: String, ask: String) -> QuestionFault {
        let content = content(unmarked(question))
        return QuestionFault(foreign: foreign(content, ask: ask), words: content.count)
    }

    /// `text` on one line, when it has one to `limit` words, articles apart, and every one is the ask's.
    private static func said(_ text: String?, ask: String, atMost limit: Int) -> String? {
        guard let text else { return nil }
        let said = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let content = content(said)
        guard (1...limit).contains(content.count), foreign(content, ask: ask).isEmpty else { return nil }
        return said
    }

    private static func content(_ text: String) -> [String] { words(possessive(text)).filter { !articles.contains($0) } }

    /// Whether every word of `text`, articles apart, is one of `line`'s, in this form or another.
    static func says(_ line: String, _ text: String) -> Bool { foreign(content(text), ask: line).isEmpty }

    /// Of `content`, the words that are none of the ask's.
    private static func foreign(_ content: [String], ask: String) -> [String] {
        let asked = Set(words(possessive(ask)).flatMap(stems))
        return content.filter { asked.isDisjoint(with: stems($0)) }
    }

    /// Words an action may add that say nothing: they neither count nor need grounding.
    static let articles: Set<String> = ["a", "an", "the"]

    /// `text` folded, a possessive "'s" dropped: "month's" is "month".
    static func possessive(_ text: String) -> String {
        folded(text).replacingOccurrences(of: #"'s(?![\p{L}\p{N}])"#, with: "", options: .regularExpression)
    }

    /// A word and the word less a plural, -ing or -ed ending, of three letters or more: "windows",
    /// "cleaning" and "cleaned" share "window" or "clean" with their other forms.
    /// A word as one or as many of it: itself, with "s" or "es", and without them.
    static func oneOrMany(_ word: String) -> Set<String> {
        var forms: Set<String> = [word, word + "s", word + "es"]
        for ending in ["es", "s"] where word.hasSuffix(ending) && word.count - ending.count >= 3 {
            forms.insert(String(word.dropLast(ending.count)))
        }
        return forms
    }

    static func stems(_ word: String) -> Set<String> {
        var stems: Set<String> = [word]
        for ending in ["s", "es", "ing", "ed", "d"] where word.hasSuffix(ending) && word.count - ending.count >= 3 {
            stems.insert(String(word.dropLast(ending.count)))
        }
        return stems
    }

    /// "note 3" is 2; anything else is nil.
    static func note(_ source: String) -> Int? {
        let words = source.lowercased().split(separator: " ")
        guard words.count == 2, words[0] == "note", let number = Int(words[1]), number > 0 else { return nil }
        return number - 1
    }

    // MARK: - Reading a value

    /// `fact`'s value in its canonical form, or nil when it doesn't read in its type's form.
    public static func read(_ fact: WrittenFact) -> String? {
        // One of takes two values or more; none of, one or more (milestone 9: what the person rules out).
        if fact.relation == .oneOf || fact.relation == .noneOf {
            let parts = fact.value.components(separatedBy: "|").map { read(fact.type, $0) }
            guard parts.count > (fact.relation == .oneOf ? 1 : 0), parts.allSatisfy({ $0 != nil }) else { return nil }
            return parts.compactMap(\.self).joined(separator: " | ")
        }
        if fact.relation == .within, fact.type != .window { return nil }
        // A limit needs values in order: "at least" a text doesn't read.
        if [.atMost, .atLeast].contains(fact.relation), !Self.ordered.contains(fact.type) { return nil }
        return read(fact.type, fact.value)
    }

    /// The types whose values are in order, so "at most" and "at least" read.
    static let ordered: Set<WrittenFact.ValueType> = [.count, .number, .quantity, .money, .date, .clock, .duration]

    static func read(_ type: WrittenFact.ValueType, _ raw: String) -> String? {
        let value = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !value.isEmpty else { return nil }
        switch type {
        case .text, .party, .reference, .option:
            return words(value).isEmpty ? nil : value
        case .count:
            guard let count = Int(value), count >= 0 else { return nil }
            return "\(count)"
        case .number:
            return number(value).map(Self.shown)
        case .quantity:
            let parts = value.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let amount = number(String(parts[0])), !words(String(parts[1])).isEmpty else { return nil }
            return "\(shown(amount)) \(parts[1])"
        case .money:
            let parts = value.split(separator: " ")
            guard parts.count == 2, let amount = number(String(parts[0])), amount >= 0, parts[1].count == 3, parts[1].allSatisfy(\.isLetter) else { return nil }
            return String(format: "%.2f %@", NSDecimalNumber(decimal: amount).doubleValue, parts[1].uppercased())
        case .date:
            return date(value).map { _ in value }
        case .clock:
            return clock(value).map { String(format: "%02d:%02d", $0.hour, $0.minute) }
        case .window:
            let ends = value.components(separatedBy: " to ")
            guard ends.count == 2, let from = end(ends[0]), let to = end(ends[1]), from.shape == to.shape else { return nil }
            return from.text + " to " + to.text
        case .duration:
            guard let minutes = Int(value), minutes > 0 else { return nil }
            return "\(minutes)"
        case .yesNo:
            let lowered = value.lowercased()
            return ["yes", "no"].contains(lowered) ? lowered : nil
        }
    }

    /// A window's end: a date, a clock time, or a date and a clock time.
    static func end(_ raw: String) -> (shape: Int, text: String)? {
        let parts = raw.trimmingCharacters(in: .whitespaces).split(separator: " ")
        if parts.count == 1, let read = read(.date, String(parts[0])) { return (0, read) }
        if parts.count == 1, let read = read(.clock, String(parts[0])) { return (1, read) }
        if parts.count == 2, let day = read(.date, String(parts[0])), let time = read(.clock, String(parts[1])) { return (2, day + " " + time) }
        return nil
    }

    static func number(_ text: String) -> Decimal? {
        guard text.allSatisfy({ $0.isNumber || $0 == "." }), text.filter({ $0 == "." }).count <= 1, text.first?.isNumber == true else { return nil }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// A number as digits, with no trailing zeros: "2.5", "60".
    static func shown(_ number: Decimal) -> String {
        NSDecimalNumber(decimal: number).description(withLocale: Locale(identifier: "en_US_POSIX"))
    }

    static func date(_ text: String) -> DateComponents? {
        let parts = text.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let components = DateComponents(year: year, month: month, day: day)
        guard calendar.date(from: components).map({ calendar.dateComponents([.year, .month, .day], from: $0) == components }) == true else { return nil }
        return components
    }

    static func clock(_ text: String) -> (hour: Int, minute: Int)? {
        let parts = text.split(separator: ":")
        guard parts.count == 2, parts[1].count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]), (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return (hour, minute)
    }

    // MARK: - Finding a value

    /// The Gregorian calendar in UTC, as a scenario's day is (noon, UTC).
    public static let calendar: Calendar = Grounding.calendar(in: TimeZone(identifier: "UTC")!)

    /// The Gregorian calendar in `zone`. A run reads the person's words in the person's zone, the
    /// Mac's (`TimeZone.current`), where the kit's sites state their times too: their days, and a
    /// time of day on a decided day.
    public static func calendar(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    /// "Wednesday 9 December 2026": the prompt's day.
    public static func day(_ date: Date, calendar: Calendar = Grounding.calendar) -> String {
        let format = DateFormatter()
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "EEEE d MMMM yyyy"
        return format.string(from: date)
    }

    /// Whether `fact`'s canonical value is in `text`.
    public static func grounded(_ fact: WrittenFact, in text: String, label: String, today: Date, calendar: Calendar = Grounding.calendar) -> Bool {
        grounded(fact, in: Said(text, today: today, calendar: calendar), label: label)
    }

    /// `counted` is the numbers the text says of something, by the other facts.
    static func grounded(_ fact: WrittenFact, in said: Said, label: String, counted: Set<Int> = []) -> Bool {
        let values = [.oneOf, .noneOf].contains(fact.relation) ? fact.value.components(separatedBy: " | ") : [fact.value], said = fact.relation == .equal ? said.asOne : said
        return values.allSatisfy { value in
            (found(fact.type, value, in: said, label: label, counted: counted) && !otherYear(fact, value, in: said))
                || (fact.type == .clock && clock(value).map { partOfDay($0, fact.relation, in: said.folded) || besideATime($0, fact.relation, in: said, counted: counted) } == true)
        }
    }

    /// Whether a day that's a limit or an exclusion is in another year than its words mean, no year
    /// being written: they mean the next such day from today, today counting, or the last one where
    /// that's nearer. "From 3 January", written as last January's, would let every day through. A day
    /// that must be the site's own needs no such reading: in another year it meets nothing.
    static func otherYear(_ fact: WrittenFact, _ value: String, in said: Said) -> Bool {
        let calendar = said.calendar
        guard fact.type == .date, [.atMost, .atLeast, .noneOf].contains(fact.relation), let parts = date(value), let day = calendar.date(from: parts),
              let year = parts.year, !has("\(year)", in: said.folded), !has(value, in: said.folded) else { return false }
        let start = calendar.startOfDay(for: said.today), named = DateComponents(month: parts.month, day: parts.day)
        if day == start { return false }
        guard let next = calendar.nextDate(after: start, matching: named, matchingPolicy: .strict),
              let last = calendar.nextDate(after: start, matching: named, matchingPolicy: .strict, direction: .backward) else { return false }
        return day != (start.timeIntervalSince(last) < next.timeIntervalSince(start) ? last : next) && day != next
    }

    /// A clock-time limit a minute inside a time the words say, found by that time: "before 10" as at most
    /// 09:59, "before noon" as at most 11:59, "after 10" as at least 10:01.
    static func besideATime(_ clock: (hour: Int, minute: Int), _ relation: WrittenFact.Relation, in said: Said, counted: Set<Int> = []) -> Bool {
        guard relation == .atMost || relation == .atLeast else { return false }
        let minute = clock.hour * 60 + clock.minute + (relation == .atMost ? 1 : -1)
        // "Before midnight", by its name alone: 23:59.
        if minute == 24 * 60 { return said.times.contains { $0.minutes == [0] } }
        return (0..<24 * 60).contains(minute) && time((minute / 60, minute % 60), in: said, counted: counted)
    }

    /// A clock-time limit at the edge of a part of the day, found by that part's name in the
    /// formatter's own words (P4): the last word of its day period ("in the morning"). The limit
    /// keeps the part at its edge and the next one on, since the formatter's noon is an hour of its
    /// own: at most 11:59 keeps the morning; at least 12:00 keeps noon and the afternoon. Only at an
    /// edge: a limit inside a part of the day ("first thing in the morning" for at most 09:00) is a
    /// time the ask doesn't say.
    static func partOfDay(_ clock: (hour: Int, minute: Int), _ relation: WrittenFact.Relation, in text: String) -> Bool {
        guard relation == .atMost || relation == .atLeast else { return false }
        let parts = dayParts, limit = clock.hour * 60 + clock.minute, inward = relation == .atMost ? -1 : 1
        func part(_ minute: Int) -> String? { parts.indices.contains(minute) ? parts[minute] : nil }
        guard let at = part(limit) else { return false }
        guard let beyond = part(limit - inward), beyond != at else { return false }
        // The next part on from the edge, inward.
        var minute = limit, next: String?
        while let here = part(minute), next == nil {
            if here != at { next = here }
            minute += inward
        }
        return [at, next].compactMap(\.self).contains { $0 != beyond && has($0, in: text) }
    }

    /// Each minute of the day's part, the last word of Foundation's day period for it ("morning").
    static let dayParts: [String] = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "B"
        return (0..<24 * 60).map { Grounding.words(format.string(from: Date(timeIntervalSince1970: TimeInterval($0 * 60)))).last ?? "" }
    }()

    /// A value that takes several words to say is found whole (`Said`), and every other in what's left.
    static func found(_ type: WrittenFact.ValueType, _ value: String, in said: Said, label: String, counted: Set<Int> = []) -> Bool {
        let haystack = said.folded
        switch type {
        case .text, .party, .reference, .option:
            // Each word as written, or as one or many of it ("hoodie" in "three grey hoodies").
            let words = Set(words(haystack))
            return Self.words(value).allSatisfy { has($0, in: haystack) || !words.isDisjoint(with: oneOrMany($0)) }
        case .count:
            // "A 6-week course" is six of a fact in weeks alone.
            let units = Self.words(label).compactMap(Said.Unit.named)
            let names = Set(Self.words(label))
            guard let number = Int(value).map({ Decimal($0) }) else { return false }
            let forms: Set<String> = names.reduce(into: []) { $0.formUnion(oneOrMany($1)) }
            if let isPacked = said.isPacked(number, forms, own: names) { return isPacked }
            // "Cabin 5 for 2 adults": two adults, and no five.
            if let own = said.counts(of: forms), !own.contains(number) { return false }
            // "A cake for 30 people" is no thirty cakes, and "we're 6 and want a taxi" no six taxis.
            let last = Self.words(label).last.flatMap { $0.hasSuffix("s") ? $0 : nil }, isNamed = last.map { has($0, in: haystack) && !has("the " + $0, in: haystack) && !has("our " + $0, in: haystack) } == true
            let single = last.map { has($0, in: haystack) } == true ? nil : last.flatMap { last in oneOrMany(last).first { one in one != last && haystack.range(of: #"(?<!\p{L})(?:an?|one) (?:\p{L}+ ){0,2}"# + NSRegularExpression.escapedPattern(for: one) + #"(?!\p{L})"#, options: .regularExpression) != nil } }
            return said.isAmount(number) || said.says(number) { one in
                guard !one.isVague, !one.isCode, !one.isMoney, !one.isDayOrTime, one.words != ["%"], !one.isEitherM, one.unit == nil || units.contains(where: { $0 == one.unit }), isOf(one, names, in: said) else { return false }
                if one.unit == nil, let single, one.words.isEmpty ? one.isUs || one.isFor : !one.words.contains(where: { isAlike(single, $0) }) { return false }
                if one.isUs, isNamed { return false }
                if one.isAt, one.isBare || one.isOf { return false }
                if let name = one.single, !names.contains(name), !names.isDisjoint(with: oneOrMany(name)) { return false }
                return !one.isDescribing || one.words.contains { word in names.contains { isAlike(word, $0) } }
            }
        case .number:
            return number(value).map { number in said.amounts.contains { $0.value == number && $0.sign == nil } || said.says(number) { !$0.isVague && !$0.isCode } || said.measures.contains { $0.isCounted && $0.amount == number } } ?? false
        case .quantity:
            let parts = value.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let amount = number(String(parts[0])) else { return false }
            // The unit as written, or one and many of it ("a three-month break" for "3 months").
            let written = Self.folded(String(parts[1]))
            let units = [written, written.hasSuffix("s") ? String(written.dropLast()) : written + "s"]
            let unit = Said.Unit.named(written), forms = Self.words(written).reduce(into: Set([written])) { $0.formUnion(oneOrMany($1)) }
            if let unit, said.measures.contains(where: { $0.isAlso(amount, unit) }) { return true }
            if unit == nil, let isPacked = said.isPacked(amount, forms) { return isPacked }
            if unit == nil, let own = said.counts(of: forms), !own.contains(amount) { return false }
            // The two of "two rooms for three nights" is of the rooms.
            let isOfIt = said.says(amount) { one in
                !one.isVague && !one.isCode && !one.isMoney && !one.isDayOrTime && (one.isBare ? !one.isFor && !one.isEitherM && !one.isUs && isOf(one, forms, in: said) && (one.isRun || !said.measures.contains { $0.unit.kind == unit?.kind }) : unit == nil && one.unit == nil && !forms.isDisjoint(with: one.words))
            }
            if written == "dozen" { return said.isAmount(amount * 12) }
            return (isOfIt || said.isAmount(amount, of: forms)) && units.contains { unit in
                haystack.range(of: #"(?<![\p{L}])"# + NSRegularExpression.escapedPattern(for: unit) + #"(?![\p{L}])"#, options: .regularExpression) != nil
            }
        case .money:
            let parts = value.split(separator: " ").map(String.init)
            guard parts.count == 2, let sum = number(parts[0]) else { return false }
            /// Whether a currency said by its name may be this one: "fifty pounds" is no 50 US dollars.
            func isOwn(_ named: Set<String>?) -> Bool { named?.contains(parts[1]) != false }
            // "£300 deposit, £1,200 in total": the deposit is 300.
            if let own = said.counts(of: Set(Self.words(label)), isMoney: true), !own.contains(sum) { return false }
            // Beside money said as money, a number of something else is none: "4 tickets, £30 each".
            let isMarked = said.numbers.contains { $0.isMoney || $0.currency != nil } || said.amounts.contains { $0.sign != nil || $0.currency != nil }
            let isSaid = said.says(sum) { !$0.isVague && !$0.isDayOrTime && ($0.unit == nil || ($0.unit == .named("pound") && $0.currency != nil)) && isOwn($0.currency) && ($0.isMoney || $0.currency != nil || (!isMarked && (!$0.isFor || $0.words.isEmpty))) }
            // "£2 million", and "half a million pounds", whose word is a weight's too.
            // "A table for 6, 40 a head", "6 adults, budget 80": the price is what's of each, or what isn't said of something else.
            let own = said.numbers.filter { !$0.isDayOrTime && !$0.isMoney && $0.unit == nil }, isRate = own.contains(where: \.isEach)
            func isOther(_ number: Said.Number) -> Bool { !number.isEach && (isRate || number.isFor || !number.words.isEmpty) }
            if !isMarked, own.contains(where: { !isOther($0) }), own.contains(where: { $0.value == sum }), !own.contains(where: { $0.value == sum && !isOther($0) }) { return false }
            return (isSaid && !otherSign(sum, currency: parts[1], in: said.rest)) || said.amounts.contains { $0.value == sum && ($0.sign.map(symbol(parts[1]).contains) ?? isOwn($0.currency)) && ($0.sign != nil || $0.currency != nil || (!isMarked && $0.words.isEmpty)) }
                || said.measures.contains { $0.amount == sum && $0.unit == .named("pound") && !$0.isWeight && isOwn(Said.currencies["pound"]) }
        case .date:
            return date(value).map { day($0, in: said) } ?? false
        case .clock:
            return clock(value).map { time($0, in: said, counted: counted) } ?? false
        case .window:
            if isNamed(value, in: said) { return true }
            if isTooLong(value, in: said) { return false }
            if let isJoined = spans(value, in: said) { return isJoined }
            return isInOrder(value, in: said) && value.components(separatedBy: " to ").allSatisfy { end in
                let parts = end.split(separator: " ").map(String.init)
                return parts.count == 2 ? found(.date, parts[0], in: said, label: label) && found(.clock, parts[1], in: said, label: label, counted: counted)
                    : found(parts[0].contains(":") ? .clock : .date, parts[0], in: said, label: label, counted: counted)
            }
        case .duration:
            guard let minutes = Int(value) else { return false }
            // In minutes or hours, and else minutes with no unit of its own: "a slot of 45".
            let unit = Said.Unit(kind: .time, size: 60)
            return said.measures.contains { $0.isAlso(Decimal(minutes), unit) } || said.says(Decimal(minutes)) { one in one.isBare && !one.isUs && isOf(one, Set(Self.words(label)), in: said) && (one.isRun || !said.measures.contains { $0.unit.kind == .time }) }
        case .yesNo:
            // A yes or no has no words of its own: what it's about is found by the label's.
            return words(label).contains { $0.count >= 3 && has($0, in: haystack) }
        }
    }

    /// Whether two words are one but for their ends: "storey" and "stories".
    private static func isAlike(_ one: String, _ other: String) -> Bool { oneOrMany(one).contains(other) || one.commonPrefix(with: other).count >= max(4, min(one.count, other.count) - 2) }

    /// Whether a number that counts nothing after it may be of what `names` name: the 12 of "room 12" is a room's, and no guests'.
    /// In a list, "Room: 12, guests: 3", each is of its own.
    private static func isOf(_ number: Said.Number, _ names: Set<String>, in said: Said) -> Bool {
        number.of.isEmpty || !names.isDisjoint(with: number.of) || (number.isListed ? said.numbers.count(where: \.isListed) == 1 : !number.words.isEmpty)
    }

    /// Case and accents folded, typographic apostrophes plain.
    static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).replacingOccurrences(of: "’", with: "'")
    }

    /// A text's words: letters and digits, folded.
    public static func words(_ text: String) -> [String] {
        folded(text).split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// Whether `word` is in `folded` as a whole word.
    static func has(_ word: String, in text: String) -> Bool {
        text.range(of: #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: word) + #"(?![\p{L}\p{N}])"#, options: .regularExpression) != nil
    }

    /// The numbers `text` says in words, each the longest run of words the formatter reads as one;
    /// an ordinal ("first") when it doesn't end as the number itself is spelled.
    static func spoken(in text: String) -> [(value: Int, ordinal: Bool, words: Range<String.Index>)] {
        let format = NumberFormatter()
        format.locale = Locale(identifier: "en_US")
        format.numberStyle = .spellOut
        format.isLenient = true  // "twenty one", with no hyphen
        var tokens: [Range<String.Index>] = [], from = text.startIndex
        while let next = text.range(of: #"\p{L}+"#, options: .regularExpression, range: from..<text.endIndex) {
            tokens.append(next)
            from = next.upperBound
        }
        var found: [(value: Int, ordinal: Bool, words: Range<String.Index>)] = [], index = 0
        while index < tokens.count {
            // Words with only spaces or hyphens between them, and no more than a long number has.
            var last = index
            while last + 1 < tokens.count, last < index + 9, text[tokens[last].upperBound..<tokens[last + 1].lowerBound].allSatisfy({ $0.isWhitespace || $0 == "-" }) { last += 1 }
            let read = (index...last).reversed().lazy.compactMap { last in
                spelledOut(tokens[index...last].map { String(text[$0]) }, format).map { (last: last, value: $0.number, ordinal: $0.ordinal) }
            }.first
            guard let read else { index += 1; continue }
            found.append((read.value, read.ordinal, tokens[index].lowerBound..<tokens[read.last].upperBound))
            index = read.last + 1
        }
        return found
    }

    /// The one number that `words` spell, as the formatter reads and writes it: "two thirty" is two and thirty, and no 230.
    static func spelledOut(_ words: [String], _ format: NumberFormatter) -> (number: Int, ordinal: Bool)? {
        guard let number = format.number(from: words.joined(separator: " ")).flatMap({ Int(exactly: $0.doubleValue) }) else { return nil }
        func spelled(_ value: Int) -> [String] { format.string(from: NSNumber(value: value)).map(Self.words) ?? [] }
        let own = words.filter { $0 != "and" }, whole = spelled(number)
        // "Hundred and twenty", after an "a", and "fifteen hundred".
        let ways = [whole, Array(whole.dropFirst()), spelled(number / 100) + ["hundred"] + (number % 100 == 0 ? [] : spelled(number % 100))]
        for (at, way) in ways.enumerated() where way.count == own.count && way.dropLast() == own.dropLast() && (at != 1 || whole.first == "one") {
            return (number, way.last != own.last)
        }
        return nil
    }

    static func isWhole(_ value: Decimal) -> Bool {
        NSDecimalNumber(decimal: value).doubleValue.rounded() == NSDecimalNumber(decimal: value).doubleValue
    }

    /// An amount's digits, as they may be written.
    static func forms(_ value: Decimal) -> [String] {
        isWhole(value) ? ["\(shown(value))", "\(shown(value)).00", "\(shown(value)).0"]
            : [shown(value), String(format: "%.2f", NSDecimalNumber(decimal: value).doubleValue)]
    }

    /// Whether `text` writes the amount only beside another currency's sign: "£50" is no 50 US dollars.
    /// The currency's own sign is its formatter's ("$" stands in "CA$" too); beside no sign, any will do.
    static func otherSign(_ value: Decimal, currency: String, in text: String) -> Bool {
        let own = symbol(currency), locale = Locale(identifier: "en_US")
        let signs = forms(value).flatMap { [$0, grouped($0, locale: locale)] }.flatMap { form -> [String] in
            let pattern = #"(\p{Sc}?)\s?(?<![\p{N}.,:])"# + NSRegularExpression.escapedPattern(for: form) + #"(?![\p{N}]|[.,:][\p{N}])\s?(\p{Sc}?)"#
            guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
            return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
                (1...2).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }.joined()
            }
        }
        return !signs.isEmpty && signs.allSatisfy { !$0.isEmpty && !own.contains($0) }
    }

    /// The sign the formatter writes a currency with.
    static func symbol(_ currency: String) -> String {
        let format = NumberFormatter()
        format.locale = Locale(identifier: "en_US")
        format.numberStyle = .currency
        format.currencyCode = currency
        return format.currencySymbol ?? currency
    }

    /// Digits standing alone, plain or in the locale's own groups ("1350", "1,350"): not inside a
    /// longer number, nor a time's hour or minutes.
    static func digits(_ number: String, in text: String, locale: Locale = Locale(identifier: "en_US")) -> Bool {
        [number, grouped(number, locale: locale)].contains { form in
            text.range(of: #"(?<![\p{N}.,:])"# + NSRegularExpression.escapedPattern(for: form) + #"(?![\p{N}]|[.,:][\p{N}])"#, options: .regularExpression) != nil
        }
    }

    /// `number`, with a point for its decimals, exactly as the locale's formatter writes it:
    /// "1,350.00" for "1350.00". One under a thousand is itself.
    static func grouped(_ number: String, locale: Locale) -> String {
        guard let value = Self.number(number) else { return number }
        let format = NumberFormatter()
        format.locale = locale
        format.numberStyle = .decimal
        let places = number.split(separator: ".").dropFirst().first?.count ?? 0
        (format.minimumFractionDigits, format.maximumFractionDigits) = (places, places)
        return format.string(from: NSDecimalNumber(decimal: value)) ?? number
    }

    static func spelled(_ value: Int) -> String? {
        let format = NumberFormatter()
        format.locale = Locale(identifier: "en_US")
        format.numberStyle = .spellOut
        return format.string(from: NSNumber(value: value))
    }

    /// The day period's name for a time that starts one no longer than an hour, "noon": it says the time.
    static func called(_ minute: Int) -> String? {
        guard dayParts.indices.contains(minute), !dayParts[minute].isEmpty, minute == 0 || dayParts[minute - 1] != dayParts[minute] else { return nil }
        return dayParts[minute...].prefix { $0 == dayParts[minute] }.count <= 60 ? dayParts[minute] : nil
    }

    /// Whether a window of clock times ends where the words end it, by what they join to its start: "from 2 pm for two and a half
    /// hours", "nine to five". Nil where they join nothing at all, and each end is then said by itself.
    static func spans(_ value: String, in said: Said) -> Bool? {
        let ends = value.components(separatedBy: " to ").map { $0.split(separator: " ").map(String.init) }
        guard ends.count == 2, ends[0].count == ends[1].count, let from = ends[0].last.flatMap(clock), let to = ends[1].last.flatMap(clock) else { return nil }
        let joined = said.spans.filter { $0.from == from.hour * 60 + from.minute }
        // "10 to 12 or 3 to 5" is no window from 12.
        guard !joined.isEmpty else { return said.spans.isEmpty ? nil : false }
        let minutes = (to.hour - from.hour) * 60 + to.minute - from.minute
        guard ends[0].count == 2 else { return joined.contains { $0.minutes == (minutes > 0 ? minutes : minutes + 1440) } }
        guard let first = date(ends[0][0]), let last = date(ends[1][0]), let start = said.calendar.date(from: first), let end = said.calendar.date(from: last), day(first, in: said) else { return false }
        let all = minutes + (said.calendar.dateComponents([.day], from: start, to: end).day ?? 0) * 1440
        // "From 10 pm on Friday until 7 am on Saturday" is no night from Saturday.
        let before = said.calendar.date(byAdding: .day, value: -1, to: start).map { said.calendar.dateComponents([.year, .month, .day], from: $0) }
        if start != end, !day(last, in: said), before.map({ day($0, in: said) }) == true { return false }
        // "From 2 pm on Friday to 4 pm on Sunday" names the other day too.
        return joined.contains { $0.minutes == all || (!$0.isLength && all > 0 && (all - $0.minutes).isMultiple(of: 1440) && day(last, in: said)) }
    }

    /// Whether a window's last day is one that its weekday alone says, and not the first such day after the window's start: "Friday to Sunday" is three days.
    static func isTooLong(_ value: String, in said: Said) -> Bool {
        let ends = value.components(separatedBy: " to ").compactMap { date(String($0.prefix(10))) }
        guard ends.count == 2, let first = said.calendar.date(from: ends[0]), let last = said.calendar.date(from: ends[1]), ahead(last, of: first, calendar: said.calendar) > 7 else { return false }
        let name = folded(said.calendar.weekdaySymbols[said.calendar.component(.weekday, from: last) - 1])
        return !dated(ends[1], in: said) && !["week", name].contains { has((Reader.near.next ?? "") + " " + $0, in: said.folded) }
    }

    /// Whether the words say the start of a window of clock times before its end, or say of the one before that it's an end: "Friday at 3 pm,
    /// out Monday at 11 am" is no window that starts at 11.
    static func isInOrder(_ value: String, in said: Said) -> Bool {
        let ends = value.components(separatedBy: " to ").map { $0.split(separator: " ").last.flatMap { clock(String($0)) } }
        guard ends.count == 2, let from = ends[0], let to = ends[1] else { return true }
        let starts = said.times.indices.filter { said.times[$0].minutes.contains(from.hour * 60 + from.minute) }, stops = said.times.indices.filter { said.times[$0].minutes.contains(to.hour * 60 + to.minute) }
        return starts.contains { start in stops.contains { $0 > start || ($0 < start && said.times[$0].isEnd) } }
    }

    /// A clock time: as several words say it ("half past ten"); "13:30", "1:30", "1.30" for one with
    /// minutes; for one on the hour, its hour on either clock as digits ("13", "1", "1pm", "13:00") or in
    /// words ("one"), where that number says an hour; by its name (`called`). One that counts something,
    /// by the noun beside it or by another fact that is that number, says none: "a 7 pm table for 6".
    static func time(_ clock: (hour: Int, minute: Int), in said: Said, counted: Set<Int> = []) -> Bool {
        let minute = clock.hour * 60 + clock.minute
        return said.times.contains { time in
            time.minutes.contains(minute) && time.number.map { number in !counted.contains(number) || said.numbers.filter { $0.value == Decimal(number) }.count > 1 } ?? true
        }
    }

    /// Whether the text says a window by its name alone (`named(window:)`).
    static func isNamed(_ window: String, in said: Said) -> Bool {
        named(window: window, today: said.today, calendar: said.calendar).contains { has($0, in: said.folded) }
    }

    /// What a window of whole days is called from `today`, in the formatter's own words: "this
    /// week" or "next week" for Monday to Sunday (this week's may start today), "this month" or
    /// "next month" for its first day to its last (this month's may start today). Nothing for any
    /// other window: a part of a week is no week.
    static func named(window value: String, today: Date, calendar: Calendar) -> [String] {
        let ends = value.components(separatedBy: " to ")
        guard ends.count == 2, let from = date(ends[0]).flatMap(calendar.date(from:)), let to = date(ends[1]).flatMap(calendar.date(from:)) else { return [] }
        let relative = RelativeDateTimeFormatter()
        relative.locale = Locale(identifier: "en_US")
        relative.dateTimeStyle = .named
        let day = calendar.startOfDay(for: today)
        func shift(_ days: Int, _ date: Date) -> Date { calendar.date(byAdding: .day, value: days, to: date)! }
        var names: [String] = []
        // Weeks start on Monday, as ISO 8601's do.
        let monday = shift(-((calendar.component(.weekday, from: day) + 5) % 7), day)
        for offset in 0...1 {
            let start = shift(7 * offset, monday), end = shift(6, start)
            if to == end, from == start || (offset == 0 && from == day) {
                names.append(folded(relative.localizedString(from: DateComponents(weekOfMonth: offset))))
            }
        }
        for offset in 0...1 {
            guard let first = calendar.dateInterval(of: .month, for: calendar.date(byAdding: .month, value: offset, to: day)!)?.start else { continue }
            let last = shift(-1, calendar.date(byAdding: .month, value: 1, to: first)!)
            if to == last, from == first || (offset == 0 && from == day) {
                names.append(folded(relative.localizedString(from: DateComponents(month: offset))))
            }
        }
        return names
    }

    /// What a day no more than one from today is called, in the formatter's own words: "yesterday",
    /// "today" or "tomorrow"; and one that's here or gone by a part of it (`dayParts`), after the
    /// formatter's word for this week or the last one: "this morning", "last night".
    static func named(dayAhead ahead: Int) -> [String] {
        guard (-1...1).contains(ahead) else { return [] }
        let relative = RelativeDateTimeFormatter()
        relative.locale = Locale(identifier: "en_US")
        relative.dateTimeStyle = .named
        let day = folded(relative.localizedString(from: DateComponents(day: ahead)))
        guard ahead < 1, let near = words(relative.localizedString(from: DateComponents(weekOfMonth: ahead))).first else { return [day] }
        return [day] + Set(dayParts).filter { !$0.isEmpty }.map { near + " " + $0 }
    }

    /// A date: as the text says that day itself (`dated`), or by its weekday within the past week or
    /// the next fortnight (a day already gone is the past week's: "Monday's sailing was cancelled", P4).
    static func day(_ components: DateComponents, in said: Said) -> Bool {
        let calendar = said.calendar
        guard let date = calendar.date(from: components) else { return false }
        if dated(components, in: said) { return true }
        let format = DateFormatter()
        format.calendar = calendar
        format.locale = Locale(identifier: "en_US")
        let weekday = calendar.component(.weekday, from: date) - 1
        // "A Saturday in February" is none of the next two.
        let isElsewhere = format.monthSymbols.enumerated().contains { month in
            let name = folded(month.element)
            return month.offset + 1 != components.month && said.rest.range(of: #"(?<!\p{L})\#(folded(format.weekdaySymbols[weekday]))s?(?: \p{L}+)? (?:in|of) (?:\p{L}+ )?(?:\#(name)|\#(name.prefix(3)))(?!\p{L})"#, options: .regularExpression) != nil
        }
        return !isElsewhere && (-6...13).contains(ahead(date, of: said.today, calendar: calendar))
            && hasName(format.weekdaySymbols[weekday], in: said.rest)
    }

    /// Whether `text` has a month's or a weekday's name, whole or cut short to three letters or more
    /// ("Sept", "Tues").
    static func hasName(_ name: String, in text: String) -> Bool { words(text).contains { isName($0, of: name) } }

    static func isName(_ word: String, of name: String) -> Bool { word == folded(name) || (word.count >= 3 && folded(name).hasPrefix(word)) }

    /// A day in digits that reads one way only: "24/12", "12/24", "24/12/2026"; "5/9" could be two days.
    static func slashed(_ components: DateComponents, in text: String) -> Bool {
        guard let year = components.year, let month = components.month, let day = components.day, day > 12 || day == month else { return false }
        return [(day, month), (month, day)].contains { first, second in
            text.range(of: #"(?<![\p{N}/])0?\#(first)/0?\#(second)(/(\#(year)|\#(String(format: "%02d", year % 100))))?(?![\p{N}/])"#, options: .regularExpression) != nil
        }
    }

    /// Days from `today` to `date`.
    static func ahead(_ date: Date, of today: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: date)).day ?? -1
    }

    /// A date said as that one day: as the words beside a day's name move it ("a week on Saturday"),
    /// written as itself, by what a day beside today is called
    /// (`named(dayAhead:)`), or by its day of the month with its month's name or as an ordinal.
    static func dated(_ components: DateComponents, in said: Said) -> Bool {
        let calendar = said.calendar
        guard let date = calendar.date(from: components), let day = components.day, let month = components.month else { return false }
        if said.days.contains(date) { return true }
        let text = said.rest
        if has(String(format: "%04d-%02d-%02d", components.year ?? 0, month, day), in: text) { return true }
        if named(dayAhead: ahead(date, of: said.today, calendar: calendar)).contains(where: { has($0, in: text) }) { return true }
        let format = DateFormatter(), ordinal = NumberFormatter()
        format.calendar = calendar
        (format.locale, ordinal.locale) = (Locale(identifier: "en_US"), Locale(identifier: "en_US"))
        ordinal.numberStyle = .ordinal
        if slashed(components, in: text) { return true }
        // "The first of February", "February the first": the ordinal in words, beside its month.
        let pattern = NSRegularExpression.escapedPattern(for: folded(format.monthSymbols[month - 1]))
        if spoken(in: text).contains(where: { number in
            number.value == day && number.ordinal
                && (text[number.words.upperBound...].range(of: #"^(\s+\p{L}+)?\s+\#(pattern)(?![\p{L}\p{N}])"#, options: .regularExpression) != nil
                    || text[..<number.words.lowerBound].range(of: #"(?<![\p{L}\p{N}])\#(pattern)(\s+\p{L}+)?\s+$"#, options: .regularExpression) != nil)
        }) { return true }
        let own = hasName(format.monthSymbols[month - 1], in: text)
        // "The 17th of January" is no 17 December; "the 17th" alone may be.
        if let nth = ordinal.string(from: NSNumber(value: day)), has(folded(nth), in: text) {
            return own || !(format.monthSymbols + format.shortMonthSymbols).contains { name in
                let nth = NSRegularExpression.escapedPattern(for: folded(nth)), name = NSRegularExpression.escapedPattern(for: folded(name))
                return text.range(of: #"(?<![\p{L}\p{N}])(\#(nth)(\s+\p{L}+)?\s+\#(name)|\#(name)\s+\#(nth))(?![\p{L}\p{N}])"#, options: .regularExpression) != nil
            }
        }
        return own && said.says(Decimal(day), \.isDay)
    }
}
