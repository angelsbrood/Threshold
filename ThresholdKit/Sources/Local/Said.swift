import Foundation
import NaturalLanguage

/// What a text says in several words that mean one thing together, each read whole and exactly
/// (milestone 9, D): a number or a measure with a fraction ("two and a half", "a metre and a quarter",
/// "two dozen"), a length of time ("an hour and ten", "a fortnight"), a clock time ("half past ten")
/// and a day that the words beside it move ("a week on Saturday"). The longest reading wins, and
/// `rest` is the text without them, so that no part of one is found as a value of its own: "a week on
/// Saturday" isn't this Saturday, nor "two and a half" two. Words that give no one number
/// ("an hour or two", "a bit after eight") say none, and one that's only loosened ("around 7 pm") is that number's. Every other number keeps what it's
/// said of (`numbers`): the two of "two rooms" is no hour, no length and no number of nights.
///
/// Whole numbers, days, months, parts of the day and units are read by Foundation's formatters. The
/// words here are the few they don't read, a small fixed part of the language like the number words:
/// never a topic's, a trade's or a kind of site's.
struct Said {
    let folded: String, today: Date, calendar: Calendar
    /// Numbers of no unit, with their fraction or their dozens, 2.5, 24, 500000, and the currency's sign before one
    /// or its name after it, and what it counts.
    private(set) var amounts: [(value: Decimal, sign: String?, currency: Set<String>?, words: [String])] = []
    private(set) var measures: [Measure] = []
    /// Clock times as minutes into the day, on both halves of it where the words leave it open. `number` is the
    /// number it's no more than, when nothing beside it says that it's a time: "between 6 and 9".
    private(set) var times: [(minutes: Set<Int>, number: Int?)] = []
    /// A start and a length, as "from 2 pm for two and a half hours": the start's minutes, and how many follow.
    private(set) var spans: [(from: Set<Int>, minutes: Int)] = []
    private(set) var days: [Date] = []
    /// Every number outside `rest`'s marks.
    private(set) var numbers: [Number] = []
    /// The folded text with a mark in place of everything read above that is more than a number and its unit.
    private(set) var rest: String

    struct Measure: Equatable {
        var amount: Decimal
        var unit: Unit
        /// Whether the words say `amount` itself: "an hour and ten" says no 4,200 seconds.
        var isCounted = true
        /// Whether it's one of two amounts next to each other: "two or three nights".
        var isEither = false
        /// Whether this is `amount` of `unit`, exactly: half a kilo is 500 g.
        func isAlso(_ amount: Decimal, _ unit: Unit) -> Bool { self.unit.kind == unit.kind && self.amount * self.unit.size == amount * unit.size }
    }

    /// A unit by what it measures and its size beside the others that measure the same.
    struct Unit: Equatable {
        enum Kind { case length, mass, volume, time, days, months }
        var kind: Kind
        var size: Decimal
    }

    /// A number said by itself or before one word for what it's of.
    struct Number: Equatable {
        var value: Decimal
        /// The unit after it, and the noun it counts, with the words that describe it.
        var unit: Unit?, words: [String] = []
        /// The currencies that go by the name after it, by their codes.
        var currency: Set<String>?
        var isMoney = false, isDayOrTime = false
        /// Whether a month's name is beside it, and whether it counts nothing: the 4 of "A4", the 7 of "7ish".
        var isDay = false, isCode = false
        /// Whether the words give no one number here, and whether it's one of two next to each other.
        var isVague = false, isEither = false
        /// A number and nothing more, which the label may be the unit of: "a slot of 45".
        var isBare: Bool { unit == nil && words.isEmpty && !isMoney && !isDayOrTime && !isVague && !isCode }
    }

    /// What's said for a fact that is one value: of "two or three nights", neither is.
    var asOne: Said {
        var one = self
        one.measures.removeAll(where: \.isEither)
        for index in one.numbers.indices where one.numbers[index].isEither { one.numbers[index].isVague = true }
        return one
    }

    func isAmount(_ amount: Decimal) -> Bool { amounts.contains { $0.value == amount } }

    /// The same, of `things`: the twelve of "a dozen bagels for 4 people" are no people.
    func isAmount(_ amount: Decimal, of things: Set<String>) -> Bool { amounts.contains { $0.value == amount && ($0.words.isEmpty || !things.isDisjoint(with: $0.words)) } }

    /// Whether `value` is said as something `isIt` takes, or in a way that isn't read here.
    func says(_ value: Decimal, _ isIt: (Number) -> Bool) -> Bool {
        let same = numbers.filter { $0.value == value }
        return same.isEmpty || same.contains(where: isIt)
    }

    init(_ written: String, today: Date, calendar: Calendar) {
        let text = Grounding.folded(written)
        (folded, rest, self.today, self.calendar) = (text, text, today, calendar)
        let reader = Reader(text, codes: Set(written.split { !$0.isLetter }.filter { $0.count == 3 && $0.allSatisfy(\.isUppercase) }.map(String.init)).intersection(Said.codes), today: today, calendar: calendar)
        var marked: [Range<String.Index>] = [], at = 0
        var lengths: [(from: Int, to: Int, minutes: Int)] = [], starts: [(from: Int, to: Int, minutes: Set<Int>)] = []
        while at < reader.tokens.count {
            let read = [reader.day(at), reader.clock(at), reader.amount(at)].compactMap(\.self).max { $0.next < $1.next }
            if read?.isWhole != true, let number = reader.number(at) {
                numbers.append(number)
                // "40ish people", which `rest` has as no number.
                if reader.isLoosened(at), !number.words.isEmpty { amounts.append((number.value, nil, nil, number.words)) }
            }
            guard let read else {
                let time = reader.time(at)
                if let time, !reader.isVague(at, time.next) { times.append((time.minutes, time.isTimed ? nil : time.number)) }
                if let time, reader.isStart(at), time.isTimed { starts.append((at, time.next, time.minutes)) }
                at = time?.next ?? reader.whole(at)?.next ?? at + 1
                continue
            }
            if !reader.isVague(at, read.next) {
                switch read.value {
                case .amount(let amount, let currency): amounts.append((amount, reader.sign(at - 1), currency ?? reader.currency(read.next)?.codes, reader.counted(read.next)))
                case .measure(var measure):
                    measure.isEither = reader.isEither(at)
                    measures.append(measure)
                    if let day = reader.fromNow(measure, at, read.next) { days.append(day) }
                    if measure.unit.kind == .time, let minutes = Int(exactly: NSDecimalNumber(decimal: measure.amount * measure.unit.size / 60)) { lengths.append((at, read.next, minutes)) }
                case .clock(let minutes):
                    let minutes = reader.half(minutes, read.next)
                    times.append((minutes, nil))
                    if reader.isStart(at) { starts.append((at, reader.afterHalfOfDay(read.next), minutes)) }
                case .days(let days): self.days += days
                }
            }
            if read.isWhole { marked.append(reader.tokens[at].range.lowerBound..<reader.tokens[read.next - 1].range.upperBound) }
            at = read.next
        }
        for length in lengths {
            // "From 2 pm for two hours", "two hours from 2 pm", "a 90-minute class at 6 pm".
            for start in starts where reader.follows(start.to, "for", length.from) || reader.follows(length.to, "from", start.from) || reader.follows(length.to, "at", start.from) {
                spans.append((start.minutes, length.minutes))
            }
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

    enum Value { case amount(Decimal, currency: Set<String>? = nil), measure(Said.Measure), clock(Set<Int>), days([Date]) }

    /// What's read from a token on, and the token after it; `isWhole` when it's more than a number and a unit.
    struct Phrase {
        var value: Value
        var next: Int
        var isWhole = true
    }

    let text: String, tokens: [Token], today: Date, calendar: Calendar
    /// The currencies' codes the text writes in capitals.
    private let codes: Set<String>
    private let format = NumberFormatter(), days = DateFormatter()

    init(_ text: String, codes: Set<String>, today: Date, calendar: Calendar) {
        (self.text, self.codes, self.today, self.calendar) = (text, codes, calendar.startOfDay(for: today), calendar)
        tokens = Self.tokens(text)
        format.locale = Locale(identifier: "en_US")
        format.numberStyle = .spellOut
        format.isLenient = true
        days.calendar = calendar
        days.locale = Locale(identifier: "en_US")
    }

    /// Whether a word is a number or a time by itself, which "ish" loosens.
    private static func isNumeral(_ word: String) -> Bool { word.first?.isNumber == true || word == "half" || named[word] != nil || Grounding.spoken(in: word).first?.ordinal == false }

    /// A day in digits and a clock time are one token each; a number in digits with its groups and
    /// decimals, a fraction's sign (½) and a word with its apostrophes are one each; any other mark is one.
    private static func tokens(_ text: String) -> [Token] {
        let pattern = #"[0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]{1,2}:[0-9]{2}(?![0-9])|(?:1[3-9]|2[0-3])h[0-5][0-9](?![0-9])|[0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]+)?(?![0-9]|[.,:][0-9])|[0-9]+(?:\.[0-9]+)?|\p{No}|\p{L}+(?:'\p{L}+)*|[^\s]"#
        var tokens: [Token] = [], from = text.startIndex
        while let next = text.range(of: pattern, options: .regularExpression, range: from..<text.endIndex) {
            // "Sevenish" is seven, loosened, as "7ish" is.
            let whole = String(text[next]), isLoose = whole.count > 5 && whole.hasSuffix("ish") && isNumeral(String(whole.dropLast(3)))
            let word = isLoose ? String(whole.dropLast(3)) : whole, between = text[from..<next.lowerBound]
            let number = word.first!.isNumber && !word.contains(where: { $0 == ":" || $0 == "-" || $0 == "h" })
                ? Decimal(string: word.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX")) ?? word.unicodeScalars.first?.properties.numericValue.map { Decimal($0) } : nil
            tokens.append(Token(text: word, range: next, number: number, gap: between.isEmpty ? .none : .space))
            from = next.upperBound
        }
        // A hyphen joins its two sides, and is no token of its own.
        var joined: [Token] = [], hyphen = false
        for (index, token) in tokens.enumerated() {
            if token.text == "ish", let last = joined.last, token.gap != .other, isNumeral(last.text) {
                joined[joined.count - 1].range = last.range.lowerBound..<token.range.upperBound
                hyphen = false
                continue
            }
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
        guard var first = word(index) else { return nil }
        // "A hundred and twenty" is one hundred and twenty.
        if first == "a", let scale = next(index + 1), Self.scale(scale) != nil, scale != "dozen" { first = "one" }
        // A run of number words starts with one that's a number by itself.
        guard format.number(from: first) != nil else { return nil }
        var words = [first], read: (value: Decimal, next: Int)?
        while true {
            if let value = Grounding.spelledOut(words, format), !value.ordinal { read = (Decimal(value.number), index + words.count) }
            guard words.count < 10, let more = next(index + words.count) else { break }
            words.append(more)
        }
        // "Two point five".
        guard let whole = read, next(whole.next) == "point" else { return read }
        var digits = 0
        while digits < 3, let digit = next(whole.next + 1 + digits), format.number(from: digit).map({ (0...9).contains($0.doubleValue) }) == true, Grounding.spelledOut([digit], format)?.ordinal == false { digits += 1 }
        let said = (index..<whole.next + 1 + digits).compactMap { word($0) }.joined(separator: " ")
        return digits == 0 ? read : format.number(from: said).flatMap { Decimal(string: "\($0.doubleValue)") }.map { ($0, whole.next + 1 + digits) } ?? read
    }

    /// What a word multiplies a number by: a dozen, or a hundred, a thousand and up as the formatter reads them.
    private static func scale(_ word: String) -> Decimal? { scales[word] }

    private static let scales: [String: Decimal] = {
        var scales: [String: Decimal] = ["dozen": 12, "lakh": 100_000, "crore": 10_000_000]
        for value in [100, 1000, 1_000_000, 1_000_000_000] { if let word = Grounding.spelled(value).flatMap({ Grounding.words($0).last }) { scales[word] = Decimal(value) } }
        return scales
    }()

    /// A fraction in digits with a unit, or a whole number and one: "1/2 hour", "1 1/2 miles". "3/4 weeks" may be three or four.
    private func slashed(_ index: Int) -> (value: Decimal, next: Int)? {
        guard let first = tokens[index].number, Grounding.isWhole(first), tokens.count > index + 1 else { return nil }
        let at = tokens[index + 1].number != nil && tokens[index + 1].gap == .space ? index + 1 : index
        guard tokens.count > at + 3, tokens[at + 1].text == "/", let over = tokens[at].number, let under = tokens[at + 2].number, over > 0, over < under, [2, 4, 8].contains(under) else { return nil }
        let isOf = next(at + 3) == "of", from = isOf ? at + 4 : at + 3
        // "2 1/2 acres", and not "6 1/2 price tickets".
        if at != index, !isOf, next(at + 3) != "price" { return (first + over / under, at + 3) }
        guard let unit = unit(isOne(word(from)) ? from + 1 : from), at != index || !tokens[unit.next - 1].text.hasSuffix("s") else { return nil }
        return ((at == index ? 0 : first) + over / under, isOf || isOne(word(from)) ? unit.next - 1 : at + 3)
    }

    /// A half or some quarters: "half", "a half", "a quarter", "three quarters", "three-quarter".
    private func fraction(_ index: Int) -> (value: Decimal, next: Int, isCounted: Bool)? {
        if next(index) == "half" { return (Decimal(string: "0.5")!, index + 1, false) }
        if next(index) == "quarter" { return (Decimal(string: "0.25")!, index + 1, false) }
        guard tokens.indices.contains(index), tokens[index].gap != .other else { return nil }
        let (count, after) = isOne(word(index)) ? (1, index + 1) : whole(index) ?? (0, index)
        if count == 1, next(after) == "half" { return (Decimal(string: "0.5")!, after + 1, true) }
        // "Two quarter-hour slots" are two of a quarter of an hour.
        let isOneOfIt = next(after) == "quarter" && (count == 1 || (count == 3 && (tokens[after].gap == .hyphen || !tokens.indices.contains(after + 1) || tokens[after + 1].gap != .hyphen)))
        if (1...3).contains(count), isOneOfIt || next(after) == "quarters" { return (count / 4, after + 1, true) }
        return nil
    }

    // MARK: - Amounts and measures

    func amount(_ index: Int) -> Phrase? {
        guard tokens.indices.contains(index) else { return nil }
        if let part = slashed(index) { return measured(part.value, part.next, isWhole: true) }
        if let sum = sum(index) { return sum }
        // "Half an hour", "half a dozen", "three-quarters of an hour", "a half-hour".
        if let part = fraction(index) {
            var at = part.next
            if next(at) == "of" { at += 1 }
            if isOne(next(at)) { at += 1 }
            if let scale = next(at).flatMap(Self.scale) { return measured(part.value * scale, at + 1, isWhole: true) }
            if let unit = unit(at) { return Phrase(value: .measure(.init(amount: part.value, unit: unit.unit)), next: unit.next) }
            // "Half an acre", in a unit nobody here knows.
            if isOne(word(at - 1)), at > part.next, isNoun(at) { return Phrase(value: .amount(part.value), next: at) }
        }
        // "An hour", "a dozen": one of what follows, unless it's how often ("twice a week", "£15 an hour").
        let one = isOne(word(index)), start = one && whole(index) == nil || word(index) == "a" ? (value: Decimal(1), next: index + 1) : whole(index)
        guard let start = whole(index) ?? start else {
            // "Hour-long", and "the hour-and-a-half one".
            guard let unit = unit(index) else { return nil }
            if next(unit.next) == "long", tokens[unit.next].gap == .hyphen { return Phrase(value: .measure(.init(amount: 1, unit: unit.unit)), next: unit.next, isWhole: false) }
            guard let part = half(unit.next) else { return nil }
            return Phrase(value: .measure(.init(amount: 1 + part.value, unit: unit.unit)), next: part.next)
        }
        let article = word(index) != "one" && one && whole(index) == nil
        if article, isRate(index) { return nil }
        // "Two and a half", "two and three-quarter hours", "two and a half thousand".
        if !article, next(start.next) == "and", let part = fraction(start.next + 1) {
            let ends = part.next, joins = tokens.indices.contains(ends) && tokens[ends].gap == .hyphen && tokens[start.next].gap != .hyphen
            if !joins, part.isCounted || unit(ends) != nil {
                if let scale = next(ends).flatMap(Self.scale) { return measured((start.value + part.value) * scale, ends + 1, isWhole: true) }
                return measured(start.value + part.value, ends, isWhole: true)
            }
        }
        // "Two dozen", "2.5 million", "a dozen and a half".
        if let scale = next(start.next).flatMap(Self.scale) {
            let part = half(start.next + 1)
            return measured((start.value + (part?.value ?? 0)) * scale, part?.next ?? start.next + 1, isWhole: true)
        }
        let isMixed = !article && (word(index) == "a" || !Grounding.isWhole(start.value) && !tokens[index].text.contains("."))
        guard let unit = unit(start.next) else { return isMixed ? Phrase(value: .amount(start.value), next: start.next) : nil }
        // "An hour and a half", "two metres and a quarter".
        if let part = half(unit.next) { return Phrase(value: .measure(.init(amount: start.value + part.value, unit: unit.unit)), next: part.next) }
        // "An hour and forty minutes", "2 hours 10", "a year and three months".
        if let more = smaller(unit.next, than: unit.unit) {
            return Phrase(value: .measure(.init(amount: start.value * unit.unit.size + more.amount, unit: .init(kind: unit.unit.kind, size: 1), isCounted: false)), next: more.next)
        }
        return Phrase(value: .measure(.init(amount: start.value, unit: unit.unit)), next: unit.next, isWhole: isMixed)
    }

    /// Money said in two parts, in its hundredths or in thousands: "two pounds fifty", "a pound and twenty pence", "50p", "£1.5k", "£2m".
    private func sum(_ index: Int) -> Phrase? {
        guard let start = whole(index) ?? (isOne(word(index)) ? (value: 1, next: index + 1) : nil), let after = next(start.next) else { return nil }
        let isWritten = tokens[start.next].gap == .none, hundredths: Set = ["p", "pence", "penny", "cent", "cents"]
        if isWritten, let scale: Decimal = ["k": 1000, "m": sign(index - 1) == nil ? nil : 1_000_000][after] ?? nil { return Phrase(value: .amount(start.value * scale), next: start.next + 1, isWhole: sign(index - 1) != nil) }
        if start.value < 100, hundredths.contains(after), after != "p" || isWritten { return Phrase(value: .amount(start.value / 100), next: start.next + 1) }
        guard Grounding.isWhole(start.value), let currency = currency(start.next) else { return nil }
        let at = next(currency.next) == "and" ? currency.next + 1 : currency.next
        guard tokens.indices.contains(at), tokens[at].gap == .space, let part = whole(at), Grounding.isWhole(part.value), part.value < 100 else { return nil }
        if let last = next(part.next), hundredths.contains(last) { return Phrase(value: .amount(start.value + part.value / 100, currency: currency.codes), next: part.next + 1) }
        guard at == currency.next, part.value >= 10, !isCounting(part.next), !isTimed(part.next), !goesOn(part.next) else { return nil }
        return Phrase(value: .amount(start.value + part.value / 100, currency: currency.codes), next: part.next)
    }

    /// The currency whose code is at `index`, in capitals: "50 USD", and not the all of "50 all in".
    private func code(_ index: Int) -> Set<String>? {
        guard tokens.indices.contains(index), tokens[index].isWord, sign(index - 2) == nil, codes.contains(tokens[index].text.uppercased()) else { return nil }
        return [tokens[index].text.uppercased()]
    }

    /// The currencies whose name is at `index`, in as many of its words as there are: "dollars", "canadian dollars".
    func currency(_ index: Int) -> (codes: Set<String>, next: Int)? {
        if let code = code(index) { return (code, index + 1) }
        var words: [String] = [], found: (Set<String>, Int)?
        while words.count < 4, let word = next(index + words.count) {
            words.append(word)
            let name = words.joined(separator: " ")
            if let codes = Said.currencies[name] ?? (name.hasSuffix("s") ? Said.currencies[String(name.dropLast())] : nil) { found = (codes, index + words.count) }
        }
        return found
    }

    private func measured(_ amount: Decimal, _ index: Int, isWhole: Bool) -> Phrase {
        if let unit = unit(index) { return Phrase(value: .measure(.init(amount: amount, unit: unit.unit)), next: unit.next, isWhole: isWhole) }
        return Phrase(value: .amount(amount), next: index, isWhole: isWhole)
    }

    /// "And a half" from `index` on, and not the start of something else: "and a half-price ticket".
    private func half(_ index: Int) -> (value: Decimal, next: Int)? {
        guard next(index) == "and", let part = fraction(index + 1), tokens.indices.contains(part.next) ? tokens[part.next].gap != .hyphen || tokens[index].gap == .hyphen : true else { return nil }
        if !part.isCounted, isNoun(part.next) { return nil }
        // "Two hours and a quarter of a mile" is no two and a quarter; "a pound and a half of mince" is one and a half.
        let whose = isOne(next(part.next + 1)) ? part.next + 2 : part.next + 1
        return next(part.next) == "of" && unit(whose) != nil ? nil : (part.value, part.next)
    }

    /// What's said in a smaller unit after `unit`'s, with or without "and", in the size of one of its kind: "two
    /// pounds four ounces". A bare number is minutes after hours, inches after feet and hundredths after a metre:
    /// "an hour and ten", "six foot two", "one metre twenty".
    private func smaller(_ index: Int, than unit: Said.Unit) -> (amount: Decimal, next: Int)? {
        let isAfterAnd = next(index) == "and", isAmpersand = tokens.indices.contains(index) && ["&", ","].contains(tokens[index].text), at = isAfterAnd || isAmpersand ? index + 1 : index
        guard let count = whole(at), isAmpersand || tokens[at].gap != .other, tokens[count.next - 1].gap != .other || count.next - 1 == at else { return nil }
        if let part = self.unit(count.next, after: unit) {
            guard part.unit.kind == unit.kind, part.unit.size < unit.size, count.value * part.unit.size < unit.size else { return nil }
            return (count.value * part.unit.size, part.next)
        }
        guard !isAmpersand, Grounding.isWhole(count.value), !isCounting(count.next), !isTimed(count.next), !goesOn(count.next),
              let (few, size): (ClosedRange<Decimal>, Decimal) = unit == .named("hour") ? ((isAfterAnd ? 5 : 10)...59, 60)
              : unit == .named("foot") && !isAfterAnd ? (1...11, unit.size / 12) : unit == .named("metre") && !isAfterAnd ? (10...99, unit.size / 100) : nil, few.contains(count.value) else { return nil }
        return (count.value * size, count.next)
    }

    /// Whether a number before `index` goes on to something of its own there: "10 till 12", "14/12", "6 of us", "7 tomorrow".
    private func goesOn(_ index: Int) -> Bool {
        guard tokens.indices.contains(index) else { return false }
        return tokens[index].gap == .hyphen || ["/", "–", "—"].contains(tokens[index].text) || ["to", "till", "until", "or", "of"].contains(next(index)) || isDay(index) || month(index) != nil
    }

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

    /// Whether the words around a phrase give no one number: "an hour or two", neither the hour nor the two; "a bit after eight".
    func isVague(_ index: Int, _ end: Int) -> Bool {
        if sign(index - 1) != nil { return isVague(index - 1, end) }
        // The second of two with a unit of its own is said whole: "a week or ten days".
        func isBare(_ index: Int) -> Bool { whole(index).map { unit($0.next) == nil && !isNoun($0.next) } == true }
        if index > 2, next(index) != nil, next(index - 1) == "or", ["a", "an"].contains(word(index - 3)), unit(index - 2) != nil, isBare(index) { return true }
        if next(end) == "something" || (next(end) == "or" && ["a", "an"].contains(word(index)) && isBare(end + 1)) { return true }
        if next(end) == "and", next(end + 1) == "a", ["bit", "little"].contains(next(end + 2)) { return true }
        guard index > 1, tokens[index].gap != .other else { return false }
        let side = word(index - 1) == "than" ? index - 2 : index - 1
        return ["after", "before", "past", "gone", "over", "under", "more", "less", "later", "earlier"].contains(word(side))
            && ["bit", "little", "just", "shortly", "slightly", "soon", "long", "well"].contains(word(side - 1))
    }

    /// Whether the number at `index` is one of two next to each other: "two or three nights".
    func isEither(_ index: Int) -> Bool {
        guard let one = whole(index) else { return false }
        if next(one.next) == "or", whole(one.next + 1)?.value == one.value + 1 { return true }
        return next(index - 1) == "or" && (2...4).contains { back in whole(index - back).map { $0.next == index - 1 && $0.value == one.value - 1 } == true }
    }

    /// Whether the number at `index` is only loosened by how it's written: "7ish".
    func isLoosened(_ index: Int) -> Bool { whole(index).map { text[tokens[$0.next - 1].range] != tokens[$0.next - 1].text } == true }

    /// The number at `index` with what it's of.
    func number(_ index: Int) -> Said.Number? {
        guard let start = whole(index) else { return nil }
        // "45m" may be metres or minutes.
        let unit = next(start.next) == "m" ? nil : unit(start.next) ?? (next(start.next) == "k" ? Said.Unit.named("km").map { ($0, start.next + 1) } : nil), counted = counted(start.next), time = time(index)
        let isDay = isDay(index, by: 1) || isDay(index, by: -1)
        return Said.Number(value: start.value, unit: unit?.unit, words: counted, currency: currency(start.next)?.codes ?? code(index - 1), isMoney: sign(index - 1) != nil || sign(start.next) != nil,
                           isDayOrTime: time?.isTimed == true || isDay, isDay: isDay,
                           isCode: index > 0 && tokens[index].gap == .none && tokens[index - 1].isWord && tokens[index - 1].text != "x" || (isLoosened(index) && counted.isEmpty && unit == nil),
                           isVague: [start.next, unit?.next, start.next + counted.count, time?.next].compactMap(\.self).contains { isVague(index, $0) },
                           isEither: isEither(index))
    }

    /// Whether the number at `index` is a day of the month whose name follows it or stands before it, alone or in a list:
    /// "18 December", "the 5th and 6th of December", "December the 14th", "March 3, 4 and 5".
    private func isDay(_ index: Int, by step: Int) -> Bool {
        guard tokens.indices.contains(index), let day = tokens[index].number, (1...31).contains(day) else { return false }
        var at = step > 0 && Self.suffixes.contains(next(index + 1)) ? index + 2 : index + step
        if word(at) == (step > 0 ? "of" : "the") { at += step }
        if month(at) != nil { return true }
        guard tokens.indices.contains(at), ["and", "or", "to", "&", ",", "-", "–"].contains(tokens[at].text) || (step > 0 && tokens[at].gap == .hyphen) || (step < 0 && tokens[index].gap == .hyphen) else { return false }
        var other = tokens[at].number == nil ? at + step : at
        if step > 0, word(other) == "the" { other += 1 }
        if step < 0, Self.suffixes.contains(word(other)) { other -= 1 }
        return isDay(other, by: step)
    }

    /// What makes a number in digits an ordinal: the "th" of "18th".
    private static let suffixes: Set<String?> = ["st", "nd", "rd", "th"]

    /// A unit's name at `index`, as the measurement and calendar formatters write it, of one word or two.
    private func unit(_ index: Int, after larger: Said.Unit? = nil) -> (unit: Said.Unit, next: Int)? {
        guard let word = next(index) else { return nil }
        if larger?.size == 3600, word == "m" { return (Said.Unit(kind: .time, size: 60), index + 1) }
        if let second = next(index + 1), let unit = Said.Unit.named(word + " " + second) { return (unit, index + 2) }
        return Said.Unit.named(word.hasSuffix("s'") ? String(word.dropLast()) : word).map { ($0, index + 1) }
    }

    // MARK: - Clock times

    func clock(_ index: Int) -> Phrase? {
        if let minute = word(index).flatMap({ Self.named[$0] }) { return Phrase(value: .clock([minute]), next: index + 1, isWhole: false) }
        let at = word(index) == "a" ? index + 1 : index
        if ["half", "quarter"].contains(word(at)), at == index || next(at) != nil {
            let minutes = word(at) == "half" ? 30 : 15
            if next(at + 1) == "past" || (minutes == 15 && next(at + 1) == "after"), let hour = hour(at + 2) { return clock(hour, minutes) }
            if minutes == 15, ["to", "till"].contains(next(at + 1)), let hour = hour(at + 2), !isCounting(hour.next) { return clock(hour, -15) }
            // "Half ten" is half past it.
            if minutes == 30, at == index, let hour = hour(at + 1), hour.isNumber, !isCounting(hour.next) { return clock(hour, 30) }
            return nil
        }
        // "Ten past six", "ten minutes to six", "twenty to six"; "ten to six" may as well be from ten until six, and "at ten to six" isn't.
        guard let count = whole(index), let minutes = Int(exactly: NSDecimalNumber(decimal: count.value)), (1..<60).contains(minutes) else { return nil }
        // "Ten thirty".
        if minutes <= 12, tokens[index].isWord, next(count.next) != nil, tokens[count.next].isWord, let both = whole(count.next), (10..<60).contains(both.value), Grounding.isWhole(both.value),
           !isCounting(both.next) || (classes[index - 1] == .determiner && NSDecimalNumber(decimal: both.value).intValue % 5 == 0 && unit(both.next) == nil) {
            return clock((minutes % 12 * 60, both.next, true), NSDecimalNumber(decimal: both.value).intValue).map { Phrase(value: $0.value, next: $0.next, isWhole: false) }
        }
        let named = ["minute", "minutes", "min", "mins"].contains(next(count.next)), link = named ? count.next + 1 : count.next
        if next(link) == "past", let hour = hour(link + 1) { return clock(hour, minutes) }
        // "From twenty to twelve" people is no time.
        let isAt = [5, 10].contains(minutes) && tokens[index].isWord && ["at", "by", "before", "after", "until", "till", "since"].contains(word(index - 1))
        let isTo = [20, 25].contains(minutes) && (tokens[index].isWord || word(index - 1) == "at") && word(index - 1) != "from"
        if next(link) == "to", named || isAt || isTo, let hour = hour(link + 1), !isCounting(hour.next) { return clock(hour, -minutes) }
        return nil
    }

    private func clock(_ hour: (minutes: Int, next: Int, isNumber: Bool), _ offset: Int) -> Phrase? {
        let day = 24 * 60, minute = (hour.minutes + offset + day) % day
        return Phrase(value: .clock(hour.isNumber ? [minute, (minute + day / 2) % day] : [minute]), next: hour.next)
    }

    /// An hour of the twelve, in digits or words, or noon or midnight.
    private func hour(_ index: Int) -> (minutes: Int, next: Int, isNumber: Bool)? {
        guard let word = next(index) ?? (tokens.indices.contains(index) && tokens[index].gap != .other ? tokens[index].text : nil) else { return nil }
        if let minute = Self.named[word] { return (minute, index + 1, false) }
        guard let hour = whole(index), (1...12).contains(hour.value), let value = Int(exactly: NSDecimalNumber(decimal: hour.value)) else { return nil }
        return (value % 12 * 60, hour.next, true)
    }

    /// The times with a name of their own: noon, by the formatter's day periods, midday and midnight.
    private static let named: [String: Int] = {
        var named = ["midday": 12 * 60, "midnight": 0]
        for minute in 0..<24 * 60 { if let name = Grounding.called(minute) { named[name] = minute } }
        return named
    }()

    /// Whether the token at `index` puts a clock time before it: "pm", "o'clock".
    private func isTimed(_ index: Int) -> Bool { afterHalfOfDay(index) != index || next(index) == "o'clock" }

    /// After "am" or "pm", written with points or without.
    func afterHalfOfDay(_ index: Int) -> Int {
        guard tokens.indices.contains(index), tokens[index].gap != .other else { return index }
        if ["am", "pm"].contains(tokens[index].text) { return index + 1 }
        guard ["a", "p"].contains(tokens[index].text), tokens.count > index + 2, tokens[index + 1].text == ".", tokens[index + 2].text == "m" else { return index }
        return tokens.count > index + 3 && tokens[index + 3].text == "." && tokens[index + 3].gap == .none ? index + 4 : index + 3
    }

    /// A time in digits or on the hour, `isTimed` when it's said as one: "19:30", "7 pm", "at 7", and not the 7 of "7 people".
    func time(_ index: Int) -> (minutes: Set<Int>, number: Int, isTimed: Bool, next: Int)? {
        let text = tokens[index].text, parts = text.split(whereSeparator: { $0 == ":" || $0 == "." }).compactMap { Int($0) }
        let link = word(index - 1), isLinked = ["at", "by", "from", "until", "till", "after", "before", "since"].contains(link)
        guard let number = parts.count == 2 && text.suffix(3).first.map({ $0 == ":" || $0 == "." }) == true ? (parts[0], parts[1], index + 1)
            : whole(index).flatMap({ number in Int(exactly: NSDecimalNumber(decimal: number.value)).map { ($0, 0, number.next) } }), (0..<24).contains(number.0), (0..<60).contains(number.1) else { return nil }
        let end = next(number.2) == "o'clock" ? number.2 + 1 : afterHalfOfDay(number.2), open = number.0 * 60 + number.1
        let minutes = half((1...12).contains(number.0) ? [open, (open + 720) % 1440] : [open], number.2)
        if end != number.2 || text.contains(":") || (parts.count == 2 && isLinked) || text.hasSuffix(".00") { return (minutes, number.0, true, end) }
        // "£6", "6%", "6/12", "6th".
        func isMark(_ at: Int) -> Bool { sign(at) != nil || (tokens.indices.contains(at) && ["/", "%", "#"].contains(tokens[at].text)) }
        // "The 7.30 train", and not "the 7.30 metres".
        let isNamed = parts.count == 2 && number.1 % 5 == 0 && isNoun(end) && unit(end) == nil && classes[index - 1] == .determiner
        if isMark(index - 1) || isMark(end) || (isCounting(end) && !isNamed) { return nil }
        // "6 to 8 people", "between 6 and 8 people": each counts them.
        let range = next(end), isRange = range == "to" || range == "or" || (range == "and" && link == "between"), other = isRange ? end + 1 : end
        if isRange || (tokens.indices.contains(other) && tokens[other].gap == .hyphen), let last = whole(other), isCounting(last.next) { return nil }
        return (minutes, number.0, isLinked || isNamed, end)
    }

    /// `minutes` on the half of the day said at `index`, "am", "pm" or "noon", or as they are when none is.
    func half(_ minutes: Set<Int>, _ index: Int) -> Set<Int> {
        if let named = next(index).flatMap({ Self.named[$0] }), minutes.contains(named) { return [named] }
        guard afterHalfOfDay(index) != index else { return minutes }
        return minutes.filter { ($0 >= 720) == tokens[index].text.hasPrefix("p") }
    }

    /// The currency's sign at `index`.
    func sign(_ index: Int) -> String? {
        guard tokens.indices.contains(index), tokens[index].text.unicodeScalars.first?.properties.generalCategory == .currencySymbol else { return nil }
        return tokens[index].text
    }

    /// Whether the number before `index` counts what's there, a noun, a unit or letters written onto it, and is no hour.
    private func isCounting(_ index: Int) -> Bool { !isTimed(index) && (isNoun(index) || unit(index) != nil || (word(index) != nil && tokens[index].gap == .none)) }

    /// Whether a clock time at `index` may be where a length starts, and not the end of one or a limit.
    func isStart(_ index: Int) -> Bool {
        guard index > 0 else { return true }
        return tokens[index].gap != .hyphen && !["–", "—"].contains(tokens[index - 1].text) && !["to", "until", "till", "by", "before", "after", "and", "or"].contains(word(index - 1))
    }

    /// Whether `link` stands before `end`, with nothing between it and `index` but the words of a day.
    func follows(_ index: Int, _ link: String, _ end: Int) -> Bool {
        // "For about three hours."
        if ["about", "around", "roughly", "approximately"].contains(word(end - 1)) { return follows(index, link, end - 1) }
        guard index < end, word(end - 1) == link else { return false }
        return (index..<end - 1).allSatisfy { at in
            let text = tokens[at].text
            return text == "," || ["on", "the", "of", "this", "next", "th", "st", "nd", "rd"].contains(text) || tokens[at].number.map { (1...31).contains($0) } == true || isDay(at) || month(at) != nil
        }
    }

    // MARK: - Days

    /// A day the words beside its name move, or none where they move it to one they don't settle.
    func day(_ index: Int) -> Phrase? {
        func after(_ days: Int, _ date: Date) -> Date { calendar.date(byAdding: .day, value: days, to: date)! }
        // "A week on Saturday", "two weeks from Monday", "the day after tomorrow", "a week tomorrow".
        // "Three lessons a week on Saturday" may be how often: the day isn't settled.
        if let length = length(index) {
            let isOften = ["a", "an"].contains(word(index)) && isRate(index) && !isNumber(index - 1)
            // "At least two weeks from Monday" is how long, and so may "I need two days from Saturday" be, and "two days from Saturday to Monday"; "every two weeks on Monday" is how often.
            let before = word(index - 1), isOwn = ["the", "day"].contains(word(index))
            let isLong = !isOwn && index > 0 && (["for", "to", "or", "of", "least", "most", "than"].contains(before) || classes[index - 1] == .verb || tokens[index].gap == .other || tokens[index - 1].text == ","), isEvery = before == "every" || before == "each"
            func isRange(_ next: Int) -> Bool { ["to", "until", "till"].contains(word(next)) || (tokens.indices.contains(next) && ["–", "—", "-"].contains(tokens[next].text)) }
            let link = next(length.next), at = ["this", "the"].contains(next(length.next + 1)) ? length.next + 2 : length.next + 1
            let isWeeks = length.days % 7 == 0
            if let link, (link == "on" && isWeeks) || (["from", "after"].contains(link) && !isLong) || link == "before", !isEvery, let base = base(at), !isRange(base.next), !(next(base.next) ?? "").hasSuffix("ings") {
                return Phrase(value: .days(isOften ? [] : [after(link == "before" ? -length.days : length.days, base.day)]), next: base.next)
            }
            if isWeeks, !isEvery, let base = base(length.next), base.day > today || word(length.next) == Grounding.named(dayAhead: 0).first, weekday(length.next) == nil || word(index - 1) != "for" {
                return Phrase(value: .days(isOften ? [] : [after(length.days, base.day)]), next: base.next)
            }
        }
        if weekday(index) != nil, let days = dated(index) { return Phrase(value: .days(days), next: index + 1) }
        // "This Saturday", which may be this week's that's gone; "Friday next week", its week starting on a Sunday or a Monday.
        if word(index) == Self.near.this, let weekday = weekday(index + 1), dated(index + 1) == nil, !["week", "fortnight"].contains(next(index + 2)) {
            let ahead = (weekday - calendar.component(.weekday, from: today) + 7) % 7
            return Phrase(value: .days([after(ahead, today), after(ahead - 7, today)]), next: index + 2)
        }
        func isNextWeek(_ at: Int) -> Bool { next(at) == Self.near.next && next(at + 1) == "week" }
        let named = isNextWeek(index) || (index == 0 && word(0) == Self.near.next && next(1) == "week") ? (next(index + 2) == "on" ? index + 3 : index + 2) : index, week = next(index + 1) == "of" ? index + 2 : index + 1
        if let weekday = weekday(named), named != index || isNextWeek(week) {
            let now = calendar.component(.weekday, from: today)
            return Phrase(value: .days([1, 2].map { first in after(7 + (weekday - first + 7) % 7 - (now - first + 7) % 7, today) }), next: named != index ? named + 1 : week + 2)
        }
        if let base = base(index) {
            // "Saturday week"; "Saturday after next" may be either of two.
            if next(base.next) == "week" || next(base.next) == "fortnight", tokens[base.next].gap == .space, whole(base.next + 1) == nil { return Phrase(value: .days([after(next(base.next) == "week" ? 7 : 14, base.day)]), next: base.next + 1) }
            if next(base.next) == "after", next(base.next + 1) == "next" { return Phrase(value: .days([]), next: base.next + 2) }
        }
        // "Last Saturday", and not the last one of something, nor somebody's last.
        if word(index) == Self.near.last, ![.determiner, .pronoun].contains(classes[index - 1]), let weekday = weekday(index + 1), !["of", "in"].contains(next(index + 2)) {
            let back = (calendar.component(.weekday, from: today) - weekday + 6) % 7 + 1
            return Phrase(value: .days([after(-back, today)]), next: index + 2)
        }
        // "The first Saturday of next month", "the last Friday in January".
        let digits = Self.suffixes.contains(next(index + 1)) ? tokens[index].number.flatMap { Int(exactly: NSDecimalNumber(decimal: $0)) } : nil, name = digits == nil ? index + 1 : index + 2
        guard let weekday = weekday(name), ["of", "in"].contains(next(name + 1)),
              let nth = digits ?? (word(index) == Self.near.last ? -1 : Grounding.spoken(in: word(index) ?? "").first.flatMap({ $0.ordinal ? $0.value : nil })) else { return nil }
        let year = calendar.component(.year, from: today), at = next(name + 2) == "the" ? name + 3 : name + 2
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

    /// The days that the weekday at `index` may be by the date beside it: the 18th for "Friday the 18th", "Friday 18 December" and
    /// "18 December, Friday"; none of them when that date is another weekday's or is read elsewhere, and nil when there's no date.
    private func dated(_ index: Int) -> [Date]? {
        func skip(_ at: Int, _ step: Int) -> Int { tokens.indices.contains(at) && ([",", "("].contains(tokens[at].text) || word(at) == "the") ? skip(at + step, step) : at }
        func day(_ at: Int) -> Int? { tokens.indices.contains(at) ? tokens[at].number.flatMap { Int(exactly: NSDecimalNumber(decimal: $0)) }.flatMap { (1...31).contains($0) ? $0 : nil } : nil }
        var found: (day: Int, month: Int?)?
        let next = skip(index + 1, 1), last = skip(index - 1, -1)
        if let number = day(next) {
            let isNth = Self.suffixes.contains(word(next + 1)), at = isNth ? next + 2 : next + 1, month = month(word(at) == "of" ? at + 1 : at)
            if month != nil || isNth { found = (number, month) }
            if tokens.indices.contains(next + 2), tokens[next + 1].text == "/" { return [] }
        } else if let month = month(next), let number = day(next + 1), !isCounting(next + 2) || Self.suffixes.contains(word(next + 2)) {
            found = (number, month)
        } else if tokens.indices.contains(next), tokens[next].text.count == 10, tokens[next].text.contains("-") {
            return []
        } else if let month = month(last) {
            let at = word(last - 1) == "of" ? last - 2 : last - 1
            found = day(Self.suffixes.contains(word(at)) ? at - 1 : at).map { ($0, month) }
        }
        guard let found, let weekday = weekday(index) else { return nil }
        return (found.month == nil ? -6...62 : -180...366).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }.filter { date in
            let parts = calendar.dateComponents([.month, .day, .weekday], from: date)
            return parts.day == found.day && parts.weekday == weekday && (found.month == nil || parts.month == found.month)
        }
    }

    /// The day a length from now is: "in three days", "in two weeks' time", "three days from now", "two days ago".
    func fromNow(_ measure: Said.Measure, _ index: Int, _ end: Int) -> Date? {
        guard measure.unit.kind == .days || measure.unit.kind == .months, let count = Int(exactly: NSDecimalNumber(decimal: measure.amount * measure.unit.size)) else { return nil }
        let isAgo = next(end) == "ago"
        guard isAgo || word(index - 1) == "in" || (next(end) == "from" && next(end + 1) == "now") else { return nil }
        return calendar.date(byAdding: measure.unit.kind == .days ? .day : .month, value: isAgo ? -count : count, to: today)
    }

    /// Whole days or weeks, "a", "one" and "the day" counting one.
    private func length(_ index: Int) -> (days: Int, next: Int)? {
        if word(index) == "the", next(index + 1) == "day" { return (1, index + 2) }
        if word(index) == "day", next(index + 1) == "after" || next(index + 1) == "before" { return (1, index + 1) }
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
            // The "x" of "6 x 500 ml" is none, and "40 max" is 40 of nothing.
            case .noun: return next(at).map { $0.count > 1 && !["max", "maximum", "min", "minimum", "total", "tops"].contains($0) } == true
            case .adjective: at += 1
            default: return false
            }
        }
        return false
    }

    /// Those words and what follows them, up to a number or a word that joins: "bread rolls" of "10 bread rolls for 8 people".
    func counted(_ index: Int) -> [String] {
        if tokens.indices.contains(index), tokens[index].text == "%" { return ["%"] }
        guard isNoun(index) else { return [] }
        return (index..<index + 5).prefix { at in
            next(at) != nil && whole(at) == nil && !isDay(at) && classes[at].map { ![.determiner, .preposition, .conjunction, .pronoun].contains($0) } != false
        }.compactMap { next($0) }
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

extension Said {
    /// The world's currencies by what the system calls them in the language, whole and by the last words alone:
    /// "canadian dollar" is one, "dollar" twenty.
    static let codes = Set(Locale.commonISOCurrencyCodes)
    static let currencies: [String: Set<String>] = {
        let locale = Locale(identifier: "en_US")
        var names: [String: Set<String>] = [:]
        for code in Locale.commonISOCurrencyCodes {
            let words = locale.localizedString(forCurrencyCode: code).map { Grounding.words(Grounding.folded($0)) } ?? []
            for start in words.indices { names[words[start...].joined(separator: " "), default: []].insert(code) }
        }
        return names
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
