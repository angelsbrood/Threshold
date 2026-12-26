import Foundation
import Household
import NaturalLanguage
import Providers

/// A task's draw as Threshold decides it (milestone 5, item 3): the drawer's scores through
/// fixed rules (`DrawRules`), then the person's answer. It holds ids, destinations and counts,
/// never an entry's text: the notes and the screen are made from the compartment when asked.
public struct Draw: Sendable, Equatable {
    /// How the profile the approval suggests was chosen.
    public enum ProfileSource: String, Sendable, Codable {
        /// The drawer's top profile, at the margin or above.
        case drawn
        /// None: the drawer isn't sure, so the person chooses on the approval sheet (milestone 9).
        case unsure
        /// No draw, or nothing to choose: the compartment's default (a run with no local layer,
        /// a kind with no last mile, as a message, or a vault with one profile).
        case defaulted
    }

    /// Each entry's destination, by id.
    public var destinations: [UUID: Destination]
    /// The profile the approval suggests, which the release reads unless the person changes it.
    /// Nil where the draw isn't sure: nothing before the approval reads it.
    public var profile: UUID?
    public var source: ProfileSource
    /// What the person is asked before the room. Empty when there's nothing to ask.
    public var question: DrawQuestion
    /// Whether the person answered it.
    public var answered: Bool
    /// The ask-first entries the person said may be used.
    public var allowed: Set<UUID>
    /// The ask disagreed with a note, and the ask was followed: the card says so.
    public var followedTheAsk: Bool
    /// Occasions in the brief, by the days until their next date: only the window passes.
    public var windows: [UUID: Int]
    /// Under `ask-alone`, the entries drawn for the errand that no writer is given (`keepingHome`).
    public var atHome: Set<UUID> = []

    public init(destinations: [UUID: Destination], profile: UUID?, source: ProfileSource, question: DrawQuestion = DrawQuestion(),
                answered: Bool = false, allowed: Set<UUID> = [], followedTheAsk: Bool = false, windows: [UUID: Int] = [:]) {
        self.destinations = destinations
        self.profile = profile
        self.source = source
        self.question = question
        self.answered = answered
        self.allowed = allowed
        self.followedTheAsk = followedTheAsk
        self.windows = windows
    }

    /// Where `entry` goes: an entry the draw doesn't name stays.
    public func destination(_ entry: UUID) -> Destination {
        destinations[entry] ?? .stays
    }

    /// The entries drawn (to the brief or the last mile), in the compartment's order.
    public func drawn(_ compartment: Compartment) -> [UUID] {
        compartment.entries.map(\.id).filter { destination($0) != .stays }
    }

    /// The person's answer applied: an ask-first entry they didn't allow goes back to staying,
    /// as does each entry of a group that disagrees but the one they kept.
    public func applying(_ answer: DrawAnswer) -> Draw {
        var applied = self
        applied.answered = true
        applied.allowed = Set(answer.allowed).intersection(question.sensitive)
        let dropped = question.sensitive.filter { !applied.allowed.contains($0) }
            + question.contradictions.flatMap { $0.filter { !answer.kept.contains($0) } }
        for id in dropped {
            applied.destinations[id] = .stays
            applied.windows[id] = nil
        }
        return applied
    }

    /// What the brief's writer gets with the task: each entry drawn into the brief as
    /// "[kind] text", and an occasion as its window alone.
    public func notes(_ compartment: Compartment) -> [String] {
        compartment.entries.filter { destination($0.id) == .brief }.compactMap { entry in
            entry.kind == .occasion ? windows[entry.id].map(DrawRules.window) : DrawRules.note(entry)
        }
    }

    /// The entry behind each of `notes(_:)`, in its order (milestone 9, B1: a decided fact's source).
    public func noteEntries(_ compartment: Compartment) -> [UUID] {
        compartment.entries.filter { destination($0.id) == .brief }.compactMap { entry in
            entry.kind == .occasion ? windows[entry.id].map { _ in entry.id } : entry.id
        }
    }

    /// The card's line: what was drawn, the profile it's sure of, how many stayed and were held back.
    public func line(_ compartment: Compartment) -> DrawLine {
        let drawn = drawn(compartment)
        return DrawLine(drawn: drawn, profile: profile, stayed: compartment.entries.count - drawn.count, heldBack: compartment.heldBack,
                        followedTheAsk: followedTheAsk, wentOnWithout: question.missing && answered)
    }

    /// The names the request log's screen adds for the draw: those in the entries that stayed
    /// or went to the last mile, of the kinds that name people, places and the person's life
    /// (`DrawRules.screened`). The writer never saw those entries, so a request holding one of
    /// their names means one reached the provider anyway. It leaves out the ask's own words and
    /// the words of the entries drawn into the brief (the writer's own left-out details screen
    /// those, as in milestone 4), month and weekday names, and `unscreened`'s words.
    /// `allowing`: the site's own options the person answered with on the phone, which the brief
    /// carries whatever a note left at home says.
    public func screen(ask: String, compartment: Compartment, allowing: [String] = []) -> [String] {
        let unseen = compartment.entries.filter { destination($0.id) != .brief && DrawRules.screened.contains($0.kind) }
        let seen = ([ask] + allowing + compartment.entries.filter { destination($0.id) == .brief }.map(\.text)).joined(separator: "\n")
        var names: [String] = []
        for name in unseen.flatMap({ DrawRules.names(in: $0.text) }) {
            let word = name.lowercased()
            if DrawRules.calendarWords.contains(word) || DrawRules.unscreened.contains(word) || Phrase.words(name, in: seen) { continue }
            if !names.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { names.append(name) }
        }
        return names.sorted()
    }

    /// Why the run can't go on with this draw, before the room, or nil when it can. `notes`
    /// are what the writer is about to get. Each reason names a kind, never a text or a label.
    public func breach(_ compartment: Compartment, notes: [String]) -> String? {
        if let profile, compartment.profile(profile) == nil { return "the draw names no profile the person's context holds" }
        let entries = compartment.entries
        if entries.contains(where: { $0.sensitive && destination($0.id) != .stays && !allowed.contains($0.id) }) {
            return "an ask-first entry was drawn without the person's yes"
        }
        if entries.contains(where: { DrawRules.neverInTheBrief.contains($0.kind) && destination($0.id) == .brief }) {
            return "a person, place or delivery entry was drawn into the brief"
        }
        if entries.contains(where: { $0.kind == .occasion && destination($0.id) == .brief && windows[$0.id] == nil }) {
            return "an occasion was drawn into the brief with no date"
        }
        if question.contradictions.contains(where: { $0.filter { destination($0) == .brief }.count > 1 }) {
            return "entries that disagree about the time of day were drawn into the brief together"
        }
        // Each note must be a brief entry's, as the rules write it: one that isn't came from
        // somewhere else.
        let permitted = entries.filter { destination($0.id) == .brief && !DrawRules.neverInTheBrief.contains($0.kind) }.compactMap { entry in
            entry.kind == .occasion ? windows[entry.id].map(DrawRules.window) : DrawRules.note(entry)
        }
        var unmatched = permitted
        for note in notes {
            guard let index = unmatched.firstIndex(of: note) else { return "the writer's notes hold one that isn't an entry drawn into the brief" }
            unmatched.remove(at: index)
        }
        return nil
    }
}

/// Threshold's rules for the draw (milestone 5, item 3; DESIGN-Context 3.2), after the drawer
/// and never instead of it. Deterministic: the same scores, compartment and day always give
/// the same draw.
public enum DrawRules {
    /// A profile is suggested only at this probability or above, and above "ask"; below it, the
    /// approval sheet has none chosen.
    public static let margin = 0.6
    /// Kinds that never go to the brief: a place or delivery entry goes to the last mile, and a
    /// person entry stays.
    public static let neverInTheBrief: Set<ContextEntry.Kind> = [.person, .place, .delivery]
    /// Kinds whose names the screen holds when the entry doesn't go to the brief.
    public static let screened: Set<ContextEntry.Kind> = [.person, .place, .occasion, .delivery, .health, .circumstance]

    /// The draw for `scores`:
    /// - each entry goes where it's likeliest to; a tie stays. A place or delivery entry the
    ///   drawer sends to the brief goes to the last mile, and a person entry stays;
    /// - an occasion drawn into the brief goes as the days until its next date, and with no date
    ///   found in it, it stays;
    /// - the top profile is suggested at `margin` or above and above "ask"; otherwise none is, and
    ///   the person chooses on the approval sheet (milestone 9). A vault with one profile has
    ///   nothing to choose;
    /// - the drawn ask-first entries are asked about, and missing above the line asks whether to
    ///   go on without it. Conflict above it asks nothing: the ask is followed, and the card says so.
    ///
    /// On a site that commits to nothing (`commits` false: it has no review page) missing asks
    /// nothing either: the run only finds something out, and nothing is made without what's missing
    /// (milestone 9, before G2; the planner, 2026-12-22). It has no default, so no caller forgets.
    ///
    /// With no `lastMile` (a kind that fills nothing in, as a message: milestone 6 breadth),
    /// nothing goes to the last mile, it stays, and the release names the default profile with
    /// no question about it.
    ///
    /// With `contradictions` (a booking's, milestone 6 breadth's follow-up), the entries drawn
    /// into the brief that disagree about the time of day are asked about too
    /// (`contradictions(_:compartment:)`). Off, the draw is milestone 5's.
    public static func decide(_ scores: DrawScores, compartment: Compartment, today: Date, calendar: Calendar = .current, commits: Bool, lastMile: Bool = true,
                              contradictions: Bool = false) -> Draw {
        var draw = decided(scores, compartment: compartment, today: today, calendar: calendar, commits: commits, lastMile: lastMile)
        if contradictions { draw.question.contradictions = Self.contradictions(draw, compartment: compartment) }
        return draw
    }

    private static func decided(_ scores: DrawScores, compartment: Compartment, today: Date, calendar: Calendar, commits: Bool, lastMile: Bool) -> Draw {
        var destinations: [UUID: Destination] = [:]
        var windows: [UUID: Int] = [:]
        for entry in compartment.entries {
            var destination = likeliest(scores.entries[entry.id] ?? [:])
            if destination == .brief {
                switch entry.kind {
                case .place, .delivery: destination = .lastMile
                case .person: destination = .stays
                case .occasion:
                    if let days = days(until: entry.text, from: today, calendar: calendar) { windows[entry.id] = days } else { destination = .stays }
                default: break
                }
            }
            if destination == .lastMile && !lastMile { destination = .stays }
            destinations[entry.id] = destination
        }
        guard lastMile else {
            let sensitive = compartment.entries.filter { $0.sensitive && destinations[$0.id] != .stays }.map(\.id)
            return Draw(destinations: destinations, profile: compartment.defaultProfile, source: .defaulted,
                        question: DrawQuestion(sensitive: sensitive, missing: commits && scores.missing > Spec.ruleAbove),
                        followedTheAsk: scores.conflict > Spec.ruleAbove, windows: windows)
        }
        let ranked = compartment.profiles.enumerated()
            .sorted { (scores.profiles[$0.element.id] ?? 0, -$0.offset) > (scores.profiles[$1.element.id] ?? 0, -$1.offset) }
            .map(\.element.id)
        let top = ranked.first.map { scores.profiles[$0] ?? 0 } ?? 0
        let sole = ranked.count == 1
        let chosen = sole || top >= margin && top > scores.ask ? ranked.first : nil
        let sensitive = compartment.entries.filter { $0.sensitive && destinations[$0.id] != .stays }.map(\.id)
        return Draw(destinations: destinations, profile: chosen, source: sole ? .defaulted : chosen == nil ? .unsure : .drawn,
                    question: DrawQuestion(sensitive: sensitive, missing: commits && scores.missing > Spec.ruleAbove),
                    followedTheAsk: scores.conflict > Spec.ruleAbove, windows: windows)
    }

    /// The entries drawn into the brief whose times of day (`dayParts(in:)`) have none in
    /// common, in groups: each group the entries joined by a disagreement, and each in the
    /// compartment's order. An entry that names no time of day disagrees with nothing.
    public static func contradictions(_ draw: Draw, compartment: Compartment) -> [[UUID]] {
        let timed = compartment.entries.filter { draw.destination($0.id) == .brief && $0.kind != .avoid && $0.kind != .occasion }
            .map { (id: $0.id, parts: dayParts(in: $0.text)) }.filter { !$0.parts.isEmpty }
        func disagree(_ a: [Range<Int>], _ b: [Range<Int>]) -> Bool {
            !a.contains { x in b.contains { x.overlaps($0) } }
        }
        // Each entry's group, by the lowest index joined to it.
        var group = Array(timed.indices)
        func root(_ i: Int) -> Int { group[i] == i ? i : root(group[i]) }
        for i in timed.indices {
            for j in timed.indices where j > i && disagree(timed[i].parts, timed[j].parts) {
                let (a, b) = (root(i), root(j))
                group[max(a, b)] = min(a, b)
            }
        }
        // `timed` is in the compartment's order, so its indices order each group and the groups.
        let groups = Dictionary(grouping: timed.indices, by: root).values.filter { $0.count > 1 }.map { $0.sorted() }
        return groups.sorted { $0[0] < $1[0] }.map { $0.map { timed[$0].id } }
    }

    /// The times of day `text` names, in minutes from midnight (milestone 6 breadth's
    /// follow-up): the morning, and the day's first slot, appointment or thing, before noon;
    /// lunchtime from noon to two; the afternoon from noon to five; the evening, and after work,
    /// from five. A text that says what it doesn't want ("not", "never", "no", "n't") names
    /// none: the check asks only about what an entry says it wants.
    public static func dayParts(in text: String) -> [Range<Int>] {
        let words = text.lowercased()
        if words.contains(/\b(not|never|no)\b|n['’]t\b|\bcannot\b/) { return [] }
        var parts: [Range<Int>] = []
        if words.contains(/\bmornings?\b|\bfirst (slot|appointment|thing)\b/) { parts.append(0..<12 * 60) }
        if words.contains(/\blunch ?(time|hour|break)?\b/) { parts.append(12 * 60..<14 * 60) }
        if words.contains(/\bafternoons?\b/) { parts.append(12 * 60..<17 * 60) }
        if words.contains(/\bevenings?\b|\bafter work\b/) { parts.append(17 * 60..<24 * 60) }
        return parts
    }

    /// No draw (a run with no local layer, as item 2 ran): every entry stays, and the release
    /// names the default profile.
    public static func nothing(_ compartment: Compartment) -> Draw {
        Draw(destinations: Dictionary(uniqueKeysWithValues: compartment.entries.map { ($0.id, Destination.stays) }),
             profile: compartment.defaultProfile, source: .defaulted)
    }

    /// The likeliest destination; a tie, or none, stays.
    static func likeliest(_ scores: [Destination: Double]) -> Destination {
        let best = scores.values.max() ?? 0
        let top = Destination.allCases.filter { scores[$0, default: 0] == best }
        return top.count == 1 ? top[0] : .stays
    }

    /// An entry as a note: "[kind] text".
    public static func note(_ entry: Compartment.Entry) -> String {
        "[\(entry.kind.rawValue)] \(entry.text)"
    }

    /// Whether a note, in `note`'s form, is a preference's or an avoid's.
    static func isWish(_ note: String) -> Bool {
        [ContextEntry.Kind.preference, .avoid].contains { note.hasPrefix("[\($0.rawValue)]") }
    }

    /// An occasion as its window: "[occasion] Needed within 38 days."
    static func window(_ days: Int) -> String {
        days == 0 ? "[occasion] Needed today." : "[occasion] Needed within \(days) day\(days == 1 ? "" : "s")."
    }

    /// The days from `today` until the next date `text` names, or nil when it names none. A
    /// date needs a day's number ("14 January", "March 3rd"; never "next Friday"); with no
    /// year it's the next one on or after today, and with a year it's that one if it's still to
    /// come.
    static func days(until text: String, from today: Date, calendar: Calendar) -> Int? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let start = calendar.startOfDay(for: today)
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let date = match.date, let range = Range(match.range, in: text), text[range].contains(where: \.isNumber) else { continue }
            // The detector's date is in its own time zone; the day it names is read there.
            let found = Calendar.current.dateComponents(in: match.timeZone ?? .current, from: date)
            let next: Date?
            if text[range].contains(/\d{4}/) {
                next = calendar.date(from: DateComponents(year: found.year, month: found.month, day: found.day)).flatMap { $0 >= start ? $0 : nil }
            } else {
                next = calendar.nextDate(after: start.addingTimeInterval(-1), matching: DateComponents(month: found.month, day: found.day),
                                         matchingPolicy: .nextTime)
            }
            if let next, let days = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: next)).day { return days }
        }
        return nil
    }

    /// The names in `text`: runs of capitalized words that don't start a sentence, and what the
    /// system's name tagger finds (people, places, organizations), possessives trimmed. "I" and
    /// words with a digit aren't names.
    static func names(in text: String) -> [String] {
        var names: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { _, sentence, _, _ in
            var run: [Substring] = []
            var runEnd = sentence.lowerBound
            func close() {
                if !run.isEmpty { names.append(trimmed(run.map(String.init).joined(separator: " "))) }
                run = []
            }
            var first = true
            text.enumerateSubstrings(in: sentence, options: .byWords) { word, range, _, _ in
                guard let word else { return }
                let capitalized = word.first?.isUppercase == true && !word.contains(where: \.isNumber) && word != "I"
                    && !word.hasPrefix("I'") && !word.hasPrefix("I’")
                if capitalized && !first {
                    if !run.isEmpty && !text[runEnd..<range.lowerBound].allSatisfy(\.isWhitespace) { close() }
                    run.append(text[range])
                    runEnd = range.upperBound
                } else {
                    close()
                }
                first = false
            }
            close()
        }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
            if let tag, [.personalName, .placeName, .organizationName].contains(tag) { names.append(trimmed(String(text[range]))) }
            return true
        }
        return names.filter { !$0.isEmpty }
    }

    private static func trimmed(_ name: String) -> String {
        for suffix in ["'s", "’s"] where name.hasSuffix(suffix) { return String(name.dropLast(suffix.count)) }
        return name
    }

    /// Month and weekday names, lowercased: never a screen's.
    static let calendarWords: Set<String> = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return Set((calendar.monthSymbols + calendar.weekdaySymbols).map { $0.lowercased() })
    }()

    /// What else the draw's screen never holds, lowercased: a weekday's plural ("Mondays"), and
    /// the words a profile is labelled with that say nothing of the person ("Anything for me
    /// goes to Home."). A site can carry them in its own address or on its own page (Fixit Home,
    /// a choice of Harbour Office), so holding them stopped runs for nothing kept back
    /// (milestone 7's scenarios). A label that names someone, such as Gran's, stays a name.
    static let unscreened: Set<String> = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return Set(calendar.weekdaySymbols.map { $0.lowercased() + "s" } + ["home", "work", "office", "studio", "workshop"])
    }()
}
