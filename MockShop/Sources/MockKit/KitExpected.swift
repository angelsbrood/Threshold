import Facts
import Foundation

/// A fact a scenario expects the site's record to hold of its commitment (milestone 9, A2): a
/// label, the group it's in (a line's), a relation and its values, as a person's decided facts
/// are (`DecidedFact`), with one more relation, `mentions`, for words the ask leaves to the agent.
/// A scenario's labels carry them; success is read from the site's own record against them.
///
/// JSON: `{"label", "group"?, "relation", "values": [value, …]}`, each value a held fact's value
/// object or `{"clock": "HH:mm"}`. Any other key is refused.
public struct KitExpected: Sendable, Hashable, Codable, CustomStringConvertible {
    public enum Relation: String, Sendable, Hashable, Codable, CaseIterable {
        case equal, atMost, atLeast, within, oneOf
        /// Every value's words are in the held text, whatever their case: what a message must say
        /// when its wording is the agent's (version 1's `mentions`, moved).
        case mentions
    }

    public var label: String
    public var group: Int?
    public var relation: Relation
    public var values: [DecidedFact.Value]

    public init(_ label: String, _ relation: Relation = .equal, _ values: [DecidedFact.Value], group: Int? = nil) {
        self.label = label
        self.relation = relation
        self.values = values
        self.group = group
    }

    /// Expects `value` under `label`.
    public init(_ label: String, _ value: Fact.Value, group: Int? = nil) {
        self.init(label, .equal, [.held(value)], group: group)
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case label, group, relation, values
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
        label = try c.get("label")
        group = try c.maybe("group")
        relation = try c.get("relation")
        values = try c.get("values")
        if let problem {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: problem))
        }
    }

    /// Why it isn't well formed, or nil.
    public var problem: String? {
        if label.isEmpty { return "an expected fact needs a label" }
        if let problem = values.lazy.compactMap(\.problem).first { return problem }
        switch relation {
        case .equal, .atMost, .atLeast: return values.count == 1 ? nil : "\(label) \(relation.rawValue) takes one value"
        case .within: return values.count == 2 ? nil : "\(label) within takes two values"
        case .oneOf, .mentions: return values.isEmpty ? "\(label) \(relation.rawValue) takes values" : nil
        }
    }

    public var description: String {
        "\(label) \(relation.rawValue) " + values.map(\.shown).joined(separator: ", ")
    }

    // MARK: Against a record

    /// Why the record's `held` facts aren't what `expected` says, in a few words, or nil when
    /// they are. Each expected fact outside a group holds against the record's fact of its label
    /// outside a group; each expected group matches a line of the record's, in any order, every
    /// fact of the group holding against the line's fact of its label, and the record has no
    /// lines beyond them. Entered words are named by their length, never quoted.
    public static func mismatch(_ expected: [KitExpected], held: [Fact]) -> String? {
        for fact in expected where fact.group == nil {
            let candidates = held.filter { $0.group == nil && $0.label == fact.label }
            guard !candidates.isEmpty else { return "the site's record has no \(fact.label)" }
            guard candidates.contains(where: { fact.holds($0.value) }) else {
                // Words the person gives are theirs on both sides: neither the site's nor the
                // scenario's are said.
                let wanted = candidates[0].origin == .entered ? "the scenario's" : "\(fact.relation.rawValue) \(fact.values.map(\.shown).joined(separator: ", "))"
                return "the site's \(fact.label) was \(said(candidates[0])), not \(wanted)"
            }
        }
        let wanted = Dictionary(grouping: expected.filter { $0.group != nil }, by: { $0.group! }).sorted { $0.key < $1.key }.map(\.value)
        guard !wanted.isEmpty else { return nil }
        let lines = Dictionary(grouping: held.filter { $0.group != nil }, by: { $0.group! }).sorted { $0.key < $1.key }.map(\.value)
        if lines.count != wanted.count { return "the site's record holds \(lines.count) lines, not \(wanted.count)" }
        // Each expected group to a line of its own (a handful of lines: a search is enough).
        func match(_ index: Int, _ used: Set<Int>) -> Bool {
            guard index < wanted.count else { return true }
            return lines.indices.contains { line in
                !used.contains(line) && wanted[index].allSatisfy { fact in lines[line].contains { $0.label == fact.label && fact.holds($0.value) } }
                    && match(index + 1, used.union([line]))
            }
        }
        guard !match(0, []) else { return nil }
        let first = wanted.first { group in !lines.contains { line in group.allSatisfy { fact in line.contains { $0.label == fact.label && fact.holds($0.value) } } } }
        return "no line of the site's record holds " + (first ?? wanted[0]).map(\.description).joined(separator: ", ")
    }

    /// A held fact as a report may show it: entered words by their length.
    static func said(_ fact: Fact) -> String {
        if fact.origin == .entered, let words = fact.value.words { return "another, of \(words.count) characters" }
        return fact.value.shown
    }

    /// Whether `held` stands in this relation to the values.
    public func holds(_ held: Fact.Value) -> Bool {
        switch relation {
        case .equal: return values.first.map { Self.same(held, $0) } ?? false
        case .oneOf: return values.contains { Self.same(held, $0) }
        case .atMost: return values.first.flatMap { Self.order(held, $0) }.map { $0 != .orderedDescending } ?? false
        case .atLeast: return values.first.flatMap { Self.order(held, $0) }.map { $0 != .orderedAscending } ?? false
        case .within:
            guard values.count == 2, let low = Self.order(held, values[0]), let high = Self.order(held, values[1]) else { return false }
            return low != .orderedAscending && high != .orderedDescending
        case .mentions:
            guard let words = held.words else { return false }
            return values.allSatisfy { value in value.shown.isEmpty ? false : words.localizedCaseInsensitiveContains(Self.words(value)) }
        }
    }

    /// A value's own words, for `mentions`.
    static func words(_ value: DecidedFact.Value) -> String {
        if case .held(let held) = value, let words = held.words { return words }
        return value.shown
    }

    /// Whether a held value is the value: the same value; or, for a time or a window, its start
    /// on that day or at that time of day, in its own zone.
    static func same(_ held: Fact.Value, _ value: DecidedFact.Value) -> Bool {
        switch value {
        case .held(let expected):
            if held == expected { return true }
            if case .date = expected { return order(held, value) == .orderedSame }
            return false
        case .clock:
            return order(held, value) == .orderedSame
        }
    }

    /// The day an instant falls on in `zone`.
    static func day(_ at: Date, _ zone: TimeZone) -> CalendarDay? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: at)
        return parts.year.flatMap { year in parts.month.flatMap { month in parts.day.flatMap { CalendarDay(year: year, month: month, day: $0) } } }
    }

    /// How a held value stands against a value of an ordered type, or nil when they can't be
    /// compared: an amount in another currency, a quantity in another unit, another type.
    static func order(_ held: Fact.Value, _ value: DecidedFact.Value) -> ComparisonResult? {
        func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult { a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame }
        // A time's or a window's start, as a day and a time of day in its zone.
        var start: (at: Date, zone: String)? {
            switch held {
            case .time(let at, let zone): (at, zone)
            case .window(let from, _, let zone): (from, zone)
            default: nil
            }
        }
        switch value {
        case .clock(let clock):
            guard let start, let zone = TimeZone(identifier: start.zone) else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let parts = calendar.dateComponents([.hour, .minute], from: start.at)
            return compare((parts.hour ?? 0) * 60 + (parts.minute ?? 0), clock.minutes)
        case .held(let expected):
            switch (held, expected) {
            case (.money(let a), .money(let b)): return a.currency == b.currency ? compare(a.minorUnits, b.minorUnits) : nil
            case (.count(let a), .count(let b)): return compare(a, b)
            case (.number(let a), .number(let b)): return compare(a, b)
            case (.quantity(let a, let unit), .quantity(let b, let other)): return unit == other ? compare(a, b) : nil
            case (.duration(let a), .duration(let b)): return compare(a, b)
            case (.date(let a), .date(let b)): return compare(a, b)
            case (.time(let a, _), .time(let b, _)): return compare(a, b)
            case (_, .date(let day)):
                guard let start, let zone = TimeZone(identifier: start.zone) else { return nil }
                guard let held = Self.day(start.at, zone) else { return nil }
                return compare(held, day)
            case (_, .time(let b, _)):
                guard let start else { return nil }
                return compare(start.at, b)
            default: return nil
            }
        }
    }
}
