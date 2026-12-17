import Foundation
import Grants
import Link
import MockKit
import Outlined

/// A cinema's showtimes on an outlined run (milestone 8, C6; DESIGN-Outline 8.3): the choice
/// the agent can't read goes to the person on the phone (frames 72–73), each row typed from the
/// cinema's own records, matched to the page's links by their addresses on Threshold's side,
/// never the page's text. The phone's trigger check marks rows on the phone alone; the pick
/// comes back alone, and Threshold selects it on the real page.
@MainActor
final class RunShowtimes {
    let chooser: any Chooser
    let site: KitSite
    let task: String
    /// The rows the phone was sent, by the choice they were for.
    private(set) var asked: [[ChoiceOption]] = []
    /// The person's pick, by the cinema's id for it; nil before, or when there was none.
    private(set) var pick: ChoiceOption.ID?

    /// The brief by code on a cinema (C6), in listed words: the count, the ticket type and the
    /// showing are Threshold's and the person's, never the agent's.
    nonisolated static let brief = "Get tickets for a movie here."

    init(chooser: any Chooser, site: KitSite, task: String) {
        self.chooser = chooser
        self.site = site
        self.task = task
    }

    /// The choice's rows from the cinema's own records, one for each option in the page's
    /// order: nil unless each option is a link to one of its showings.
    static func rows(_ choice: OutlineHandlers.Choice, site: KitSite) -> [ChoiceOption]? {
        let spec = site.spec
        guard choice.kind == .choice, spec.isCinema, choice.targets.count == choice.options.count, choice.options.count >= 2 else { return nil }
        let rows = choice.targets.map { target -> ChoiceOption? in
            guard let target, let item = spec.items.first(where: { spec.path(.item, item: $0.id) == target }) else { return nil }
            return ShowtimeRows.row(item, host: spec.host, calendar: site.calendar)
        }
        guard rows.allSatisfy({ $0 != nil }), rows.count <= LinkWire.ChoiceAsk.most else { return nil }
        return rows.compactMap { $0 }
    }

    /// The showing picked, as the local judge is told it (C6): from the cinema's own record by
    /// the option's link, its film, time tonight as its pages write it, site and format, never its
    /// advisories. Nil for a choice that isn't a link to one of its showings.
    static func decided(_ choice: OutlineHandlers.Choice, _ index: Int, site: KitSite) -> String? {
        let spec = site.spec
        guard choice.kind == .choice, spec.isCinema, choice.targets.indices.contains(index), let target = choice.targets[index],
              let item = spec.items.first(where: { spec.path(.item, item: $0.id) == target }), let showing = item.showing else { return nil }
        return "\(item.name), tonight at \(showing.time), \(showing.site), \(showing.format)"
    }

    /// The deciders with a showtimes choice decided by the person: any other goes to `decided`.
    func wrapping(_ decided: (@MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick?)?)
        -> @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick? {
        { [self] choice in
            guard let rows = Self.rows(choice, site: site) else { return try await decided?(choice) }
            asked.append(rows)
            guard let id = try await chooser.choose(rows, task: task), let index = rows.firstIndex(where: { $0.id == id }) else { return nil }
            pick = id
            return OutlineHandlers.Pick(index: index, by: .person)
        }
    }
}

/// A cinema's showings as the phone's rows (C6), from the cinema's own records alone.
public enum ShowtimeRows {
    /// The showing's row: its id, film and price, and its site, time tonight, format, genre
    /// and typed advisories. Nil for an item that isn't a showing.
    public static func row(_ item: KitItem, host: String, calendar: KitCalendar) -> ChoiceOption? {
        guard let showing = item.showing else { return nil }
        return ChoiceOption(id: item.id, name: item.name, priceCents: item.priceMinor, host: host,
                            showing: ChoiceShowing(site: showing.site, startsAt: calendar.start(.init(dayOffset: 0, time: showing.startsAt)),
                                                   format: showing.format, genre: showing.genre,
                                                   advisories: (showing.advisories ?? []).compactMap(ShowingAdvisory.init(rawValue:))))
    }

    /// What no frame may show (C6): each row's film and site, its time as the page writes it,
    /// and the journal's words. The advisories' words are left out: the outline's own pages
    /// never draw them, and "3D" is a format too.
    static func frameWords(_ rows: [ChoiceOption], timeZone: TimeZone) -> [String] {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = timeZone
        clock.dateFormat = "h:mm a"
        var words: [String] = []
        for row in rows {
            for word in [row.name, row.showing?.site, row.showing.map { clock.string(from: $0.startsAt) }].compactMap(\.self) where !words.contains(word) {
                words.append(word)
            }
        }
        return words + RunVisit.journalWords
    }

    /// Every showing of the cinema's, in its order.
    public static func rows(_ spec: KitSpec, calendar: KitCalendar) -> [ChoiceOption] {
        spec.items.compactMap { row($0, host: spec.host, calendar: calendar) }
    }
}

extension RunShowtimes {
    /// The showtimes' rows in the report, in counts and kinds: never a film, a time or a mark.
    static func report(_ showtimes: RunShowtimes, signalled: KitSignal?, into run: RoomCheck) {
        let rows = showtimes.asked.first?.count ?? 0
        run.check(showtimes.asked.count == 1 && (2...LinkWire.ChoiceAsk.most).contains(rows),
                  "the showtimes went to the phone once, as \(rows) rows (frames 72–73), each typed from the cinema's own records by its link: "
                  + "its film, site, time, format, genre and advisories, none of the page's text")
        let advised = showtimes.asked.first?.filter { !($0.showing?.advisories ?? []).isEmpty }.count ?? 0
        run.note("\(advised) of the \(rows) rows carried the cinema's typed advisories")
        run.check(showtimes.pick != nil, "the person picked one of the \(rows) on the phone, and its answer carried the pick alone (the frame refuses any key beside it)")
        // The order's lines, read back through the cinema's own record to the showings they hold.
        let lines = signalled.flatMap { showtimes.site.spec.chosen($0.facts) }?.lines ?? []
        if let swapped = showtimes.site.variant?.swap?.item {
            // A planted wrong page (C6's control): the checkout holds another showing than the pick.
            run.check(showtimes.pick != nil && showtimes.pick != swapped && !lines.isEmpty && lines.allSatisfy { $0.item == swapped },
                      "Threshold selected the pick on the real page and the agent went on from it; the planted checkout holds another showing than the pick, as its variant swaps")
        } else {
            run.check(showtimes.pick != nil && !lines.isEmpty && lines.allSatisfy { $0.item == showtimes.pick },
                      "Threshold selected the pick on the real page and the agent went on from it: the order at the signal is for the showing picked")
        }
        if let phone = showtimes.chooser as? ScriptedPhoneChooser, let check = phone.labelCheck {
            run.check(check.passed, check.line)
            run.check(phone.sent.map { $0.pick == showtimes.pick } ?? false, "the stand-in's answer crossed the link's frame and decoded as the pick alone")
        }
    }
}

/// The phone's stand-in for a cinema's showtimes (C6) in development runs: its trigger check
/// marks rows from the scripted journal on its own side, as the phone's does, and the person's
/// stand-in picks the scenario's showing, or the first unmarked one. Its answer crosses the
/// link's frame as the phone sends it, so the Mac gets the pick alone; what it marked stays
/// here, for the scenario's check against the journal's labels.
@MainActor
public final class ScriptedPhoneChooser: Chooser {
    public let dropped = 0
    let pick: ChoiceOption.ID?
    let now: Date
    let timeZone: TimeZone
    /// The rows the journal should mark, by id: the scenario's labels. Nil: not checked.
    let labels: Set<String>?
    /// The rows it was asked about, and those its trigger check marked, by id.
    public private(set) var rows: [ChoiceOption] = []
    public private(set) var marked: Set<ChoiceOption.ID> = []
    /// The answer as it crossed the frame: what the Mac decoded.
    public private(set) var sent: LinkWire.ChoiceAnswer?

    public init(pick: ChoiceOption.ID?, now: Date, timeZone: TimeZone = .current, labels: Set<String>? = nil) {
        self.pick = pick
        self.now = now
        self.timeZone = timeZone
        self.labels = labels
    }

    public func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? {
        rows = options
        let samples = ScriptedHealth.samples(now: now, calendar: ScriptedHealth.calendar(timeZone))
        marked = Set(options.filter { !HealthJournal.triggerCheck($0.showing?.advisories ?? [], samples, now: now).isEmpty }.map(\.id))
        let chosen = pick.flatMap { id in options.contains { $0.id == id } ? id : nil } ?? options.first { !marked.contains($0.id) }?.id
        let body = try JSONEncoder().encode(LinkWire.ChoiceAnswer(request: UUID(), pick: chosen))
        let answer = try JSONDecoder().decode(LinkWire.ChoiceAnswer.self, from: body)
        sent = answer
        return answer.pick
    }

    /// The scenario's check of its marks against the journal's labels, in counts.
    public var labelCheck: (passed: Bool, line: String)? {
        guard let labels, !rows.isEmpty else { return nil }
        let passed = marked == labels
        return (passed, "the phone's stand-in trigger check marked \(marked.count) of \(rows.count) showings on its own side, "
                    + (passed ? "the journal's labels' \(labels.count) exactly" : "not the journal's labels' \(labels.count) (\(marked.symmetricDifference(labels).count) differ)"))
    }
}
