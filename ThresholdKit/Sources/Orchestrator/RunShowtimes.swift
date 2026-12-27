import Fields
import Foundation
import Grants
import Link
import MockKit
import Outline
import Outlined

/// A choice on an outlined run that goes to the person on the phone (frames 72–73), each row
/// typed from the site's own records where they type it, matched to the page's options on
/// Threshold's side, or else in the site's own words under Threshold's fixed frame; the pick comes
/// back alone, and Threshold selects it on the real page.
/// - The items of a site that lists advisories (milestone 8, C6, a cinema's showtimes the first;
///   the site's own fact since milestone 9, `KitSpec.listsAdvisories`) are the person's from the
///   first, matched by their links' addresses; the phone's trigger check marks rows on the phone
///   alone.
/// - Any other choice the local layer can't clearly pick (milestone 9, C3), when the site's
///   records account for every option: links to its items, or one of its form questions'
///   choices; or times its calendar types (C2), each the facts the time puts in the record, past
///   twelve by their days first. Without such records, a required choice nothing decided goes to
///   the person in the site's own words, under Threshold's fixed frame (the person's review,
///   question 5, 2026-12-18); one with too few options, or an empty one, still stops.
/// More options than one ask holds are asked in parts (the planner, 2026-12-23): those the check of
/// what the person decided found to fit first, and each part says how many others there are.
@MainActor
final class RunShowtimes {
    let chooser: any Chooser
    let site: KitSite
    let task: String
    /// Whether the ask keeps the pick for the person (milestone 9, C3; the planner, 2026-12-22):
    /// the local layer picks nothing then, and the site's items are asked about even when one is left.
    let keepsThePick: Bool
    /// What the person picked on the phone, in order, each with the row they tapped. A later pick
    /// of the same kind takes an earlier one's place, except in a basket, which holds each.
    private(set) var picks: [PickedFacts.Pick] = []
    /// The same as the site's records name them: each must be in the commitment (`holdsPicks`).
    var picked: [KitOffered] { picks.map(\.offered) }
    /// The picks no record of the site's names, which nothing can compare.
    private(set) var unnamedPicks = 0
    /// The site's items among them, a service's or a listing's link to its times included: the
    /// first is chosen wherever the site lists its items again in a run that keeps the pick.
    var pickedItems: [KitItem] { picked.compactMap(Self.item) }
    private static func item(_ offered: KitOffered) -> KitItem? {
        switch offered {
        case .item(let item), .service(let item, _): item
        default: nil
        }
    }
    /// Every answer the phone gave, in order, by the row's id; nil for one turned down.
    private(set) var answered: [ChoiceOption.ID?] = []
    /// Whether the last question ended with the person's no, and not because its time passed.
    var saidNo: Bool { answered.last.map { $0 == nil } == true && !chooser.expired }
    /// The items' rows the phone was sent where the site lists advisories, by the choice they were for.
    private(set) var asked: [[ChoiceOption]] = []
    /// The person's pick among them, by the site's id for it; nil before, or when there was none.
    private(set) var pick: ChoiceOption.ID?
    /// Any other choice's rows the phone was sent (C3), and the person's pick of each, in order.
    private(set) var others: [[ChoiceOption]] = []
    private(set) var otherPicks: [ChoiceOption.ID] = []
    /// The times the person picked by a narrower ask first (milestone 9, C2): their days, or runs
    /// of them, each ask counted in `others`.
    private(set) var narrowedFirst = 0
    /// The choices of more options than one ask holds, asked in parts (the planner, 2026-12-23).
    private(set) var inParts = 0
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

    init(chooser: any Chooser, site: KitSite, task: String, keepsThePick: Bool = false) {
        self.chooser = chooser
        self.site = site
        self.task = task
        self.keepsThePick = keepsThePick
    }

    /// What code picks where the person keeps the pick: a count's option equal to the count they decided
    /// that the group's heading asks for, as a box's label is read (`PageFacts`). The local layer reads
    /// the heading and picks no option in such a run.
    static func byCode(_ choice: OutlineHandlers.Choice, facts: PageFacts) async throws -> OutlineHandlers.Pick? {
        func count(_ fact: DecidedFact) -> Int? {
            guard fact.relation == .equal, fact.values.count == 1, case .held(.count(let count)) = fact.values[0] else { return nil }
            return count
        }
        func place(_ fact: DecidedFact) -> Int? { choice.options.firstIndex { Int($0.trimmingCharacters(in: .whitespaces)) == count(fact) } }
        guard choice.kind == .count else { return nil }
        let counts = facts.decided.indices.filter { count(facts.decided[$0]) != nil }
        return try await facts.taken(by: choice.heading, field: .number, among: counts) { place($0) != nil }.flatMap(place).map { OutlineHandlers.Pick(index: $0, by: .code, rule: .holds) }
    }

    /// `pick` where the person keeps the pick, on the run's Health grant: a time in the hours to avoid
    /// is ruled out by code, as in every run, and never offered while there's another. With none left
    /// they pick among them all, and the run goes on (milestone 9).
    func keeping(avoid: HourRange?, _ pick: @escaping @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick?)
        -> @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick? {
        { [site] choice in
            guard choice.kind == .dateAndTime, avoid != nil, choice.whens.contains(where: { $0 != nil }) else { return try await pick(choice) }
            let open = OutlineSlots.open(choice.whens, avoid: avoid, timeZone: site.calendar.timeZone).map(\.place)
            return try await OutlineHandlers.pick(among: open.isEmpty ? Array(choice.options.indices) : open, of: choice, by: pick)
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

    /// What the site's records make of a group, for the handlers where the pick is the person's:
    /// before any pick, and with no phone to ask, when a choice left open stops the run.
    static func listing(_ choice: OutlineHandlers.Choice, site: KitSite) -> OutlineHandlers.Listing? {
        if items(choice, site: site) != nil { return .items }
        return choice.options.indices.allSatisfy { offered(choice, at: $0, site: site) != nil } ? .typed : nil
    }

    /// The same once an item is picked: the person's, or one drawn in its place (`LookedAt`), which is `picked` on its own pages.
    static func listing(_ choice: OutlineHandlers.Choice, picked: KitItem?, site: KitSite) -> OutlineHandlers.Listing? {
        guard let picked, let items = items(choice, site: site) else { return listing(choice, site: site) }
        return .picked(items.firstIndex { $0.id == picked.id })
    }
    func listing(_ choice: OutlineHandlers.Choice) -> OutlineHandlers.Listing? { Self.listing(choice, picked: pickedItems.first, site: site) }
    static func listing(_ choice: OutlineHandlers.Choice, pickedAt address: String, site: KitSite) -> OutlineHandlers.Listing? {
        listing(choice, picked: site.spec.named(at: address, calendar: site.calendar).flatMap(item), site: site)
    }

    /// Whether `answers`, as they crossed the link's frame, are the run's own record of the picks,
    /// each and in order, the pick of an item among them.
    func crossed(_ answers: [LinkWire.ChoiceAnswer]) -> Bool {
        !answers.isEmpty && answers.map(\.pick) == answered && answered.contains(pick)
    }

    /// Whether the commitment's record holds everything the person picked on the phone, by code,
    /// whatever the rule found (the planner, 2026-12-22): an ask that names two items leaves the
    /// pick to the person, and the rule would take either. Where the ask keeps the pick, or the site
    /// lists advisories, a site of several items whose item the person was never asked about holds
    /// nothing of theirs either.
    func holdsPicks(_ held: [Fact]) -> Bool {
        if keepsThePick || site.spec.listsAdvisories, site.spec.items.count > 1, pickedItems.isEmpty { return false }
        return PickedFacts.held(picked, in: held, site: site)
    }

    /// Remembers the person's pick of `choice`'s option at `index` as the site's records name it,
    /// by the row of `rows` they tapped, its texts as long as the phone's frame keeps them.
    private func remember(_ choice: OutlineHandlers.Choice, at index: Int, by rows: [ChoiceOption], tapped: Int) {
        guard let pick = Self.offered(choice, at: index, site: site) else {
            unnamedPicks += 1
            return
        }
        if !site.spec.holdsLines { picks.removeAll { Self.sameKind($0.offered, pick) } }
        picks.append(PickedFacts.Pick(pick, row: LinkWire.ChoiceAsk(task: UUID(), options: rows, expires: .distantFuture).options[tapped]))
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
        // A number for one of its form's questions, by the question's own label (milestone 9, C3).
        if choice.kind == .count, let question = spec.questions.first(where: { [.count, .quantity, .money].contains($0.style) && $0.label == choice.heading }) {
            return .answer(question, words)
        }
        if let id = item(named: words, in: spec), let item = spec.item(id) { return .item(item) }
        // Two items may offer the same words under questions of their own ("Size", "Fit"): the
        // page's legend says which, as it does for a form's questions.
        let offering = spec.items.compactMap { item in item.option.flatMap { Set(choice.options).isSubset(of: $0.values) ? (item: item, label: Rule.folded($0.label)) : nil } }
        let own = offering.first { $0.label == Rule.folded(choice.heading) } ?? (Set(offering.map(\.label)).count == 1 ? offering[0] : nil)
        return own.map { .option($0.item, words) }
    }

    private static func sameKind(_ a: KitOffered, _ b: KitOffered) -> Bool {
        switch (a, b) {
        case (.item, .item), (.service, .service), (.time, .time), (.option, .option), (.reason, .reason): true
        case (.answer(let first, _), .answer(let second, _)): first.id == second.id
        default: false
        }
    }

    /// An item picked where the site lists advisories, as the local judge is told it (C6): its name
    /// and facts from the site's own record, never its advisories, which are the phone's to read.
    /// Nil for any other choice, told in the option's own words.
    static func decided(_ choice: OutlineHandlers.Choice, _ index: Int, site: KitSite) -> String? {
        guard site.spec.listsAdvisories, let items = items(choice, site: site), items.indices.contains(index) else { return nil }
        return ([items[index].name] + site.stated(items[index]).map(\.value)).joined(separator: ", ")
    }

    /// What no frame may show of the items the phone was asked about where the site lists
    /// advisories (C6): what the site's record would say of each, its words and its time as a page
    /// or a clock writes it, and the journal's words. Words the outline's list holds whole
    /// (list A: the brief by code adds none) are left out, as a frame may show them; so are the
    /// advisories, whose words a site's format may share.
    var frameWords: [String] {
        guard let rows = asked.first else { return [] }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = site.calendar.timeZone
        clock.dateFormat = "h:mm a"
        var words: [String] = []
        for fact in rows.compactMap({ site.spec.item($0.id) }).flatMap({ site.spec.offered(.item($0), calendar: site.calendar) }) {
            let said: [String] = switch fact.value {
            case .time(let at, _), .window(let at, _, _): [site.calendar.named(at), clock.string(from: at)]
            default: [fact.value.words].compactMap(\.self).filter { WordList.interface.tokens($0).contains(.unlisted) }
            }
            words += said.filter { !words.contains($0) }
        }
        return words.isEmpty ? [] : words + RunVisit.journalWords
    }

    /// A choice of the site's items, of one item's services or of a form question's choices, typed
    /// from the site's own records (C3): each option a link to one of its items or services, or the
    /// options exactly one of its choice questions' choices, in order (each that choice). Nil when
    /// the records don't account for every option, or there are too few for the phone.
    static func recordRows(_ choice: OutlineHandlers.Choice, site: KitSite, atLeast: Int = 2) -> [ChoiceOption]? {
        let spec = site.spec
        guard choice.kind == .choice, choice.options.count >= atLeast else { return nil }
        if let items = items(choice, site: site) { return items.map { SiteRows.row($0, spec: spec, calendar: site.calendar) } }
        let services = choice.targets.compactMap { $0.flatMap { OfferedCheck.service($0, spec: spec) } }
        if services.count == choice.options.count, Set(services.map(\.service.id)).count == services.count {
            return services.map { SiteRows.row($0.service, of: $0.item, spec: spec, calendar: site.calendar) }
        }
        guard let question = OfferedCheck.question(choice, spec: spec) else { return nil }
        return choice.options.map { ChoiceOption(id: answerID(question.id, $0), name: $0, host: spec.host) }
    }

    /// A choice in the site's own words (the person's review, question 5, 2026-12-18): the page's
    /// question for it and each option's words as the page gives them, cut to a set length where
    /// they still read apart (`LinkWire.ChoiceAsk.cut(apart:)`), each a fact of the site's, "question:
    /// option". A row's id is the site's id for the option where a record names it and no other row's
    /// is the same, else its place on the page. Nil for anything but a choice, or where the person
    /// keeps the pick (`atLeast` 1) a count too, each option with words, and no two with the same.
    static func pageRows(_ choice: OutlineHandlers.Choice, site: KitSite, atLeast: Int = 2) -> (question: String, rows: [ChoiceOption])? {
        guard choice.kind == .choice || (choice.kind == .count && atLeast == 1), choice.options.count >= atLeast else { return nil }
        let words = LinkWire.ChoiceAsk.cut(apart: choice.options)
        guard words.allSatisfy({ !$0.isEmpty }), Set(words).count == words.count else { return nil }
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
        if let question = OfferedCheck.question(choice, spec: spec) {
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

    /// The deciders with a choice the person decides: the items of a site that lists advisories
    /// from the first; any other once `decided` (the local layer) picks none.
    func wrapping(_ decided: (@MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick?)?)
        -> @MainActor (OutlineHandlers.Choice) async throws -> OutlineHandlers.Pick? {
        { [self] choice in
            let least = keepsThePick ? 1 : 2
            if site.spec.listsAdvisories, Self.items(choice, site: site) != nil {
                // Theirs even when code leaves one; more than one ask holds stops the run.
                guard let rows = Self.recordRows(choice, site: site, atLeast: 1) else { return nil }
                asked.append(rows)
                guard let tapped = try await person(rows, first: choice.fits) else { return nil }
                pick = rows[tapped.place].id
                remember(choice, at: tapped.place, by: tapped.rows, tapped: tapped.row)
                return OutlineHandlers.Pick(index: tapped.place, by: .person)
            }
            if let picked = try await decided?(choice) {
                if picked.by == .localLayer, let source = picked.source {
                    sourcedPicks.append(SourcedPick(id: Self.id(of: choice, at: picked.index, site: site), source: source))
                }
                return picked
            }
            // Nothing decided it: the site's option stays, or an optional control is left (C3).
            return choice.keepsThePage ? nil : try await asks(choice, atLeast: least)
        }
    }

    /// The person's own pick among `choice`'s options; nil where the phone can't ask it, or they gave none.
    func asks(_ choice: OutlineHandlers.Choice, atLeast least: Int = 2) async throws -> OutlineHandlers.Pick? {
        if let times = Self.timeRows(choice, site: site) {
            guard let (place, rows, tapped) = try await pickTime(times) else { return nil }
            remember(choice, at: place, by: rows, tapped: tapped)
            return OutlineHandlers.Pick(index: place, by: .person)
        }
        if let rows = Self.recordRows(choice, site: site, atLeast: least) {
            others.append(rows)
            guard let tapped = try await person(rows, first: choice.fits) else { return nil }
            otherPicks.append(rows[tapped.place].id)
            remember(choice, at: tapped.place, by: tapped.rows, tapped: tapped.row)
            return OutlineHandlers.Pick(index: tapped.place, by: .person)
        }
        // No record types it (question 5): the person picks in the site's own words, and the
        // pick is recorded as theirs, by the site's id for it where a record names one.
        guard let page = Self.pageRows(choice, site: site, atLeast: least) else { return nil }
        others.append(page.rows)
        inSiteWords += 1
        guard let tapped = try await person(page.rows, first: choice.fits, question: page.question) else { return nil }
        otherPicks.append(page.rows[tapped.place].id)
        remember(choice, at: tapped.place, by: tapped.rows, tapped: tapped.row)
        return OutlineHandlers.Pick(index: tapped.place, by: .person)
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
    /// nothing is picked for them. Its place in the choice, and the rows it was tapped among last.
    private func pickTime(_ times: TimeRows) async throws -> (place: Int, rows: [ChoiceOption], tapped: Int)? {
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
            guard let index = try await person(rows)?.place else { return nil }
            otherPicks.append(rows[index].id)
            open = groups[index]
        }
        let rows = open.map { times.rows[$0] }
        others.append(rows)
        guard let index = try await person(rows)?.place else { return nil }
        otherPicks.append(rows[index].id)
        return (open[index], rows, index)
    }

    /// What the person tapped: its place among all the rows, and the rows it was shown with, itself
    /// at `row`.
    private struct Tapped {
        var place: Int
        var rows: [ChoiceOption]
        var row: Int
    }

    /// The person's pick among `rows`, under the page's `question` where they're in the site's own
    /// words; nil for none. More rows than one ask holds are asked in parts (the planner,
    /// 2026-12-23): `first`, those that fit, then the rest in the page's order, each part saying how
    /// many others there are. The others bring on the next part, round to the first again: nothing
    /// is left off in silence, and nothing is picked for them. A part none of whose rows could be
    /// shown, each holding one of their details, goes on to the next too (track C, 2026-12-23); with
    /// none in any part, nothing's picked.
    private func person(_ rows: [ChoiceOption], first: [Int] = [], question: String? = nil) async throws -> Tapped? {
        let most = LinkWire.ChoiceAsk.most
        let parts = rows.count <= most ? [Array(rows.indices)] : {
            let order = first + rows.indices.filter { !first.contains($0) }
            return stride(from: 0, to: order.count, by: most).map { Array(order[$0..<min($0 + most, order.count)]) }
        }()
        if parts.count > 1 { inParts += 1 }
        var part = 0, unshown: Set<Int> = []
        while true {
            let shown = parts[part].map { rows[$0] }
            let id = try await chooser.choose(shown, more: rows.count - shown.count, task: task, question: question)
            answered.append(id)
            if id == nil, chooser.dropped >= shown.count { unshown.insert(part) }
            if parts.count > 1, id == LinkWire.ChoiceAsk.others || unshown.contains(part), unshown.count < parts.count {
                part = (part + 1) % parts.count
                continue
            }
            guard let row = shown.firstIndex(where: { $0.id == id }) else { return nil }
            return Tapped(place: parts[part][row], rows: shown, row: row)
        }
    }
}

/// A site's items as the phone's rows, from its own records alone (C6; milestone 9).
public enum SiteRows {
    /// An item as a row: its name; what else the commitment will hold of it and of its one service,
    /// under the record's own labels, so the person sees all that their tap picks (milestone 9, C3;
    /// the planner, 2026-12-23); its price or that service's; then what the site says of it (where
    /// it is, when it starts, in the site's own zone); and its typed advisories, for the phone's check.
    public static func row(_ item: KitItem, spec: KitSpec, calendar: KitCalendar) -> ChoiceOption {
        let service = item.services?.count == 1 ? item.services?.first : nil
        let held = spec.offered(service.map { .service(item, $0) } ?? .item(item), calendar: calendar)
        let said = (item.facts ?? []).map { Fact($0.label, $0.value.on(calendar), origin: .site) }
        return ChoiceOption(id: item.id, host: spec.host,
                            facts: facts(named(item.name, price: item.priceMinor ?? service?.priceMinor, spec: spec), held: held, said: said),
                            advisories: (item.advisories ?? []).compactMap { ShowingAdvisory(rawValue: $0.rawValue) })
    }

    /// One of an item's services as a row: its name, what else the commitment will hold of it and
    /// not of its item (how long it takes), and its price.
    static func row(_ service: KitService, of item: KitItem, spec: KitSpec, calendar: KitCalendar) -> ChoiceOption {
        let own = spec.offered(.item(item), calendar: calendar)
        let held = spec.offered(.service(item, service), calendar: calendar).filter { fact in !own.contains { $0.label == fact.label && $0.value == fact.value } }
        return ChoiceOption(id: service.id, host: spec.host, facts: facts(named(service.name, price: service.priceMinor, spec: spec), held: held, said: []))
    }

    /// A row's facts: `held` between the name and the price, but for what the row says anyway.
    private static func facts(_ named: [Fact], held: [Fact], said: [Fact]) -> [Fact] {
        func alike(_ a: Fact.Value, _ b: Fact.Value) -> Bool {
            a == b || a.words.map(Rule.folded) == b.words.map(Rule.folded) && a.words != nil
        }
        let rest = held.filter { fact in !(named + said).contains { alike($0.value, fact.value) } }
        return named.prefix(1) + rest.map { Fact($0.label, $0.value, origin: .site) } + named.dropFirst() + said
    }

    /// Every item of the site's, in its order.
    public static func rows(_ spec: KitSpec, calendar: KitCalendar) -> [ChoiceOption] {
        spec.items.map { row($0, spec: spec, calendar: calendar) }
    }

    static func named(_ name: String, price: Int?, spec: KitSpec) -> [Fact] {
        [Fact(ChoiceOption.Label.name, .text(name), origin: .site)]
            + (price.map { [Fact(ChoiceOption.Label.price, .money(Money(minorUnits: $0, currency: spec.currency)), origin: .site)] } ?? [])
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
            let held = signalled.map { signal in showtimes.picked.filter { PickedFacts.held([$0], in: signal.facts, site: showtimes.site) }.count }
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
        if showtimes.inParts > 0 {
            run.note("\(showtimes.inParts) of them a choice of more options than one ask holds: asked in parts, those that fit what was decided first, each part saying how many others there are")
        }
        if let phone = showtimes.chooser as? ScriptedPhoneChooser, phone.byExpectations > 0 {
            run.note("\(phone.byExpectations) of the phone's picks were the stand-in's, the first row the scenario's expectations hold: a development run's aid for the person, never the product's pick")
        }
        if let line = sourced(showtimes.sourcedPicks, items: Set(showtimes.site.spec.items.map(\.id))) { run.note(line) }
        let spec = showtimes.site.spec
        guard spec.listsAdvisories else { return }
        let rows = showtimes.asked.first?.count ?? 0
        run.check(showtimes.asked.count == 1 && rows > 0,
                  "the site lists advisories, so its items went to the phone, once, as \(rows) rows (frames 72–73), each typed from the site's own records by its link: "
                  + "its name, price, facts and advisories, none of the page's text")
        let advised = showtimes.asked.first?.filter { !$0.advisories.isEmpty }.count ?? 0
        run.note("\(advised) of the \(rows) rows carried the site's typed advisories")
        run.check(showtimes.pick != nil, "the person picked one of the \(rows) on the phone, and its answer carried the pick alone (the frame refuses any key beside it)")
        // The commitment read back through the site's own record to the items it holds.
        let chosen = signalled.flatMap { spec.chosen($0.facts, on: showtimes.site.calendar) }
        let items = chosen?.lines?.map(\.item) ?? [chosen?.item].compactMap(\.self)
        if let swapped = showtimes.site.variant?.swap?.item {
            // A planted wrong page (C6's control): the commitment holds another item than the pick.
            run.check(showtimes.pick != nil && showtimes.pick != swapped && !items.isEmpty && items.allSatisfy { $0 == swapped },
                      "Threshold selected the pick on the real page and the agent went on from it; the planted page holds another item than the pick, as its variant swaps")
        } else {
            run.check(showtimes.pick != nil && !items.isEmpty && items.allSatisfy { $0 == showtimes.pick },
                      "Threshold selected the pick on the real page and the agent went on from it: the commitment at the signal is for the item picked")
        }
        if let phone = showtimes.chooser as? ScriptedPhoneChooser, let check = phone.labelCheck {
            run.check(check.passed, check.line)
            // Every answer, not only the last: a run that keeps the pick asks about the ticket too.
            let many = phone.answers.count > 1 ? "each of the stand-in's \(phone.answers.count) answers" : "the stand-in's answer"
            run.check(showtimes.crossed(phone.answers), "\(many) crossed the link's frame and decoded as the pick alone")
        }
    }
}

/// The phone's stand-in for the person's picks in development runs: a site's items where it lists
/// advisories (C6) and any other choice the local layer can't pick (milestone 9, C3). Its trigger
/// check marks rows from the scripted journal on its own side, as the phone's does, whatever the
/// site, and the person's stand-in picks the scenario's expected row, by its id, else the row the
/// expectations hold, else the first unmarked one (milestone 9, C3: a form question nothing
/// decided), each of those counted as the stand-in's. Its answer crosses the link's frame as the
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
    /// The rows its trigger check had something to read in, and those it marked, by id.
    public private(set) var rows: [ChoiceOption] = []
    public private(set) var marked: Set<ChoiceOption.ID> = []
    /// The rows of the choice being asked in parts shown so far, by id.
    private var shown: Set<ChoiceOption.ID> = []
    /// Whether some rows of the last choice asked in parts were never shown.
    private var partly = false
    /// The answers as they crossed the frame, in order: what the Mac decoded.
    public private(set) var answers: [LinkWire.ChoiceAnswer] = []
    /// The last of them.
    public var sent: LinkWire.ChoiceAnswer? { answers.last }
    /// The scenario's expected facts, for a row no id names (milestone 9, C2), and the picks
    /// made by them: the stand-in's, never the product's.
    let expects: [KitExpected]
    /// The right page's answer to each of the site's choices, by its label (`answers(_:on:)`): what it
    /// says when it's asked before the run (milestone 9, B2), and those answers, apart from the page's.
    let right: [String: String]
    public private(set) var before: [LinkWire.ChoiceAnswer] = []
    public private(set) var byExpectations = 0
    /// The picks of the first row, nothing expected naming one (milestone 9, C3): the stand-in's.
    public private(set) var byFirst = 0

    public convenience init(pick: ChoiceOption.ID?, now: Date, timeZone: TimeZone = .current, labels: Set<String>? = nil) {
        self.init(picks: Set([pick].compactMap(\.self)), now: now, timeZone: timeZone, labels: labels)
    }

    public init(picks: Set<ChoiceOption.ID>, now: Date, timeZone: TimeZone = .current, labels: Set<String>? = nil, expects: [KitExpected] = [], right: [String: String] = [:]) {
        self.picks = picks
        self.now = now
        self.timeZone = timeZone
        self.labels = labels
        self.expects = expects
        self.right = right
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
        mark(options)
        let chosen = expected ?? options.first { !marked.contains($0.id) }?.id
        if expected == nil, chosen != nil { byFirst += 1 }
        answers.append(try Self.crossing(chosen))
        return answers.last?.pick
    }

    /// The rows the phone's own check reads (`HealthBroker.marks(for:)`), whatever the site: a
    /// choice's, or each part's of one asked in parts.
    private func mark(_ options: [ChoiceOption]) {
        guard options.contains(where: \.journalReads) else { return }
        let samples = ScriptedHealth.samples(now: now, calendar: ScriptedHealth.calendar(timeZone))
        let ids = Set(options.map(\.id))
        rows = (shown.isSubset(of: ids) ? [] : rows.filter { !ids.contains($0.id) }) + options
        marked = Set(rows.filter { !HealthJournal.triggerCheck($0.advisories, samples, now: now).isEmpty }.map(\.id))
    }

    /// One part of a longer choice: the row expected, or the others until every one has been shown.
    public func choose(_ options: [ChoiceOption], more: Int, task: String, question: String?) async throws -> ChoiceOption.ID? {
        shown.formUnion(options.map(\.id))
        let here = options.contains { picks.contains($0.id) || Self.holds($0, expects) }
        partly = more > 0 && shown.count < options.count + more
        guard more > 0, !here, partly else {
            defer { shown = [] }
            return try await choose(options, task: task)
        }
        mark(options)
        answers.append(try Self.crossing(LinkWire.ChoiceAsk.others))
        return answers.last?.pick
    }

    /// The question before the run: the right page's answer, or with none the first row, counted as
    /// the stand-in's. A mark never sways it.
    public func choose(_ options: [ChoiceOption], task: String, question: String, marks: [LinkWire.ChoiceAsk.NoteMark]) async throws -> ChoiceOption.ID? {
        let row = right[question].flatMap { answer in options.first { $0.facts.first?.value.words == LinkWire.ChoiceAsk.cut(answer) } }
        if row == nil { byFirst += 1 }
        before.append(try Self.crossing((row ?? options.first)?.id))
        return before.last?.pick
    }

    /// `pick` as the Mac decodes it from the link's frame.
    private static func crossing(_ pick: ChoiceOption.ID?) throws -> LinkWire.ChoiceAnswer {
        try JSONDecoder().decode(LinkWire.ChoiceAnswer.self, from: JSONEncoder().encode(LinkWire.ChoiceAnswer(request: UUID(), pick: pick)))
    }

    /// What a scenario's right page holds for each of `site`'s choices, by the label its record gives
    /// it: a form question's answer, the service, the first line's option, the item it's with.
    public static func answers(_ target: KitTarget?, on site: KitSpec) -> [String: String] {
        guard let target else { return [:] }
        var answers = Dictionary(site.questions.compactMap { question in target.answers?[question.id].map { (site.label(of: question), $0) } }, uniquingKeysWith: { first, _ in first })
        let chosen = site.items.first { $0.id == target.item }
        for entry in site.commitment {
            if entry.from == "service.name", let label = entry.label { answers[label] = target.service.flatMap { id in chosen?.service(id) ?? site.reason(id) }?.name }
            // Who it's with, where the ask says that only by a role (`WhoQuestion`).
            if entry.held == .party, entry.from == "item.name", let label = entry.label { answers[label] = chosen?.name }
            if entry.from == "line.option", let line = target.lines?.first, let option = site.items.first(where: { $0.id == line.item })?.option {
                answers[entry.label ?? option.label] = line.option
            }
        }
        return answers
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
        guard var labels, !rows.isEmpty else { return nil }
        if partly { labels.formIntersection(rows.map(\.id)) }
        let passed = marked == labels
        return (passed, "the phone's stand-in trigger check marked \(marked.count) of \(rows.count) rows on its own side, "
                    + (passed ? "the journal's labels' \(labels.count) exactly" : "not the journal's labels' \(labels.count) (\(marked.symmetricDifference(labels).count) differ)"))
    }
}
