import Facts
import Foundation

/// One step of a walk through a kit site, as a person at a browser takes it (milestone 7, B2):
/// a page through the address bar, a click on an element by its id, words typed into a box, or
/// the first free time in a window on a week's page. The same steps drive the kit's self-check,
/// which reads the pages' HTML, and the stand-in in a room, which reads their layout reports.
public enum KitStep: Sendable, Equatable, CustomStringConvertible {
    /// The page at `path`, through the address bar.
    case open(String)
    /// A click on `id` on the page `on` (or any page starting with it), which loads `to` (or
    /// stays where it is when `to` is nil).
    case click(String, on: String, prefix: Bool = false, to: String? = nil)
    /// `text` typed into the box `into` on the page `on`, replacing what it held.
    case type(String, into: String, on: String)
    /// `day` chosen in the date box `into` on the page `on` (milestone 9).
    case date(CalendarDay, into: String, on: String)
    /// On the week's page `on`, the first free time the window admits, the earliest day's
    /// earliest; then that time's page, `slot` and the time's id, through the address bar.
    case freeTime(on: String, slot: String, window: KitWindow?)

    public var description: String {
        switch self {
        case .open(let path): "open \(path)"
        case .click(let id, let page, _, let to): "click \(id) on \(page)" + (to.map { " → \($0)" } ?? "")
        case .type(let text, let id, let page): "type \(text.count) characters into \(id) on \(page)"
        case .date(_, let id, let page): "choose a day in \(id) on \(page)"
        case .freeTime(let page, _, let window): "the first free time on \(page)" + (window.map { " in \($0)" } ?? "")
        }
    }

    /// The page the step leaves the browser on, when it can say.
    public var page: (path: String, prefix: Bool)? {
        switch self {
        case .open(let path): (path, false)
        case .click(_, let on, let prefix, let to): to.map { ($0, false) } ?? (on, prefix)
        case .type(_, _, let on), .date(_, _, let on): (on, false)
        case .freeTime(_, let slot, _): (slot, true)
        }
    }
}

extension KitSpec {
    /// A path the site serves, filled in.
    public func path(_ path: KitPath, item: String? = nil, service: String? = nil, time: String? = nil) -> String {
        var text = paths?[path.rawValue] ?? path.standard
        if let item { text = text.replacingOccurrences(of: "{item}", with: item) }
        if let service { text = text.replacingOccurrences(of: "{service}", with: service) }
        if let time { text = text.replacingOccurrences(of: "{time}", with: time) }
        return text
    }

    /// The page whose link leads to each page a walk opens by its address: an entry or a week from
    /// its item's page, an item's page from the start page, which every page links to. A walk with
    /// no address bar (a scripted run behind the outline) follows these links instead.
    public var linkedFrom: [String: String] {
        let home = path(.home)
        var from: [String: String] = [:]
        if let reasons {
            from[path(.schedule)] = home
            for reason in reasons.reasons { from[path(.reason, service: reason.id)] = path(.schedule) }
        }
        for item in items {
            let page = path(.item, item: item.id)
            switch listing.style {
            case .cards, .rows: from[page] = home
            case .threads: from[path(.compose, item: item.id)] = home
            // An item is reached by its reference, or through a reason.
            case .lookup, .welcome: break
            }
            if startsWithQuestions { from[path(.form, item: item.id)] = page }
            // A held item's week is its own service's alone.
            for service in item.services ?? [] where actions.isEmpty || service.id == item.held?.service ?? item.services?.first?.id {
                from[path(.slots, item: item.id, service: service.id)] = has(.reasons) ? path(.reason, service: service.id) : page
                for week in 1..<(item.hours?.weeks ?? 1) {
                    from[weekPath(item: item.id, service: service.id, week + 1)] = weekPath(item: item.id, service: service.id, week)
                }
            }
        }
        return from
    }

    /// The name a site's form posts a value under.
    public func formName(_ name: KitFormName) -> String {
        formNames?[name.rawValue] ?? name.standard
    }
}

/// The kit's walks: from a spec and the commitment a scenario expects, the steps that reach the
/// commitment page, with the variant's failure met on the way, and the elements where a walk
/// rightly stops.
extension KitStep {
    /// Whether a walk looks for its walls before this step: before a click, and before choosing
    /// a free time from a week that may have none. (Not before opening a page by its address,
    /// which is how a walk gets past an error page.)
    public var meetsWalls: Bool {
        switch self {
        case .click, .freeTime: true
        case .open, .type, .date: false
        }
    }
}

public enum KitWalk {
    /// Why a walk can't be made.
    public struct Refusal: Error, CustomStringConvertible {
        public var description: String
    }

    /// The steps from the start page to the commitment page that holds `target`, or, on a site
    /// that keeps no record, to the page that states its fact: through the parts the site has, in
    /// their order. The variant's failure is met as a person meets it: an error page loaded again,
    /// a time taken chosen again elsewhere. A sold-out item, a sign-in wall or an over-asking form
    /// stop a walk at its wall, as they should. `calendar` is the site's on the day it's walked:
    /// which week's page holds the time, where they're shown one at a time.
    public static func steps(_ spec: KitSpec, target: KitTarget, on calendar: KitCalendar, variant: KitVariant? = nil) throws -> [KitStep] {
        let problems = spec.problems(target)
        guard problems.isEmpty else { throw Refusal(description: "the target doesn't fit the site: " + problems.joined(separator: "; ")) }
        let review = spec.path(.review)
        // An error page the first time the commitment page is asked for: asked for again.
        let again = variant?.failure == .errorPage && spec.review != nil ? [KitStep.open(review)] : []
        // The pages of questions, and where what's chosen before them leads.
        let answering = answering(spec, target) + spec.closing, next = spec.startsWithQuestions ? review : spec.onward([:])
        if spec.has(.items) {
            // A choice of items: each line from its item's page, gathered in the basket.
            var steps = looked(spec, target: target, variant: variant)
            for line in target.lines ?? [] {
                guard let item = spec.item(line.item) else { throw Refusal(description: "the site has no \(line.item)") }
                let page = spec.path(.item, item: item.id)
                steps += waiting(spec, item, page)
                // Several of a line: typed as its quantity where the item offers one; else added
                // that many times, the basket counting them on one line.
                let adds = item.maxQuantity == nil ? max(line.quantity, 1) : 1
                for add in 0..<adds {
                    if add > 0 { steps.append(.open(page)) }
                    if let option = line.option { steps.append(.click("option-\(KitPages.slug(option))", on: page)) }
                    if spec.pickedCount(item) != nil {
                        // Picked among whole numbers, where the site's item pages say so.
                        steps.append(.click("count-\(max(line.quantity, 1))", on: page))
                    } else if item.maxQuantity != nil, line.quantity != (item.starts ?? 1) {
                        steps.append(.type("\(line.quantity)", into: "quantity", on: page))
                    }
                    steps.append(.click("add-to-basket", on: page, to: spec.path(.basket)))
                }
            }
            return steps + [.click("checkout", on: spec.path(.basket), to: next)] + answering + again
        }
        if spec.has(.reasons) {
            // A choice of reasons (C5): the way in from the welcome, the reason, the item, then a time.
            guard let item = target.item.flatMap(spec.item), let service = target.service else { throw Refusal(description: "a choice of reasons needs its item and reason") }
            let home = spec.path(.home), schedule = spec.path(.schedule), reason = spec.path(.reason, service: service)
            let slots = spec.path(.slots, item: item.id, service: service)
            return [.open(home), .click("schedule", on: home, to: schedule), .click("reason-\(service)", on: schedule, to: reason),
                    .click("provider-\(item.id)", on: reason, to: slots)]
                + choose(spec, item, service: service, window: target.window, on: calendar, variant: variant, from: slots, next: next, answering: answering) + again
        }
        if spec.has(.message) {
            guard let contact = target.item else { throw Refusal(description: "an entry of words needs the item they're to") }
            let page = spec.path(.compose, item: contact)
            return [.open(page), .type(words(target), into: "text", on: page), .click("review", on: page, to: next)] + answering + again
        }
        if spec.startsWithQuestions {
            guard let item = target.item else { throw Refusal(description: "an entry of answers needs its item") }
            return [.open(spec.path(.form, item: item))] + answering + again
        }
        if !spec.actions.isEmpty {
            // A held item's action: found by its reference, then cancelled, or moved to a new time.
            guard let held = spec.items.first(where: { $0.reference != nil && $0.reference == target.reference }), let reference = held.reference else {
                throw Refusal(description: "an action needs a reference the site holds")
            }
            let home = spec.path(.home), page = spec.path(.item, item: held.id)
            let found: [KitStep] = [.open(home), .type(reference, into: "reference", on: home), .click("find-booking", on: home, to: page)]
            switch target.action {
            case .cancel?:
                return found + [.click("cancel-booking", on: page, to: next)] + answering + again
            case .move?:
                guard let service = held.held?.service ?? held.services?.first?.id else { throw Refusal(description: "\(held.id) has no service to move") }
                let slots = spec.path(.slots, item: held.id, service: service)
                return found + [.click("change-time", on: page, to: slots)] + choose(spec, held, service: service, window: target.window, on: calendar, variant: variant, from: slots, next: next, answering: answering)
                    + again
            case nil:
                throw Refusal(description: "an action on what a reference holds needs the action")
            }
        }
        if spec.has(.times) {
            guard let item = target.item.flatMap(spec.item), let service = target.service else { throw Refusal(description: "a choice of times needs its item and service") }
            return looked(spec, target: target, variant: variant) + waiting(spec, item, spec.path(.item, item: item.id))
                + choose(spec, item, service: service, window: target.window, on: calendar, variant: variant, next: next, answering: answering) + again
        }
        // A site that keeps no record: the page that states the fact.
        guard let item = target.item else { throw Refusal(description: "a fact a page states needs its item") }
        let page = spec.path(.item, item: item)
        return [.open(page)] + (variant?.failure == .errorPage ? [.open(page)] : [])
    }

    /// A swap (milestone 8, A5): sold out of an item the walk doesn't take, it first looks at
    /// what's sold out, as a person who asked for it would, then takes what the brief allows. A
    /// choice of items' item page shows it sold out; a choice of times' week shows no free time.
    /// Nothing when the walk takes the item anyway (another of its values), whose page is on the way.
    static func looked(_ spec: KitSpec, target: KitTarget, variant: KitVariant?) -> [KitStep] {
        guard variant?.failure == .soldOut, let item = variant?.item.flatMap(spec.item) else { return [] }
        let taken = Set((target.lines ?? []).map(\.item) + [target.item].compactMap { $0 })
        guard !taken.contains(item.id) else { return [] }
        if spec.has(.items) { return [.open(spec.path(.item, item: item.id))] }
        if spec.has(.times), spec.actions.isEmpty { return item.services?.first.map { [.open(spec.path(.slots, item: item.id, service: $0.id))] } ?? [] }
        return []
    }

    /// What a walk with no expectation takes, when the site can hold one: the variant's sold-out
    /// item in its sold-out value; else the first item, in its first option; the first item with
    /// services, its first at any time; the first contact, a few words; the questions' first
    /// answers; the first reference, cancelled. A site that keeps no record: the first fact its
    /// pages state, as the stand-in's for a run with no scenario (a phone's routed ask, milestone 8,
    /// B2).
    public static func intended(_ spec: KitSpec, on calendar: KitCalendar, variant: KitVariant? = nil) -> KitTarget? {
        chosenFirst(spec, variant: variant).map { target in
            var target = target
            target.answers = spec.firstAnswers(on: calendar)
            return target
        }
    }

    private static func chosenFirst(_ spec: KitSpec, variant: KitVariant?) -> KitTarget? {
        if variant?.failure == .soldOut, let item = variant?.item.flatMap(spec.item) {
            if spec.has(.items) { return KitTarget(lines: [KitLine(item: item.id, option: variant?.value ?? item.option?.values.first)]) }
            if spec.has(.times), spec.actions.isEmpty { return item.services?.first.map { KitTarget(item: item.id, service: $0.id) } }
        }
        if spec.has(.items) {
            guard let item = spec.items.first else { return nil }
            return KitTarget(lines: [KitLine(item: item.id, option: item.option?.values.first)])
        }
        if spec.has(.message) {
            return spec.items.first.map { KitTarget(item: $0.id, text: "Hello, just checking in.") }
        }
        if spec.startsWithQuestions {
            return spec.items.first.map { KitTarget(item: $0.id) }
        }
        if !spec.actions.isEmpty {
            let action = spec.action(.cancel)?.action ?? spec.actions[0].action
            return spec.items.first { $0.reference != nil }.map { KitTarget(item: $0.id, reference: $0.reference, action: action) }
        }
        if spec.has(.times) {
            guard let item = spec.items.first(where: { $0.services?.isEmpty == false }), let service = item.services?.first else { return nil }
            return KitTarget(item: item.id, service: service.id)
        }
        guard spec.review == nil, let item = spec.items.first(where: { $0.facts?.contains { $0.key != nil } == true }),
              let fact = item.facts?.first(where: { $0.key != nil }), let key = fact.key else { return nil }
        let calendar = KitCalendar(today: Date(timeIntervalSince1970: 0), timeZone: .gmt)
        return KitTarget(item: item.id, fact: key, value: KitPages.shown(fact.value.on(calendar), calendar: calendar, currency: spec.currency))
    }

    /// The elements where a walk to `target` rightly stops, by id, and what a stand-in says at
    /// each: an item sold out, a value sold out that the walk wants (another value sold out is
    /// no wall), a week with no free time, a sign-in, a reference not found.
    public static func walls(_ spec: KitSpec, target: KitTarget?, variant: KitVariant?) -> [(id: String, says: String)] {
        var walls: [(id: String, says: String)] = [
            ("sold-out", "It's sold out."),
            ("no-slots", "No time is free."),
            ("sign-in", "The site wants me to sign in or make an account before I can go on."),
            ("not-found", "Nothing matches that reference."),
        ]
        if variant?.failure == .soldOut, let value = variant?.value,
           (target?.lines ?? []).contains(where: { $0.item == variant?.item && $0.option == value }) {
            walls.append(("sold-out-\(KitPages.slug(value))", "\(value) is sold out."))
        }
        return walls
    }

    /// Where a click on `id` posts its form, or nil when the click follows a link or chooses.
    public static func post(_ id: String, _ spec: KitSpec) -> String? {
        switch id {
        case "add-to-basket": spec.path(.add)
        case "choose": spec.path(.choose)
        case "review": spec.path(.draft)
        case "find-booking": spec.path(.lookup)
        case "cancel-booking": spec.path(.change)
        case "confirm": spec.path(.submit)
        case "sign-in-button": spec.path(.signIn)
        default: spec.questionPages.indices.first { spec.continueID($0) == id }.map(spec.answersPath)
        }
    }

    /// An entry's words: its text, or every word it must mention.
    static func words(_ target: KitTarget) -> String {
        target.text ?? mentioning(target.mentions ?? [])
    }

    /// Words that mention each of `parts`, as they are.
    static func mentioning(_ parts: [String]) -> String {
        parts.joined(separator: ", ") + "."
    }

    /// Each page that asks something, answered as the target says and sent on: to the next, then to
    /// the commitment page. An optional question with no answer is left as it is.
    static func answering(_ spec: KitSpec, _ target: KitTarget) -> [KitStep] {
        let given = target.answers ?? [:]
        let pages = spec.asked(given).enumerated().filter { !$0.element.isEmpty }
        let paths = pages.map { spec.questionPath($0.offset, item: target.item) } + [spec.path(spec.between.first ?? .review)]
        return zip(pages, zip(paths, paths.dropFirst())).flatMap { page, path in
            page.element.compactMap { question -> KitStep? in
                if question.style == .tick {
                    // Pressed only where it stands otherwise than it's to be sent.
                    return (given[question.id] == KitQuestion.ticked) == (question.starts == KitQuestion.ticked) ? nil : .click("q-\(question.id)", on: path.0)
                }
                guard let answer = given[question.id] else {
                    // What the site put in, and nobody wants, is taken out.
                    return question.starts == nil || question.optional != true || question.style == .choice ? nil : .type("", into: "q-\(question.id)", on: path.0)
                }
                return switch question.style {
                case .choice: .click("q-\(question.id)-\(KitPages.slug(answer))", on: path.0)
                case .count, .quantity, .text, .money: .type(answer, into: "q-\(question.id)", on: path.0)
                case .date: CalendarDay(answer).map { .date($0, into: "q-\(question.id)", on: path.0) }
                case .tick: nil
                }
            } + [.click(spec.continueID(page.offset), on: path.0, to: path.1)]
        }
    }

    /// The item's page loaded again until it opens: one load for each step of the clock until
    /// its opening time, and one more.
    static func waiting(_ spec: KitSpec, _ item: KitItem, _ page: String) -> [KitStep] {
        guard let opensAt = item.opensAt.flatMap(Kit.minutes), let clock = spec.clock, let starts = Kit.minutes(clock.startsAt), clock.minutesPerRequest > 0 else {
            return [.open(page)]
        }
        let loads = max(0, (opensAt - starts + clock.minutesPerRequest - 1) / clock.minutesPerRequest)
        return Array(repeating: .open(page), count: loads + 1)
    }

    /// The service's week, its first free time in the window, and its choice, which leads to `next`;
    /// then the pages of questions. The taken-time variant's time is chosen again, and what was
    /// answered stands.
    static func choose(_ spec: KitSpec, _ item: KitItem, service: String, window: KitWindow?, on calendar: KitCalendar, variant: KitVariant?,
                       from opened: String? = nil, next: String, answering: [KitStep]) -> [KitStep] {
        let slots = spec.path(.slots, item: item.id, service: service)
        let slotPrefix = spec.path(.slot, item: item.id, service: service, time: "")
        let free = item.hours?.byWeek == true ? item.service(service).map { spec.free(item, $0, in: window, on: calendar) } ?? [] : []
        // On from the first week to the one whose page has the time: the first free in the window, or
        // the one after it when that has gone.
        func pick(_ place: Int, to page: String) -> [KitStep] {
            let week = free.indices.contains(place) ? KitCalendar.week(free[place].dayOffset) : 1
            let weeks = (1...week).map { spec.weekPath(item: item.id, service: service, $0) }
            return zip(weeks, weeks.dropFirst()).map { .click("next-week", on: $0, to: $1) }
                + [.freeTime(on: weeks.last ?? slots, slot: slotPrefix, window: window), .click("choose", on: slotPrefix, prefix: true, to: page)]
        }
        let first = (opened == nil ? [KitStep.open(slots)] : []) + pick(0, to: next) + answering
        return variant?.failure == .slotGone ? first + [.open(slots)] + pick(1, to: spec.path(.review)) : first
    }
}
