import Foundation
import NaturalLanguage

/// What a text says in several words that mean one thing together, read whole and exactly (milestone 9,
/// D): a day that the words beside it move ("a week on Saturday"). `rest` is the text without them, so
/// that no part of one is found as a value of its own: "a week on Saturday" isn't this Saturday. What
/// the words only come near to ("around a week on Saturday") has no value, and neither has its part.
///
/// Whole numbers, days, months, parts of the day and units are read by Foundation's formatters. The
/// words here are the few they don't read, a small fixed part of the language like the number words:
/// never a topic's, a trade's or a kind of site's.
struct Said {
    let folded: String, today: Date, calendar: Calendar
    private(set) var days: [Date] = []
    /// The numbers that may be an hour, none with a noun of its own; `isTimed` when it's said as one: "7 pm", "at 7".
    private(set) var hours: [(hour: Int, isTimed: Bool)] = []
    /// How often each whole number outside `rest`'s marks is said.
    private(set) var numbers: [Int: Int] = [:]
    /// The folded text with a mark in place of every such phrase.
    private(set) var rest: String

    /// A unit by what it measures and its size beside the others that measure the same.
    struct Unit: Equatable {
        enum Kind { case length, mass, volume, time, days, months }
        var kind: Kind
        var size: Decimal
    }

    init(_ text: String, today: Date, calendar: Calendar) {
        let text = Grounding.folded(text)
        (folded, rest, self.today, self.calendar) = (text, text, today, calendar)
        let reader = Reader(text, today: today, calendar: calendar)
        var marked: [Range<String.Index>] = [], at = 0
        while at < reader.tokens.count {
            guard let read = reader.day(at) else {
                if let whole = reader.whole(at).flatMap({ Int(exactly: NSDecimalNumber(decimal: $0.value)) }) { numbers[whole, default: 0] += 1 }
                if let hour = reader.onTheHour(at) { hours.append(hour) }
                at = reader.whole(at)?.next ?? at + 1
                continue
            }
            if !reader.isNear(at, read.next), case .days(let days) = read.value { self.days += days }
            marked.append(reader.tokens[at].range.lowerBound..<reader.tokens[read.next - 1].range.upperBound)
            at = read.next
        }
        for range in marked.reversed() { rest.replaceSubrange(range, with: "•") }
    }
}

/// Reads one phrase at a time from a text's words and numbers.
final class Reader {
    struct Token {
        /// What's between it and the one before it: nothing, spaces, a hyphen, or anything else.
        enum Gap { case none, space, hyphen, other }
        var text: String
        var range: Range<String.Index>
        /// Its value, when it's digits.
        var number: Decimal?
        var gap: Gap
        var isWord: Bool { number == nil && text.first?.isLetter == true }
    }

    enum Value { case days([Date]) }

    /// What's read from a token on, and the token after it.
    struct Phrase {
        var value: Value
        var next: Int
    }

    let text: String, tokens: [Token], today: Date, calendar: Calendar
    private let format = NumberFormatter(), days = DateFormatter()

    init(_ text: String, today: Date, calendar: Calendar) {
        (self.text, self.today, self.calendar) = (text, calendar.startOfDay(for: today), calendar)
        tokens = Self.tokens(text)
        format.locale = Locale(identifier: "en_US")
        format.numberStyle = .spellOut
        format.isLenient = true
        days.calendar = calendar
        days.locale = Locale(identifier: "en_US")
    }

    /// A day in digits and a clock time are one token each; a number in digits with its groups and
    /// decimals, a fraction's sign (½) and a word with its apostrophes are one each; any other mark is one.
    private static func tokens(_ text: String) -> [Token] {
        let pattern = #"[0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]{1,2}:[0-9]{2}(?![0-9])|[0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]+)?(?![0-9]|[.,:][0-9])|[0-9]+(?:\.[0-9]+)?|\p{No}|\p{L}+(?:'\p{L}+)*|[^\s]"#
        var tokens: [Token] = [], from = text.startIndex
        while let next = text.range(of: pattern, options: .regularExpression, range: from..<text.endIndex) {
            let word = String(text[next]), between = text[from..<next.lowerBound]
            let number = word.first!.isNumber && !word.contains(where: { $0 == ":" || $0 == "-" })
                ? Decimal(string: word.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX")) ?? word.unicodeScalars.first?.properties.numericValue.map { Decimal($0) } : nil
            tokens.append(Token(text: word, range: next, number: number, gap: between.isEmpty ? .none : .space))
            from = next.upperBound
        }
        // A hyphen joins its two sides, and is no token of its own.
        var joined: [Token] = [], hyphen = false
        for (index, token) in tokens.enumerated() {
            if token.text == "-", token.gap == .none, tokens.indices.contains(index + 1), tokens[index + 1].gap == .none, index > 0 { hyphen = true; continue }
            var token = token
            if hyphen { token.gap = .hyphen } else if joined.last?.text.first.map({ !$0.isLetter && !$0.isNumber }) == true { token.gap = .other }
            joined.append(token)
            hyphen = false
        }
        return joined
    }

    // MARK: - Words

    /// The word at `index`, a possessive "'s" dropped; nil when it's no word or there's none.
    func word(_ index: Int) -> String? {
        guard tokens.indices.contains(index), tokens[index].isWord else { return nil }
        let word = tokens[index].text
        return word.hasSuffix("'s") ? String(word.dropLast(2)) : word
    }

    /// The word at `index` when only spaces or a hyphen part it from the one before.
    private func next(_ index: Int) -> String? { tokens.indices.contains(index) && tokens[index].gap != .other ? word(index) : nil }

    private func isOne(_ word: String?) -> Bool { word == "a" || word == "an" || word == "one" }

    /// A whole number from `index` on, in digits or in the longest run of words the formatter reads as one, no ordinal.
    func whole(_ index: Int) -> (value: Decimal, next: Int)? {
        guard tokens.indices.contains(index) else { return nil }
        if let known = numbers[index] { return known }
        let read = readWhole(index)
        numbers[index] = .some(read)
        return read
    }

    private var numbers: [Int: (value: Decimal, next: Int)?] = [:]

    private func readWhole(_ index: Int) -> (value: Decimal, next: Int)? {
        if let number = tokens[index].number {
            // "2½" and "2 ½".
            if tokens.indices.contains(index + 1), tokens[index + 1].gap == .none || tokens[index + 1].gap == .space, let part = tokens[index + 1].number, part > 0, part < 1, Grounding.isWhole(number) { return (number + part, index + 2) }
            return (number, index + 1)
        }
        guard var words = word(index) else { return nil }
        // "A hundred and twenty" is one hundred and twenty.
        if words == "a", let scale = next(index + 1), Self.scale(scale) != nil, scale != "dozen" { words = "one" }
        // A run of number words starts with one that's a number by itself.
        guard format.number(from: words) != nil else { return nil }
        var read: (Decimal, Int)?, last = index
        while true {
            if let value = format.number(from: words), value.doubleValue.rounded() == value.doubleValue,
               Grounding.spelled(value.intValue).flatMap({ Grounding.words($0).last }) == Grounding.words(words).last { read = (value.decimalValue, last + 1) }
            guard last < index + 9, let more = next(last + 1) else { break }
            words += " " + more
            last += 1
        }
        return read
    }

    /// What a word multiplies a number by: a dozen, or a hundred, a thousand and up as the formatter reads them.
    private static func scale(_ word: String) -> Decimal? { scales[word] }

    private static let scales: [String: Decimal] = {
        var scales: [String: Decimal] = ["dozen": 12]
        for value in [100, 1000, 1_000_000, 1_000_000_000] { if let word = Grounding.spelled(value).flatMap({ Grounding.words($0).last }) { scales[word] = Decimal(value) } }
        return scales
    }()

    // MARK: - Units

    /// Whether "a" at `index` says how often or for how much: right after a number or a number of something
    /// ("three lessons a week"), or as `isRepeated` has it.
    private func isRate(_ index: Int) -> Bool {
        guard index > 0, tokens[index].gap != .other else { return false }
        return isRepeated(index) || isNumber(index - 1) || (isNumber(index - 2) && tokens[index - 1].gap != .other && isNoun(index - 1))
    }

    /// Whether "a" at `index` can only say how often or for how much: "twice a week", "three times a week", "£15 a week".
    private func isRepeated(_ index: Int) -> Bool {
        guard index > 0, tokens[index].gap != .other, ["a", "an"].contains(word(index)), let before = word(index - 1) ?? (isNumber(index - 1) ? sign(index - 2) : nil) else { return false }
        return ["once", "twice"].contains(before) || sign(index - 2) != nil || (before == "times" && isNumber(index - 2))
    }

    private func isNumber(_ index: Int) -> Bool { tokens.indices.contains(index) && (tokens[index].number != nil || whole(index).map { $0.next == index + 1 } == true) }

    /// Whether the words around a phrase only come near it.
    func isNear(_ index: Int, _ end: Int) -> Bool {
        if index > 0, tokens[index].gap != .other, let before = word(index - 1), ["about", "around", "roughly", "approximately", "nearly", "almost"].contains(before) { return true }
        // "A week or so", and "a week or two".
        return (next(end) == "or" && (next(end + 1) == "so" || (["a", "an"].contains(word(index)) && whole(end + 1) != nil))) || next(end) == "ish"
    }

    /// A unit's name at `index`, as the measurement and calendar formatters write it, of one word or two.
    private func unit(_ index: Int) -> (unit: Said.Unit, next: Int)? {
        guard let word = next(index) else { return nil }
        if let second = next(index + 1), let unit = Said.Unit.named(word + " " + second) { return (unit, index + 2) }
        return Said.Unit.named(word.hasSuffix("s'") ? String(word.dropLast()) : word).map { ($0, index + 1) }
    }

    // MARK: - Clock times

    /// Whether the token at `index` puts a clock time before it: "pm", "o'clock".
    private func isTimed(_ index: Int) -> Bool { afterHalfOfDay(index) != index || next(index) == "o'clock" }

    /// After "am" or "pm", written with points or without.
    func afterHalfOfDay(_ index: Int) -> Int {
        guard tokens.indices.contains(index), tokens[index].gap != .other else { return index }
        if ["am", "pm"].contains(tokens[index].text) { return index + 1 }
        guard ["a", "p"].contains(tokens[index].text), tokens.count > index + 2, tokens[index + 1].text == ".", tokens[index + 2].text == "m" else { return index }
        return tokens.count > index + 3 && tokens[index + 3].text == "." && tokens[index + 3].gap == .none ? index + 4 : index + 3
    }

    /// A number that may be an hour, and whether it's said as one.
    func onTheHour(_ index: Int) -> (hour: Int, isTimed: Bool)? {
        let token = tokens[index]
        if token.text.hasSuffix(":00"), let hour = Int(token.text.dropLast(3)), hour < 24 { return (hour, true) }
        guard let number = whole(index), (0..<24).contains(number.value), let hour = Int(exactly: NSDecimalNumber(decimal: number.value)), number.next == index + 1 || token.isWord else { return nil }
        if isTimed(number.next) || token.text.hasSuffix(".00") { return (hour, true) }
        // "£6", "6%", "6/12", "6th".
        func isMark(_ at: Int) -> Bool { sign(at) != nil || (tokens.indices.contains(at) && ["/", "%", "#"].contains(tokens[at].text)) }
        if isMark(index - 1) || isMark(number.next) || isCounting(number.next) { return nil }
        // "6 to 8 people", "between 6 and 8 people": each counts them.
        let link = next(number.next), isRange = link == "to" || link == "or" || (link == "and" && word(index - 1) == "between"), other = isRange ? number.next + 1 : number.next
        if isRange || (tokens.indices.contains(other) && tokens[other].gap == .hyphen), let end = whole(other), isCounting(end.next) { return nil }
        return (hour, ["at", "by", "from", "until", "till", "after", "before", "since"].contains(word(index - 1)))
    }

    /// The currency's sign at `index`.
    func sign(_ index: Int) -> String? {
        guard tokens.indices.contains(index), tokens[index].text.unicodeScalars.first?.properties.generalCategory == .currencySymbol else { return nil }
        return tokens[index].text
    }

    /// Whether the number before `index` counts what's there, a noun, a unit or letters written onto it, and is no hour.
    private func isCounting(_ index: Int) -> Bool { !isTimed(index) && (isNoun(index) || unit(index) != nil || (word(index) != nil && tokens[index].gap == .none)) }

    // MARK: - Days

    /// A day the words beside its name move, or none where they move it to one they don't settle.
    func day(_ index: Int) -> Phrase? {
        func after(_ days: Int, _ date: Date) -> Date { calendar.date(byAdding: .day, value: days, to: date)! }
        // "A week on Saturday", "two weeks from Monday", "the day after tomorrow", "a week tomorrow".
        // "Three lessons a week on Saturday" may be how often: the day isn't settled.
        if let length = length(index) {
            let isOften = ["a", "an"].contains(word(index)) && isRate(index) && !isNumber(index - 1)
            let link = next(length.next), at = ["this", "the"].contains(next(length.next + 1)) ? length.next + 2 : length.next + 1
            let isWeeks = length.days % 7 == 0
            if let link, (link == "on" && isWeeks) || (["from", "after"].contains(link) && word(index - 1) != "for") || link == "before", let base = base(at) {
                return Phrase(value: .days(isOften ? [] : [after(link == "before" ? -length.days : length.days, base.day)]), next: base.next)
            }
            if isWeeks, let base = base(length.next), base.day > today || word(length.next) == Grounding.named(dayAhead: 0).first, weekday(length.next) == nil || word(index - 1) != "for" {
                return Phrase(value: .days(isOften ? [] : [after(length.days, base.day)]), next: base.next)
            }
        }
        if let base = base(index) {
            // "Saturday week"; "Saturday after next" may be either of two.
            if next(base.next) == "week" || next(base.next) == "fortnight", tokens[base.next].gap == .space, whole(base.next + 1) == nil { return Phrase(value: .days([after(next(base.next) == "week" ? 7 : 14, base.day)]), next: base.next + 1) }
            if next(base.next) == "after", next(base.next + 1) == "next" { return Phrase(value: .days([]), next: base.next + 2) }
        }
        // "Last Saturday", and not the last one of something, nor somebody's last.
        if word(index) == Self.near.last, classes[index - 1] != .determiner, let weekday = weekday(index + 1), !["of", "in"].contains(next(index + 2)) {
            let back = (calendar.component(.weekday, from: today) - weekday + 6) % 7 + 1
            return Phrase(value: .days([after(-back, today)]), next: index + 2)
        }
        // "The first Saturday of next month", "the last Friday in January".
        guard let weekday = weekday(index + 1), ["of", "in"].contains(next(index + 2)),
              let nth = word(index) == Self.near.last ? -1 : Grounding.spoken(in: word(index) ?? "").first.flatMap({ $0.ordinal ? $0.value : nil }) else { return nil }
        let year = calendar.component(.year, from: today), at = next(index + 3) == "the" ? index + 4 : index + 3
        var months: [DateComponents] = [], end = at + 1
        if let month = month(at) { months = [year, year + 1].map { DateComponents(year: $0, month: month) } }
        if next(at + 1) == "month", let ahead = next(at) == Self.near.this ? 0 : next(at) == Self.near.next ? 1 : nil {
            months = [calendar.dateComponents([.year, .month], from: calendar.date(byAdding: .month, value: ahead, to: calendar.dateInterval(of: .month, for: today)!.start)!)]
            end = at + 2
        }
        guard !months.isEmpty else { return nil }
        return Phrase(value: .days(months.compactMap { month in
            calendar.date(from: DateComponents(year: month.year, month: month.month, weekday: weekday, weekdayOrdinal: nth)).flatMap { calendar.component(.month, from: $0) == month.month ? $0 : nil }
        }), next: end)
    }

    /// Whole days or weeks, "a", "one" and "the day" counting one.
    private func length(_ index: Int) -> (days: Int, next: Int)? {
        if word(index) == "the", next(index + 1) == "day" { return (1, index + 2) }
        guard let start = isOne(word(index)) ? (1, index + 1) : whole(index), !isRepeated(index), let unit = unit(start.1), unit.unit.kind == .days else { return nil }
        return Int(exactly: NSDecimalNumber(decimal: start.0 * unit.unit.size)).map { ($0, unit.next) }
    }

    /// Today, tomorrow, yesterday, or the next day of a weekday's name after today.
    private func base(_ index: Int) -> (day: Date, next: Int)? {
        guard let word = next(index) ?? (index == 0 ? word(0) : nil) ?? word(index) else { return nil }
        if let ahead = (-1...1).first(where: { Grounding.named(dayAhead: $0).first == word }) { return (calendar.date(byAdding: .day, value: ahead, to: today)!, index + 1) }
        guard let weekday = weekday(index) else { return nil }
        let ahead = (weekday - calendar.component(.weekday, from: today) + 6) % 7 + 1
        return (calendar.date(byAdding: .day, value: ahead, to: today)!, index + 1)
    }

    /// The weekday, 1 for Sunday, that the word at `index` names, whole or cut short to three letters or more.
    private func weekday(_ index: Int) -> Int? {
        word(index).flatMap { word in days.weekdaySymbols.firstIndex { Grounding.isName(word, of: $0) } }.map { $0 + 1 }
    }

    private func month(_ index: Int) -> Int? {
        word(index).flatMap { word in days.monthSymbols.firstIndex { Grounding.isName(word, of: $0) } }.map { $0 + 1 }
    }

    /// Whether the word at `index` is a day's: its name, today's, or a part of one.
    private func isDay(_ index: Int) -> Bool {
        guard let word = word(index) else { return false }
        return weekday(index) != nil || word == "tonight" || (-1...1).contains { Grounding.named(dayAhead: $0).first == word } || Grounding.dayParts.contains(word)
    }

    /// "Last", "this" and "next", from the formatter's last, this and next week.
    private static let near: (last: String?, this: String?, next: String?) = {
        let relative = RelativeDateTimeFormatter()
        relative.locale = Locale(identifier: "en_US")
        relative.dateTimeStyle = .named
        func word(_ weeks: Int) -> String? { Grounding.words(relative.localizedString(from: DateComponents(weekOfMonth: weeks))).first }
        return (word(-1), word(0), word(1))
    }()

    // MARK: - Nouns

    /// Whether the words from `index` on are a noun with what describes it, no day's name: a number right
    /// before them counts it.
    func isNoun(_ index: Int) -> Bool {
        var at = index
        while at < index + 4, next(at) != nil, !isDay(at) {
            switch classes[at] {
            case .noun: return true
            case .adjective: at += 1
            default: return false
            }
        }
        return false
    }

    /// Each token's word class, by the system's tagger.
    private lazy var classes: [Int: NLTag] = {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
        return Dictionary(uniqueKeysWithValues: tokens.indices.filter { tokens[$0].isWord }.compactMap { index in
            tagger.tag(at: tokens[index].range.lowerBound, unit: .word, scheme: .lexicalClass).0.map { (index, $0) }
        })
    }()
}

extension Said.Unit {
    /// The unit a formatter's name, short form or symbol stands for, as one or as many.
    static func named(_ name: String) -> Said.Unit? {
        let name = Grounding.folded(name)
        return names[name] ?? (name.count > 3 && name.hasSuffix("s") ? names[String(name.dropLast())] : nil)
    }

    private static let names: [String: Said.Unit] = {
        var names: [String: Said.Unit] = [:]
        let measured: [(Kind, [Dimension])] = [
            (.length, [UnitLength.kilometers, UnitLength.meters, UnitLength.centimeters, UnitLength.millimeters, UnitLength.miles, UnitLength.yards, UnitLength.feet, UnitLength.inches]),
            (.mass, [UnitMass.metricTons, UnitMass.kilograms, UnitMass.grams, UnitMass.milligrams, UnitMass.stones, UnitMass.pounds, UnitMass.ounces]),
            (.volume, [UnitVolume.liters, UnitVolume.centiliters, UnitVolume.milliliters, UnitVolume.gallons, UnitVolume.pints]),
            (.time, [UnitDuration.hours, UnitDuration.minutes, UnitDuration.seconds]),
        ]
        // First come, first served: "m" is a metre's before it's a minute's.
        for (kind, units) in measured {
            for unit in units {
                guard let size = (unit.converter as? UnitConverterLinear).flatMap({ Decimal(string: "\($0.coefficient)") }) else { continue }
                for name in formatted(unit) where names[name] == nil { names[name] = Said.Unit(kind: kind, size: size) }
            }
        }
        let format = DateComponentsFormatter()
        format.calendar = Grounding.calendar
        for (kind, size, one) in [(Kind.days, Decimal(1), DateComponents(day: 1)), (.days, 7, DateComponents(weekOfMonth: 1)), (.months, 1, DateComponents(month: 1)), (.months, 12, DateComponents(year: 1))] {
            for style in [DateComponentsFormatter.UnitsStyle.full, .short] {
                format.unitsStyle = style
                if let name = format.string(from: one).map(letters), !name.isEmpty { names[name] = Said.Unit(kind: kind, size: size) }
            }
        }
        names["fortnight"] = Said.Unit(kind: .days, size: 14)
        names["kilo"] = names["kilogram"]
        // The word "in" and the end of "1st" are no inch and no stone.
        (names["in"], names["st"]) = (nil, nil)
        return names
    }()

    /// One and two of `unit` in the formatter's words and symbols, in both of the language's spellings.
    private static func formatted(_ unit: Dimension) -> [String] {
        ["en_US", "en_GB"].flatMap { locale in
            [Formatter.UnitStyle.long, .medium, .short].flatMap { style in
                let format = MeasurementFormatter()
                format.locale = Locale(identifier: locale)
                (format.unitStyle, format.unitOptions) = (style, .providedUnit)
                return [1.0, 2.0].map { letters(format.string(from: Measurement(value: $0, unit: unit))) }
            }
        }.filter { !$0.isEmpty }
    }

    private static func letters(_ text: String) -> String { Grounding.folded(String(text.drop { !$0.isLetter }).trimmingCharacters(in: .whitespaces)) }
}
