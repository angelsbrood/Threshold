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
    private(set) var amounts: [(value: Decimal, sign: String?, currency: Set<String>?, words: [String], isEither: Bool)] = []
    private(set) var measures: [Measure] = []
    /// Clock times as minutes into the day, on both halves of it where the words leave it open. `number` is the
    /// number it's no more than, when nothing beside it says that it's a time: "between 6 and 9". `isEnd` when the word before it says that something ends there.
    private(set) var times: [(minutes: Set<Int>, number: Int?, isEither: Bool, isEnd: Bool)] = []
    /// A start, as minutes into the day, and how many follow, by the words that join it to its end or to a length: "nine to five", "from
    /// 2 pm for two and a half hours" (`isLength`). The half of the day that the words leave open is the one that makes it shortest.
    private(set) var spans: [(from: Int, minutes: Int, isLength: Bool)] = []
    private(set) var days: [Date] = []
    /// `rest` and `days` without the days the words say aren't meant: "not Friday", "the 18th instead of the 17th".
    private var meant: (rest: String, days: [Date]) = ("", [])
    /// So many of so many: "three boxes of a dozen eggs" is 3 of 12, 36 eggs in all.
    private(set) var packs: [Pack] = []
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
        /// Whether it's of something, "two pounds of mince", and so no money.
        var isWeight = false
        /// Whether this is `amount` of `unit`, exactly: half a kilo is 500 g.
        func isAlso(_ amount: Decimal, _ unit: Unit) -> Bool {
            let (one, other) = (self.amount * self.unit.size, amount * unit.size)
            // The formatter's sizes are rounded: its stone is 14 pounds but for a millionth.
            return self.unit.kind == unit.kind && abs(one - other) <= abs(other) / 100_000
        }
    }

    /// A unit by what it measures and its size beside the others that measure the same.
    struct Unit: Equatable {
        enum Kind { case length, area, mass, volume, time, days, months }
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
        /// Whether it's a price for one of something, "30 an hour", and whether it's one word with its unit, "a 45-minute lesson".
        var isRate = false, isCompound = false
        /// Whether it runs to another number, whose unit is then its own too: "60 or 90 minutes", "4 x 5 m".
        var isRun = false
        /// Whether it's of each of several, "40 a head", "8 each".
        var isEach = false
        /// Whether "for" stands before it: "£30 each for 12", "a budget of 200 for 2".
        var isFor = false
        /// Whether the words give no one number here, and whether it's one of two next to each other.
        var isVague = false, isEither = false
        /// What it's said of by the words before it, "bus 45", "guests: 8" (`isListed`), "my son is 9", and whether "of" comes after it.
        var of: [String] = [], isListed = false, isOf = false
        /// Whether it's of the people who ask: "we're 6", "there are 6".
        var isUs = false
        /// Whether its "m" may be metres or minutes: "45m".
        var isEitherM = false
        /// Whether it's said as all there is, "£1,200 in total", and whether "at" stands before it: "keep it at 18".
        var isTotal = false, isAt = false
        /// The one word after it that names a single thing, "a size 12 coat": it counts no coats.
        var single: String?
        /// Whether it only describes what comes after it: "a 5 star hotel", "a 7 seater". Its word is then the first one after it.
        var isDescribing = false
        /// A number and nothing more, which the label may be the unit of: "a slot of 45".
        var isBare: Bool { unit == nil && words.isEmpty && !isMoney && !isDayOrTime && !isVague && !isCode && !isRate && !isOf }
    }

    struct Pack: Equatable {
        var count: Decimal, each: Decimal
        /// What it counts and what's in each, if it's said.
        var words: [String], things: [String]
        /// Whether what's in each is one of two: "a party of 6 or 7".
        var isEither = false
    }

    /// Whether `value`, one of a pack's numbers, is how many there are of what `names` name: the boxes, or all the eggs. Nil where the
    /// words have no such pack, or don't settle which of the two it is. `own` is the names as they're written: "box size" is of one box, and "boxes" is how many.
    func isPacked(_ value: Decimal, _ names: Set<String>, own: Set<String> = []) -> Bool? {
        let found = packs.filter { $0.count == value || $0.each == value || $0.count * $0.each == value }.compactMap { pack -> Bool? in
            let isPack = !names.isDisjoint(with: pack.words), isThing = !names.isDisjoint(with: pack.things)
            if isPack == isThing, isPack || !pack.things.isEmpty { return nil }
            // "A party of 6", "one party of 6": a party size of 6, and one of the parties.
            if isPack, pack.count == 1 { return value == (own.isDisjoint(with: pack.words) ? pack.count : pack.each) }
            return value == (isPack ? pack.count : pack.count * pack.each)
        }
        return found.isEmpty ? nil : found.contains(true)
    }

    /// The numbers by which the words count what `names` name: 2 adults in "cabin 5 for 2 adults". Nil where they count none.
    func counts(of names: Set<String>, isMoney: Bool = false) -> Set<Decimal>? {
        var all = numbers.filter { $0.isMoney == isMoney && !$0.isCode && !$0.isDayOrTime && !$0.isDescribing }.map { (value: $0.value, words: $0.words + ($0.isListed ? $0.of : []) + ($0.isTotal ? ["total"] : [])) }
        all += amounts.filter { ($0.sign != nil || $0.currency != nil) == isMoney }.map { (value: $0.value, words: $0.words) }
        let shared = all.map { (value: $0.value, count: names.intersection($0.words).count) }
        guard let most = shared.map(\.count).max(), most > 0 else { return nil }
        return Set(shared.filter { $0.count == most }.map(\.value))
    }

    /// What's said for a fact that is one value: of "two or three nights" and "at 7 or 8", neither is.
    var asOne: Said {
        var one = self
        (one.rest, one.days) = meant
        one.packs.removeAll(where: \.isEither)
        one.measures.removeAll(where: \.isEither)
        one.amounts.removeAll(where: \.isEither)
        one.times.removeAll(where: \.isEither)
        for index in one.numbers.indices where one.numbers[index].isEither { one.numbers[index].isVague = true }
        return one
    }

    func isAmount(_ amount: Decimal) -> Bool { amounts.contains { $0.value == amount && $0.sign == nil && $0.words != ["%"] } }

    /// The same, of `things`: the twelve of "a dozen bagels for 4 people" are no people.
    func isAmount(_ amount: Decimal, of things: Set<String>) -> Bool { amounts.contains { $0.value == amount && ($0.words.isEmpty || !things.isDisjoint(with: $0.words)) } }

    /// Whether `value` is said as something `isIt` takes.
    func says(_ value: Decimal, _ isIt: (Number) -> Bool) -> Bool { numbers.contains { $0.value == value && isIt($0) } }

    init(_ written: String, today: Date, calendar: Calendar) {
        let text = Grounding.folded(written)
        (folded, rest, self.today, self.calendar) = (text, text, today, calendar)
        let reader = Reader(text, names: Reader.names(written), codes: Set(written.split { !$0.isLetter }.filter { $0.count == 3 && $0.allSatisfy(\.isUppercase) }.map(String.init)).intersection(Said.codes), today: today, calendar: calendar)
        var marked: [Range<String.Index>] = [], refused: [(from: Int, to: Int)] = [], at = 0
        var lengths: [(from: Int, to: Int, minutes: Int)] = [], starts: [(from: Int, to: Int, minutes: Set<Int>)] = [], clocks: [(from: Int, to: Int, minutes: Set<Int>, time: Int)] = []
        while at < reader.tokens.count {
            if let end = reader.refusedDay(at), at >= (refused.last?.to ?? 0) { refused.append((at, end)) }
            // "The Nine Lanterns" are no nine, "we may need 12" names no month, and "the 10th floor" no day.
            if let end = reader.isName(at) || reader.isVerb(at) ? at + 1 : reader.isOrdinal(at) ? at + 2 : nil {
                marked.append(reader.tokens[at].range.lowerBound..<reader.tokens[end - 1].range.upperBound)
                at = end
                continue
            }
            let read = [reader.day(at), reader.clock(at), reader.amount(at)].compactMap(\.self).max { $0.next < $1.next }
            if let pack = reader.pack(at) { packs.append(pack) }
            if read?.isWhole != true, var number = reader.number(at) {
                if case .clock? = read?.value { number.isDayOrTime = true }
                numbers.append(number)
                // "40ish people", which `rest` has as no number.
                if reader.isLoosened(at), !number.words.isEmpty { amounts.append((number.value, nil, nil, number.words, number.isEither)) }
            }
            guard let read else {
                let time = reader.time(at)
                if let time, !reader.isVague(at, time.next), let minutes = reader.moved(reader.halfBefore(time.minutes, at), at, by: lengths.last) {
                    clocks.append((at, time.next, minutes, times.count))
                    times.append((minutes, time.isTimed ? nil : time.number, reader.isRefused(at), reader.isEnd(at)))
                    if reader.isStart(at), time.isTimed { starts.append((at, time.next, minutes)) }
                }
                at = time?.next ?? reader.whole(at)?.next ?? at + 1
                continue
            }
            if !reader.isVague(at, read.next) {
                switch read.value {
                case .amount(let amount, let currency): amounts.append((amount, reader.sign(at - 1) ?? reader.signBefore(at), currency ?? reader.currency(read.next)?.codes, reader.counted(reader.word(read.next) == "of" ? read.next + 1 : read.next), reader.isEither(at) || reader.isRefused(at)))
                case .measure(var measure):
                    (measure.isEither, measure.isWeight) = (measure.isEither || reader.isEither(at) || reader.isRefused(at) || reader.isEitherOf(measure, at, read.next), reader.isWeight(read.next))
                    measures.append(measure)
                    if let day = reader.fromNow(measure, at, read.next) { days.append(day); meant.days.append(day) }
                    if measure.unit.kind == .time, let minutes = Int(exactly: NSDecimalNumber(decimal: measure.amount * measure.unit.size / 60)) { lengths.append((at, read.next, minutes)) }
                case .clock(let minutes):
                    guard let minutes = reader.moved(reader.halfBefore(reader.half(minutes, read.next), at), at, by: lengths.last) else { break }
                    clocks.append((at, reader.afterHalfOfDay(read.next), minutes, times.count))
                    times.append((minutes, nil, reader.isRefused(at), reader.isEnd(at)))
                    if reader.isStart(at) { starts.append((at, reader.afterHalfOfDay(read.next), minutes)) }
                case .days(let days):
                    self.days += days
                    if !reader.isRefused(at) { meant.days += days }
                }
            }
            if read.isWhole { marked.append(reader.tokens[at].range.lowerBound..<reader.tokens[read.next - 1].range.upperBound) }
            at = read.next
        }
        for length in lengths {
            // "From 2 pm for two hours", "two hours from 2 pm", "from 2 pm, two hours in all".
            for start in starts where reader.follows(start.to, "for", length.from) || reader.follows(length.to, "from", start.from) || reader.follows(length.to, "at", start.from) || reader.isInAll(start.to, length.from, length.to) {
                spans += start.minutes.map { ($0, length.minutes, true) }
            }
        }
        for (first, last) in zip(clocks, clocks.dropFirst()) where reader.isRange(first.from, first.to, last.from) {
            let pairs = first.minutes.flatMap { from in last.minutes.map { to in (from: from, to: to, minutes: from == to ? 1440 : (to - from + 1440) % 1440) } }
            // Of two ends for one start, or two starts for one end, the nearer: "6 to 8 pm" starts at 18:00.
            // "8 tonight to 9 tomorrow" is over a night, and "6 to 7 the next morning" may be, or all in that morning.
            if reader.isTomorrow(last.to, from: first.to, to: last.from) {
                spans += pairs.map { ($0.from, $0.to > $0.from ? $0.minutes + 1440 : $0.minutes, false) }
                continue
            }
            if let next = reader.onNextDay(last.minutes, last.to) {
                // "9 to 11 the next morning" doesn't say which nine, and "2 to 5 the following day" is all in that day.
                if first.minutes.count == 1 || !next.isDay {
                    times[last.time].minutes = next.minutes
                    if first.minutes.count > 1 { times[first.time].isEither = true }
                    continue
                }
            }
            let nearest = pairs.filter { pair in !pairs.contains { $0.minutes < pair.minutes && ($0.from == pair.from || last.minutes.count == 1) } }
            spans += nearest.map { ($0.from, $0.minutes, false) }
            times[first.time].minutes = Set(nearest.map(\.from))
            times[last.time].minutes = Set(nearest.map(\.to))
        }
        for (first, last) in zip(clocks, clocks.dropFirst()) where reader.isOr(first.to, last.from) { (times[first.time].isEither, times[last.time].isEither) = (true, true) }
        for range in marked.reversed() { rest.replaceSubrange(range, with: "•") }
        meant.rest = text
        let out = refused.map { reader.tokens[$0.from].range.lowerBound..<reader.tokens[$0.to - 1].range.upperBound }
        for range in (marked.filter { one in !out.contains { $0.overlaps(one) } } + out).sorted(by: { $0.lowerBound > $1.lowerBound }) { meant.rest.replaceSubrange(range, with: "•") }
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
    /// The tokens with a capital inside a sentence.
    private let names: Set<Int>
    private let format = NumberFormatter(), days = DateFormatter()

    init(_ text: String, names: [Int: Int], codes: Set<String>, today: Date, calendar: Calendar) {
        (self.text, self.codes, self.today, self.calendar) = (text, codes, calendar.startOfDay(for: today), calendar)
        tokens = Self.tokens(text)
        // By their place, where both have as many words.
        self.names = names.values.first == tokens.count ? Set(names.keys) : []
        format.locale = Locale(identifier: "en_US")
        format.numberStyle = .spellOut
        format.isLenient = true
        days.calendar = calendar
        days.locale = Locale(identifier: "en_US")
    }

    /// Whether a word is a number or a time by itself, which "ish" loosens.
    private static func isNumeral(_ word: String) -> Bool { word.first?.isNumber == true || word == "half" || named[word] != nil || Grounding.spoken(in: word).first?.ordinal == false }

    /// A day in digits and a clock time are one token each; a number in digits with its groups and
    /// decimals, a fraction's sign (½) and a word with its apostrophes are one each; any other mark is one, and "&" is "and".
    private static func tokens(_ text: String) -> [Token] {
        let pattern = #"[0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]{1,2}:[0-9]{2}(?![0-9])|(?:1[3-9]|2[0-3])h[0-5][0-9](?![0-9])|[0-9]{1,2}\.[0-9]{1,2}\.(?:[0-9]{4}|[0-9]{2})(?![0-9])|[0-9]{1,2}-[0-9]{1,2}-[0-9]{4}(?![0-9])|[0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]+)?(?![0-9]|[.,:][0-9])|[0-9]+(?:\.[0-9]+)?|(?<![0-9])\.[0-9]+(?![0-9.:])|\p{No}|\p{L}+(?:'\p{L}+)*|[^\s]"#
        var tokens: [Token] = [], from = text.startIndex
        while let next = text.range(of: pattern, options: .regularExpression, range: from..<text.endIndex) {
            // "Sevenish" is seven, loosened, as "7ish" is.
            let whole = String(text[next]), isLoose = whole.count > 5 && whole.hasSuffix("ish") && isNumeral(String(whole.dropLast(3)))
            let isPoint = whole.count > 1 && whole.first == ".", isHour = whole.first!.isNumber && whole.contains("h"), between = text[from..<next.lowerBound]
            // "16h30" is 16:30 and ".5" 0.5.
            let word = isLoose ? String(whole.dropLast(3)) : isPoint ? "0" + whole : isHour ? whole.replacingOccurrences(of: "h", with: ":") : Self.same[whole] ?? whole
            let number = word.first!.isNumber && !word.contains(where: { $0 == ":" || $0 == "-" }) && word.count(where: { $0 == "." }) < 2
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
        // "Two an a half", "hour n a half".
        for index in joined.indices.dropLast(2) where ["an", "n"].contains(joined[index].text) && joined[index + 1].text == "a" && ["half", "quarter"].contains(joined[index + 2].text) { joined[index].text = "and" }
        return joined
    }

    /// Marks and spellings of a word that's read here.
    private static let same = ["&": "and", "oclock": "o'clock", "nought": "zero", "naught": "zero", "til": "till"]

    /// The tokens of a text as it's written that have a capital inside a sentence, each with how many tokens there are; none where most words have one.
    static func names(_ written: String) -> [Int: Int] {
        let text = written.replacingOccurrences(of: "’", with: "'"), tokens = tokens(text)
        func isCapital(_ index: Int) -> Bool { tokens[index].text.first?.isUppercase == true }
        func isStart(_ index: Int) -> Bool {
            guard index > 0 else { return true }
            return [".", "!", "?", ":", "(", "•", "–", "—", "-"].contains(tokens[index - 1].text) || text[tokens[index - 1].range.upperBound..<tokens[index].range.lowerBound].contains(where: \.isNewline)
        }
        let words = tokens.indices.filter { tokens[$0].isWord }, names = words.filter { isCapital($0) && !isStart($0) }
        return names.count * 2 > words.count ? [:] : Dictionary(uniqueKeysWithValues: names.map { ($0, tokens.count) })
    }

    /// Whether the number word at `index` is a name's: "the Nine Lanterns", "Half Mile Barn", "Trio Cafe".
    func isName(_ index: Int) -> Bool {
        guard names.contains(index), let word = word(index), Self.named[word] == nil else { return false }
        return Self.isNumeral(word) || word == "quarter" || Self.scale(word) != nil || Self.groups[word] != nil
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
            // "1,5 hours".
            if tokens.count > index + 3, Grounding.isWhole(number), tokens[index + 1].text == ",", tokens[index + 1].gap == .none, tokens[index + 1].range.upperBound == tokens[index + 2].range.lowerBound, tokens[index + 2].number != nil, (["5", "25", "50", "75"].contains(tokens[index + 2].text) && unit(index + 3) != nil) || (tokens[index + 2].text.count == 2 && currency(index + 3) != nil) {
                return Decimal(string: tokens[index].text + "." + tokens[index + 2].text).map { ($0, index + 3) }
            }
            return (number, index + 1)
        }
        guard var first = word(index) else { return nil }
        // "Point five percent."
        if first == "point", let digits = digits(index + 1), next(digits.next) != nil, unit(digits.next) != nil || isPercent(digits.next) { return Decimal(string: "0." + digits.text).map { ($0, digits.next) } }
        // "A hundred and twenty" is one hundred and twenty, and so is "hundred and twenty".
        if first == "a", let scale = next(index + 1), Self.scale(scale) != nil, scale != "dozen" { first = "one" }
        let isShort = Self.scale(first) != nil && first != "dozen" && next(index + 1) == "and" && !isNumber(index - 1) && !["a", "few", "several", "some", "many"].contains(word(index - 1))
        // A run of number words starts with one that's a number by itself.
        guard isShort || format.number(from: first) != nil else { return nil }
        var words = isShort ? ["one", first] : [first], read: (value: Decimal, next: Int)?
        let from = isShort ? index - 1 : index
        while true {
            if let value = Grounding.spelledOut(words, format), !value.ordinal { read = (Decimal(value.number), from + words.count) }
            guard words.count < 10, let more = next(from + words.count) else { break }
            words.append(more)
        }
        guard let whole = read else { return nil }
        // "One thousand, two hundred."
        if Grounding.isWhole(whole.value / 1000), whole.value > 0, tokens.indices.contains(whole.next + 1), tokens[whole.next].text == ",", tokens[whole.next + 1].isWord, let more = self.whole(whole.next + 1), (100..<1000).contains(more.value), Grounding.isWhole(more.value), next(more.next) == nil || isCounting(more.next) || currency(more.next) != nil || ["for", "in", "at", "please"].contains(next(more.next)) {
            return (whole.value + more.value, more.next)
        }
        // "Two point five".
        guard next(whole.next) == "point", let digits = digits(whole.next + 1) else { return whole }
        return Decimal(string: "\(whole.value)." + digits.text).map { ($0, digits.next) } ?? whole
    }

    /// The digits said one by one after "point".
    private func digits(_ index: Int) -> (text: String, next: Int)? {
        var text = ""
        while text.count < 3, let digit = next(index + text.count), let read = Grounding.spelledOut([digit], format), !read.ordinal, (0...9).contains(read.number) { text += "\(read.number)" }
        return text.isEmpty ? nil : (text, index + text.count)
    }

    /// Whether a share of a hundred is said at `index`: "percent", "per cent", "%".
    private func isPercent(_ index: Int) -> Bool { next(index) == "percent" || (next(index) == "per" && next(index + 1) == "cent") || (tokens.indices.contains(index) && tokens[index].text == "%") }

    /// What a word multiplies a number by: a dozen, or a hundred, a thousand and up as the formatter reads them.
    private static func scale(_ word: String) -> Decimal? { scales[word] }

    private static let scales: [String: Decimal] = {
        var scales: [String: Decimal] = ["dozen": 12, "lakh": 100_000, "crore": 10_000_000]
        for value in [100, 1000, 1_000_000, 1_000_000_000] { if let word = Grounding.spelled(value).flatMap({ Grounding.words($0).last }) { scales[word] = Decimal(value) } }
        return scales
    }()

    /// How many a word stands for after "a" or a number, and the token after it: a dozen, a score ("three score and ten"), a gross, a baker's
    /// dozen, a grand, or a hundred and up. "Gross income" and "a grand piano" are none.
    private func scale(_ index: Int) -> (value: Decimal, next: Int)? {
        guard let word = next(index) else { return nil }
        if let scale = Self.scale(word) { return (scale, index + 1) }
        if ["baker", "bakers"].contains(word), next(index + 1) == "dozen" { return (13, index + 2) }
        if word == "grand", !isNoun(index + 1), unit(index + 1) == nil { return (1000, index + 1) }
        guard let set: Decimal = ["score": 20, "gross": 144, "brace": 2][word] else { return nil }
        // "A score of 90" is what someone got.
        guard next(index + 1) == nil || (next(index + 1) == "and" && word == "score") || (next(index + 1) == "of" && whole(index + 2) == nil) else { return nil }
        return (set, index + 1)
    }

    /// The words that say how many there are in one: twins, a trio, a foursome, both, the couple; and how often: twice.
    private static let groups: [String: Decimal] = ["twins": 2, "triplets": 3, "quadruplets": 4, "quintuplets": 5, "sextuplets": 6, "duo": 2, "trio": 3, "quartet": 4, "quintet": 5, "sextet": 6, "septet": 7, "octet": 8, "both": 2, "twice": 2, "thrice": 3]

    private func group(_ index: Int) -> Decimal? {
        guard let word = word(index), !isNumber(index - 1) else { return nil }
        // "Twice the size."
        if word == "twice", ["the", "as"].contains(next(index + 1)) { return nil }
        if word == "couple", self.word(index - 1) == "the", next(index + 1) != "of", unit(index + 1) == nil { return 2 }
        if word.count > 6, word.hasSuffix("some"), let number = Grounding.spoken(in: String(word.dropLast(4))).first, !number.ordinal { return Decimal(number.value) }
        return Self.groups[word]
    }

    /// "One card for each month of the year", "two for every day of the week": as many as the calendar has, where one of the units is some whole
    /// number of the other.
    private func forEach(_ index: Int) -> Phrase? {
        guard let start = isOne(word(index)) ? (value: Decimal(1), next: index + 1) : whole(index), Grounding.isWhole(start.value),
              let link = (start.next..<start.next + 4).first(where: { next($0) == "for" }), (start.next..<link).allSatisfy({ next($0) != nil && whole($0) == nil }), ["each", "every"].contains(next(link + 1)),
              let part = unit(link + 2), next(part.next) == "of", ["the", "a"].contains(next(part.next + 1)), let all = unit(part.next + 2),
              all.unit.kind == part.unit.kind, all.unit.size > part.unit.size, Grounding.isWhole(all.unit.size / part.unit.size) else { return nil }
        return Phrase(value: .amount(start.value * all.unit.size / part.unit.size), next: all.next)
    }

    /// A fraction in digits with a unit or a scale, or a whole number and one: "1/2 hour", "2/3 of a mile", "1 1/3 miles", "1/2 dozen". "3/4 weeks"
    /// may be three or four.
    private func slashed(_ index: Int) -> (value: Decimal, next: Int)? {
        guard let first = tokens[index].number, Grounding.isWhole(first), tokens.count > index + 1 else { return nil }
        let at = tokens[index + 1].number != nil && [.space, .hyphen].contains(tokens[index + 1].gap) ? index + 1 : index
        guard tokens.count > at + 3, let part = slash(at) else { return nil }
        let value = (at == index ? 0 : first) + part.value, isOf = next(at + 3) == "of", from = isOf ? at + 4 : at + 3
        // "2 1/2 acres", and not "6 1/2 price tickets".
        if at != index, !isOf, next(at + 3) != "price" { return (value, at + 3) }
        let of = isOne(word(from)) ? from + 1 : from
        if at == index, scale(of) != nil { return (value, of) }
        guard let unit = unit(of), at != index || isOf || !tokens[unit.next - 1].text.hasSuffix("s") else { return nil }
        return (value, of)
    }

    /// The part of one that a slash writes at `index`: "1/2".
    private func slash(_ index: Int) -> (value: Decimal, next: Int)? {
        guard tokens.count > index + 2, let over = tokens[index].number, tokens[index + 1].text == "/", let under = tokens[index + 2].number, over > 0, over < under, (2...16).contains(under), Grounding.isWhole(over), Grounding.isWhole(under) else { return nil }
        return (over / under, index + 3)
    }

    /// Some parts of one by an ordinal: "a third", "three-eighths".
    private func parts(_ index: Int) -> (value: Decimal, next: Int, isOne: Bool)? {
        guard let over = isOne(word(index)) ? (value: Decimal(1), next: index + 1) : whole(index), Grounding.isWhole(over.value), let name = next(over.next), tokens[over.next].isWord,
              let under = Grounding.spoken(in: over.value > 1 && name.hasSuffix("s") ? String(name.dropLast()) : name).first, under.ordinal, under.value > 2, over.value < Decimal(under.value) else { return nil }
        return (over.value / Decimal(under.value), over.next + 1, over.value == 1)
    }

    /// The same, of the unit just said: "an hour and a third", and not "a third person".
    private func share(_ index: Int) -> (value: Decimal, next: Int, isCounted: Bool)? {
        guard let part = parts(index), !isNoun(part.next) else { return nil }
        return (part.value, part.next, true)
    }

    /// A half or some quarters: "half", "a half", "a quarter", "three quarters", "three-quarter", "¾".
    private func fraction(_ index: Int) -> (value: Decimal, next: Int, isCounted: Bool)? {
        // "Three-eighths of an inch", "a tenth of a mile": of a unit alone.
        if let part = parts(index) {
            // "A third hour" is one after two.
            let isOf = next(part.next) == "of", of = isOf ? part.next + 1 : part.next
            if isOf || !part.isOne || (tokens.indices.contains(of) && tokens[of].gap == .hyphen), unit(isOne(next(of)) ? of + 1 : of) != nil { return (part.value, part.next, true) }
        }
        if next(index) == "half" { return (Decimal(string: "0.5")!, index + 1, false) }
        if next(index) == "quarter" { return (Decimal(string: "0.25")!, index + 1, false) }
        guard tokens.indices.contains(index) else { return nil }
        // "One and 1/2 hours", "an hour 1/2".
        if next(index - 1) == "and" || unit(index - 1) != nil, let part = slash(index) { return (part.value, part.next, true) }
        if let part = tokens[index].number, part > 0, part < 1, sign(index - 1) == nil { return (part, index + 1, true) }
        guard tokens[index].gap != .other else { return nil }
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
        if let part = slashed(index) {
            let scale = scale(part.next)
            return measured(part.value * (scale?.value ?? 1), scale?.next ?? part.next, isWhole: true)
        }
        if let length = clocked(index) { return length }
        if let sum = sum(index) { return sum }
        if let each = forEach(index) { return each }
        if let group = group(index) { return Phrase(value: .amount(group), next: index + 1) }
        // "Half an hour", "half a dozen", "three-quarters of an hour", "a half-hour".
        if let part = fraction(index) {
            var at = part.next
            if next(at) == "of" { at += 1 }
            if isOne(next(at)) { at += 1 }
            if let scale = scale(at) { return measured(part.value * scale.value, scale.next, isWhole: true) }
            if let unit = unit(at) { return Phrase(value: .measure(.init(amount: part.value, unit: unit.unit)), next: unit.next) }
            // "Half an acre", in a unit nobody here knows.
            if isOne(word(at - 1)), at > part.next, isNoun(at) { return Phrase(value: .amount(part.value), next: at) }
        }
        // "An hour", "a dozen": one of what follows, unless it's how often ("twice a week", "£15 an hour").
        let one = isOne(word(index)) || (word(index) == "another" && !isNumber(index + 1)), start = one && whole(index) == nil || word(index) == "a" ? (value: Decimal(1), next: index + 1) : whole(index)
        guard let start = whole(index) ?? start else {
            // "Hour-long", and "the hour-and-a-half one".
            guard let unit = unit(index) else { return nil }
            if next(unit.next) == "long", tokens[unit.next].gap == .hyphen { return Phrase(value: .measure(.init(amount: 1, unit: unit.unit)), next: unit.next, isWhole: false) }
            guard let part = half(unit.next) else { return nil }
            return Phrase(value: .measure(.init(amount: 1 + part.value, unit: unit.unit)), next: part.next)
        }
        let article = word(index) != "one" && one && whole(index) == nil
        if article, isRate(index) || isNaming(start.next) { return nil }
        // "A million and a half."
        if start.value >= 1000, let scale = tokens[start.next - 1].isWord ? Self.scale(tokens[start.next - 1].text) : nil, let part = half(start.next) { return measured(start.value + part.value * scale, part.next, isWhole: true) }
        // "Two and a half", "two and three-quarter hours", "two and a half thousand".
        if !article, next(start.next) == "and", let part = fraction(start.next + 1) {
            let ends = part.next, joins = tokens.indices.contains(ends) && tokens[ends].gap == .hyphen && tokens[start.next].gap != .hyphen
            // "Dinner for two and a half bottle of red."
            let isOther = unit(ends) == nil && scale(ends) == nil && tokens.indices.contains(ends) && tokens[ends].gap == .space && isNoun(ends) && !nouns(ends).contains(where: canBeMany)
            if !joins, !isOther, part.isCounted || unit(ends) != nil {
                if let scale = scale(ends) ?? (next(ends) == "k" ? (value: 1000, next: ends + 1) : nil) { return measured((start.value + part.value) * scale.value, scale.next, isWhole: true) }
                return measured(start.value + part.value, ends, isWhole: true)
            }
        }
        // "Two dozen", "2.5 million", "a dozen and a half".
        if let scale = scale(start.next) {
            // "Three score and ten."
            if scale.value == 20, next(scale.next) == "and", let more = whole(scale.next + 1), more.value < 20 { return measured(start.value * 20 + more.value, more.next, isWhole: true) }
            let part = half(scale.next)
            return measured((start.value + (part?.value ?? 0)) * scale.value, part?.next ?? scale.next, isWhole: true)
        }
        let isMixed = !article && (word(index) == "a" || !Grounding.isWhole(start.value) && !tokens[index].text.contains("."))
        guard let unit = unit(start.next, of: index, start.value) else { return isMixed ? Phrase(value: .amount(start.value), next: start.next) : nil }
        // "15 miles an hour" is how fast.
        if ![.time, .days, .months].contains(unit.unit.kind), ["a", "an", "per"].contains(next(unit.next)), let per = self.unit(unit.next + 1), [.time, .days, .months].contains(per.unit.kind) { return nil }
        // "An hour and a half", "two metres and a quarter".
        if let part = half(unit.next) { return Phrase(value: .measure(.init(amount: start.value + part.value, unit: unit.unit)), next: part.next) }
        // "An hour and forty minutes", "2 hours 10", "a year and three months".
        if let more = smaller(unit.next, than: unit.unit) {
            return Phrase(value: .measure(.init(amount: start.value * unit.unit.size + more.amount, unit: .init(kind: unit.unit.kind, size: 1), isCounted: false, isEither: more.isEither)), next: more.next)
        }
        return Phrase(value: .measure(.init(amount: start.value, unit: unit.unit)), next: unit.next, isWhole: isMixed)
    }

    /// A length in digits like a clock time's: "1:30 hours", "3:45 minutes", and not "at 16:00 hours".
    private func clocked(_ index: Int) -> Phrase? {
        let parts = tokens[index].text.split(separator: ":").compactMap { Decimal(string: String($0)) }
        guard tokens[index].text.contains(":"), parts.count == 2, let unit = unit(index + 1), unit.unit.kind == .time, unit.unit.size == 60 || (unit.unit.size == 3600 && parts[0] < 10 && !Self.links.contains(word(index - 1))) else { return nil }
        return Phrase(value: .measure(.init(amount: parts[0] * 60 + parts[1], unit: .init(kind: .time, size: unit.unit.size / 60), isCounted: false)), next: unit.next)
    }

    /// Whether a unit's name at `index` is after "a" only to say what kind of thing it is: "a stone cottage", "a foot massage", "a day spa", "a stone's throw".
    private func isNaming(_ index: Int) -> Bool {
        guard let unit = unit(index), unit.unit == .named("day") || unit.unit == .named("second") || ![.time, .days, .months].contains(unit.unit.kind) else { return false }
        return (tokens[unit.next - 1].text.hasSuffix("'s") && unit.unit.kind != .days) || (next(unit.next) != nil && classes[unit.next] == .noun && !isDay(unit.next))
    }

    /// The unit at `end` that the number `value` from `index` on is of. None where its name says what kind of thing is counted: "two day passes", "two second-hand bikes".
    private func unit(_ end: Int, of index: Int, _ value: Decimal) -> (unit: Said.Unit, next: Int)? {
        guard let unit = unit(end) else { return nil }
        guard tokens[end].gap == .space, tokens.indices.contains(unit.next) else { return unit }
        if tokens[unit.next].gap == .hyphen, let more = next(unit.next), more != "long", whole(unit.next) == nil, !["to", "till", "until"].contains(more) { return nil }
        return isKind(unit, of: index, value) ? nil : unit
    }

    /// Whether the singular name of a unit is before what's counted by a number with nothing before it: "three stone lions", "3 day passes" and "12 inch pizzas" may be three and twelve, or not.
    private func isKind(_ unit: (unit: Said.Unit, next: Int), of index: Int, _ value: Decimal) -> Bool {
        let name = tokens[unit.next - 1].text
        guard value > 1, name.count > 2, !name.hasSuffix("s"), name != "feet", unit.unit == .named("day") || ![.time, .days, .months].contains(unit.unit.kind) else { return false }
        // The tagger takes "passes" for a verb.
        let isMany = isNoun(unit.next) ? nouns(unit.next).contains(where: canBeMany) : next(unit.next) != nil && classes[unit.next] == .verb && tokens[unit.next].text.hasSuffix("s")
        return classes[index - 1] != .determiner && !isNumber(index - 1) && isMany
    }

    /// Whether a measure up to `index` is of something: "two pounds of mince", and not "twenty pounds of the deposit".
    func isWeight(_ index: Int) -> Bool { next(index) == "of" && next(index + 1) != nil && ![.determiner, .pronoun].contains(classes[index + 1]) }

    /// Money said in two parts, in its hundredths or in thousands: "two pounds fifty", "a pound and twenty pence", "50p", "£1.5k", "£2m".
    private func sum(_ index: Int) -> Phrase? {
        guard let start = whole(index) ?? (isOne(word(index)) ? (value: 1, next: index + 1) : nil), let after = next(start.next) else { return nil }
        let isWritten = tokens[start.next].gap == .none, isSigned = sign(index - 1) != nil || (index > 0 && tokens[index - 1].text == "r"), hundredths: Set = ["p", "pence", "penny", "cent", "cents"]
        // "£1.2 m", "£5 thou", "a salary of 75k", and not "a 4K telly".
        let scales: [String: Decimal] = ["k": 1000, "thou": 1000, "m": 1_000_000, "mil": 1_000_000, "mill": 1_000_000, "bn": 1_000_000_000]
        if let scale = scales[after], isSigned || (after == "k" && isWritten && !(isNoun(start.next + 1) && !nouns(start.next + 1).contains(where: canBeMany))) { return Phrase(value: .amount(start.value * scale), next: start.next + 1, isWhole: isMoney(index, by: 1)) }
        // "Not a penny more" is no price.
        if start.value < 100, whole(index) != nil, hundredths.contains(after), after != "p" || isWritten { return Phrase(value: .amount(start.value / 100, currency: after.hasPrefix("p") ? ["GBP"] : nil), next: start.next + 1) }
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
        // "An hour and a third", and not "an hour and a third person".
        let isJust = tokens.indices.contains(index) && tokens[index].gap == .space && slash(index) != nil && (tokens[index + 2].number ?? 9) <= 4 && unit(index - 1) != nil && next(index + 3) != "to"
        guard next(index) == "and" || isJust, let part = isJust ? fraction(index) : fraction(index + 1) ?? share(index + 1), tokens.indices.contains(part.next) ? tokens[part.next].gap != .hyphen || tokens[index].gap == .hyphen : true else { return nil }
        if !part.isCounted || isJust || slash(index + 1) != nil, isNoun(part.next) { return nil }
        // "An hour and a half hour break" is an hour and half of another.
        if let own = unit(part.next), tokens[part.next].gap == .space, !tokens[own.next - 1].text.hasSuffix("s") { return nil }
        // "Two hours and a quarter of a mile" is no two and a quarter; "a pound and a half of mince" is one and a half.
        let whose = isOne(next(part.next + 1)) ? part.next + 2 : part.next + 1
        return next(part.next) == "of" && unit(whose) != nil ? nil : (part.value, part.next)
    }

    /// What's said in a smaller unit after `unit`'s, with or without "and", in the size of one of its kind: "two
    /// pounds four ounces". A bare number is minutes after hours, inches after feet and hundredths after a metre:
    /// "an hour and ten", "six foot two", "one metre twenty".
    private func smaller(_ index: Int, than unit: Said.Unit) -> (amount: Decimal, next: Int, isEither: Bool)? {
        let isAfterAnd = next(index) == "and", isComma = tokens.indices.contains(index) && tokens[index].text == ",", at = isAfterAnd || isComma ? index + 1 : index
        guard let count = whole(at), isComma || tokens[at].gap != .other, tokens[count.next - 1].gap != .other || count.next - 1 == at else { return nil }
        if let part = self.unit(count.next, after: unit) {
            // "An hour, twenty minutes of it for questions."
            guard part.unit.kind == unit.kind, part.unit.size < unit.size, count.value * part.unit.size < unit.size else { return nil }
            // "An hour, 10 minutes from the station", "2 m, 80 cm wide": of something else. "4 hours, 30 minutes for the lights" may be either.
            let after = next(part.next), isEither = isComma && ["for", "on", "in", "at"].contains(after)
            if isComma, !isEither, after != nil, !["with", "please", "each", "tall", "long"].contains(after) { return nil }
            return (count.value * part.unit.size, part.next, isEither)
        }
        guard !isComma, Grounding.isWhole(count.value), !isCounting(count.next), !isTimed(count.next), !goesOn(count.next),
              let (few, size): (ClosedRange<Decimal>, Decimal) = unit == .named("hour") ? ((isAfterAnd || tokens[at].isWord ? 5 : 10)...59, 60)
              : unit == .named("foot") && !isAfterAnd ? (1...11, unit.size / 12) : unit == .named("stone") && !isAfterAnd ? (1...13, unit.size / 14) : unit == .named("metre") && !isAfterAnd ? (10...99, unit.size / 100)
              : unit == .named("kilogram") && !isAfterAnd ? (100...999, unit.size / 1000) : unit == .named("minute") && !isAfterAnd ? (10...59, unit.size / 60) : nil, few.contains(count.value) else { return nil }
        // "An hour 12 max" is an hour for twelve.
        if let last = next(count.next), Self.limits.contains(last), !Grounding.isWhole(count.value / 5) { return nil }
        return (count.value * size, count.next, false)
    }

    /// Whether a number before `index` goes on to something of its own there: "10 till 12", "14/12", "6 of us", "7 tomorrow".
    private func goesOn(_ index: Int) -> Bool {
        guard tokens.indices.contains(index) else { return false }
        return tokens[index].gap == .hyphen || ["/", "–", "—"].contains(tokens[index].text) || next(index) == "including" || ["to", "till", "until", "or", "of"].contains(next(index)) || isDay(index) || month(index) != nil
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
        // "8,10 mm", "a table for 6,2 hours": one number, or two.
        func isComma(_ at: Int) -> Bool {
            at > 0 && tokens.indices.contains(at + 1) && tokens[at].text == "," && isNumber(at - 1) && isNumber(at + 1) && tokens[at - 1].range.upperBound == tokens[at].range.lowerBound && tokens[at].range.upperBound == tokens[at + 1].range.lowerBound
        }
        if isComma(index - 1) || (whole(index)?.next == index + 1 && isComma(index + 1)) { return true }
        if sign(index - 1) != nil { return isVague(index - 1, end) }
        // The second of two with a unit of its own is said whole: "a week or ten days".
        func isBare(_ index: Int) -> Bool { whole(index).map { unit($0.next) == nil && !isNoun($0.next) } == true }
        if index > 2, next(index) != nil, next(index - 1) == "or", ["a", "an"].contains(word(index - 3)), unit(index - 2) != nil, isBare(index) { return true }
        if next(end) == "something" || (next(end) == "or" && ["a", "an"].contains(word(index)) && isBare(Self.maybe.contains(next(end + 1)) ? end + 2 : end + 1)) { return true }
        // "An hour and a bit", "a hundred and something".
        if next(end) == "and" {
            if next(end + 1) == "a", ["bit", "little"].contains(next(end + 2)) { return true }
            if next(end + 1) == "something", whole(index)?.next == end { return true }
            if next(end + 1) == "change", next(end + 2) == nil || classes[end + 2] == .preposition { return true }
        }
        guard index > 1, tokens[index].gap != .other else { return false }
        // "Just short of two hours", "not quite an hour", "a fraction of an hour", "half of the £80".
        let of = ["the", "my", "our", "your", "that"].contains(word(index - 1)) ? index - 2 : index - 1
        if word(of) == "of", ["short", "shy", "fraction", "part", "most", "much", "half", "quarter", "third"].contains(word(of - 1)) { return true }
        if word(index - 1) == "quite", word(index - 2) == "not" { return true }
        // "Slightly longer than an hour", "way over 100", "a bit after eight".
        let isThan = word(index - 1) == "than", side = isThan ? index - 2 : index - 1
        // "A few minutes over an hour."
        if ["over", "under"].contains(word(side)), let by = unit(side - 1), by.unit.kind == unit(whole(index)?.next ?? index + 1)?.unit.kind { return true }
        return isThan || ["after", "before", "past", "gone", "over", "under", "above", "below"].contains(word(side)) ? Self.somewhat.contains(word(side - 1)) : false
    }

    /// The words that say by how much something is more or less, and no number.
    private static let somewhat: Set<String?> = ["bit", "little", "just", "shortly", "slightly", "soon", "long", "well", "tad", "shade", "touch", "way", "lot", "far", "much", "somewhat", "few"]

    /// Whether the number at `index` is one of two next to each other: "two or three nights".
    func isEither(_ index: Int) -> Bool {
        guard let one = whole(index) else { return false }
        if next(one.next) == "or", whole(one.next + 1)?.value == one.value + 1 { return true }
        if isRefused(index) || isGuess(index, one.next, one.value) || (index > 1 && tokens[index - 1].text == "/" && isNumber(index - 2)) || (slashed(index) == nil && tokens.indices.contains(one.next) && tokens[one.next].text == "/" && isNumber(one.next + 1)) { return true }
        // "2 hours, maybe 3", "we're 6, or maybe 7", and not "dinner at 8, maybe 12 of us".
        let ends = [one.next, one.next + counted(one.next).count, unit(one.next)?.next].compactMap(\.self)
        if ends.lazy.compactMap({ [self] in maybe($0) }).contains(where: { isSame(index, $0) }) { return true }
        if index > 1, let first = (2...6).lazy.map({ index - $0 }).first(where: { [self] in isNumber($0) }), let start = whole(first), isSame(first, index),
           [start.next, start.next + counted(start.next).count, unit(start.next)?.next].contains(where: { $0.flatMap(maybe) == index }) { return true }
        // "60 minutes or 90."
        if word(index - 1) == "or", unit(index - 2) != nil, isNumber(index - 3), unit(one.next) == nil, !isCounting(one.next), !isTimed(one.next) { return true }
        // "Three or four hundred."
        let own = one.next > index + 1 ? one.value / (Self.scale(tokens[one.next - 1].text) ?? 1) : one.value
        return before(index).map { $0.value == own - 1 } == true
    }

    /// The words that put a number in another's place without saying which it is.
    private static let maybe: Set<String?> = ["maybe", "perhaps", "possibly"]

    /// The token after what puts another number in doubt beside the one before `index`: "maybe", ", or maybe".
    private func maybe(_ index: Int) -> Int? {
        var at = tokens.indices.contains(index) && tokens[index].text == "," ? index + 1 : index
        if word(at) == "or" { at += 1 }
        return Self.maybe.contains(word(at)) && isNumber(at + 1) ? at + 1 : nil
    }

    /// Whether the numbers at `first` and `last` may be of one thing: a time and a count aren't, nor hours and people.
    private func isSame(_ first: Int, _ last: Int) -> Bool {
        func what(_ index: Int) -> String? {
            guard let one = whole(index) else { return nil }
            if isTimed(one.next) || Self.links.contains(word(index - 1)) { return "time" }
            if Self.suffixes.contains(next(one.next)) { return "day" }
            if let unit = unit(one.next) { return "\(unit.unit.kind)" }
            return next(one.next) == "of" ? "of" : counted(one.next).last
        }
        let (one, other) = (what(first), what(last))
        return one == other || other == nil || (one == nil && !["time", "day"].contains(other))
    }

    /// Whether the words before `index` say that it isn't what follows them: "not 7", "instead of 6", "rather than 45 minutes", "no longer 2", "nowhere near 50".
    func isRefused(_ index: Int) -> Bool {
        // "Not the usual 6", "instead of our 45 minutes".
        var at = sign(index - 1) == nil ? index - 1 : index - 2
        func isNot(_ index: Int) -> Bool { tokens.indices.contains(index) && (tokens[index].text == "not" || tokens[index].text.hasSuffix("n't")) }
        for _ in 0..<4 {
            if word(at) == "not", word(at - 1) == "why" { return false }
            // "It won't be 90 minutes", "don't book 7 pm", "we aren't 6 any more".
            if isNot(at) || (tokens.indices.contains(at) && classes[at] == .verb && isNot(at - 1) && word(at - 2) != "why") { return true }
            if ["instead of", "rather than", "no longer", "nowhere near"].contains((word(at - 1) ?? "") + " " + (word(at) ?? "")) { return true }
            // "Instead of a table for 4", "not a party of 6".
            guard [.determiner, .adjective].contains(classes[at]) || ["at", "for", "of", "on", "just", "only", "about", "around"].contains(word(at)) || (["for", "of"].contains(word(at + 1)) && isNoun(at)) else { return false }
            at -= 1
        }
        return false
    }

    /// The token after a day at `index` that the words before it say isn't meant: "not Friday", "the 18th instead of the 17th".
    func refusedDay(_ index: Int) -> Int? { isRefused(index) && word(index) != Self.near.last ? dayEnd(index) : nil }

    /// Whether "or" joins the length or the amount from `index` up to `end` to another in a unit that measures the same: "45 minutes or an hour", "ten days or two weeks".
    func isEitherOf(_ measure: Said.Measure, _ index: Int, _ end: Int) -> Bool {
        func isOther(_ unit: Said.Unit?) -> Bool { unit?.kind == measure.unit.kind }
        if next(end) == "or", let last = whole(end + 1)?.next ?? (isOne(next(end + 1)) ? end + 2 : nil), isOther(unit(last)?.unit) || (unit(last) == nil && !isCounting(last) && !isTimed(last)) { return true }
        return word(index - 1) == "or" && isOther(unit(index - 2)?.unit)
    }

    /// The number that "or" joins to the one at `index`.
    private func before(_ index: Int) -> (value: Decimal, next: Int)? {
        guard next(index - 1) == "or" else { return nil }
        return (2...4).lazy.compactMap { [self] back in whole(index - back).flatMap { $0.next == index - 1 ? $0 : nil } }.first
    }

    /// Whether the number from `index` up to `end` is one of two that only say about how many: "ten or twelve of us", "thirty or forty guests".
    private func isGuess(_ index: Int, _ end: Int, _ value: Decimal) -> Bool {
        func isCounted(_ at: Int) -> Bool { !isTimed(at) && (isNoun(at) || next(at) == nil && !isNumber(at) || next(at) == "of" || unit(at) != nil || currency(at) != nil) }
        if next(end) == "or", let other = whole(end + 1), other.value > value { return isCounted(other.next) }
        return before(index).map { $0.value < value && isCounted(end) } == true
    }

    /// The scale that the number at `index` shares with the one it runs to: "two or three thousand", "£2 to 3k", "between one and two hundred".
    private func shared(_ index: Int) -> Decimal? {
        guard let one = whole(index), tokens.indices.contains(one.next) else { return nil }
        let isBetween = word(index - 1) == "between" || word(index - 2) == "between", isHyphen = tokens[one.next].gap == .hyphen
        guard isHyphen || ["to", "or", "-", "–"].contains(tokens[one.next].text) || (isBetween && next(one.next) == "and") else { return nil }
        let at = isHyphen ? one.next : one.next + 1, from = sign(at) == nil ? at : at + 1
        guard let other = whole(from) else { return nil }
        let own = other.next > from + 1 ? Self.scale(tokens[other.next - 1].text) : nil
        guard let scale = own ?? scale(other.next)?.value ?? (next(other.next) == "k" && tokens[other.next].gap == .none ? 1000 : nil), one.value < (own == nil ? other.value : other.value / scale), one.value < 100 else { return nil }
        return scale
    }

    /// Whether the number at `index` is only loosened by how it's written: "7ish".
    func isLoosened(_ index: Int) -> Bool { whole(index).map { text[tokens[$0.next - 1].range] != tokens[$0.next - 1].text } == true }

    /// The number at `index` with what it's of.
    func number(_ index: Int) -> Said.Number? {
        guard let start = whole(index) else { return nil }
        // "45m" may be metres or minutes, and "10m of rope" isn't.
        let end = start.next, isEitherM = next(end) == "m" && next(end + 1) != "of" && unit(end)?.next == end + 1
        let unit = isEitherM ? nil : unit(end, of: index, start.value) ?? (next(end) == "k" ? Said.Unit.named("km").map { ($0, end + 1) } : nil), time = time(index)
        let isDay = isDay(index, by: 1) || isDay(index, by: -1), isNth = tokens[index].number != nil && Self.suffixes.contains(next(end))
        let isCompound = unit != nil && [.none, .hyphen].contains(tokens[end].gap)
        var number = Said.Number(value: start.value, unit: unit?.unit, words: isCompound ? [] : times(end) ?? counted(end), currency: currency(end)?.codes ?? code(index - 1) ?? signed(index - 1), isMoney: isMoney(index, by: 1) || isMoney(index, by: -1),
                                 isDayOrTime: time?.isTimed == true || isDay || isNth, isDay: isDay,
                                 isCode: isCoded(index, end, start.value) || (isLoosened(index) && counted(end).isEmpty && unit == nil) || isSlashed(index) || isParts(end) || isInName(index) || isPronoun(index),
                                 isRate: ["a", "an", "per"].contains(next(end)) && self.unit(end + 1) != nil, isCompound: isCompound, isFor: word(index - 1) == "for",
                                 isEither: isEither(index))
        number.isVague = isSplit(index) || isPrice(index) || (tokens[index].isWord && start.value >= 10 && isPrice(index - 1)) || shared(index) != nil || [end, unit?.next, end + number.words.count, time?.next].compactMap(\.self).contains { isVague(index, $0) }
        if isWeight(end + 1), sign(index - 1) == nil, self.unit(end)?.unit == .named("pound") { (number.currency, number.isMoney) = (nil, false) }
        if let said = subject(index, end) { (number.of, number.isListed) = (said.names, said.isListed) }
        (number.isEitherM, number.isAt, number.isEach) = (isEitherM, word(index - 1) == "at", isEach(end, isPair: true))
        let isLinked = tokens.indices.contains(end) && ["by", "x", "×", "/"].contains(tokens[end].text)
        number.isRun = (run(index, end) ?? (isLinked ? whole(end + 1)?.next : nil)).map { self.unit($0) != nil } == true
        // "We're 45", "we're only 45".
        let verb = tokens.indices.contains(index - 1) && classes[index - 1] == .adverb ? index - 2 : index - 1
        let been = ["be", "are"].contains(word(verb)) ? word(word(verb - 1) == "will" ? verb - 2 : verb - 1) : tokens.indices.contains(verb) ? ["we're": "we", "we'll": "we", "there's": "there", "we've": "we"][tokens[verb].text] : nil
        number.isUs = number.isBare && ["we", "there", "they"].contains(been.map { String($0.prefix { $0 != "'" }) })
        let after = end + counted(end).count, of = sign(index - 1) == nil ? index - 1 : index - 2
        number.isTotal = ["total", "altogether"].contains(next(after)) || (next(after) == "in" && ["total", "all"].contains(next(after + 1))) || (word(of) == "of" && word(of - 1) == "total")
        if unit == nil, !number.isMoney, times(end) == nil, !number.words.isEmpty, number.words != ["%"], next(end) != "night", Grounding.isWhole(start.value) {
            let nouns = nouns(end)
            // "A 5 star hotel" is no five hotels, nor "Formula 1 tickets" one.
            if start.value > 1, !nouns.contains(where: canBeMany) {
                // "There'll be 80 dancing", and "a size 12 coat".
                if number.words.count == 1, tokens[end].gap == .space, !["a", "an"].contains(word(index - 1)) { number.single = number.words.first } else { (number.words, number.isDescribing) = (Array(number.words.prefix(1)), true) }
            }
            if start.value == 1, nouns.last.map(isMany) == true { number.isCode = true }
        }
        // The four of "between four and six nights" is of nights too.
        if unit == nil, number.words.isEmpty, let last = run(index, end), self.unit(last) == nil, currency(last) == nil { number.words = counted(last) }
        if number.words.isEmpty, next(end) == "of" {
            // "Two of us", "two of the 6 tickets".
            number.isOf = true
            if ["us", "you", "them"].contains(next(end + 1)) { number.words = ["people"] } else if ["the", "these", "those", "my", "our", "your", "his", "her", "their"].contains(next(end + 1)) { number.words = counted(whole(end + 2)?.next ?? end + 2) }
        }
        // "5 sweets in each" and "seating 8 each" are of one of several.
        if unit == nil, isEachOf(after) || (word(index - 1) == "with" && word(index - 2) == "each") || (["each", "apiece"].contains(next(end)) && isEach(end, isPair: false)) { number.isCode = true }
        // "Three stone lions" and "12 inch pizzas": which of the two isn't settled.
        if let kind = self.unit(end), kind.unit.kind != .days, isKind(kind, of: index, start.value), tokens[end].gap == .space { number.isCode = true }
        return number
    }

    /// The token after the number that the one from `index` up to `end` runs to: "4-6", "four to six", "4 or 5", "between 4 and 6".
    private func run(_ index: Int, _ end: Int) -> Int? {
        guard tokens.indices.contains(end) else { return nil }
        let isLink = ["to", "or", "-", "–"].contains(tokens[end].text) || (next(end) == "and" && word(index - 1) == "between")
        // "Room 12 - 3 nights" runs to nothing.
        guard let first = whole(index), let last = tokens[end].gap == .hyphen ? whole(end) : isLink ? whole(end + 1) : nil else { return nil }
        return ["-", "–"].contains(tokens[end].text) && (last.value <= first.value || (index > 0 && classes[index - 1] == .noun && !isDay(index - 1))) ? nil : last.next
    }

    /// What the words before a number say it's of: "bus 45", "guests: 8", "eggs (6)", "chairs x 12", or somebody's age, "my son is 9", "I'm 30".
    private func subject(_ index: Int, _ end: Int) -> (names: [String], isListed: Bool)? {
        if word(index - 1) == "aged" { return (["age"], false) }
        guard index > 0, run(index, end) == nil, !["x", "×"].contains(tokens.indices.contains(end) ? tokens[end].text : ""), next(end) != "by" || !isNumber(end + 1) else { return nil }
        func isThing(_ at: Int) -> Bool { classes[at] == .noun && !isDay(at) && month(at) == nil }
        let at = index - 1, text = tokens[at].text
        // "Kids aged 4, 7 and 10", "rooms 12 and 14".
        let back = ["and", "to"].contains(text) && at > 2 && tokens[at - 1].text == "," ? at - 2 : at - 1
        if ["and", ",", "to"].contains(text), at > 1, isNumber(back), let before = subject(back, back + 1), !before.isListed, text != "to" || before.names == ["age"] { return (before.names == ["age"] ? before.names : ["number"], false) }
        if [":", "(", "x", "×"].contains(text) || (["-", "–"].contains(text) && at > 0 && canBeMany(at - 1)) { return isThing(at - 1) ? word(at - 1).map { ([$0], true) } : nil }
        guard tokens[index].gap == .space, let name = word(at) else { return nil }
        if ["i'm", "he's", "she's"].contains(text) || name.hasPrefix("turn") { return (["age"], false) }
        // "My kids are 6 and 9."
        if name == "are" || (word(at - 1) == "are" && classes[at] == .adverb) { return classes[name == "are" ? at - 1 : at - 2] == .noun ? (["age"], false) : nil }
        if ["am", "is", "was", "be"].contains(name) {
            let who = word(at - 1) == "will" ? at - 2 : at - 1
            guard ![.adverb, .preposition, .conjunction, .determiner].contains(classes[who]) else { return nil }
            return word(who).flatMap { ["it", "that", "this", "there", "here", "what", "which", "we", "they", "you"].contains($0.prefix { $0 != "'" }) ? nil : ([$0, "age"], false) }
        }
        if text.hasSuffix("'s") { return ["it", "that", "there", "here", "what", "let", "who"].contains(name) ? nil : ([name, "age"], false) }
        // The first word of an ask is more often what to do: "Book 2 for Sunday".
        return isThing(at) && (at > 0 || canBeMany(at)) ? ([name], false) : nil
    }

    /// Whether two number words from `index` on are one price, whose parts are no numbers of their own: "three fifty a night".
    private func isPrice(_ index: Int) -> Bool {
        guard tokens.indices.contains(index), tokens[index].isWord, let one = whole(index), one.value < 20, tokens.indices.contains(one.next), tokens[one.next].isWord, tokens[one.next].gap == .space, let other = whole(one.next) else { return false }
        return (10..<100).contains(other.value) && isEach(other.next, isPair: true)
    }

    /// Whether the number from `index` up to `end` is written into something else: "covid-19", "the 60s", "May '27", "9 out of 10", "2 for 1", "fifty-fifty", "1-2-1", "a 4x4".
    private func isCoded(_ index: Int, _ end: Int, _ value: Decimal) -> Bool {
        func number(_ at: Int, _ gap: Token.Gap) -> Bool { tokens.indices.contains(at) && tokens[at].number != nil && tokens[at].gap == gap }
        if next(end) == "s", tokens[end].gap == .none { return true }
        if next(end) == "out", next(end + 1) == "of" { return true }
        // "The big five-oh", "a 2-2 draw".
        if next(end) == "oh" || (tokens.indices.contains(end) && tokens[end].gap == .hyphen && whole(end)?.value == value) || (index > 0 && tokens[index].gap == .hyphen && whole(index - 1).map({ $0.value == value && $0.next == index }) == true) { return true }
        // "Four bottles of 1664", "5 copies of 1984".
        if word(index - 1) == "of", isNumber(index - 3), tokens[index].text.count == 4, tokens[index].number != nil, counted(end).isEmpty, currency(end) == nil { return true }
        /// "2 for 1", "3 for 2 on paperbacks", and not "7 for 6".
        func isOffer(_ at: Int) -> Bool {
            guard let one = whole(at), next(one.next) == "for", let other = whole(one.next + 1), other.value == one.value - 1, !Self.links.contains(word(at - 1)) else { return false }
            return (other.value == 1 && !isTimed(other.next) && unit(other.next) == nil && next(other.next) != "night") || (next(other.next) == "on" && !isDay(other.next + 1))
        }
        if isOffer(index) || (index > 1 && isNumber(index - 2) && isOffer(index - 2)) { return true }
        if tokens[index].isWord, value >= 10, tokens.indices.contains(end), tokens[end].gap != .other, whole(end)?.value == value { return true }
        // "1-2-1", "a 4x4".
        if [index - 2, index - 1, index].contains(where: { at in at >= 0 && tokens[at].number != nil && number(at + 1, .hyphen) && number(at + 2, .hyphen) }) { return true }
        func isCross(_ at: Int) -> Bool { at >= 0 && tokens[at].number != nil && tokens.indices.contains(at + 1) && tokens[at + 1].text == "x" && tokens[at + 1].gap == .none && number(at + 2, .none) && unit(at + 3) == nil && !isNoun(at + 3) }
        if isCross(index) || isCross(index - 2) { return true }
        // "Since twenty sixteen", "by twenty thirty", and not "ten twenty pound notes".
        func isYear(_ at: Int) -> Bool {
            guard tokens.indices.contains(at), tokens[at].isWord, let one = whole(at), one.value >= 10, tokens.indices.contains(one.next), tokens[one.next].isWord, tokens[one.next].gap == .space, let other = whole(one.next) else { return false }
            return other.value >= 10 && unit(other.next) == nil && currency(other.next) == nil
        }
        if isYear(index) || (tokens[index].isWord && value >= 10 && isYear(index - 1)) { return true }
        guard index > 0 else { return false }
        let last = tokens[index - 1]
        let out = word(index - 1) == "the" ? index - 2 : index - 1
        if word(out) == "of", word(out - 1) == "out" { return true }
        if last.text == "'", tokens[index].text.count == 2, last.range.upperBound == tokens[index].range.lowerBound, index < 2 || tokens[index - 2].range.upperBound != last.range.lowerBound { return true }
        guard last.isWord else { return false }
        if tokens[index].isWord, tokens[index].gap != .other, value >= 10, whole(index - 1).map({ $0.value == value && $0.next == index }) == true { return true }
        if tokens[index].gap == .none { return last.text != "x" }
        return tokens[index].gap == .hyphen && !isNumber(index - 1) && !isDay(index - 1) && month(index - 1) == nil && afterHalfOfDay(index - 1) == index - 1 && !Self.links.contains(last.text)
    }

    /// "Three boxes of a dozen eggs", "two six-packs of cola".
    func pack(_ index: Int) -> Said.Pack? {
        func read(_ at: Int) -> (value: Decimal, next: Int)? {
            if case .amount(let value, nil)? = amount(at)?.value, let next = amount(at)?.next { return (value, next) }
            return whole(at).flatMap { unit($0.next) == nil && currency($0.next) == nil ? $0 : nil }
        }
        guard let count = read(index) ?? whole(index) ?? (isOne(word(index)) ? (value: 1, next: index + 1) : nil), Grounding.isWhole(count.value) else { return nil }
        if let each = whole(count.next), next(each.next) != nil, tokens[each.next].gap == .hyphen, unit(each.next) == nil, next(each.next + 1) == "of" {
            return Said.Pack(count: count.value, each: each.value, words: [next(each.next)!], things: counted(each.next + 2))
        }
        guard unit(count.next) == nil else { return nil }
        let words = counted(count.next), of = count.next + words.count
        guard !words.isEmpty, ["of", "with"].contains(next(of)), sign(of + 1) == nil, let each = read(of + 1), Grounding.isWhole(each.value) else { return nil }
        let at = next(each.next) == "of" ? each.next + 1 : each.next, things = counted(at), after = at + things.count
        // "5 boxes with 12 eggs in each", and not "2 rooms with 4 beds".
        if next(of) == "with", next(after) != "each", !isEachOf(after) { return nil }
        // "6 cans of 7 Up", "5 copies of 1984", "a loaf of 7-seed bread": what they're of has a number in its name.
        if names.contains(at) || (things.isEmpty && each.value >= 1000) || (each.value > 1 && !things.isEmpty && !nouns(at).contains(where: canBeMany)) { return nil }
        return Said.Pack(count: count.value, each: each.value, words: words, things: things, isEither: isEither(of + 1) || isRefused(index))
    }

    /// Whether the words at `index` say that what's before them is in one of several: "in each", "in every box", "per pack", and not "per week".
    private func isEachOf(_ index: Int) -> Bool {
        if next(index) == "per" { return next(index + 1) == "each" || (isNoun(index + 1) && unit(index + 1) == nil) }
        return ["in", "on", "to"].contains(next(index)) && ["each", "every"].contains(next(index + 1)) && !isDay(index + 2) && unit(index + 2) == nil
    }

    /// What the number before `index` counts when it says how many there are of a number of something, "x" when no more is said: "2 x 25 kg", "six
    /// 750ml bottles". Nil when it says no such thing, or is a side: "a room 4 x 5 m".
    private func times(_ index: Int) -> [String]? {
        // "2 x adults", "1x latte".
        if tokens.indices.contains(index), ["x", "×"].contains(tokens[index].text), whole(index + 1) == nil, isNoun(index + 1) { return counted(index + 1) }
        guard tokens.indices.contains(index), tokens[index].gap == .space else { return nil }
        // "Two £25 tickets."
        if sign(index) != nil, let each = whole(index + 1) { return counted(each.next).isEmpty ? nil : counted(each.next) }
        let isTimes = ["x", "×"].contains(tokens[index].text)
        guard let each = whole(isTimes ? index + 1 : index), let unit = unit(each.next) else { return isTimes ? ["x"] : nil }
        let things = counted(unit.next)
        return things.isEmpty ? (unit.unit.kind == .length ? nil : ["x"]) : things
    }

    /// Whether a slash joins the number at `index` to another, "24/7", and not to one with a unit: "3/4 weeks".
    private func isSlashed(_ index: Int) -> Bool {
        func isSlash(_ at: Int) -> Bool { tokens.indices.contains(at) && tokens[at].text == "/" }
        return isSlash(index - 1) ? unit(index + 1) == nil : isSlash(index + 1) && unit(index + 3) == nil
    }

    /// Whether hyphens make the number at `index` part of a word of its own: "five-a-side", "a one-to-one", "two-by-four".
    private func isInName(_ index: Int) -> Bool {
        func isLink(_ at: Int) -> Bool {
            guard let link = next(at), tokens[at].gap == .hyphen, tokens.indices.contains(at + 1), tokens[at + 1].gap == .hyphen else { return false }
            return ["a", "by", "in", "on"].contains(link) || (link == "to" && whole(at + 1).map { $0.value <= 1 } == true)
        }
        return isLink(index - 1) || whole(index).map { isLink($0.next) } == true
    }

    /// Whether "one" at `index` stands for something else: "the one at six", "where one can sit".
    private func isPronoun(_ index: Int) -> Bool {
        guard tokens[index].text == "one", !isNoun(index + 1), unit(index + 1) == nil else { return false }
        return classes[index + 1] == .verb && next(index + 1) != nil || [.determiner, .adjective].contains(classes[index - 1])
    }

    /// Whether an ordinal's plural is at `index`, so that the number before it is so many parts: "two thirds of the deposit".
    private func isParts(_ index: Int) -> Bool {
        guard let name = next(index), name.hasSuffix("s") else { return false }
        return Grounding.spoken(in: String(name.dropLast())).first.map { $0.ordinal && $0.value > 2 } == true
    }

    /// Whether the digits at `index` may be one number with the ones beside them, its thousands apart: "1 500".
    private func isSplit(_ index: Int) -> Bool {
        func isJoined(_ at: Int) -> Bool {
            guard tokens.indices.contains(at), at > 0, tokens[at].gap == .space, tokens[at].number != nil, let first = tokens[at - 1].number else { return false }
            let digits = text[tokens[at].range]
            return digits.count == 3 && digits.allSatisfy(\.isNumber) && Grounding.isWhole(first) && first > 0 && first < 1000 && unit(at + 1) == nil
        }
        return isJoined(index) || (tokens[index].number != nil && isJoined(index + 1))
    }

    /// The currencies whose sign, letters and all, ends at `index`: "A$50", "US$50".
    private func signed(_ index: Int) -> Set<String>? {
        guard let sign = sign(index), index > 0, tokens[index].gap == .none, tokens[index - 1].isWord else { return nil }
        let letters = tokens[index - 1].text
        return Said.signs[letters + sign] ?? Set(Said.codes.filter { $0.lowercased().hasPrefix(letters) })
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

    /// Whether the number at `index` is money by a currency's sign beside it or its name after it, or by those of the next one or the one before in a list:
    /// "£30", "R500", "20 or 30 pounds", "£20-25", "£40 max, or 45".
    private func isMoney(_ index: Int, by step: Int) -> Bool {
        guard let start = whole(index) else { return false }
        // The sign after "two" in "two £25 tickets" is the next number's.
        let isSigned = sign(start.next) != nil && !(tokens[start.next].gap == .space && isNumber(start.next + 1))
        if sign(index - 1) != nil || isSigned || currency(start.next) != nil || (index > 0 && (tokens[index - 1].text == "r" && tokens[index].gap == .none || tokens[index - 1].text == "rs")) { return true }
        func isLink(_ at: Int) -> Bool { tokens.indices.contains(at) && ["or", "to", "and", "-", "–"].contains(tokens[at].text) }
        func isMost(_ at: Int) -> Bool { tokens.indices.contains(at) && (tokens[at].text == "," || Self.limits.contains(tokens[at].text)) }
        if step > 0 {
            var at = start.next
            while isMost(at) { at += 1 }
            return isLink(at) ? isMoney(sign(at + 1) == nil ? at + 1 : at + 2, by: 1) : tokens.indices.contains(start.next) && tokens[start.next].gap == .hyphen && isMoney(start.next, by: 1)
        }
        guard index > 1 else { return false }
        if isLink(index - 1) {
            var at = index - 2
            while at > 0, isMost(at) { at -= 1 }
            return tokens[at].number != nil && isMoney(at, by: -1)
        }
        return tokens[index].gap == .hyphen && tokens[index - 1].number != nil && isMoney(index - 1, by: -1)
    }

    /// The words after a number that say it's the most or the least, and are nothing it counts.
    private static let limits: Set = ["max", "maximum", "min", "minimum", "total", "tops"]

    /// What makes a number in digits an ordinal: the "th" of "18th".
    private static let suffixes: Set<String?> = ["st", "nd", "rd", "th"]

    /// A unit's name at `index`, as the measurement and calendar formatters write it, of one word or two, or a length's with what makes it an area: "m²", "metres squared".
    private func unit(_ index: Int, after larger: Said.Unit? = nil) -> (unit: Said.Unit, next: Int)? {
        guard let word = next(index) else { return nil }
        if larger?.size == 3600, word == "m" { return (Said.Unit(kind: .time, size: 60), index + 1) }
        // "The 60s", "an 80s disco".
        if larger == nil, word == "s", tokens[index].gap == .none { return nil }
        if let second = next(index + 1), let unit = Said.Unit.named(word + " " + second) { return (unit, index + 2) }
        guard let unit = Said.Unit.named(word.hasSuffix("s'") ? String(word.dropLast()) : word) else { return nil }
        guard unit.kind == .length, tokens.indices.contains(index + 1) else { return (unit, index + 1) }
        func isPower(_ marks: Set<String>, _ name: Set<String?>) -> Bool { (tokens[index + 1].gap == .none && marks.contains(tokens[index + 1].text)) || name.contains(next(index + 1)) }
        if isPower(["²", "2"], ["squared", "sq"]) { return (Said.Unit(kind: .area, size: unit.size * unit.size), index + 2) }
        if isPower(["³", "3"], ["cubed"]) { return (Said.Unit(kind: .volume, size: unit.size * unit.size * unit.size * 1000), index + 2) }
        return (unit, index + 1)
    }

    // MARK: - Clock times

    func clock(_ index: Int) -> Phrase? {
        if let minute = word(index).flatMap({ Self.named[$0] }) { return Phrase(value: .clock([minute]), next: index + 1, isWhole: false) }
        let at = word(index) == "a" ? index + 1 : index
        // "1/2 past 7", "1/4 to 8".
        if let part = slash(index), let minutes = [Decimal(string: "0.5")!: 30, Decimal(string: "0.25")!: 15][part.value], let link = next(part.next), let hour = hour(part.next + 1), !isCountingMany(hour.next), !tokens.indices.contains(hour.next) || tokens[hour.next].text != "/" {
            if link == "past" || (link == "after" && minutes == 15) { return clock(hour, minutes) }
            if minutes == 15, ["to", "till"].contains(link) { return clock(hour, -15) }
        }
        if ["half", "quarter"].contains(word(at)), at == index || next(at) != nil {
            let minutes = word(at) == "half" ? 30 : 15
            if ["past", "after"].contains(next(at + 1)), minutes == 15 || next(at + 1) == "past", let hour = hour(at + 2) { return clock(hour, minutes) }
            // "At a quarter of six" is one before it.
            let isTo = ["to", "till", "til"].contains(next(at + 1)) || (next(at + 1) == "of" && Self.links.contains(word(index - 1)))
            if minutes == 15, isTo, let hour = hour(at + 2), !isCountingMany(hour.next) { return clock(hour, -15) }
            // "Half ten" is half past it.
            if minutes == 30, at == index, let hour = hour(at + 1), hour.isNumber, !isCountingMany(hour.next) { return clock(hour, 30) }
            return nil
        }
        if let time = hundreds(index) { return Phrase(value: .clock([time.minute]), next: time.next) }
        // "Ten past six", "ten minutes to six", "twenty to six"; "ten to six" may as well be from ten until six, and "at ten to six" isn't.
        guard let count = whole(index), let minutes = Int(exactly: NSDecimalNumber(decimal: count.value)), (1..<60).contains(minutes) else { return nil }
        // "Ten oh five".
        if minutes <= 23, tokens[index].isWord, classes[index - 1] != .noun || isDay(index - 1), ["oh", "o"].contains(next(count.next)), let last = whole(count.next + 1), (1...9).contains(last.value), Grounding.isWhole(last.value), !isCountingMany(last.next) {
            let minute = minutes % 24 * 60 + NSDecimalNumber(decimal: last.value).intValue
            return Phrase(value: .clock(minutes <= 12 ? [minute % 720, minute % 720 + 720] : [minute]), next: last.next)
        }
        // "Ten thirty", and not "four ten thirty", "eight fifteen of us", "six fifty a glass" or "up to two fifty".
        func isPair(_ end: Int) -> Bool {
            if next(end) == "of" || next(end) == "o'clock" || (tokens.indices.contains(end) && tokens[end].isWord && tokens[end].gap == .space && whole(end) != nil) || isEach(end, isPair: true) { return false }
            if (next(end) == "and" && word(index - 1) != "between") || next(end) == "over", whole(end + 1) != nil { return false }
            // "A table for two twenty-fifth of December."
            if let after = next(end), Grounding.spoken(in: after).first?.ordinal == true { return false }
            return !(word(index - 1) == "to" && word(index - 2) == "up")
        }
        if minutes <= 12, tokens[index].isWord, next(count.next) != nil, tokens[count.next].isWord, let both = whole(count.next), (10..<60).contains(both.value), Grounding.isWhole(both.value), isPair(both.next),
           !isCounting(both.next) || (minutes > 1 && !isCountingMany(both.next)) || (classes[index - 1] == .determiner && NSDecimalNumber(decimal: both.value).intValue % 5 == 0 && unit(both.next) == nil) {
            return clock((minutes % 12 * 60, both.next, true), NSDecimalNumber(decimal: both.value).intValue).map { Phrase(value: $0.value, next: $0.next, isWhole: false) }
        }
        // "At nineteen thirty", and not "since nineteen thirty".
        if (13...23).contains(minutes), tokens[index].isWord, word(index - 1) == "at", let both = whole(count.next), tokens[count.next].isWord, next(count.next) != nil, (10..<60).contains(both.value), Grounding.isWhole(both.value), !isCounting(both.next) {
            return Phrase(value: .clock([minutes * 60 + NSDecimalNumber(decimal: both.value).intValue]), next: both.next)
        }
        let named = ["minute", "minutes", "min", "mins"].contains(next(count.next)), link = named ? count.next + 1 : count.next
        if next(link) == "past", let hour = hour(link + 1) { return clock(hour, minutes) }
        // "From twenty to twelve" people is no time, and "from two to ten to four" ends at ten to.
        let isFive = [5, 10].contains(minutes) && tokens[index].isWord
        let isAt = (isFive && ["at", "by", "before", "after", "until", "till", "since", "to"].contains(word(index - 1))) || ([5, 10].contains(minutes) && word(index - 1) == "at")
        let isTo = [20, 25].contains(minutes) && (tokens[index].isWord || word(index - 1) == "at") && word(index - 1) != "from"
        // "Ten after six."
        if next(link) == "after", named || isAt || (isFive && index == 0), let hour = hour(link + 1), !isCounting(hour.next) { return clock(hour, minutes) }
        if ["to", "till", "til"].contains(next(link)), named || isAt || isTo, let hour = hour(link + 1), !isCounting(hour.next) || (isTo && classes[index - 1] == .determiner && !isCountingMany(hour.next)) { return clock(hour, -minutes) }
        return nil
    }

    /// A time by its hundreds, on the 24-hour clock: "nineteen hundred hours", "thirteen thirty hours", "oh six hundred", "1800 hours", "1930hrs", "from 0900 to 1730".
    private func hundreds(_ index: Int) -> (minute: Int, next: Int)? {
        let isOh = ["oh", "zero"].contains(word(index)) && next(index + 1) != nil, from = isOh ? index + 1 : index
        guard let first = whole(from), var time = Int(exactly: NSDecimalNumber(decimal: first.value)) else { return nil }
        /// Four digits that are a time, and those whose first is a nought.
        func isFour(_ at: Int) -> Bool { tokens.indices.contains(at) && tokens[at].text.count == 4 && Int(tokens[at].text).map { $0 < 2400 && $0 % 100 < 60 } == true }
        func isPadded(_ at: Int) -> Bool { isFour(at) && tokens[at].text.hasPrefix("0") }
        var at = first.next
        if tokens[from].isWord {
            if (isOh ? 1...9 : 10...23).contains(time), next(at) != nil, tokens[at].isWord, let more = whole(at), let minutes = Int(exactly: NSDecimalNumber(decimal: more.value)), (10..<60).contains(minutes) { (time, at) = (time * 100 + minutes, more.next) }
        } else if isOh || tokens[from].text.count != 4 { return nil }
        guard time < 2400, time >= (isPadded(from) ? 0 : isOh ? 100 : 1000), time % 100 < 60 else { return nil }
        let minute = time / 100 * 60 + time % 100
        // "1800 hours of light", "for 1800 hours" and "after 1800 hours" are how long.
        if ["hours", "hrs"].contains(next(at)) { return next(at + 1) != "of" && (isOh || isPadded(from) || (Self.links.contains(word(from - 1)) && !["after", "since"].contains(word(from - 1))) || word(from - 1) == nil || classes[from - 1] == .noun || tokens[from - 1].gap == .hyphen) ? (minute, at + 1) : nil }
        // "From 0900 to 1730", "0900-1730".
        // "Monday, 0900-1730", "open 0900-1730", and not "code 0715-2030".
        func isOwn(_ at: Int) -> Bool { word(at - 1) == nil || isDay(at - 1) || [.adjective, .adverb, .preposition].contains(classes[at - 1]) }
        func isRun(_ first: Int, _ last: Int) -> Bool { isPadded(first) && isFour(last) && isOwn(first) && (tokens[last].gap == .hyphen ? last == first + 1 : last == first + 2 && ["to", "until", "till"].contains(word(first + 1))) }
        let isSaid = (isPadded(from) && Self.links.contains(word(from - 1))) || [1, 2].contains { isRun(from, from + $0) || isRun(from - $0, from) }
        return isOh || (isSaid && !isCounting(at)) ? (minute, at) : nil
    }

    /// The words that a clock time follows.
    private static let links: Set<String?> = ["at", "by", "from", "to", "until", "till", "before", "after", "since"]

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

    /// After "am" or "pm", written with points or without, or the "p" of "7:30p".
    func afterHalfOfDay(_ index: Int) -> Int {
        guard tokens.indices.contains(index), tokens[index].gap != .other else { return index }
        if ["a", "p"].contains(tokens[index].text), tokens[index].gap == .none, index > 0, tokens[index - 1].text.contains(":"), !tokens.indices.contains(index + 1) || tokens[index + 1].text != "." || tokens[index + 1].gap != .none || word(index + 2) != "m" { return index + 1 }
        if ["am", "pm"].contains(tokens[index].text) { return index + 1 }
        guard ["a", "p"].contains(tokens[index].text), tokens.count > index + 2, tokens[index + 1].text == ".", tokens[index + 2].text == "m" else { return index }
        return tokens.count > index + 3 && tokens[index + 3].text == "." && tokens[index + 3].gap == .none ? index + 4 : index + 3
    }

    /// A time in digits or on the hour, `isTimed` when it's said as one: "19:30", "7 pm", "at 7", and not the 7 of "7 people".
    func time(_ index: Int) -> (minutes: Set<Int>, number: Int, isTimed: Bool, next: Int)? {
        let text = tokens[index].text, parts = text.split(whereSeparator: { $0 == ":" || $0 == "." }).compactMap { Int($0) }
        let link = word(index - 1), isLinked = ["at", "by", "from", "until", "till", "after", "before", "since"].contains(link) || (link == "than" && ["later", "earlier", "sooner"].contains(word(index - 2)))
        guard let number = parts.count == 2 && text.suffix(3).first.map({ $0 == ":" || $0 == "." }) == true ? (parts[0], parts[1], index + 1)
            : split(index) ?? whole(index).flatMap({ number in Int(exactly: NSDecimalNumber(decimal: number.value)).map { ($0, 0, number.next) } }), (0..<24).contains(number.0), (0..<60).contains(number.1) else { return nil }
        let end = next(number.2) == "o'clock" ? number.2 + 1 : afterHalfOfDay(number.2), open = number.0 * 60 + number.1
        // "The 06:50 ferry" is on the 24-hour clock.
        let isPadded = text.hasPrefix("0") && parts.count == 2 && end == number.2 && part(end) == nil && partBefore(index) == nil
        let minutes = half((1...12).contains(number.0) && !isPadded ? [open, (open + 720) % 1440] : [open], next(number.2) == "o'clock" ? end : number.2)
        // "£8.00", "4.25%", "a mile in 7:30".
        if sign(index - 1) != nil || isPercent(end) || clocked(index) != nil || (text.contains(":") && end == number.2 && link == "in") { return nil }
        let isRun = ["to", "or"].contains(next(end)) || (next(end) == "and" && link == "between") || isJoined(index, end)
        if end == number.2, !text.contains(":") {
            // "At 2 of your shops", "from 9 each", "8 by 6", "2-3 hundred", "nights: 3", "a 1-2-1", "a 2-2 draw".
            let isWhole = parts.count != 2, isRate = isEach(end, isPair: !isWhole) && !(isWhole && link == "at" && next(end) != "each")
            if next(end) == "of" || isRate || shared(index) != nil || isCoded(index, end, Decimal(number.0)) || (subject(index, end).map { $0.isListed && $0.names != ["time"] } == true) { return nil }
            if link == "by", isNumber(index - 2) || unit(index - 2) != nil { return nil }
            // "Ages 8-11", "serves 4 to 6", "a scale of 1 to 10", "won by 3 to 1".
            let first = isRun && !["from", "between"].contains(link) ? tokens[index].gap == .hyphen ? index - 1 : ["to", "or", "–", "-"].contains(index > 0 ? tokens[index - 1].text : "") ? index - 2 : index : index
            if isRun, first > 0, tokens[first].gap == .space, word(first - 1) == "of" || (word(first - 1) == "by" && word(first + 1) == "to") || (canBeMany(first - 1) && unit(first - 1) == nil && !isDay(first - 1) && weekday(first - 1, isMany: true) == nil) { return nil }
            if next(end) == "by", isNumber(end + 1) { return nil }
            if tokens.indices.contains(end), tokens[end].gap == .hyphen, whole(end)?.value == Decimal(number.0) { return nil }
            // "On 12.12" is a day, and "at 18" how warm it is.
            if parts.count == 2 ? link == "on" : number.0 > 12 && !isRun { return nil }
            // "At 11 The Green."
            if tokens.indices.contains(end), tokens[end].gap == .space, names.contains(end), let name = word(end), name != "i", !name.hasPrefix("i'"), !isDay(end), month(end) == nil { return nil }
        }
        if end != number.2 || text.contains(":") || (parts.count == 2 && isLinked) || text.hasSuffix(".00") { return (minutes, number.0, true, end) }
        // "£6", "6%", "6/12", "6th".
        func isMark(_ at: Int) -> Bool { sign(at) != nil || (tokens.indices.contains(at) && ["/", "%", "#"].contains(tokens[at].text)) }
        // "The 7.30 train", and not "the 7.30 metres".
        let isNamed = parts.count == 2 && number.1 % 5 == 0 && isNoun(end) && unit(end) == nil && classes[index - 1] == .determiner
        if isMark(index - 1) || isMark(end) || (isCounting(end) && !isNamed) { return nil }
        // "6 to 8 people", "between 6 and 8 people": each counts them.
        let range = next(end), isRange = range == "to" || range == "or" || (range == "and" && link == "between"), other = isRange ? end + 1 : end
        if isRange || (tokens.indices.contains(other) && tokens[other].gap == .hyphen), let last = whole(other), isCounting(last.next) || next(last.next) == "of" { return nil }
        // "5 in the morning", and not "a table for 4 in the evening", which may be either.
        let isPart = ["in", "at"].contains(next(end)) && part(end) != nil && link != "for"
        if !isLinked, !isNamed, !isPart, parts.count != 2 {
            // "Lane 4", "a table for 4 tonight" and "we need 5" say no time: a number alone has a day beside it, or another number that it runs to or from, or
            // stands by itself ("dinner, 6 if you can", "around 8"), and names nothing.
            // "My son turns 7 on Friday" and "10 should be enough" say none either.
            let isAlone = index == 0 ? next(end) == nil : tokens[index].gap == .other || ["about", "around"].contains(link)
            guard link != "for", isRun || classes[index - 1] != .verb, isRun || isAlone || isDay(index - 1) || part(end) != nil || isDay(next(end) == "on" ? end + 1 : end),
                  isRun || index == 0 || tokens[index].gap != .space || classes[index - 1] != .noun || isDay(index - 1) else { return nil }
            // "A party of 6 on Friday", "all 7 tomorrow", "only 3 tonight", "about 9 altogether".
            if !isRun, !isAlone, !isDay(index - 1), [.determiner, .adjective, .preposition, .conjunction, .pronoun].contains(classes[index - 1]) || ["only", "just"].contains(link) { return nil }
            if ["altogether", "total"].contains(next(end)) || (next(end) == "in" && ["total", "all"].contains(next(end + 1))) { return nil }
        }
        // "It was 14.20 last time", "a fare of 4.20 each way", "under 1.40 wide".
        if parts.count == 2, number.1 % 15 != 0, !isLinked, !isNamed, !isPart, !isRun, !isDay(end), index > 0, tokens[index].gap == .space, ["is", "was", "be", "of", "under", "over"].contains(link) || tokens[index - 1].text.hasSuffix("'s") { return nil }
        return (minutes, number.0, isLinked || isNamed || isPart, end)
    }

    /// An hour and its minutes with a space between them, said as a time: "at 7 30", "9 40 am".
    private func split(_ index: Int) -> (Int, Int, Int)? {
        guard tokens.count > index + 1, tokens[index + 1].gap == .space, tokens[index].text.count < 3, tokens[index + 1].text.count == 2, let hour = Int(tokens[index].text), let minute = Int(tokens[index + 1].text), minute < 60 else { return nil }
        // "Court 2 11 am", "book 3 10 am slots" and "dinner at 7 15 in total" are two numbers.
        let isLinked = Self.links.contains(word(index - 1)), isPlaced = index == 0 || tokens[index].gap != .space || isLinked || word(index - 1) == "for" || isDay(index - 1), after = next(index + 2)
        if isTimed(index + 2) || part(index + 2) != nil { return isPlaced ? (hour, minute, index + 2) : nil }
        let isOther = isCounting(index + 2) || ["of", "a", "an", "including"].contains(after) || after.map(Self.limits.contains) == true || (after == "in" && ["total", "all"].contains(next(index + 3)))
        return isLinked && minute % 5 == 0 && !isOther ? (hour, minute, index + 2) : nil
    }

    /// Whether what's at `index` makes the number before it a price or a rate: "9 each", "12 a month", and after a number in two parts "six fifty a glass".
    private func isEach(_ index: Int, isPair: Bool) -> Bool {
        // "At 9 each Monday" is a time.
        if ["each", "apiece", "per"].contains(next(index)) { return !isDay(index + 1) && (next(index) != "each" || unit(index + 1) == nil) }
        guard ["a", "an"].contains(next(index)) else { return false }
        return unit(index + 1) != nil || next(index + 1) == "night" || (isPair && isNoun(index + 1) && !["for", "with", "on", "in", "at", "by"].contains(next(index + 2)))
    }

    /// Whether the number from `index` up to `end` stands in a run of two: "6-8", "between 6 and 9", "7 or 8".
    private func isJoined(_ index: Int, _ end: Int) -> Bool {
        func isLink(_ at: Int) -> Bool { tokens.indices.contains(at) && ["to", "until", "till", "or", "–", "—", "-"].contains(tokens[at].text) }
        /// Whether a time may end at `at`: "the heating to 20" runs from none.
        func isTime(_ at: Int) -> Bool { isNumber(at) || isDay(at) || (tokens.indices.contains(at) && (["am", "pm", "m", ".", "o'clock"].contains(tokens[at].text) || tokens[at].text.contains(":") || Self.named[tokens[at].text] != nil)) }
        return tokens[index].gap == .hyphen || (isLink(index - 1) && isTime(index - 2)) || ((Self.maybe.contains(word(index - 1)) || word(index - 1) == "or") && index > 2 && tokens[index - 2].text == "," && time(index - 3)?.isTimed == true) || isLink(end) || (word(index - 1) == "and" && (3...6).contains { word(index - $0) == "between" }) || (tokens.indices.contains(end) && tokens[end].gap == .hyphen && isNumber(end))
    }

    /// `minutes` on the half of the day said at `index`, "am", "pm" or "noon", or as they are when none is.
    func half(_ minutes: Set<Int>, _ index: Int) -> Set<Int> {
        if let named = next(index).flatMap({ Self.named[$0] }), minutes.contains(named) { return [named] }
        guard afterHalfOfDay(index) == index else { return minutes.filter { ($0 >= 720) == tokens[index].text.hasPrefix("p") } }
        return part(index).map { within(minutes, $0) } ?? minutes
    }

    private func within(_ minutes: Set<Int>, _ part: String) -> Set<Int> {
        let within = minutes.filter { minute in part == "morning" ? minute < 720 : part == "night" ? minute >= 1080 || minute < 360 : minute >= 720 || (part == "tonight" && minute < 60) }
        return within.isEmpty ? minutes : within
    }

    /// `minutes` on the half of the day said before the clock time at `index`: "tonight at 8", "Saturday evening from 6 to 9".
    func halfBefore(_ minutes: Set<Int>, _ index: Int) -> Set<Int> {
        minutes.count == 2 ? partBefore(index).map { within(minutes, $0) } ?? minutes : minutes
    }

    private func partBefore(_ index: Int) -> String? {
        var at = index - 1
        while at >= 0, at > index - 6 {
            // "For one night, Friday at 3."
            if let part = word(at), Self.parts.contains(part) { return part == "night" && (isNumber(at - 1) || isOne(word(at - 1))) ? nil : part }
            guard tokens[at].text == "," || ["at", "from", "between", "about", "around", "by", "the"].contains(word(at)) || isDay(at) else { return nil }
            at -= 1
        }
        return nil
    }

    /// `minutes` moved by a length that "before" or "after" joins to the clock time at `index`: "an hour before midnight". Nil where it's no one length: "a few minutes after 8".
    func moved(_ minutes: Set<Int>, _ index: Int, by length: (from: Int, to: Int, minutes: Int)?) -> Set<Int>? {
        // "An hour later than the 4.15", "15 minutes earlier than our usual 6.30".
        let than = (1...4).lazy.map { index - $0 }.first { word($0) == "than" || word($0) == nil || ![.determiner, .adjective, .pronoun].contains(classes[$0]) }
        if let than, word(than) == "than", let side = word(than - 1), ["later", "earlier", "sooner"].contains(side), unit(than - 2) != nil || word(than - 2) == "so" || Self.somewhat.contains(word(than - 2)) {
            if let by = unit(than - 2), by.unit.kind != .time { return minutes }
            guard let length, length.to == than - 1 else { return nil }
            return Set(minutes.map { ($0 + (side != "later" ? 1440 - length.minutes % 1440 : length.minutes)) % 1440 })
        }
        guard let link = word(index - 1), ["before", "after", "past"].contains(link) else { return minutes }
        if let length, length.to == index - 1 {
            // "Parking for two hours after 6 pm", and "we need an hour before noon", which may be either.
            if word(length.from - 1) == "for" { return minutes }
            return word(length.from - 1) == "of" || classes[length.from - 1] == .verb ? nil : Set(minutes.map { ($0 + (link == "before" ? 1440 - length.minutes % 1440 : length.minutes)) % 1440 })
        }
        return unit(index - 2)?.unit.kind == .time || ["while", "moment"].contains(word(index - 2)) ? nil : minutes
    }

    /// Whether something ends at the clock time at `index`: "until 5", "to noon".
    func isEnd(_ index: Int) -> Bool { ["to", "until", "till", "by", "before"].contains(word(index - 1)) }

    private static let parts: Set = ["morning", "afternoon", "evening", "night", "tonight"]

    /// The part of the day that a clock time before `index` is in, with nothing but a day between them: "in the evening", "at night",
    /// "tomorrow morning", "on Friday evening".
    private func part(_ index: Int) -> String? {
        var at = index
        while at < index + 4, let word = next(at) {
            if Self.parts.contains(word) { return word }
            guard ["in", "the", "at", "on", "this"].contains(word) || isDay(at) else { return nil }
            at += 1
        }
        return nil
    }

    /// The currency's sign at `index`.
    func sign(_ index: Int) -> String? {
        guard tokens.indices.contains(index), tokens[index].text.unicodeScalars.first?.properties.generalCategory == .currencySymbol else { return nil }
        return tokens[index].text
    }

    /// The sign of the money that runs to the number at `index`: "£2 to 3k".
    func signBefore(_ index: Int) -> String? {
        guard index > 1 else { return nil }
        if tokens[index].gap == .hyphen { return sign(index - 2) }
        return ["to", "or", "and", "-", "–"].contains(tokens[index - 1].text) && tokens[index - 2].number != nil ? sign(index - 3) : nil
    }

    /// Whether the number before `index` counts what's there, a noun, a unit or letters written onto it, and is no hour.
    private func isCounting(_ index: Int) -> Bool { !isTimed(index) && (isNoun(index) || unit(index) != nil || (word(index) != nil && tokens[index].gap == .none)) }

    /// The same, and not for a time in words before a single thing, which it says the time of: "the half nine show", "a quarter to five appointment".
    private func isCountingMany(_ index: Int) -> Bool { isCounting(index) && !(tokens[index].gap == .space && unit(index) == nil && currency(index) == nil && isNoun(index) && !nouns(index).contains(where: canBeMany)) }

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
            return text == "," || ["on", "in", "at", "the", "of", "this", "next", "th", "st", "nd", "rd", "starting", "beginning"].contains(text) || tokens[at].number.map { (1...31).contains($0) } == true || isDay(at) || month(at) != nil
        }
    }

    /// Whether nothing but "or" is between `index` and `end`.
    func isOr(_ index: Int, _ end: Int) -> Bool { (end == index + 1 && next(index) == "or") || (end > index && end <= index + 2 && (Self.maybe.contains(word(end - 1)) || (end == index + 2 && word(end - 1) == "or")) && (end == index + 1 || tokens[index].text == "," || word(index) == "or")) }

    /// Whether the clock time from `start` up to `index` runs to the one at `end`: "nine to five", "from nine in the morning till noon", "6-8 pm", "between 6 and 9".
    func isRange(_ start: Int, _ index: Int, _ end: Int) -> Bool {
        if index == end { return tokens[end].gap == .hyphen }
        return ["to", "until", "till"].contains { follows(index, $0, end) } || (word(start - 1) == "between" && follows(index, "and", end))
            || (index == end - 1 && ["-", "–", "—"].contains(tokens[index].text))
    }

    /// Whether the clock time before `index` is tomorrow's and the one it runs from another day's: "8 tonight to 9 tomorrow".
    func isTomorrow(_ index: Int, from start: Int, to end: Int) -> Bool {
        next(index) == Grounding.named(dayAhead: 1).first && (start..<max(start, end)).contains { isDay($0) && word($0) != word(index) }
    }

    /// `minutes` in the part of the next day said at `index`, "the next morning", or all of it, "the following day" (`isDay`). Nil where none is said.
    func onNextDay(_ minutes: Set<Int>, _ index: Int) -> (minutes: Set<Int>, isDay: Bool)? {
        let at = next(index) == "the" ? index + 1 : index
        guard [Self.near.next, "following"].contains(next(at)), let part = next(at + 1), part == "day" || Self.parts.contains(part) else { return nil }
        return part == "day" ? (minutes, true) : (within(minutes, part), false)
    }

    /// Whether a length from `length` up to `end` is all that a start before `index` has: "from 7 pm, five and a half hours in all".
    func isInAll(_ index: Int, _ length: Int, _ end: Int) -> Bool {
        length == index + 1 && tokens[index].text == "," && (["all", "total"].contains(next(end + 1)) && next(end) == "in" || ["altogether", "long"].contains(next(end)))
    }

    // MARK: - Days

    /// A day the words beside its name move, or none where they move it to one they don't settle.
    func day(_ index: Int) -> Phrase? {
        func after(_ days: Int, _ date: Date) -> Date { calendar.date(byAdding: .day, value: days, to: date)! }
        func last(_ weekday: Int) -> Date { after(-((calendar.component(.weekday, from: today) - weekday + 6) % 7 + 1), today) }
        if let days = pointed(index) { return Phrase(value: .days(days), next: index + 1) }
        // "On Black Friday" is one day of the year, and "in the sun", "two sun hats", "getting wed" and "we sat" are none.
        if let weekday = weekday(index), ![Self.near.last, Self.near.this, Self.near.next].contains(word(index - 1)) {
            let isShort = word(index) != days.weekdaySymbols[weekday - 1].lowercased(), before = classes[index - 1]
            if (names.contains(index - 1) && before == .adjective) || (isShort && (before == .determiner || ([.verb, .pronoun].contains(before) && classes[index] == .verb) || (isNumber(index - 1) && next(index + 1)?.hasSuffix("s") == true)) && !isNumber(index + 1)) { return Phrase(value: .days([]), next: index + 1) }
        }
        if let weekday = weekday(index) {
            // "The Saturday before last", "the Sunday just gone".
            if next(index + 1) == "before", next(index + 2) == Self.near.last { return Phrase(value: .days([after(-7, last(weekday))]), next: index + 3) }
            if next(index + 1) == "gone" || (next(index + 1) == "just" && next(index + 2) == "gone") { return Phrase(value: .days([last(weekday)]), next: next(index + 1) == "gone" ? index + 2 : index + 3) }
        }
        if word(index) == "past", word(index - 1) == Self.near.this, let weekday = weekday(index + 1) { return Phrase(value: .days([last(weekday)]), next: index + 2) }
        // "The Tuesday after the 14th", "the night before the 19th", "a few days after the 14th": which day isn't read, and it isn't the 14th.
        if next(index + 1) == "before" || next(index + 1) == "after", let end = dayEnd(index + 2),
           weekday(index) != nil || (["the", "few", "of", "a"].contains(word(index - 1)) && (unit(index)?.unit.kind == .days || Self.parts.contains(word(index) ?? ""))) { return Phrase(value: .days([]), next: end) }
        // "See you week on Monday."
        if let unit = unit(index), unit.unit.kind == .days, unit.unit.size > 1, !tokens[index].text.hasSuffix("s"), next(index + 1) == "on", weekday(index + 2) != nil, let base = base(index + 2), let days = Int("\(unit.unit.size)"),
           index == 0 || ![.determiner, .adjective, .noun, .number, .preposition].contains(classes[index - 1]), !isNumber(index - 1), ![Self.near.this, Self.near.next, Self.near.last, "a", "per", "each", "every", "the"].contains(word(index - 1)) {
            return Phrase(value: .days([after(days, base.day)]), next: base.next)
        }
        // "A month today", "six months from tomorrow".
        if let start = isOne(word(index)) ? (value: Decimal(1), next: index + 1) : whole(index), !isRepeated(index), let unit = unit(start.next), unit.unit.kind == .months, let at = Optional(next(unit.next) == "from" && word(index - 1) != "for" ? unit.next + 1 : unit.next), weekday(at) == nil, let base = base(at),
           let months = Int(exactly: NSDecimalNumber(decimal: start.value * unit.unit.size)), let day = calendar.date(byAdding: .month, value: months, to: base.day) { return Phrase(value: .days([day]), next: base.next) }
        // "A week on Saturday", "two weeks from Monday", "the day after tomorrow", "a week tomorrow".
        // "Three lessons a week on Saturday" may be how often: the day isn't settled.
        if let length = length(index) {
            let isOften = ["a", "an"].contains(word(index)) && isRate(index) && !isNumber(index - 1)
            // "At least two weeks from Monday" is how long, and so may "I need two days from Saturday" be, and "two days from Saturday to Monday"; "every two weeks on Monday" is how often.
            let before = word(index - 1), isOwn = ["the", "day"].contains(word(index))
            let isLong = !isOwn && index > 0 && (["for", "to", "or", "of", "least", "most", "than"].contains(before) || classes[index - 1] == .verb || tokens[index].gap == .other || tokens[index - 1].text == ","), isEvery = before == "every" || before == "each"
            func isRange(_ next: Int) -> Bool { ["to", "until", "till"].contains(word(next)) || (tokens.indices.contains(next) && ["–", "—", "-"].contains(tokens[next].text)) }
            // "A week last Friday", "a week ago today", "one week on from Saturday".
            if next(length.next) == Self.near.last, let weekday = weekday(length.next + 1) { return Phrase(value: .days([after(-length.days, last(weekday))]), next: length.next + 2) }
            if next(length.next) == "ago", weekday(length.next + 1) == nil, let base = base(length.next + 1) { return Phrase(value: .days([after(-length.days, base.day)]), next: base.next) }
            let from = next(length.next) == "on" && next(length.next + 1) == "from" ? length.next + 1 : length.next
            let link = next(from), at = ["this", "the"].contains(next(from + 1)) ? from + 2 : from + 1
            let isWeeks = length.days % 7 == 0
            // "A week from the 15th": which day isn't read here, and it isn't the 15th.
            if let link, ["from", "after", "before"].contains(link), !isLong, !isEvery, tokens.indices.contains(at + 1), tokens[at].number != nil, Self.suffixes.contains(next(at + 1)) { return Phrase(value: .days([]), next: at + 2) }
            if let link, (link == "on" && isWeeks) || (["from", "after"].contains(link) && !isLong) || link == "before", !isEvery, let base = base(at), !isRange(base.next), !(next(base.next) ?? "").hasSuffix("ings") {
                return Phrase(value: .days(isOften ? [] : [after(link == "before" ? -length.days : length.days, base.day)]), next: base.next)
            }
            if isWeeks, !isEvery, let base = base(length.next), base.day > today || word(length.next) == Grounding.named(dayAhead: 0).first, weekday(length.next) == nil || word(index - 1) != "for" {
                return Phrase(value: .days(isOften ? [] : [after(length.days, base.day)]), next: base.next)
            }
        }
        if weekday(index) != nil, let dated = dated(index) { return Phrase(value: .days(dated.days), next: dated.next) }
        // "The week after next, on Thursday."
        if let weekday = weekday(index), tokens.indices.contains(where: { word($0) == "week" && next($0 + 1) == "after" && next($0 + 2) == Self.near.next }) {
            let now = calendar.component(.weekday, from: today)
            return Phrase(value: .days([1, 2].map { first in after(14 + (weekday - first + 7) % 7 - (now - first + 7) % 7, today) }), next: index + 1)
        }
        // "This Saturday", which may be this week's that's gone; "Friday next week", its week starting on a Sunday or a Monday.
        if word(index) == Self.near.this, next(index + 1) != "coming", let weekday = weekday(index + 1), dated(index + 1) == nil, !["week", "fortnight"].contains(next(index + 2)) {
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
        // "This coming Saturday", "the 5th of next month".
        if word(index) == "coming", let base = base(index + 1), weekday(index + 1) != nil { return Phrase(value: .days([base.day]), next: base.next) }
        if let nth = tokens[index].number.flatMap({ Int(exactly: NSDecimalNumber(decimal: $0)) }), Self.suffixes.contains(next(index + 1)), next(index + 2) == "of", next(index + 4) == "month",
           let ahead = next(index + 3) == Self.near.this ? 0 : next(index + 3) == Self.near.next ? 1 : nil {
            var parts = calendar.dateComponents([.year, .month], from: calendar.date(byAdding: .month, value: ahead, to: calendar.dateInterval(of: .month, for: today)!.start)!)
            parts.day = nth
            return Phrase(value: .days([calendar.date(from: parts)].compactMap(\.self).filter { calendar.component(.day, from: $0) == nth }), next: index + 5)
        }
        // "Last Saturday", and not the last one of something, nor somebody's last.
        if word(index) == Self.near.last, ![.determiner, .pronoun].contains(classes[index - 1]), let weekday = weekday(index + 1), !["of", "in"].contains(next(index + 2)) {
            return Phrase(value: .days([last(weekday)]), next: index + 2)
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
        // "The first Monday in the new year", "the last Friday of term" have none here.
        return Phrase(value: .days(months.compactMap { month in
            calendar.date(from: DateComponents(year: month.year, month: month.month, weekday: weekday, weekdayOrdinal: nth)).flatMap { calendar.component(.month, from: $0) == month.month ? $0 : nil }
        }), next: months.isEmpty ? name + 1 : end)
    }

    /// A day in digits with points or hyphens, "19.12.26", "19-12-2026": none where it reads two ways.
    private func pointed(_ index: Int) -> [Date]? {
        let parts = tokens[index].text.split { $0 == "." || $0 == "-" }.compactMap { Int($0) }
        guard parts.count == 3, parts[0] < 100, tokens[index].text.first?.isNumber == true else { return nil }
        let year = parts[2] < 100 ? 2000 + parts[2] : parts[2], ways = Set([[parts[0], parts[1]], [parts[1], parts[0]]].filter { (1...31).contains($0[0]) && (1...12).contains($0[1]) })
        return ways.count == 1 ? ways.compactMap { calendar.date(from: DateComponents(year: year, month: $0[1], day: $0[0])) } : []
    }

    /// The token after a day at `index` that another is said by: "the 14th", "last", "Christmas". Nil for a clock time or anything else.
    private func dayEnd(_ index: Int) -> Int? {
        let at = word(index) == "the" ? index + 1 : index
        guard tokens.indices.contains(at) else { return nil }
        if tokens[at].number != nil {
            guard Self.suffixes.contains(next(at + 1)) else { return month(at + 1) == nil ? nil : at + 2 }
            let of = next(at + 2) == "of" ? at + 3 : at + 2
            return month(of) == nil ? at + 2 : of + 1
        }
        if let base = base(at) { return base.next }
        if month(at) != nil { return tokens.indices.contains(at + 1) && tokens[at + 1].number != nil ? at + 2 : at + 1 }
        return word(at) == Self.near.last || (names.contains(at) && classes[at] == .noun) ? at + 1 : nil
    }

    /// The days that the weekday at `index` may be by the date beside it, and the token after what says it: the 18th for "Friday the 18th", "Friday 18
    /// December", "18 December, Friday" and "Friday 18"; none of them when that date is another weekday's or is read elsewhere, and nil when there's no date.
    private func dated(_ index: Int) -> (days: [Date], next: Int)? {
        func skip(_ at: Int, _ step: Int) -> Int { tokens.indices.contains(at) && ([",", "("].contains(tokens[at].text) || word(at) == "the") ? skip(at + step, step) : at }
        func day(_ at: Int) -> Int? { tokens.indices.contains(at) ? tokens[at].number.flatMap { Int(exactly: NSDecimalNumber(decimal: $0)) }.flatMap { (1...31).contains($0) ? $0 : nil } : nil }
        guard let weekday = weekday(index) else { return nil }
        func dates(_ day: Int, _ month: Int?) -> [Date] {
            (month == nil ? -6...62 : -180...366).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }.filter { date in
                let parts = calendar.dateComponents([.month, .day, .weekday], from: date)
                return parts.day == day && parts.weekday == weekday && (month == nil || parts.month == month)
            }
        }
        let next = skip(index + 1, 1), last = skip(index - 1, -1)
        if let number = day(next) {
            let isNth = Self.suffixes.contains(word(next + 1)), at = isNth ? next + 2 : next + 1
            if let month = month(word(at) == "of" ? at + 1 : at) { return (dates(number, month), index + 1) }
            if isNth { return (dates(number, nil), next + 2) }
            if tokens.indices.contains(next + 2), tokens[next + 1].text == "/" { return ([], index + 1) }
            // "Thursday 17", and "Friday 11 at 3 pm", whose 11 is no time.
            let later = tokens.indices.contains(next + 1) && tokens[next + 1].text == "," || word(next + 1) == "at" ? next + 2 : next + 1
            let isTimedLater = later == next + 2 && tokens.indices.contains(later) && time(later)?.isTimed == true, days = dates(number, nil)
            if next == index + 1, tokens[next].gap == .space, number > 12 || isTimedLater, !days.isEmpty, !isCounting(next + 1), !isTimed(next + 1), !isJoined(next, next + 1), self.next(next + 1) != "of" { return (days, next + 1) }
        } else if let month = month(next), let number = day(next + 1), !isCounting(next + 2) || Self.suffixes.contains(word(next + 2)) {
            return (dates(number, month), index + 1)
        } else if tokens.indices.contains(next), tokens[next].text.count == 10, tokens[next].text.contains("-") {
            return ([], index + 1)
        }
        guard let month = month(last) else { return nil }
        let at = word(last - 1) == "of" ? last - 2 : last - 1
        return day(Self.suffixes.contains(word(at)) ? at - 1 : at).map { (dates($0, month), index + 1) }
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
        if word(index) == "day", word(index - 1) != "any", next(index + 1) == "after" || next(index + 1) == "before" { return (1, index + 1) }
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

    /// The weekday, 1 for Sunday, that the word at `index` names, whole or cut short to three letters or more, or many of them: "Tuesdays".
    private func weekday(_ index: Int, isMany: Bool = false) -> Int? {
        word(index).flatMap { word in days.weekdaySymbols.firstIndex { Grounding.isName(isMany ? String(word.dropLast()) : word, of: $0) } }.map { $0 + 1 }
    }

    private func month(_ index: Int) -> Int? { isVerb(index) ? nil : named(index) }

    /// Whether a month's name at `index` is a verb here: "we may need 12".
    func isVerb(_ index: Int) -> Bool {
        classes[index] == .verb && named(index) != nil && !isNumber(index - 1) && !isNumber(index + 1) && !Self.suffixes.contains(word(index - 1)) && !["of", "in"].contains(word(index - 1))
    }

    /// Whether the ordinal at `index` only tells one thing from the others: "an 18th birthday", "the 10th floor", "14th Street".
    func isOrdinal(_ index: Int) -> Bool {
        guard tokens[index].number != nil, Self.suffixes.contains(next(index + 1)), let name = next(index + 2) else { return false }
        // "My 4th driving lesson", whose "driving" the tagger takes for a verb.
        let isOwn = ["my", "our", "your", "his", "her", "their"].contains(word(index - 1))
        return (isNoun(index + 2) || isOwn) && month(index + 2) == nil && !["please", "pls", "thanks", "thx"].contains(name)
    }

    private func named(_ index: Int) -> Int? {
        word(index).flatMap { word in days.monthSymbols.firstIndex { Grounding.isName(word, of: $0) } }.map { $0 + 1 }
    }

    /// Whether the word at `index` is a day's: its name, today's, or a part of one.
    private func isDay(_ index: Int) -> Bool {
        guard let word = word(index) else { return false }
        return weekday(index) != nil || word == "tonight" || (-1...1).contains { Grounding.named(dayAhead: $0).first == word } || Grounding.dayParts.contains(word)
    }

    /// "Last", "this" and "next", from the formatter's last, this and next week.
    static let near: (last: String?, this: String?, next: String?) = {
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
            case .noun: return next(at).map { $0.count > 1 && !Self.limits.contains($0) } == true
            case .adjective: at += 1
            default: return false
            }
        }
        return false
    }

    /// Those words and what follows them, up to a number or a word that joins: "bread rolls" of "10 bread rolls for 8 people".
    func counted(_ index: Int) -> [String] {
        if isPercent(index) { return ["%"] }
        if next(index) == "night" { return ["night"] }
        guard isNoun(index) else { return [] }
        return (index..<index + 5).prefix { at in
            next(at) != nil && whole(at) == nil && !isDay(at) && !["instead", "rather"].contains(next(at)) && classes[at].map { ![.determiner, .preposition, .conjunction, .pronoun].contains($0) } != false
        }.compactMap { next($0) }
    }

    /// The nouns among those words, as long as nothing but what describes them is between them. The tagger takes some for verbs: "winter swim passes", "bread rolls".
    private func nouns(_ index: Int) -> [Int] {
        let last = index + counted(index).count - 1
        return (index..<index + 6).prefix { at in
            next(at) != nil && !isDay(at) && ([.noun, .adjective].contains(classes[at]) || (classes[at] == .verb && at <= last && (at == last ? tokens[at].text.hasSuffix("s") : lemmas[at] == word(at))))
        }.filter { classes[$0] != .adjective }
    }

    /// Whether the noun at `index` may be of more than one, and whether it can only be: "tickets", "people".
    private func canBeMany(_ index: Int) -> Bool {
        let name = tokens[index].text
        return isMany(index) || (name.hasSuffix("s") && !name.hasSuffix("ss")) || ["sheep", "fish", "deer"].contains(name)
    }

    private func isMany(_ index: Int) -> Bool { word(index) == "people" || lemmas[index].map { $0 != word(index) } == true }

    /// Each token's word class, by the system's tagger, and the form that a dictionary has it in.
    private lazy var classes: [Int: NLTag] = tags(.lexicalClass).merging(tokens.indices.filter { tokens[$0].text == "and" }.map { ($0, NLTag.conjunction) }) { $1 }
    private lazy var lemmas: [Int: String] = tags(.lemma).mapValues { $0.rawValue.lowercased() }

    private func tags(_ scheme: NLTagScheme) -> [Int: NLTag] {
        let tagger = NLTagger(tagSchemes: [scheme])
        tagger.string = text
        tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
        return Dictionary(uniqueKeysWithValues: tokens.indices.filter { tokens[$0].isWord }.compactMap { index in
            tagger.tag(at: tokens[index].range.lowerBound, unit: .word, scheme: scheme).0.map { (index, $0) }
        })
    }
}

extension Said {
    /// The world's currencies by what the system calls them in the language, whole and by the last words alone:
    /// "canadian dollar" is one, "dollar" twenty.
    static let codes = Set(Locale.commonISOCurrencyCodes)
    /// Those whose sign has letters of its own, by it: "a$".
    static let signs: [String: Set<String>] = Dictionary(grouping: codes) { Grounding.folded(Grounding.symbol($0)) }.mapValues(Set.init)
    static let currencies: [String: Set<String>] = {
        let locale = Locale(identifier: "en_US")
        var names: [String: Set<String>] = [:]
        for code in Locale.commonISOCurrencyCodes {
            let words = locale.localizedString(forCurrencyCode: code).map { Grounding.words(Grounding.folded($0)) } ?? []
            for start in words.indices { names[words[start...].joined(separator: " "), default: []].insert(code) }
        }
        // What people call them.
        (names["quid"], names["buck"]) = (["GBP"], ["USD"])
        return names
    }()
}

extension Said.Unit {
    /// The unit a formatter's name, short form or symbol stands for, as one or as many.
    static func named(_ name: String) -> Said.Unit? {
        let name = Grounding.folded(name)
        // "2 yrs", and not "the six has".
        return names[name] ?? (name.count > 2 && name.hasSuffix("s") && name != "has" ? names[String(name.dropLast())] : nil)
    }

    private static let names: [String: Said.Unit] = {
        var names: [String: Said.Unit] = [:]
        let measured: [(Kind, [Dimension])] = [
            (.length, [UnitLength.kilometers, UnitLength.meters, UnitLength.centimeters, UnitLength.millimeters, UnitLength.miles, UnitLength.yards, UnitLength.feet, UnitLength.inches]),
            (.area, [UnitArea.squareKilometers, UnitArea.squareMeters, UnitArea.squareCentimeters, UnitArea.squareMiles, UnitArea.squareYards, UnitArea.squareFeet, UnitArea.squareInches, UnitArea.acres, UnitArea.hectares]),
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
        (names["fortnight"], names["decade"], names["century"], names["centurie"]) = (Said.Unit(kind: .days, size: 14), Said.Unit(kind: .months, size: 120), Said.Unit(kind: .months, size: 1200), Said.Unit(kind: .months, size: 1200))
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
