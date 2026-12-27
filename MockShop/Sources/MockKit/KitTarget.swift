import Facts
import Foundation

/// What a walk through a kit site chooses on the way to a commitment, part by part (milestone 9,
/// A2; version 1's `KitExpect`, which a scenario wrote by kind): the lines of a choice of items,
/// the item and service of a choice of times or of reasons, the time's window, a message's words,
/// a form's answers, a reference looked up and the action taken on it, or the fact a page states.
/// A scenario no longer writes it: it's read from the facts the scenario expects
/// (`KitSpec.target`), each found by its label in the site's record, whose source says which part
/// chooses it.
public struct KitTarget: Sendable, Equatable, Encodable {
    /// The item chosen: a choice of times' or reasons', an entry's, the one a reference holds,
    /// the one whose page states the fact.
    public var item: String?
    /// A choice of items' lines.
    public var lines: [KitLine]?
    /// A choice of times' or reasons' service.
    public var service: String?
    /// When the time must fall.
    public var window: KitWindow?
    /// A message's words, or the words they must mention.
    public var text: String?
    public var mentions: [String]?
    /// An entry's answers, by question id.
    public var answers: [String: String]?
    /// The reference looked up, and the action taken on what it holds.
    public var reference: String?
    public var action: KitChange?
    /// The fact a page states, by its key, and its value's words.
    public var fact: String?
    public var value: String?

    public init(item: String? = nil, lines: [KitLine]? = nil, service: String? = nil, window: KitWindow? = nil, text: String? = nil,
                mentions: [String]? = nil, answers: [String: String]? = nil, reference: String? = nil, action: KitChange? = nil, fact: String? = nil,
                value: String? = nil) {
        self.item = item
        self.lines = lines
        self.service = service
        self.window = window
        self.text = text
        self.mentions = mentions
        self.answers = answers
        self.reference = reference
        self.action = action
        self.fact = fact
        self.value = value
    }
}

/// One line of a choice of items: the item, its option's value, how many.
public struct KitLine: Sendable, Codable, Hashable, CustomStringConvertible {
    public var item: String
    public var option: String?
    public var quantity: Int

    public init(item: String, option: String? = nil, quantity: Int = 1) {
        self.item = item
        self.option = option
        self.quantity = quantity
    }

    /// "rain-jacket M ×1": the site's names, nothing of the task's.
    public var description: String { "\(item)\(option.map { " \($0)" } ?? "") ×\(quantity)" }
}

/// When a chosen time must fall: the expected facts of the commitment's time, each held against
/// the time's start, in the site's zone (its day, its time of day).
public struct KitWindow: Sendable, Hashable, Encodable, CustomStringConvertible {
    public var facts: [KitExpected]

    public var description: String { facts.map(\.description).joined(separator: ", ") }

    public init(_ facts: [KitExpected]) {
        self.facts = facts
    }

    /// Whether a time the site offers is in the window.
    public func admits(_ time: KitCalendar.Time, on calendar: KitCalendar) -> Bool {
        let held = Fact.Value.time(calendar.start(time), zone: calendar.timeZone.identifier)
        return facts.allSatisfy { $0.holds(held) }
    }
}

extension KitSpec {
    /// Whether `item`, alone on the site, meets `expected`: what a page of the item's has to say or
    /// lead to, whichever of several items a walk would choose.
    public func meets(_ expected: [KitExpected], with item: KitItem, on day: KitCalendar) -> Bool {
        var alone = self
        alone.items = [item]
        return (try? alone.target(expected, on: day)) != nil
    }

    /// What a walk to a commitment holding `expected` chooses, or why there's none. Each expected
    /// fact is found by its label in the site's record (`commitment`), or, on a site that keeps
    /// no record, among what its pages state. What a person gives (a time's window, words, answers,
    /// a reference, an action) is read from the fact; what the site offers (a line's item and
    /// option, an item, a service) is the first the site offers whose record would hold every
    /// expected fact about it. A fact a page states is the named item's, or the only one's that
    /// states it: two that do, and neither named, are refused, never settled by the site's order.
    /// An item's fact on the site's calendar resolves on `calendar`: the
    /// scenario's day, for a fact expected by its date or its time of day.
    public func target(_ expected: [KitExpected], on calendar: KitCalendar) throws -> KitTarget {
        func refuse(_ text: String) -> KitWalk.Refusal { KitWalk.Refusal(description: text) }
        let records = KitRecordFacts(spec: self, calendar: calendar)
        var target = KitTarget()
        var offered: [KitExpected] = []
        var lines: [Int: [KitExpected]] = [:]
        var basket: [KitExpected] = []
        var times: [KitExpected] = []
        var answered: [String: String] = [:]

        for fact in expected {
            guard fact.item == nil || commitment.isEmpty else { throw refuse("\(fact.label) names an item, which only a fact a page states does") }
            guard fact.relation != .any || answers(fact.label) else { throw refuse("\(fact.label) is any, which only a question's answer is") }
            if let group = fact.group, commitment.contains(where: { $0.group == .line }) {
                lines[group, default: []].append(fact)
                continue
            }
            let entry = commitment.first { $0.label == fact.label && $0.group.map { _ in fact.group != nil } ?? (fact.group == nil) }
            let question = entry == nil && commitment.contains { $0.from == "answers" } ? questions.first { $0.label == fact.label } : nil
            // A fact made of words around sources is offered: its sources are the item's or the service's.
            switch entry.map({ $0.from ?? "words" }) ?? (question != nil ? "answers" : nil) {
            case "time"?:
                times.append(fact)
            case "text"?:
                switch fact.relation {
                case .equal: target.text = Self.words(fact)
                case .mentions: target.mentions = fact.values.map(KitExpected.words)
                default: throw refuse("the walk can't write words \(fact.relation.rawValue) a value")
                }
            case "reference"?:
                target.reference = Self.words(fact)
            case let source? where source.hasPrefix("lines.") || (source.hasPrefix("site.") && commitment.contains { $0.group == .line }):
                // Made of every line (a basket's total), or the site's own (its party) where the
                // record is its lines: held against the lines chosen, never a choice.
                basket.append(fact)
            case "action"?:
                guard let action = actions.first(where: { $0.words == Self.words(fact) }) else { throw refuse("no action of the site's is \(fact.description)") }
                target.action = action.action
            case "answers"?:
                guard let question else { throw refuse("no question is \(fact.label)") }
                answered[question.id] = try answer(question, fact, on: calendar)
            case let source? where source.hasPrefix("answer:") && entry?.to != nil:
                // A span: a day for each of its two questions, the ends it's expected to have.
                let times = entry?.times ?? []
                guard [.equal, .any].contains(fact.relation), case .held(.window(let from, let to, _))? = fact.values.first, times.count == 2,
                      calendar.at(times[0], on: calendar.date(at: from)) == from, calendar.at(times[1], on: calendar.date(at: to)) == to else {
                    throw refuse("\(fact.label) is expected as one window, equal, from \(times.first ?? "") on its first day to \(times.last ?? "") on its last")
                }
                for (source, day) in [(source, calendar.date(at: from)), (entry?.to ?? "", calendar.date(at: to))] { answered[String(source.dropFirst("answer:".count))] = day.description }
            case let source? where source.hasPrefix("answer:"):
                guard let question = self.question(String(source.dropFirst("answer:".count))) else { throw refuse("no question answers \(fact.label)") }
                answered[question.id] = try answer(question, fact, on: calendar)
            case .some:
                offered.append(fact)
            case nil where commitment.isEmpty:
                // A site that keeps no record: the fact its pages state, on the item it names.
                if let named = fact.item, item(named) == nil { throw refuse("the site has no item \(named)") }
                let stating = fact.group != nil ? [] : items.filter { fact.item == nil || $0.id == fact.item }.compactMap { item in
                    item.facts?.first { $0.label == fact.label && fact.holds($0.value.on(calendar)) }.map { (item: item, stated: $0) }
                }
                guard let found = stating.first, let key = found.stated.key else {
                    throw refuse(fact.item.map { "\($0)'s page doesn't state \(fact.description)" } ?? "no page of the site's states \(fact.description)")
                }
                guard stating.count == 1 else {
                    throw refuse("the pages of \(stating.map(\.item.id).joined(separator: ", ")) all state \(fact.description): name the one that's asked about with \"item\"")
                }
                guard target.fact == nil else { throw refuse("the walk finds one fact a page states, not two") }
                let item = found.item, value = found.stated.value.on(calendar)
                target.item = item.id
                target.fact = key
                target.value = KitPages.shown(value, calendar: calendar, currency: currency)
            case nil:
                throw refuse("the site's record holds no \(fact.label)")
            }
        }
        if !answered.isEmpty { target.answers = answered }
        if !times.isEmpty { target.window = KitWindow(times) }

        // A choice of items: each group's line, the first the site offers that holds it.
        if !lines.isEmpty {
            target.lines = try lines.sorted { $0.key < $1.key }.map { group, facts in
                let count = facts.lazy.compactMap { fact -> Int? in
                    guard self.commitment.first(where: { $0.group == .line && $0.label == fact.label })?.from == "line.count",
                          case .held(.count(let count))? = fact.values.first else { return nil }
                    return count
                }.first ?? 1
                for item in items {
                    for option in item.option.map({ $0.values.map(Optional.some) }) ?? [nil] {
                        var chosen = KitRecordFacts.Chosen()
                        chosen.lines = [(item, option, count)]
                        let made = records.facts(chosen)
                        if facts.allSatisfy({ fact in made.contains { $0.group == 1 && $0.label == fact.label && fact.holds($0) } }) {
                            return KitLine(item: item.id, option: option, quantity: count)
                        }
                    }
                }
                throw refuse("no line the site offers holds " + facts.map(\.description).joined(separator: ", "))
            }
        }
        if !basket.isEmpty {
            var chosen = KitRecordFacts.Chosen()
            chosen.lines = (target.lines ?? []).compactMap { line in item(line.item).map { ($0, line.option, line.quantity) } }
            let made = records.facts(chosen)
            if let fact = basket.first(where: { fact in !made.contains { $0.group == nil && $0.label == fact.label && fact.holds($0) } }) {
                throw refuse("the lines chosen don't hold \(fact.description)")
            }
        }

        // An item and its service: the first the site offers whose record holds every fact
        // expected of them; the item a reference holds, when one is looked up.
        let needsItem = !offered.isEmpty || target.reference != nil
        if needsItem, target.item == nil {
            var chosen = KitRecordFacts.Chosen()
            chosen.text = target.text
            chosen.action = target.action.flatMap { self.action($0)?.words }
            chosen.answers = self.answered(target.answers ?? [:])
            var found: (KitItem, KitService?)?
            search: for item in items {
                if let reference = target.reference, item.reference?.uppercased() != reference.uppercased() { continue }
                let services: [KitService?] = offered.contains(where: { fact in commitment.contains { $0.label == fact.label && Self.isService($0) } })
                    ? (item.services ?? []).map(Optional.some) : [nil]
                for service in services {
                    chosen.item = item
                    chosen.service = service
                    chosen.reference = item.reference
                    let made = records.facts(chosen)
                    if offered.allSatisfy({ fact in made.contains { ($0.group == nil) == (fact.group == nil) && $0.label == fact.label && fact.holds($0) } }) {
                        found = (item, service)
                        break search
                    }
                }
            }
            guard let found else {
                throw refuse("nothing the site offers holds " + (offered.isEmpty ? "the reference" : offered.map(\.description).joined(separator: ", ")))
            }
            target.item = found.0.id
            target.service = found.1?.id
        }
        return target
    }

    /// What a record's facts say was chosen, read back through the site's own record: the item,
    /// lines, service, words, answers, reference and action whose record holds each fact. Nil
    /// when nothing the site offers would.
    public func chosen(_ held: [Fact], on calendar: KitCalendar) -> KitTarget? {
        try? target(held.map { KitExpected($0.label, $0.value, group: $0.group) }, on: calendar)
    }

    /// Whether a record fact's value is the service's.
    static func isService(_ entry: KitFactSpec) -> Bool {
        entry.group == .service || entry.sources.contains { $0.hasPrefix("service.") }
    }

    /// The words an expected fact holds, when it's one value.
    static func words(_ fact: KitExpected) -> String? {
        fact.values.first.map(KitExpected.words)
    }

    /// Whether the site's record holds a question's answer under `label`.
    func answers(_ label: String) -> Bool {
        commitment.contains { $0.label == label && $0.from?.hasPrefix("answer:") == true }
            || (commitment.contains { $0.from == "answers" } && questions.contains { $0.label == label })
    }

    /// What the walk answers `question` with for `fact`: its words; for an amount the most or the
    /// least it may be; for a choice, the first of its choices the fact allows; what an answer in
    /// words must mention; what an answer the ask doesn't decide (`any`) says to enter; for a
    /// date, the first day the question takes that the fact allows.
    func answer(_ question: KitQuestion, _ fact: KitExpected, on calendar: KitCalendar) throws -> String {
        if question.style == .date, fact.relation != .any {
            guard let day = days(question, on: calendar, where: { fact.holds(.date($0)) }).first else {
                throw KitWalk.Refusal(description: "\(question.label) takes no day that's \(fact.description)")
            }
            return day
        }
        if question.style == .choice, [.oneOf, .noneOf].contains(fact.relation) {
            guard let choice = question.choices?.first(where: { fact.holds(.option($0)) }) else {
                throw KitWalk.Refusal(description: "\(question.label) has no choice that's \(fact.description)")
            }
            return choice
        }
        if question.style == .text, fact.relation == .mentions {
            return KitWalk.mentioning(fact.values.map(KitExpected.words))
        }
        guard [.equal, .atMost, .atLeast, .within, .oneOf, .any].contains(fact.relation), let value = fact.values.first else {
            throw KitWalk.Refusal(description: "the walk can't answer \(question.label) \(fact.relation.rawValue) a value")
        }
        if question.style == .tick {
            guard case .held(.yesNo(true)) = value, [.equal, .any].contains(fact.relation) else {
                throw KitWalk.Refusal(description: "\(question.label) is a box to tick: a yes, or nothing expected of it")
            }
            return KitQuestion.ticked
        }
        if question.style == .money {
            guard case .held(.money(let money)) = value, money.currency == currency else {
                throw KitWalk.Refusal(description: "\(question.label) is an amount in \(currency)")
            }
            return String(format: "%d.%02d", money.minorUnits / 100, money.minorUnits % 100)
        }
        if question.style == .quantity {
            // A span the page asks for in its own unit: the expected amount in that unit, whole.
            guard case .held(.quantity(let amount, let unit)) = value, let asked = question.unit,
                  let typed = Rule.converted(amount, from: unit, to: asked), case let whole = NSDecimalNumber(decimal: typed).intValue,
                  Decimal(whole) == typed, question.admits(String(whole)) else {
                throw KitWalk.Refusal(description: "\(question.label) is a whole number of \(question.unit ?? "a unit"), from \(question.from)")
            }
            return String(whole)
        }
        if question.style == .count, !question.admits(KitExpected.words(value)) {
            throw KitWalk.Refusal(description: "\(question.label) is a whole number, from \(question.from)")
        }
        return KitExpected.words(value)
    }

    /// The facts a walk to `target` commits to, as the site's record would hold them: what the
    /// target chooses, and its window. A walk with no expectation is checked against these.
    public func expected(_ target: KitTarget, on calendar: KitCalendar) -> [KitExpected] {
        let records = KitRecordFacts(spec: self, calendar: calendar)
        var chosen = KitRecordFacts.Chosen()
        chosen.item = target.item.flatMap(item)
        chosen.lines = (target.lines ?? []).compactMap { line in item(line.item).map { ($0, line.option, line.quantity) } }
        chosen.service = target.service.flatMap { id in chosen.item?.service(id) ?? reason(id) }
        chosen.text = target.text
        chosen.answers = answered(target.answers ?? [:])
        chosen.reference = target.reference
        chosen.action = target.action.flatMap { self.action($0)?.words }
        // Where something the site set adds to its total, the total is what became of that, which an ask says in its own way.
        let whole = whole?.label
        var expected = records.facts(chosen).filter { $0.group != nil || $0.label != whole }.map { KitExpected($0.label, $0.value, group: $0.group) }
        if let mentions = target.mentions, let label = commitment.first(where: { $0.from == "text" })?.label {
            expected.append(KitExpected(label, .mentions, mentions.map { .held(.text($0)) }))
        }
        if let window = target.window {
            expected += window.facts
        }
        if let fact = target.fact, let stated = chosen.item?.fact(fact) {
            expected.append(KitExpected(stated.label, .equal, [.held(stated.value.on(records.calendar))], item: target.item))
        }
        return expected
    }
}

extension KitCalendar {
    /// The calendar of a walk with no day of its own: the epoch's, in UTC. An item's fact on the
    /// site's calendar resolves on it to 1970, so it's never a default: each caller says its day.
    public static var epoch: KitCalendar { KitCalendar(today: Date(timeIntervalSince1970: 0), timeZone: .gmt) }
}
