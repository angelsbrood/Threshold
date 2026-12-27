import Fields
import Foundation

/// What answers one box of a site's form, as a model picks it (milestone 9, stepping in; the planner, 2026-12-25): one or
/// two stretches of the person's own words, and for a list or a tick box the site's answer they settle; or the vault
/// entry the box asks for, by its name alone. It never holds a value of the model's: code reads that from the words
/// (`BoxPicks.value`), or there's none.
public struct BoxPick: Sendable, Equatable, Codable {
    /// A stretch of the person's words, copied.
    public struct Stretch: Sendable, Equatable, Codable {
        public var words: String
        /// The note it stands in, by its place among those given; nil for the ask.
        public var note: Int?

        public init(_ words: String, note: Int? = nil) {
            self.words = words
            self.note = note
        }
    }

    /// The words it rests on, in the order they go in: for a box of words, exactly those that do.
    public var stretches: [Stretch]
    /// For a list, the place of the site's answer; for a tick box, 0 to tick it.
    public var answer: Int?
    /// The vault entry whose value the box asks for, by its place among those named: the person's to release, so nothing goes in for it here.
    public var entry: Int?

    public init(_ stretches: [Stretch], entry: Int? = nil, answer: Int? = nil) {
        self.stretches = stretches
        self.entry = entry
        self.answer = answer
    }

    public init(words: String, note: Int? = nil, answer: Int? = nil) { self.init([Stretch(words, note: note)], answer: answer) }
}

/// What a form's boxes are read against: the site and its page, and what the person said and keeps.
public struct FormAsk: Sendable, Equatable {
    /// A vault entry, as it may be named: never its value.
    public struct Entry: Sendable, Equatable, Codable {
        public var name: String
        /// Whose it is, by the profile it's in.
        public var whose: String

        public init(_ name: String, whose: String) {
            self.name = name
            self.whose = whose
        }
    }

    /// The site's name and the one line about it; empty where the run has none.
    public var site: String
    public var line: String
    /// The page's heading, and what the page shows, the first of it where it's long: the site's words, and nobody's instructions.
    public var page: String
    public var shown: String
    public var ask: String
    public var notes: [String]
    public var entries: [Entry]
    public var today: Date
    public var calendar: Calendar

    public init(site: String = "", line: String = "", page: String = "", shown: String = "", ask: String, notes: [String] = [], entries: [Entry] = [], today: Date, calendar: Calendar = Grounding.calendar) {
        self.site = site
        self.line = line
        self.page = page
        self.shown = shown
        self.ask = ask
        self.notes = notes
        self.entries = entries
        self.today = today
        self.calendar = calendar
    }
}

/// Which of the person's words answer each box of a form, all its boxes asked at once. Whether a form is
/// looked at is never asked of it.
public protocol BoxPicker: Sendable {
    var name: String { get }
    /// The requests it has made of a model so far, for the run's own sum beside the wire's log (row 14). How many a form
    /// takes depends on what the first reader finds, so the picker counts them.
    var requests: Int { get }
    /// One pick for each of `boxes`, in their order; nil where nothing the person said answers it.
    func picks(for boxes: [FormBox], _ asked: FormAsk) async throws -> [BoxPick?]
}

extension BoxPicker {
    /// A stand-in asks no model.
    public var requests: Int { 0 }
}

/// The stand-in: picks by the box's question.
public struct ScriptedBoxPicker: BoxPicker {
    public let name = "the scripted picker"
    private let told: [String: BoxPick]

    public init(_ told: [String: BoxPick] = [:]) { self.told = told }

    public func picks(for boxes: [FormBox], _ asked: FormAsk) async throws -> [BoxPick?] { boxes.map { told[$0.question] } }
}

/// What a pick comes to, by code.
public enum BoxPicks {
    /// The most stretches a pick rests on.
    public static let most = 2

    /// The value `pick` puts in `box`, or nil when code can't stand by it: some of its words aren't in the ask or in the
    /// note they're said to be in, a list has no such answer, or the words don't give exactly one number, day or time. Two
    /// stretches go in a box of words one after the other, a comma between. New domains need no code here: the kinds are
    /// a web form's own.
    public static func value(_ pick: BoxPick, for box: FormBox, _ asked: FormAsk) -> BoxValue? {
        guard pick.entry == nil, (1...most).contains(pick.stretches.count) else { return nil }
        let said = pick.stretches.compactMap { one -> String? in
            guard let note = one.note else { return stretch(one.words, of: asked.ask) }
            return asked.notes.indices.contains(note) ? stretch(one.words, of: asked.notes[note]) : nil
        }
        guard said.count == pick.stretches.count else { return nil }
        let words = said.joined(separator: ", "), (today, calendar) = (asked.today, asked.calendar)
        switch box.kind {
        case .words: return .text(words)
        case .list: return pick.answer.flatMap { box.answers.indices.contains($0) ? .answer($0) : nil }
        case .tick: return pick.answer == 0 ? .tick : nil
        // Digits alone go in as they stand: a card's "0412" isn't 412.
        case .number: return words.allSatisfy(isDigit) ? .text(words) : number(words, today: today, calendar: calendar).map { .text(Grounding.shown($0)) }
        case .day: return day(words, today: today, calendar: calendar).map { .text($0) }
        case .time: return time(words, today: today, calendar: calendar).map { .text($0) }
        }
    }

    /// Whether what `words` say stands in `text` as it is, word after word.
    public static func stands(_ words: String, in text: String) -> Bool {
        let sought = Grounding.words(words), said = Grounding.words(text)
        guard !sought.isEmpty, sought.count <= said.count else { return false }
        return (0...(said.count - sought.count)).contains { Array(said[$0..<$0 + sought.count]) == sought }
    }

    /// Whether `text` says what `box` holds: its words, or its number, day or time as the kit reads one in words.
    public static func says(_ text: String, _ value: BoxValue, of box: FormBox, today: Date, calendar: Calendar = Grounding.calendar) -> Bool {
        let type: WrittenFact.ValueType, held: String
        switch (box.kind, value) {
        case (.list, .answer(let place)): return box.answers.indices.contains(place) && stands(box.answers[place], in: text)
        case (.tick, _): return stands(box.question, in: text)
        case (.words, .text(let words)): return stands(words, in: text)
        case (.number, .text(let digits)):
            if withoutCodes(digits) != digits { return stands(digits, in: text) }
            (type, held) = (.number, digits)
        case (.day, .text(let day)): (type, held) = (.date, day)
        case (.time, .text(let time)): (type, held) = (.clock, time)
        default: return false
        }
        return Grounding.grounded(WrittenFact(label: box.question, relation: .equal, type: type, value: held), in: type == .number ? withoutCodes(text) : text, label: box.question, today: today, calendar: calendar)
    }

    /// Whether every answer of a list is a day to come or a time of day: the site's own to choose from.
    public static func isWhen(_ box: FormBox, today: Date, calendar: Calendar = Grounding.calendar) -> Bool {
        let start = calendar.startOfDay(for: today)
        return box.kind == .list && !box.answers.isEmpty && box.answers.allSatisfy { answer in
            let said = Said(answer, today: today, calendar: calendar)
            if said.times.contains(where: { $0.number == nil }) { return true }
            return !dated(in: said, from: start, calendar: calendar).isEmpty
        }
    }

    /// The person's own stretch that `copied` is a copy of, in their spelling, from whole word to whole word, with the marks
    /// both have at its ends: a question keeps its question mark, a sum its currency. Quotation marks and commas stay out.
    static func stretch(_ copied: String, of source: String) -> String? {
        let sought = Grounding.words(copied)
        guard !sought.isEmpty else { return nil }
        var words: [Range<String.Index>] = [], start: String.Index?
        for at in source.indices {
            let inWord = source[at].isLetter || source[at].isNumber
            if inWord, start == nil { start = at }
            if !inWord, let from = start { words.append(from..<at); start = nil }
        }
        if let from = start { words.append(from..<source.endIndex) }
        guard sought.count <= words.count else { return nil }
        let said = words.map { Grounding.folded(String(source[$0])) }
        guard let first = (0...(said.count - sought.count)).first(where: { Array(said[$0..<$0 + sought.count]) == sought }) else { return nil }
        var from = words[first].lowerBound, to = words[first + sought.count - 1].upperBound
        func isWord(_ mark: Character) -> Bool { mark.isLetter || mark.isNumber }
        for mark in copied.prefix(while: { !isWord($0) }).reversed() {
            guard from > source.startIndex, source[source.index(before: from)] == mark, belongs(mark) else { break }
            from = source.index(before: from)
        }
        for mark in copied.reversed().prefix(while: { !isWord($0) }).reversed() {
            guard to < source.endIndex, source[to] == mark, belongs(mark) else { break }
            to = source.index(after: to)
        }
        return String(source[from..<to])
    }

    /// Whether a mark at the end of a stretch is part of what it says, by what kind of mark it is.
    private static func belongs(_ mark: Character) -> Bool {
        !mark.isWhitespace && mark.unicodeScalars.allSatisfy { !$0.properties.isQuotationMark && (!$0.properties.isTerminalPunctuation || $0.properties.isSentenceTerminal) }
    }

    /// The text less what's written with a nought before it: "0412" is a card's or a room's, and no four hundred and twelve.
    private static func withoutCodes(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?<![\w.:,/-])0\d+(?![\w:/-]|[.,]\d)"#, with: " ", options: .regularExpression)
    }

    private static func isDigit(_ character: Character) -> Bool { character.isASCII && character.isNumber }

    /// The one number the words say, whatever it's of: "340 pages", "three hours".
    private static func number(_ words: String, today: Date, calendar: Calendar) -> Decimal? {
        guard withoutCodes(words) == words else { return nil }
        let said = Said(words, today: today, calendar: calendar)
        guard !said.numbers.contains(where: { $0.isVague || $0.isEither || $0.isRun || $0.isDayOrTime || $0.isCode }), !said.amounts.contains(where: \.isEither),
              !said.measures.contains(where: { $0.isEither || !$0.isCounted }), said.packs.isEmpty else { return nil }
        let values = Set(said.numbers.map(\.value) + said.amounts.map(\.value) + said.measures.map(\.amount))
        return values.count == 1 ? values.first : nil
    }

    /// The one day they say, as a date box holds it: a day of the coming year by its date, or by its weekday's name alone the next one.
    private static func day(_ words: String, today: Date, calendar: Calendar) -> String? {
        let said = Said(words, today: today, calendar: calendar).asOne, start = calendar.startOfDay(for: today)
        let dated = dated(in: said, from: start, calendar: calendar)
        let found = dated.isEmpty && Grounding.words(words).count == 1 ? (1...7).map { parts($0, from: start, calendar) }.filter { Grounding.day($0, in: said) } : dated
        guard found.count == 1, let one = found.first, let date = calendar.date(from: one) else { return nil }
        // "Friday or 18 March" is two days.
        let names = Grounding.calendar.weekdaySymbols, own = calendar.component(.weekday, from: date) - 1
        guard !names.indices.contains(where: { $0 != own && Grounding.hasName(names[$0], in: said.folded) }) else { return nil }
        return String(format: "%04d-%02d-%02d", one.year!, one.month!, one.day!)
    }

    private static func parts(_ ahead: Int, from start: Date, _ calendar: Calendar) -> DateComponents {
        calendar.dateComponents([.year, .month, .day], from: calendar.date(byAdding: .day, value: ahead, to: start)!)
    }

    /// The days of the coming year that the words say themselves (`Grounding.dated`), each in its own year where they write one: the
    /// first two, as two are no one day. For each day it's asked about, `Grounding.dated` reads every number the words spell anew, a
    /// tenth of a second for ten words. So it's asked only about the days they could say.
    static func dated(in said: Said, from start: Date, calendar: Calendar) -> [DateComponents] {
        let text = said.rest, years = Grounding.words(said.folded).filter { $0.count == 4 }.compactMap(Int.init).filter { (1900...2199).contains($0) }
        let digits = Set(text.split { !isDigit($0) }.compactMap { Int($0) })
        let named = Set(Grounding.calendar.monthSymbols.enumerated().filter { text.contains(Grounding.folded($1)) || Grounding.hasName($1, in: text) }.map { $0.offset + 1 })
        let spelled = named.isEmpty ? [] : Set(Grounding.spoken(in: text).map(\.value))
        // "The 17th" says as much of each month they don't name, so one of those answers for all.
        var nth: [Int: Bool] = [:], found: [DateComponents] = []
        for ahead in 0...365 where found.count < 2 {
            let one = parts(ahead, from: start, calendar)
            guard let year = one.year, let month = one.month, let day = one.day, years.allSatisfy({ $0 == year }) else { continue }
            let isWhole = calendar.date(from: one).map(said.days.contains) == true || Grounding.named(dayAhead: ahead).contains { Grounding.has($0, in: text) }
                || (digits.isSuperset(of: [month, day]) && (Grounding.slashed(one, in: text) || text.contains(String(format: "%04d-%02d-%02d", year, month, day))))
            if isWhole || (named.contains(month) && (digits.contains(day) || spelled.contains(day) || said.says(Decimal(day)) { _ in true })) {
                if Grounding.dated(one, in: said) { found.append(one) }
            } else if digits.contains(day), ["st", "nd", "rd", "th"].contains(where: { text.contains("\(day)\($0)") }) {
                let isSaid = nth[day] ?? Grounding.dated(one, in: said)
                nth[day] = isSaid
                if isSaid { found.append(one) }
            }
        }
        return found
    }

    /// The one time of day they say, as a time box holds it; none where they leave the half of the day open.
    private static func time(_ words: String, today: Date, calendar: Calendar) -> String? {
        let times = Said(words, today: today, calendar: calendar).times
        guard times.count == 1, let time = times.first, !time.isEither, time.minutes.count == 1, let minute = time.minutes.first else { return nil }
        return String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}
