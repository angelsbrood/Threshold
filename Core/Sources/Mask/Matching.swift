import Foundation

/// What home finds where it holds one of the person's own sentences against the cases Claude wrote: whom a thing would be wrong for.
public enum Match: Sendable, Equatable {
    /// It says that this case is so.
    case wrong(String)
    case none
    /// Only the person can say.
    case unsure
}

extension Key {
    /// For each of `words`, the ask, an answer or a note, which of `cases` it says is so: each somebody that `thing` would be wrong for.
    /// Claude wrote them without knowing whom the errand is for, and hears nothing of this.
    public func matched(_ words: [String], among cases: [String], for thing: String) async -> [Match] {
        guard let picker else { return words.map { _ in .unsure } }
        let others = await aboutOthers(), known = state.withLock { Set($0.said) }
        // What Claude was told as it stands it has thought of already.
        let open = words.indices.filter { !others.contains(words[$0]) && !known.contains(words[$0]) }
        // Days, amounts and sizes home holds against each other by itself, and has a case of its own where the thing's don't go with the note's.
        let today = errand.today, its = Amount.found(in: thing, today: today), theirs = cases.map { Amount.found(in: $0, today: today) }
        let notes = open.map { at in
            let own = Amount.found(in: words[at], today: today)
            let sums = zip(cases, theirs).map { text, amounts in ([text] + own.flatMap { mine in amounts.compactMap { mine.held(against: $0)?.said } }).joined(separator: " – and ") }
            let odd = own.lazy.flatMap { mine in its.map { (mine, $0) } }.first { $0.held(against: $1)?.isSo == false || $1.held(against: $0)?.isSo == false }
            return Note(words: words[at], cases: sums + (Days.met(words[at], thing, today: today).map { ["away or busy on \($0), so that they can't come"] } ?? []) + (odd.map { ["\($0.said), and this is \($1.said)"] } ?? []))
        }
        let question = Question.isSo(of: thing, for: errand.ask)
        var found = (try? await picker.cases(question, in: notes)) ?? notes.map { _ in .unsure }
        // Where the quick one can't tell, the careful one is asked, and where that can't either, the person.
        if let careful, case let unsure = found.indices.filter({ found[$0] == .unsure }), !unsure.isEmpty, let better = try? await careful.cases(question, in: unsure.map { notes[$0] }) {
            for (at, one) in zip(unsure, better) { found[at] = one }
        }
        var matches = words.map { _ in Match.none }
        for (index, at) in open.enumerated() {
            matches[at] = switch found[index] { case .none: .none; case .unsure: .unsure; case .one(let its): .wrong(its < cases.count ? cases[its] : notes[index].cases[its]) }
        }
        return matches
    }

    /// The notes about somebody the errand has nothing to do with, "my daughter is on the pill": asked once, and not on every page. Where
    /// nobody can say, there's none.
    private func aboutOthers() async -> Set<String> {
        guard let picker, !errand.notes.isEmpty, let picks = try? await picker.picks(.isElses(than: errand.ask), from: errand.notes) else { return [] }
        return Set(picks.map { errand.notes[$0] })
    }
}

/// One of the person's own sentences, and the cases it's held against.
public struct Note: Sendable, Hashable {
    public let words: String, cases: [String]
    public init(words: String, cases: [String]) { (self.words, self.cases) = (words, cases) }
}
/// Which of its cases a note says is so.
public enum Case: Sendable, Equatable { case none, one(Int), unsure }

extension Picking {
    /// Asked of each note by itself, of all its cases at once. Two that are so can't be told apart.
    public func cases(_ question: Question, in notes: [Note]) async throws -> [Case] {
        var found: [Case] = []
        for note in notes {
            let picks = try await picks(question.with(note.words), from: note.cases)
            found.append(picks.count > 1 ? .unsure : picks.first.map { .one($0) } ?? .none)
        }
        return found
    }
}

/// The days a text is about, "from 18 to 20 January", "Fridays".
enum Days {
    private static let calendar = { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!; return calendar }()
    private static let weekdays = "sunday monday tuesday wednesday thursday friday saturday".split(separator: " ").map(String.init)
    private static let joint = #"(?:to|until|till|through|[\-–—])"#
    private static let opening = Pattern(#"(?i)(?<!\d)(\d{1,2})(?:st|nd|rd|th)?\s*"# + joint + #"\s*$"#), closing = Pattern(#"(?i)^\s*"# + joint + #"\s*(\d{1,2})(?![\d:])"#)
    private static let between = Pattern(#"(?i)^\s*"# + joint + #"\s*(?:\p{L}+,?\s+)?$"#), until = Pattern(#"(?i)(?<!\p{L})(?:until|till)\s+(?:the\s+)?(?:\p{L}+,?\s+)?$"#), from = Pattern(#"(?i)(?<!\p{L})from\s+(?:the\s+)?(?:\p{L}+,?\s+)?$"#)
    private static let everyWeek = Pattern(#"(?i)(?<!\p{L})(sun|mon|tues|wednes|thurs|fri|satur)days?(?:\s*"# + joint + #"\s*(sun|mon|tues|wednes|thurs|fri|satur)days?)?(?!\p{L})"#)

    /// The first day, as it's said, that both texts are about; nil where there's none.
    static func met(_ note: String, _ thing: String, today: Date) -> String? {
        let (its, own) = (spans(in: thing, today: today), spans(in: note, today: today))
        for span in its { if let one = own.first(where: { $0.overlaps(span) }) { return said(max(one.lowerBound, span.lowerBound)) } }
        // "I work on Fridays" is about each of them, and a day has its weekday.
        guard own.isEmpty, case let every = weekdays(in: note), !every.isEmpty else { return nil }
        let days = its.isEmpty ? weekdays(in: thing) : Set(its.flatMap { $0.prefix(7) }.map { (($0 % 7) + 4) % 7 })
        return days.intersection(every).min().map { weekdays[$0].capitalized }
    }

    private static func said(_ day: Int) -> String {
        let parts = calendar.dateComponents([.month, .day], from: Date(timeIntervalSince1970: Double(day) * 86_400))
        return "\(parts.day!) \(Day.long[parts.month! - 1])"
    }

    /// Runs of days, each by its number since 1970.
    private static func spans(in text: String, today: Date) -> [ClosedRange<Int>] {
        let now = Int(today.timeIntervalSince1970 / 86_400), thisYear = calendar.component(.year, from: today)
        func number(_ day: Day) -> Int? { calendar.date(from: DateComponents(year: day.year ?? thisYear, month: day.month, day: day.day)).map { Int($0.timeIntervalSince1970 / 86_400) }.map { day.year == nil && $0 < now - 180 ? $0 + 365 : $0 } }
        let found = Day.found(in: text).sorted { $0.range.lowerBound < $1.range.lowerBound }.compactMap { one in number(one.day).map { (range: one.range, day: one.day, at: $0) } }
        var spans: [ClosedRange<Int>] = [], end = text.startIndex
        for one in found {
            let before = String(text[end..<one.range.lowerBound]), after = String(text[one.range.upperBound...])
            func other(_ match: Pattern.Match?) -> Int? { match.flatMap { Int($0[1]!) }.flatMap { number(Day(year: one.day.year, month: one.day.month, day: $0)) } }
            if let last = spans.last, !between.matches(in: before).isEmpty, last.lowerBound <= one.at { spans[spans.count - 1] = last.lowerBound...one.at }
            else if let start = other(opening.matches(in: before).first), start <= one.at { spans.append(start...one.at) }
            else if let last = other(closing.matches(in: after).first), last >= one.at { spans.append(one.at...last) }
            else if !until.matches(in: before).isEmpty, now <= one.at { spans.append(now...one.at) }
            else { spans.append(one.at...one.at) }
            end = one.range.upperBound
        }
        // "From 3 March", and nothing of an end.
        if let one = found.last, spans.last == one.at...one.at, !from.matches(in: String(text[..<one.range.lowerBound])).isEmpty { spans[spans.count - 1] = one.at...(one.at + 365) }
        return spans
    }

    /// Sunday is 0. "Monday to Friday" is five of them.
    private static func weekdays(in text: String) -> Set<Int> {
        func at(_ word: String) -> Int { weekdays.firstIndex { $0.hasPrefix(word.lowercased()) }! }
        return everyWeek.matches(in: text).reduce(into: Set(text.words.contains { ["weekend", "weekends"].contains($0.folded) } ? [0, 6] : [])) { days, match in
            let first = at(match[1]!), last = match[2].map(at) ?? first
            days.formUnion((0...((last - first + 7) % 7)).map { (first + $0) % 7 })
        }
    }
}
