import CleanRoom
import Facts
import Fields
import Foundation
import Local

// When a held form would ask for a Face ID (milestone 9; the person, 2026-12-25, m9-face-id.md): a Face ID is the yes to
// something that can't be taken back, and to a first detail for a site the errand isn't tied to. Counted alone: nothing here
// asks anybody, and nothing here lets anything go.

/// Why a form would ask. A form with more than one reason asks once, on one sheet.
enum FormAsks: String, CaseIterable, Codable {
    /// What it sets off can't be taken back, or home can't tell.
    case cantBeUndone = "it can't be taken back"
    /// Once an errand.
    case newSite = "the first detail for a site not tied to the errand"
    /// A note the person wants to be asked about each time.
    case askFirst = "an ask-first note's answer"
    /// A note nothing had chosen for the errand before a page was seen.
    case otherNote = "another note's answer"
}

/// What ties a site to an errand, by its name on the net and never by what a page calls itself.
enum SiteTie: String, Codable {
    case ask = "named in the ask"
    case saved = "saved in the vault"

    /// Nil where nothing does. `saved`: the origins the person keeps a sign-in for.
    static func of(_ host: String, origin: String, ask: String, saved: [String]) -> SiteTie? {
        if let name = name(host), says(ask, name) { return .ask }
        return saved.contains(origin) ? .saved : nil
    }

    /// The name somebody registered. Only a made-up site's is read so far, whose names nobody can own: a public one needs the
    /// list of what's sold under which ending, and has none until then, so it's tied to nothing by an ask.
    static func name(_ host: String) -> String? {
        let parts = EgressPolicy.normalized(host).split(separator: ".")
        return parts.last == "test" && parts.count > 1 ? String(parts[0]) : nil
    }

    /// Whether whole words of `ask`, run together, are `name` without its hyphens.
    private static func says(_ ask: String, _ name: String) -> Bool {
        let words = Grounding.words(ask), name = Grounding.words(name).joined()
        guard !name.isEmpty else { return false }
        return words.indices.contains { first in
            var said = ""
            for word in words[first...] {
                said += word
                if said == name { return true }
                if said.count >= name.count { return false }
            }
            return false
        }
    }
}

/// One errand, as its log keeps it: where the first detail was wanted, where it became final, and how much of the last page home
/// knew by the first. It's what one Face ID for a whole errand would rest on. Counts alone, never a word.
struct ErrandLine: Codable, Equatable {
    /// Of the facts the last page shows, how many the ask had said, and how many more a page had shown by then.
    struct Known: Codable, Equatable {
        var facts = 0, asked = 0, seen = 0
    }

    var forms: Int
    /// The form that first asked for a detail of the person's, needed or not, by its place.
    var firstDetail: Int?
    /// The form that couldn't be taken back. Nil where it's the last page's own, which the agent never sends.
    var final: Int?
    var what = Known(), when = Known(), howMuch = Known()

    /// What each of `last`'s facts is, by its type alone, and whether `asked` or `seen` say it.
    init(forms: Int, firstDetail: Int?, final: Int?, last: Commitment?, asked: String, seen: String?, today: Date, calendar: Calendar) {
        (self.forms, self.firstDetail, self.final) = (forms, firstDetail, final)
        guard let last, let seen else { return }
        for fact in last.facts {
            let kind: WritableKeyPath<ErrandLine, Known> = switch fact.value.type {
            case .money: \.howMuch
            case .date, .time, .window: \.when
            default: \.what
            }
            func isSaid(in text: String) -> Bool { Self.says(text, fact.value, today: today, calendar: calendar) }
            self[keyPath: kind].facts += 1
            if isSaid(in: asked) { self[keyPath: kind].asked += 1 } else if isSaid(in: seen) { self[keyPath: kind].seen += 1 }
        }
    }

    /// A day or a time is read however it's written; anything else as the site writes it, so one written otherwise counts as not known.
    private static func says(_ text: String, _ value: Fact.Value, today: Date, calendar: Calendar) -> Bool {
        func says(_ value: String, _ kind: FormBox.Kind) -> Bool { BoxPicks.says(text, .text(value), of: FormBox("", kind), today: today, calendar: calendar) }
        func moment(_ date: Date, _ zone: String) -> Bool {
            let at = date.formatted(.verbatim("\(year: .padded(4))-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)", timeZone: TimeZone(identifier: zone) ?? calendar.timeZone, calendar: Calendar(identifier: .gregorian))).split(separator: " ")
            return says(String(at[0]), .day) && says(String(at[1]), .time)
        }
        switch value {
        case .time(let at, let zone): return moment(at, zone)
        case .window(let from, _, let zone): return moment(from, zone)
        case .date(let day): return says(String(format: "%04d-%02d-%02d", day.year, day.month, day.day), .day)
        default: return BoxPicks.stands(value.shown, in: text)
        }
    }

    /// The report's line.
    var words: String {
        func known(_ name: String, _ known: Known) -> String { "\(name) \(known.asked) by the ask and \(known.seen) more by a page, of \(known.facts)" }
        return "     the errand: \(forms) form\(forms == 1 ? "" : "s"); the first detail was wanted on " + (firstDetail.map { "form \($0)" } ?? "none of them") + "; what can't be taken back " + (final.map { "was form \($0)" } ?? "is the last page's own")
            + (firstDetail == nil ? "" : "; known by the first detail: " + [known("what,", what), known("when,", when), known("how much,", howMuch)].joined(separator: "; "))
    }
}
