import Fields
import Foundation
import Grants
import Link
import MockKit
import Outlined

/// A choice on an outlined run that goes to the person on the phone (frames 72–73), each row
/// typed from the site's own records where they type it, matched to the page's options on
/// Threshold's side, or else in the site's own words under Threshold's fixed frame; the pick comes
/// back alone, and Threshold selects it on the real page.
/// - A cinema's showtimes (milestone 8, C6; DESIGN-Outline 8.3) are the person's from the first,
///   matched by their links' addresses; the phone's trigger check marks rows on the phone alone.
/// - Any other choice the local layer can't clearly pick (milestone 9, C3), when the site's
///   records account for every option: links to its items, or one of its form questions'
///   choices; or times its calendar types (C2), each the facts the time puts in the record, past
///   twelve by their days first. Without such records, a required choice nothing decided goes to
///   the person in the site's own words, under Threshold's fixed frame (the person's review,
///   question 5, 2026-12-18); one with too few or too many options, or an empty one, still stops.
@MainActor
final class RunShowtimes {
    let chooser: any Chooser
    let site: KitSite
    let task: String
    /// Whether the ask keeps the pick for the person (milestone 9, C3; the planner, 2026-12-22):
    /// the local layer picks nothing then, and the site's items are asked about even when one is left.
    let keepsThePick: Bool
    /// What the person picked on the phone, as the site's records name it, in order: each must be
    /// in the commitment (`holdsPicks`). A later pick of the same kind takes an earlier one's
    /// place, except in a basket, which holds each.
    private(set) var picked: [KitOffered] = []
    /// The picks no record of the site's names, which nothing can compare.
    private(set) var unnamedPicks = 0
    /// The site's items among them, a service's or a listing's link to its times included: the
    /// first is chosen wherever the site lists its items again in a run that keeps the pick.
    var pickedItems: [KitItem] {
        picked.compactMap { pick in
            switch pick {
            case .item(let item), .service(let item, _): item
            default: nil
            }
        }
    }
    /// Every answer the phone gave, in order, by the row's id; nil for one turned down.
    private(set) var answered: [ChoiceOption.ID?] = []
    /// The showtimes' rows the phone was sent, by the choice they were for.
    private(set) var asked: [[ChoiceOption]] = []
    /// The person's pick of a showing, by the cinema's id for it; nil before, or when there was none.
    private(set) var pick: ChoiceOption.ID?
    /// Any other choice's rows the phone was sent (C3), and the person's pick of each, in order.
    private(set) var others: [[ChoiceOption]] = []
    private(set) var otherPicks: [ChoiceOption.ID] = []
    /// The times the person picked by a narrower ask first (milestone 9, C2): their days, or runs
    /// of them, each ask counted in `others`.
    private(set) var narrowedFirst = 0
    /// Of `others`, the choices sent in the site's own words (question 5): counted, never shown.
    private(set) var inSiteWords = 0
    /// The local layer's picks, in order, beside the person's (milestone 9, C3; the planner,
    /// 2026-12-18): each option's id in the site's records, when they name it, and what the pick
    /// follows from. A pick that names no source is none, and never here.
    private(set) var sourcedPicks: [SourcedPick] = []

    struct SourcedPick: Equatable {
        /// The site's id for the option: its item's, or a form answer's; nil when no record names it.
        var id: ChoiceOption.ID?
        var source: OutlineHandlers.Pick.Source
    }

    /// The brief by code on a cinema (C6), in listed words: the count, the ticket type and the
    /// showing are Threshold's and the person's, never the agent's.
    nonisolated static let brief = "Get tickets for a movie here."

    init(chooser: any Chooser, site: KitSite, task: String, keepsThePick: Bool = false) {
        self.chooser = chooser
        self.site = site
        self.task = task
        self.keepsThePick = keepsThePick
    }

    /// What code alone picks where the person keeps the pick: a count's option equal to the one
    /// count they decided. The local layer picks nothing in such a run.
    static func byCode(_ choice: OutlineHandlers.Choice, decided: [DecidedFact]) -> OutlineHandlers.Pick? {
        let counts = decided.compactMap { fact -> Int? in
            guard fact.relation == .equal, fact.values.count == 1, case .held(.count(let count)) = fact.values[0] else { return nil }
            return count
        }
        guard choice.kind == .count, counts.count == 1,
              let place = choice.options.firstIndex(where: { Int($0.trimmingCharacters(in: .whitespaces)) == counts[0] }) else { return nil }
        return OutlineHandlers.Pick(index: place, by: .code, rule: .holds)
    }

    /// `pick` where the person keeps the pick, on the run's grants: a time the calendar has taken or
    /// in the hours to avoid is ruled out by code, as in every run, and never offered. With none
    /// left the run stops.
    func keeping(free: [DateInterval]?, avoid: HourRange?, _ pick: @escaping @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick?)
        -> @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick? {
        { [site] choice in
            guard choice.kind == .dateAndTime, free != nil || avoid != nil, choice.whens.contains(where: { $0 != nil }) else { return try await pick(choice) }
            let open = OutlineSlots.open(choice.whens, free: free, avoid: avoid, timeZone: site.calendar.timeZone).map(\.place)
            guard !open.isEmpty else { throw OutlineHandlers.Stop(description: "the person keeps the pick, and none of the page's times is free on the calendar") }
            return try await OutlineHandlers.pick(among: open, of: choice, by: pick)
        }
    }

    /// The site's items `choice` offers, each a link to its page, its form or a message to it, or,
    /// for several, to its own times (a clinic's doctors, each to theirs); nil when a link is to
    /// anything else or an item is there twice.
    static func items(_ choice: OutlineHandlers.Choice, site: KitSite) -> [KitItem]? {
        guard choice.kind == .choice, !choice.options.isEmpty, choice.targets.count == choice.options.count else { return nil }
        let named = choice.targets.map { $0.flatMap { site.spec.named(at: $0, calendar: site.calendar) } }
        var items = named.compactMap { if case .item(let item)? = $0 { item } else { nil } }
        if items.isEmpty, named.count > 1 { items = named.compactMap { if case .service(let item, _)? = $0 { item } else { nil } } }
        return items.count == named.count && Set(items.map(\.id)).count == items.count ? items : nil
    }

    /// What the site's records make of a group, for the handlers in a run that keeps the pick:
    /// before any pick, and with no phone to ask, when a choice left open stops the run.
    static func listing(_ choice: OutlineHandlers.Choice, site: KitSite) -> OutlineHandlers.Listing? {
        if items(choice, site: site) != nil { return .items }
        return choice.options.indices.allSatisfy { offered(choice, at: $0, site: site) != nil } ? .typed : nil
    }

    /// The same once the person may have picked an item.
    func listing(_ choice: OutlineHandlers.Choice) -> OutlineHandlers.Listing? {
        guard let picked = pickedItems.first, let items = Self.items(choice, site: site) else { return Self.listing(choice, site: site) }
        return .picked(items.firstIndex { $0.id == picked.id })
    }

    /// Whether `answers`, as they crossed the link's frame, are the run's own record of the picks,
    /// each and in order, the showing's among them.
    func crossed(_ answers: [LinkWire.ChoiceAnswer]) -> Bool {
        !answers.isEmpty && answers.map(\.pick) == answered && answered.contains(pick)
    }

    /// Whether the commitment's record holds everything the person picked on the phone, by code,
    /// whatever the rule found (the planner, 2026-12-22): an ask that names two items leaves the
    /// pick to the person, and the rule would take either. Where the ask keeps the pick, a site of
    /// several items whose item the person was never asked about holds nothing of theirs either.
    func holdsPicks(_ held: [Fact]) -> Bool {
        if keepsThePick, site.spec.items.count > 1, pickedItems.isEmpty { return false }
        return picked.allSatisfy { holds($0, in: held) }
    }

    /// Whether `held` has every fact the site's own template takes from `pick` alone, by label and
    /// value; a time, which stands as its start, by the start of the window held. A template that
    /// takes nothing from a pick can't show it, so it isn't held.
    func holds(_ pick: KitOffered, in held: [Fact]) -> Bool {
        let own = site.spec.offered(pick, calendar: site.calendar)
        return !own.isEmpty && own.allSatisfy { fact in
            held.contains { $0.label == fact.label && Self.same(fact.value, $0.value) }
        }
    }

    private static func same(_ own: Fact.Value, _ held: Fact.Value) -> Bool {
        if case .window(let start, let end, _) = own, start == end, case .window(let from, _, _) = held { return from == start }
        return own == held
    }

    /// Remembers the person's pick of `choice`'s option at `index` as the site's records name it.
    private func remember(_ choice: OutlineHandlers.Choice, at index: Int) {
        guard let pick = Self.offered(choice, at: index, site: site) else {
            unnamedPicks += 1
            return
        }
        if !site.spec.holdsLines { picked.removeAll { Self.sameKind($0, pick) } }
        picked.append(pick)
    }

    /// What the site's records call an option: what `OfferedCheck` types it as, what the address it
    /// links to is of, an item its words name, or a value of an item's own option (a size, a ticket).
    static func offered(_ choice: OutlineHandlers.Choice, at index: Int, site: KitSite) -> KitOffered? {
        let spec = site.spec
        guard choice.options.indices.contains(index) else { return nil }
        if let option = OfferedCheck.option(choice, at: index, spec: spec, calendar: site.calendar) { return option }
        if let target = choice.targets.indices.contains(index) ? choice.targets[index] : nil {
            if let named = spec.named(at: target, calendar: site.calendar) { return named }
        }
        let words = choice.options[index]
        if let id = item(named: words, in: spec), let item = spec.item(id) { return .item(item) }
        return spec.items.first { item in item.option.map { Set(choice.options).isSubset(of: $0.values) } ?? false }.map { .option($0, words) }
    }

    private static func sameKind(_ a: KitOffered, _ b: KitOffered) -> Bool {
        switch (a, b) {
        case (.item, .item), (.service, .service), (.time, .time), (.option, .option), (.reason, .reason): true
        case (.answer(let first, _), .answer(let second, _)): first.id == second.id
        default: false
        }
    }

    /// The choice's rows from the cinema's own records, one for each option in the page's
    /// order: nil unless each option is a link to one of its showings.
    static func rows(_ choice: OutlineHandlers.Choice, site: KitSite, atLeast: Int = 2) -> [ChoiceOption]? {
        let spec = site.spec
        guard choice.kind == .choice, spec.listsShowtimes, choice.targets.count == choice.options.count, choice.options.count >= atLeast else { return nil }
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
        guard choice.kind == .choice, spec.listsShowtimes, choice.targets.indices.contains(index), let target = choice.targets[index],
              let item = spec.items.first(where: { spec.path(.item, item: $0.id) == target }), let showing = item.showing else { return nil }
        return "\(item.name), tonight at \(showing.time), \(showing.site), \(showing.format)"
    }

    /// A choice of the site's items, of one item's services or of a form question's choices, typed
    /// from the site's own records (C3): each option a link to one of its items or services, or the
    /// options exactly one of its choice questions' choices, in order (each that choice). Nil when
    /// the records don't account for every option, or there are too few or too many for the phone.
    static func recordRows(_ choice: OutlineHandlers.Choice, site: KitSite, atLeast: Int = 2) -> [ChoiceOption]? {
        let spec = site.spec
        guard choice.kind == .choice, (atLeast...LinkWire.ChoiceAsk.most).contains(choice.options.count) else { return nil }
        if let items = items(choice, site: site) { return items.map { row($0, site: site) } }
        let services = choice.targets.compactMap { $0.flatMap { OfferedCheck.service($0, spec: spec) }?.service }
        if services.count == choice.options.count, Set(services.map(\.id)).count == services.count {
            return services.map { ChoiceOption(id: $0.id, host: spec.host, facts: named($0.name, price: $0.priceMinor, spec: spec)) }
        }
        guard let question = spec.questions.first(where: { $0.style == .choice && $0.choices == choice.options }) else { return nil }
        return choice.options.map { ChoiceOption(id: answerID(question.id, $0), name: $0, host: spec.host) }
    }

    /// An item as a row: its name, its price or its one service's, then what the site says of it
    /// (where it is, breakfast), so the person has more than a name to pick by.
    static func row(_ item: KitItem, site: KitSite) -> ChoiceOption {
        let services = item.services ?? []
        let price = item.priceMinor ?? (services.count == 1 ? services[0].priceMinor : nil)
        let said = (item.facts ?? []).map { Fact($0.label, $0.value.on(site.calendar), origin: .site) }
        return ChoiceOption(id: item.id, host: site.spec.host, facts: named(item.name, price: price, spec: site.spec) + said)
    }

    private static func named(_ name: String, price: Int?, spec: KitSpec) -> [Fact] {
        [Fact(ChoiceOption.Label.name, .text(name), origin: .site)]
            + (price.map { [Fact(ChoiceOption.Label.price, .money(Money(minorUnits: $0, currency: spec.currency)), origin: .site)] } ?? [])
    }

    /// A choice in the site's own words (the person's review, question 5, 2026-12-18): the page's
    /// question for it and each option's words as the page gives them, cut to a set length
    /// (`LinkWire.ChoiceAsk.cut`), each a fact of the site's, "question: option". A row's id is the
    /// site's id for the option where a record names it and no other row's is the same, else its
    /// place on the page. Nil for anything but a choice, or where the person keeps the pick
    /// (`atLeast` 1) a count too, of at most 12 options, each with words.
    static func pageRows(_ choice: OutlineHandlers.Choice, site: KitSite, atLeast: Int = 2) -> (question: String, rows: [ChoiceOption])? {
        guard choice.kind == .choice || (choice.kind == .count && atLeast == 1), (atLeast...LinkWire.ChoiceAsk.most).contains(choice.options.count) else { return nil }
        let words = choice.options.map(LinkWire.ChoiceAsk.cut)
        guard words.allSatisfy({ !$0.isEmpty }) else { return nil }
        let question = LinkWire.ChoiceAsk.cut(choice.heading)
        let ids = choice.options.indices.map { id(of: choice, at: $0, site: site) }
        let rows = words.enumerated().map { place, words in
            let id = ids[place].flatMap { id in ids.filter { $0 == id }.count == 1 ? id : nil } ?? "page=\(place)"
            return ChoiceOption(id: id, host: site.spec.host, facts: [Fact(question, .option(words), origin: .site)])
        }
        return (question, rows)
    }

    /// The site's id for a choice's option (milestone 9, C3): a link's item, one of its form
    /// question's answers, or the item an option names itself (`item(named:)`); nil when no record
    /// names it.
    static func id(of choice: OutlineHandlers.Choice, at index: Int, site: KitSite) -> ChoiceOption.ID? {
        let spec = site.spec
        guard choice.options.indices.contains(index) else { return nil }
        if let target = choice.targets.indices.contains(index) ? choice.targets[index] : nil,
           let item = spec.items.first(where: { spec.path(.item, item: $0.id) == target }) {
            return item.id
        }
        if let question = spec.questions.first(where: { $0.style == .choice && $0.choices == choice.options }) {
            return answerID(question.id, choice.options[index])
        }
        return item(named: choice.options[index], in: spec)
    }

    /// The site's item an option typed from the page names (the planner, 2026-12-18): the one item
    /// whose name equals the option's words after folding case, accents and spacing; nil for none
    /// or several. Exact equality with the site's own data: no word list, no likeness.
    static func item(named words: String, in spec: KitSpec) -> ChoiceOption.ID? {
        let folded = Rule.folded(words)
        let named = spec.items.filter { Rule.folded($0.name) == folded }
        return named.count == 1 ? named[0].id : nil
    }

    /// A form question's choice as a row's id: the question's id and the choice.
    nonisolated static func answerID(_ question: String, _ choice: String) -> ChoiceOption.ID {
        "\(question)=\(choice)"
    }

    /// The deciders with a choice the person decides: a cinema's showtimes from the first; any
    /// other once `decided` (the local layer) picks none and the site's records type its rows.
    func wrapping(_ decided: (@MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick?)?)
        -> @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick? {
        { [self] choice in
            let least = keepsThePick ? 1 : 2
            if let rows = Self.rows(choice, site: site, atLeast: least) {
                asked.append(rows)
                guard let index = try await person(rows) else { return nil }
                pick = rows[index].id
                remember(choice, at: index)
                return OutlineHandlers.Pick(index: index, by: .person)
            }
            if let picked = try await decided?(choice) {
                if picked.by == .localLayer, let source = picked.source {
                    sourcedPicks.append(SourcedPick(id: Self.id(of: choice, at: picked.index, site: site), source: source))
                }
                return picked
            }
            // Nothing decided it: the site's option stays, or an optional control is left (C3).
            if choice.keepsThePage { return nil }
            if let times = Self.timeRows(choice, site: site) {
                let made = try await pickTime(times)
                if let made { remember(choice, at: made.index) }
                return made
            }
            if let rows = Self.recordRows(choice, site: site, atLeast: least) {
                others.append(rows)
                guard let index = try await person(rows) else { return nil }
                otherPicks.append(rows[index].id)
                remember(choice, at: index)
                return OutlineHandlers.Pick(index: index, by: .person)
            }
            // No record types it (question 5): the person picks in the site's own words, and the
            // pick is recorded as theirs, by the site's id for it where a record names one.
            guard let page = Self.pageRows(choice, site: site, atLeast: least) else { return nil }
            others.append(page.rows)
            inSiteWords += 1
            let answer = try await chooser.choose(page.rows, task: task, question: page.question)
            answered.append(answer)
            guard let id = answer, let index = page.rows.firstIndex(where: { $0.id == id }) else { return nil }
            otherPicks.append(id)
            remember(choice, at: index)
            return OutlineHandlers.Pick(index: index, by: .person)
        }
    }

    /// A time group's rows from the site's own records (milestone 9, C2): for each option, the
    /// facts the time alone puts in the commitment's record, typed as the record types them (a
    /// window, a time), so the phone says each in its own words, the day's included; and its start.
    struct TimeRows {
        var rows: [ChoiceOption]
        var starts: [Date]
        /// The label of the record's fact for the time: a day's row and a run's carry it too.
        var label: String
    }

    /// Nil unless the choice is of times and the site's calendar types every one, each once, to a
    /// fact of the record's that's a time or a window.
    static func timeRows(_ choice: OutlineHandlers.Choice, site: KitSite) -> TimeRows? {
        let spec = site.spec
        guard choice.kind == .dateAndTime, !choice.options.isEmpty, choice.whens.count == choice.options.count else { return nil }
        let whens = choice.whens.compactMap(\.self)
        guard whens.count == choice.options.count, Set(whens).count == whens.count else { return nil }
        var times = TimeRows(rows: [], starts: [], label: "")
        for when in whens {
            guard let time = site.calendar.time(stated: when) else { return nil }
            let facts = spec.offered(.time(time), calendar: site.calendar)
            guard let timed = facts.first(where: { [.time, .window].contains($0.value.type) }) else { return nil }
            if times.label.isEmpty { times.label = timed.label }
            times.rows.append(ChoiceOption(id: when, host: spec.host, facts: facts))
            times.starts.append(site.calendar.start(time))
        }
        return times
    }

    /// The person's pick of a time (C2): among the times themselves when they fit one ask; past
    /// `most`, among their days first, then the times of the day picked; on one day, or on more
    /// days than fit, among consecutive runs of them first, each a window from its first start to
    /// its last. Every ask is the person's, recorded as any other choice's; nothing is dropped and
    /// nothing is picked for them.
    private func pickTime(_ times: TimeRows) async throws -> OutlineHandlers.Pick? {
        let most = LinkWire.ChoiceAsk.most
        let zone = site.calendar.timeZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var open = Array(times.rows.indices)
        if open.count > most { narrowedFirst += 1 }
        while open.count > most {
            var days: [(day: CalendarDay, places: [Int])] = []
            for place in open {
                let parts = calendar.dateComponents([.year, .month, .day], from: times.starts[place])
                guard let day = CalendarDay(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0) else { return nil }
                if let at = days.firstIndex(where: { $0.day == day }) { days[at].places.append(place) } else { days.append((day, [place])) }
            }
            let groups: [[Int]]
            let rows: [ChoiceOption]
            if (2...most).contains(days.count) {
                groups = days.map { $0.places }
                rows = days.map { ChoiceOption(id: "day=\($0.day)", host: site.spec.host, facts: [Fact(times.label, .date($0.day), origin: .site)]) }
            } else {
                let count = min(most, (open.count + most - 1) / most)
                let size = (open.count + count - 1) / count
                groups = stride(from: 0, to: open.count, by: size).map { Array(open[$0..<min($0 + size, open.count)]) }
                rows = groups.enumerated().map { run, places in
                    ChoiceOption(id: "run=\(run)", host: site.spec.host,
                                 facts: [Fact(times.label, .window(from: times.starts[places[0]], to: times.starts[places[places.count - 1]], zone: zone.identifier), origin: .site)])
                }
            }
            others.append(rows)
            guard let index = try await person(rows) else { return nil }
            otherPicks.append(rows[index].id)
            open = groups[index]
        }
        let rows = open.map { times.rows[$0] }
        others.append(rows)
        guard let index = try await person(rows) else { return nil }
        otherPicks.append(rows[index].id)
        return OutlineHandlers.Pick(index: open[index], by: .person)
    }

    /// The person's pick among `rows`, by its place; nil for none.
    private func person(_ rows: [ChoiceOption]) async throws -> Int? {
        let id = try await chooser.choose(rows, task: task)
        answered.append(id)
        return id.flatMap { id in rows.firstIndex { $0.id == id } }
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
    /// The local layer's picks on the outline in counts (C7's diagnostic 12, 2026-12-18): what each
    /// follows from, and whether its row carries an id of the site's records that the rule reads.
    /// Nil when it picked none.
    static func sourced(_ picks: [SourcedPick], items: Set<ChoiceOption.ID>) -> String? {
        guard !picks.isEmpty else { return nil }
        let fromAsk = picks.filter { $0.source == .ask }.count
        let byItem = picks.filter { $0.id.map(items.contains) == true }.count
        let byNone = picks.filter { $0.id == nil }.count
        return "the local layer picked \(picks.count) choice\(picks.count == 1 ? "" : "s") on the outline, \(fromAsk) from the ask and \(picks.count - fromAsk) from a decided fact: "
            + "\(byItem) by an item's id in the site's records, which the rule reads; \(picks.count - byItem - byNone) by a form answer's id; "
            + "\(byNone) by no id, the option's words not exactly one item's name"
    }

    /// The choices the person picked in the report, in counts: never a row's words or a mark.
    static func report(_ showtimes: RunShowtimes, signalled: KitSignal?, into run: RoomCheck) {
        if showtimes.keepsThePick {
            let asked = showtimes.asked.count + showtimes.others.count
            run.note("the ask keeps the pick for the person (milestone 9, C3): the local layer picked \(showtimes.sourcedPicks.count), "
                     + "\(asked) question\(asked == 1 ? "" : "s") went to the phone, and \(showtimes.pickedItems.isEmpty ? "none was the site's items" : "the person picked the site's item")")
        }
        if !showtimes.picked.isEmpty || showtimes.unnamedPicks > 0 {
            let held = signalled.map { signal in showtimes.picked.filter { showtimes.holds($0, in: signal.facts) }.count }
            run.note("the picks on the phone against the commitment, by the site's own records: "
                     + (held.map { "\($0) of \(showtimes.picked.count) held at the signal" } ?? "\(showtimes.picked.count) made, and no signal came")
                     + (showtimes.unnamedPicks > 0 ? "; \(showtimes.unnamedPicks) no record names, so not compared" : ""))
        }
        if !showtimes.others.isEmpty {
            let rows = showtimes.others.map(\.count)
            let typed = rows.count - showtimes.inSiteWords
            let how = showtimes.inSiteWords == 0
                ? "each typed from the site's own records, none of the page's text"
                : "\(typed) typed from the site's own records and \(showtimes.inSiteWords) in the site's own words under Threshold's fixed frame (question 5)"
            run.check(showtimes.otherPicks.count == showtimes.others.count,
                      "\(rows.count) choice\(rows.count == 1 ? "" : "s") the local layer didn't pick went to the phone (frames 72–73) as \(rows.map(String.init).joined(separator: ", ")) rows, "
                      + "\(how), and the person picked \(showtimes.otherPicks.count == rows.count ? "one each" : "\(showtimes.otherPicks.count)")")
        }
        if showtimes.narrowedFirst > 0 {
            run.note("\(showtimes.narrowedFirst) of them a choice of more times than one ask holds: the person picked a day, or a run of times, first, then among those (milestone 9, C2), each ask counted above")
        }
        if let phone = showtimes.chooser as? ScriptedPhoneChooser, phone.byExpectations > 0 {
            run.note("\(phone.byExpectations) of the phone's picks were the stand-in's, the first row the scenario's expectations hold: a development run's aid for the person, never the product's pick")
        }
        if let line = sourced(showtimes.sourcedPicks, items: Set(showtimes.site.spec.items.map(\.id))) { run.note(line) }
        guard showtimes.site.spec.listsShowtimes else { return }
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
            // Every answer, not only the last: a run that keeps the pick asks about the ticket too.
            let many = phone.answers.count > 1 ? "each of the stand-in's \(phone.answers.count) answers" : "the stand-in's answer"
            run.check(showtimes.crossed(phone.answers), "\(many) crossed the link's frame and decoded as the pick alone")
        }
    }
}

/// The phone's stand-in for the person's picks in development runs: a cinema's showtimes (C6)
/// and any other choice the local layer can't pick (milestone 9, C3). Its trigger check marks
/// showings from the scripted journal on its own side, as the phone's does, and the person's
/// stand-in picks the scenario's expected row: the showing, else the first unmarked one; any
/// other choice's expected item or answer, else the row the expectations hold, else the first
/// (milestone 9, C3: a form question nothing decided), each of those counted as the stand-in's. Its answer crosses the link's frame as the
/// phone sends it, so the Mac gets the pick alone; what it marked stays here, for the scenario's
/// check against the journal's labels.
@MainActor
public final class ScriptedPhoneChooser: Chooser {
    public let dropped = 0
    /// The rows the scenario expects picked, by id: its item, its lines' items, its answers.
    let picks: Set<ChoiceOption.ID>
    let now: Date
    let timeZone: TimeZone
    /// The rows the journal should mark, by id: the scenario's labels. Nil: not checked.
    let labels: Set<String>?
    /// The showings it was asked about, and those its trigger check marked, by id.
    public private(set) var rows: [ChoiceOption] = []
    public private(set) var marked: Set<ChoiceOption.ID> = []
    /// The answers as they crossed the frame, in order: what the Mac decoded.
    public private(set) var answers: [LinkWire.ChoiceAnswer] = []
    /// The last of them.
    public var sent: LinkWire.ChoiceAnswer? { answers.last }
    /// The scenario's expected facts, for a row no id names (milestone 9, C2), and the picks
    /// made by them: the stand-in's, never the product's.
    let expects: [KitExpected]
    public private(set) var byExpectations = 0
    /// The picks of the first row, nothing expected naming one (milestone 9, C3): the stand-in's.
    public private(set) var byFirst = 0

    public convenience init(pick: ChoiceOption.ID?, now: Date, timeZone: TimeZone = .current, labels: Set<String>? = nil) {
        self.init(picks: Set([pick].compactMap(\.self)), now: now, timeZone: timeZone, labels: labels)
    }

    public init(picks: Set<ChoiceOption.ID>, now: Date, timeZone: TimeZone = .current, labels: Set<String>? = nil, expects: [KitExpected] = []) {
        self.picks = picks
        self.now = now
        self.timeZone = timeZone
        self.labels = labels
        self.expects = expects
    }

    /// Whether the scenario's expectations hold `row`: each expected fact outside a group that
    /// the rule can compare with the row's fact of its label holds, and one at least does (a day
    /// against a window, by its day; a time against it, by its start).
    static func holds(_ row: ChoiceOption, _ expects: [KitExpected]) -> Bool {
        var held = false
        for fact in row.facts {
            for expected in expects where expected.group == nil && expected.label == fact.label {
                guard let decided = expected.decided else { continue }
                switch Rule.check(decided, against: fact.value) {
                case .holds: held = true
                case .fails: return false
                case .incomparable, .textDiffers: continue
                }
            }
        }
        return held
    }

    public func choose(_ options: [ChoiceOption], task: String) async throws -> ChoiceOption.ID? {
        var expected = options.first { picks.contains($0.id) }?.id
        // No row by id (a time, a day): the first the scenario's expectations hold (milestone 9,
        // C2; the planner, 2026-12-18), counted as the stand-in's.
        if expected == nil, let row = options.first(where: { Self.holds($0, expects) }) {
            expected = row.id
            byExpectations += 1
        }
        let chosen: ChoiceOption.ID?
        if options.contains(where: { $0.showing != nil }) {
            rows = options
            let samples = ScriptedHealth.samples(now: now, calendar: ScriptedHealth.calendar(timeZone))
            marked = Set(options.filter { !HealthJournal.triggerCheck($0.showing?.advisories ?? [], samples, now: now).isEmpty }.map(\.id))
            chosen = expected ?? options.first { !marked.contains($0.id) }?.id
        } else if let expected {
            chosen = expected
        } else {
            chosen = options.first?.id
            if chosen != nil { byFirst += 1 }
        }
        let body = try JSONEncoder().encode(LinkWire.ChoiceAnswer(request: UUID(), pick: chosen))
        let answer = try JSONDecoder().decode(LinkWire.ChoiceAnswer.self, from: body)
        answers.append(answer)
        return answer.pick
    }

    /// The rows a scenario expects picked (C3): its item, each line's item, and each answer as
    /// its question's row.
    public static func expected(_ target: KitTarget?) -> Set<ChoiceOption.ID> {
        guard let target else { return [] }
        var ids = Set([target.item].compactMap(\.self) + (target.lines ?? []).map(\.item))
        for (question, answer) in target.answers ?? [:] { ids.insert(RunShowtimes.answerID(question, answer)) }
        return ids
    }

    /// The scenario's check of its marks against the journal's labels, in counts.
    public var labelCheck: (passed: Bool, line: String)? {
        guard let labels, !rows.isEmpty else { return nil }
        let passed = marked == labels
        return (passed, "the phone's stand-in trigger check marked \(marked.count) of \(rows.count) showings on its own side, "
                    + (passed ? "the journal's labels' \(labels.count) exactly" : "not the journal's labels' \(labels.count) (\(marked.symmetricDifference(labels).count) differ)"))
    }
}
