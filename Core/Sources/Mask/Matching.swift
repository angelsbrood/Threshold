import Foundation

/// What home finds where it holds one of the person's own sentences against the cases Claude wrote: whom a thing would be wrong for.
public enum Match: Sendable, Equatable {
    /// It says that this case is so.
    case wrong(String)
    case none
    /// It was looked at, and only the person can say.
    case unsure

    var isWrong: Bool { if case .wrong = self { true } else { false } }
}

extension Key {
    /// For each of `words`, the ask, an answer or a note, which of `cases` it says is so: each somebody that `thing` would be wrong for.
    /// Claude wrote them without knowing whom the errand is for, and hears nothing of this. Throws where home couldn't look: "unsure" is only said
    /// of a note that was.
    public func matched(_ words: [String], among cases: [String], for thing: String) async throws -> [Match] {
        let others = await aboutOthers(), known = state.withLock { Set($0.said) }
        // What they asked for as Claude was told it, Claude has thought of: "for my back" isn't wrong for a bad back. A note it has to answer for.
        let open = words.indices.filter { errand.notes.contains(words[$0]) ? !others.contains(words[$0]) : !known.contains(words[$0]) }
        // Amounts, sizes and days home holds against each other by itself, and has a case of its own where the thing's don't go with the note's.
        let today = errand.today, its = Amount.found(in: thing, today: today)
        func spelled(_ text: String) -> String { Amount.spelled(text, today: today) }
        let notes = open.map { at in
            let odd = Amount.found(in: words[at], today: today).lazy.flatMap { mine in its.map { (mine, $0) } }.first { $0.isIn($1) == false || $1.isIn($0) == false }
            return (at: at, note: Note(words: spelled(words[at]), cases: cases.map(spelled) + (odd.map { ["\($0.said), and this is \($1.said)"] } ?? [])))
        }.filter { !$0.note.cases.isEmpty }
        let days = Dictionary(grouping: open.compactMap { at in Days.met(words[at], thing, today: today).map { (at: at, day: $0) } }, by: \.day)

        var matches = words.map { _ in Match.none }, failure: (any Error)?
        guard !notes.isEmpty || !days.isEmpty else { return matches }
        guard let judge else { throw Refusal.cantReadNotes }
        do {
            for (one, its) in zip(notes, notes.isEmpty ? [] : try await judge.cases(.isSo(of: spelled(thing), for: errand.ask), in: notes.map(\.note))) {
                matches[one.at] = switch its { case .none: .none; case .unsure: .unsure; case .one(let its): .wrong(its < cases.count ? cases[its] : one.note.cases[its]) }
            }
        } catch { failure = error }
        for (day, those) in days {
            do {
                let taken = try await judge.picks(.isTaken(on: day, for: thing, errand.ask), from: those.map { words[$0.at] })
                for (index, one) in those.enumerated() where taken.contains(index) && !matches[one.at].isWrong { matches[one.at] = .wrong("can't come on \(day)") }
            } catch { failure = error }
        }
        // Where one note speaks against it, it's wrong whatever the others would have said.
        if let failure, !matches.contains(where: \.isWrong) { throw failure }
        return matches
    }

    /// The notes about somebody the errand has nothing to do with, "my daughter is on the pill": whose a note is is asked of it alone, and
    /// then once whether the errand could reach them. Where nobody can say, there's none.
    func aboutOthers() async -> Set<String> {
        guard let judge, let others = try? await judge.picks(.isElses, from: errand.notes).sorted().map({ errand.notes[$0] }), let near = try? await judge.picks(.reaches(errand.ask), from: others) else { return [] }
        return Set(others.indices.filter { !near.contains($0) }.map { others[$0] })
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
    /// Asked of each note by itself, of all its cases at once. Of two that are so the first will do.
    public func cases(_ question: Question, in notes: [Note]) async throws -> [Case] {
        var found: [Case] = []
        for note in notes {
            let picks = try await picks(question.with(note.words), from: note.cases)
            found.append(picks.min().map { .one($0) } ?? .none)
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
