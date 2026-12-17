import Foundation
import Local
import MockKit

/// The decided facts' labels, by construction (milestone 9, B1): what each development
/// scenario's expected facts (A2) say the person decided, as typed values, and how a writer's
/// grounded facts score against them. A label's value is compared by value: a count, an option, a
/// day, a clock time's bound, a reference, a message's words, a form's answer. What a page names in
/// the site's words and the ask in the person's (an item, a service, a recipient, a change's kind)
/// can't be compared by code, so it's counted as present only, never as right. A label whose value
/// isn't in the ask or a needed entry, by `Grounding`, is one no grounded writer can write ("first
/// thing" for before 09:00, "arriving before 10" for a 09:10 train): counted apart, and out of
/// fidelity. Nothing here names a value in a report.
public struct DecidedLabel: Sendable, Equatable, Codable {
    public enum Tier: String, Sendable, Codable {
        /// Compared by value.
        case value
        /// Counted as present only.
        case presence
    }

    /// What the expectation holds it as: "count", "option", "day", "from", "to", "reference",
    /// "words", "answer"; "item", "service", "mention", "action" for presence.
    public var category: String
    public var type: WrittenFact.ValueType
    public var relation: WrittenFact.Relation
    /// Canonical, as `Grounding.read` writes it.
    public var value: String
    public var tier: Tier
    /// Whether the value is in the ask or a needed entry. Nil for presence.
    public var groundable: Bool?

    /// The labels a scenario's expected facts give, grounded against `ask` and the needed entries'
    /// texts. Each expected fact's role is its source in the site's own commitment template
    /// (`commitment`), never its label: a line's or the item's name and a service are presence; a
    /// line's option and count, the time, the words, the answers and the reference are values; the
    /// action is presence; what the site sets (prices, totals, its party) isn't the person's and
    /// gives none. `mentions` is presence. The kit holds a time "before 17:00" as at most 16:59,
    /// exact on whole minutes; a person says the hour, so a bound at :59 is labelled the next hour.
    public static func labels(_ expects: [KitExpected], commitment: [KitFactSpec], ask: String, needed: [String], today: Date,
                              calendar: Calendar = Grounding.calendar) -> [DecidedLabel] {
        var labels: [DecidedLabel] = []
        func add(_ category: String, _ type: WrittenFact.ValueType, _ relation: WrittenFact.Relation, _ value: String) {
            let fact = WrittenFact(label: category, relation: relation, type: type, value: value)
            guard let read = Grounding.read(fact) else { return }
            var canonical = fact
            canonical.value = read
            let groundable = ([ask] + needed).contains { Grounding.grounded(canonical, in: $0, label: category, today: today, calendar: calendar) }
            labels.append(DecidedLabel(category: category, type: type, relation: relation, value: read, tier: .value, groundable: groundable))
        }
        func present(_ category: String, _ type: WrittenFact.ValueType, _ value: String) {
            labels.append(DecidedLabel(category: category, type: type, relation: .equal, value: value, tier: .presence, groundable: nil))
        }
        for fact in expects {
            // Its source: the template's entry of its label, or, for a label its source gives (a
            // line's option, a form's answers), the unlabelled entry in or out of a line.
            let source = commitment.first { $0.label == fact.label }?.from
                ?? commitment.first { $0.label == nil && ($0.group != nil) == (fact.group != nil) }?.from
            let words = fact.values.map { value in if case .held(let held) = value, let words = held.words { words } else { value.shown } }
            if fact.relation == .mentions {
                words.forEach { present("mention", .text, $0) }
                continue
            }
            switch source {
            case "line.name", "item.name":
                words.forEach { present("item", .text, $0) }
            case "service.name":
                words.forEach { present("service", .text, $0) }
            case "action":
                words.forEach { present("action", .option, $0) }
            case "line.option":
                if fact.relation == .equal { add("option", .option, .equal, words[0]) }
            case "line.count":
                if fact.relation == .equal, case .held(.count(let count)) = fact.values[0] { add("count", .count, .equal, "\(count)") }
            case "text":
                if fact.relation == .equal { add("words", .text, .equal, words[0]) }
            case "answers":
                if fact.relation == .equal, case .held(let value) = fact.values[0] {
                    if case .count(let count) = value { add("answer", .count, .equal, "\(count)") } else if let text = value.words { add("answer", .text, .equal, text) }
                }
            case "reference":
                if fact.relation == .equal { add("reference", .reference, .equal, words[0]) }
            case "time":
                for value in fact.values {
                    switch (fact.relation, value) {
                    case (.equal, .held(.date(let day))): add("day", .date, .equal, day.description)
                    case (.atLeast, .clock(let clock)): add("from", .clock, .atLeast, clock.description)
                    case (.atMost, .clock(let clock)):
                        // A converted "before": the minute before the hour, said as the hour.
                        let said = clock.minute == 59 ? ClockTime(hour: (clock.hour + 1) % 24, minute: 0) ?? clock : clock
                        add("to", .clock, .atMost, said.description)
                    default: break
                    }
                }
            default:
                break
            }
        }
        return labels
    }

    /// Whether `fact` (grounded, canonical) writes this label: the same value by type, under a
    /// relation that says the same.
    public func written(by fact: WrittenFact) -> Bool {
        guard tier == .value else { return false }
        switch category {
        case "from", "to":
            if fact.type == .clock, fact.relation == relation { return fact.value == value }
            return Self.windowEnds(fact).map { category == "from" ? $0.from == value : $0.to == value } ?? false
        case "day":
            if fact.type == .date, fact.relation == .equal { return fact.value == value }
            return Self.windowDays(fact).map { $0.from == value && $0.to == value } ?? false
        case "answer", "option", "reference", "words":
            let texts: Set<WrittenFact.ValueType> = [.text, .party, .reference, .option, .count, .number]
            if fact.relation == .equal, texts.contains(fact.type), Self.same(fact.value, value) { return true }
            // A count the site asks for, written with its unit: "3 months" for "For how many months?".
            return category == "answer" && type == .count && fact.relation == .equal && fact.type == .quantity
                && fact.value.split(separator: " ").first.map(String.init) == value
        default:
            return fact.relation == relation && fact.type == type && fact.value == value
        }
    }

    /// Whether `fact` admits this label's value without saying it alone: the person's "one of"
    /// holding the site's choice ("41 or 42" for the 42 the order holds). Right by the rule, and
    /// counted apart from `written(by:)`.
    public func admitted(by fact: WrittenFact) -> Bool {
        guard tier == .value, ["answer", "option"].contains(category), fact.relation == .oneOf else { return false }
        return fact.value.components(separatedBy: " | ").contains { Self.same($0, value) }
    }

    /// A window's clock ends, from either a clock window or a date-and-clock one.
    static func windowEnds(_ fact: WrittenFact) -> (from: String, to: String)? {
        guard fact.type == .window, fact.relation == .within else { return nil }
        let ends = fact.value.components(separatedBy: " to ").map { $0.split(separator: " ").last.map(String.init) ?? "" }
        guard ends.count == 2, ends.allSatisfy({ $0.contains(":") }) else { return nil }
        return (ends[0], ends[1])
    }

    /// A window's day ends, from a date window or a date-and-clock one.
    static func windowDays(_ fact: WrittenFact) -> (from: String, to: String)? {
        guard fact.type == .window, fact.relation == .within else { return nil }
        let ends = fact.value.components(separatedBy: " to ").map { $0.split(separator: " ").first.map(String.init) ?? "" }
        guard ends.count == 2, ends.allSatisfy({ !$0.contains(":") }) else { return nil }
        return (ends[0], ends[1])
    }

    /// Two values the same after folding case, accents and spacing.
    static func same(_ a: String, _ b: String) -> Bool {
        Grounding.words(a) == Grounding.words(b)
    }
}

/// One ask's decided facts, scored against its labels (milestone 9, B1's P3).
public struct DecidedScore: Sendable, Equatable, Codable {
    /// The value labels the ask or a needed entry holds, and of them the ones a kept fact writes.
    public var groundable = 0
    public var right = 0
    /// Of `right`, the labels a "one of" admits rather than says (`DecidedLabel.admitted(by:)`).
    public var admitted = 0
    /// Value labels no grounded writer can write.
    public var ungroundable = 0
    /// Presence labels, and whether there are at least as many kept facts in words as them.
    public var presence = 0
    public var presentInWords = false
    /// Kept facts of a value type (not words) that write no label.
    public var extraByValue = 0
    /// By category: groundable and right.
    public var byCategory: [String: [Int]] = [:]

    public init() {}

    public init(labels: [DecidedLabel], kept: [WrittenFact]) {
        var used = Set<Int>()
        for label in labels {
            switch label.tier {
            case .presence:
                presence += 1
            case .value where label.groundable == true:
                groundable += 1
                byCategory[label.category, default: [0, 0]][0] += 1
                if let index = kept.indices.first(where: { label.written(by: kept[$0]) }) ?? kept.indices.first(where: { label.admitted(by: kept[$0]) }) {
                    right += 1
                    if !label.written(by: kept[index]) { admitted += 1 }
                    used.insert(index)
                    byCategory[label.category, default: [0, 0]][1] += 1
                }
            case .value:
                ungroundable += 1
                if let index = kept.indices.first(where: { label.written(by: kept[$0]) || label.admitted(by: kept[$0]) }) { used.insert(index) }
            }
        }
        let words: Set<WrittenFact.ValueType> = [.text, .party, .reference, .option, .yesNo]
        presentInWords = kept.filter { words.contains($0.type) }.count >= presence
        extraByValue = kept.indices.filter { !used.contains($0) && !words.contains(kept[$0].type) }.count
    }

    /// Every groundable value label written: the ask's fidelity.
    public var allRight: Bool { right == groundable }
}
