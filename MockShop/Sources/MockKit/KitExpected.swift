import Facts
import Foundation

/// A fact a scenario expects the site's record to hold of its commitment (milestone 9, A2): a
/// label, the group it's in (a line's), a relation and its values, as a person's decided facts
/// are (`DecidedFact`), with two more relations: `mentions`, for words the ask leaves to the agent,
/// and `any`, for a question's answer the ask doesn't decide.
/// A scenario's labels carry them; success is read from the site's own record against them.
///
/// JSON: `{"label", "group"?, "relation", "values": [value, …], "item"?}`, each value a held fact's
/// value object or `{"clock": "HH:mm"}`. Any other key is refused.
public struct KitExpected: Sendable, Hashable, Codable, CustomStringConvertible {
    public enum Relation: String, Sendable, Hashable, Codable, CaseIterable {
        case equal, atMost, atLeast, within, oneOf
        /// None of these values: what the person ruled out (milestone 9, one of's mirror), held by
        /// code, so only of values code tells apart (`problem`).
        case noneOf
        /// Every value's words are in the held text, whatever their case: what a message must say
        /// when its wording is the agent's (version 1's `mentions`, moved).
        case mentions
        /// Whatever the record holds: a question's answer the ask doesn't decide. Its one value is
        /// what the kit's walk enters there, which no rule and no score reads.
        case any
    }

    public var label: String
    public var group: Int?
    public var relation: Relation
    public var values: [DecidedFact.Value]
    /// On a site that keeps no record, the item whose page states the answer, by its id: needed
    /// where more than one of them states it (`KitSpec.target`).
    public var item: String?

    public init(_ label: String, _ relation: Relation = .equal, _ values: [DecidedFact.Value], group: Int? = nil, item: String? = nil) {
        self.label = label
        self.relation = relation
        self.values = values
        self.group = group
        self.item = item
    }

    /// Expects `value` under `label`.
    public init(_ label: String, _ value: Fact.Value, group: Int? = nil) {
        self.init(label, .equal, [.held(value)], group: group)
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case label, group, relation, values, item
    }

    public init(from decoder: any Decoder) throws {
        let c = try Strict.container(decoder, known: Set(CodingKeys.allCases.map(\.rawValue)))
        label = try c.get("label")
        group = try c.maybe("group")
        relation = try c.get("relation")
        values = try c.get("values")
        item = try c.maybe("item")
        if let problem {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: problem))
        }
    }

    /// Why it isn't well formed, or nil: a decided fact's rules (`DecidedFact.problem`), and for
    /// `mentions`, values, and for `any`, one. `noneOf` takes no text or party: code can say words are one of them
    /// once folded, but only meaning can say they're none, so the site's record could never hold it.
    public var problem: String? {
        if label.isEmpty { return "an expected fact needs a label" }
        guard let decided else {
            if let problem = values.lazy.compactMap(\.problem).first { return problem }
            if relation == .any { return values.count == 1 ? nil : "\(label) any takes one value: what the walk enters" }
            return values.isEmpty ? "\(label) mentions takes values" : nil
        }
        if let problem = decided.problem { return "\(label): \(problem)" }
        let words = values.contains { if case .held(.text) = $0 { true } else if case .held(.party) = $0 { true } else { false } }
        return relation == .noneOf && words ? "\(label): noneOf takes values code tells apart, not a text or a party" : nil
    }

    /// As a decided fact, for the rule (milestone 9, B3); nil for `mentions` and `any`, the kit's own.
    public var decided: DecidedFact? {
        let relation: DecidedFact.Relation
        switch self.relation {
        case .equal: relation = .equal
        case .atMost: relation = .atMost
        case .atLeast: relation = .atLeast
        case .within: relation = .within
        case .oneOf: relation = .oneOf
        case .noneOf: relation = .noneOf
        case .mentions, .any: return nil
        }
        return DecidedFact(label, relation, values: values, source: .ask)
    }

    /// As the decided facts a run holds of it: `decided`, and a stay's window as the two days the person
    /// gave, its first and its last, since the times of day are the site's. A run reads a booked window
    /// by one end at a time, and a page right in one end alone isn't right (milestone 9).
    public var ruled: [DecidedFact] {
        guard relation == .equal, case .held(.window(let from, let to, let zone))? = values.first, let zoned = TimeZone(identifier: zone) else { return decided.map { [$0] } ?? [] }
        let calendar = KitCalendar(today: from, timeZone: zoned), first = calendar.date(at: from), last = calendar.date(at: to)
        guard first < last else { return decided.map { [$0] } ?? [] }
        return [DecidedFact(label, .equal, values: [.held(.date(first))], source: .ask), DecidedFact(label, .equal, values: [.held(.date(last))], source: .ask, isEnd: true)]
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
            // A question the ask leaves open may never be asked, after another open answer; one
            // that was asked, the site takes no commitment without.
            if candidates.isEmpty, fact.relation == .any { continue }
            guard !candidates.isEmpty else { return "the site's record has no \(fact.label)" }
            guard candidates.contains(where: { fact.holds($0) }) else {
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
                !used.contains(line) && wanted[index].allSatisfy { fact in lines[line].contains { $0.label == fact.label && fact.holds($0) } }
                    && match(index + 1, used.union([line]))
            }
        }
        guard !match(0, []) else { return nil }
        let first = wanted.first { group in !lines.contains { line in group.allSatisfy { fact in line.contains { $0.label == fact.label && fact.holds($0) } } } }
        return "no line of the site's record holds " + (first ?? wanted[0]).map(\.description).joined(separator: ", ")
    }

    /// A held fact as a report may show it: entered words by their length.
    static func said(_ fact: Fact) -> String {
        if fact.origin == .entered, let words = fact.value.words { return "another, of \(words.count) characters" }
        return fact.value.shown
    }

    /// Whether `held` stands in this relation to the values: the rule's code half (`Rule`, milestone
    /// 9, B3), as a run's stop reads it, so the kit's success and a run's can't disagree; text
    /// equal once case, accents and spacing are folded. `mentions` is the kit's: every value's
    /// words in the held text, whatever their case; and `any`, whatever is held.
    public func holds(_ held: Fact.Value) -> Bool {
        if relation == .any { return true }
        if let isSpan = isSpan(held) { return isSpan }
        guard let decided else {
            guard let words = held.words else { return false }
            return values.allSatisfy { value in value.shown.isEmpty ? false : words.localizedCaseInsensitiveContains(Self.words(value)) }
        }
        return Rule.check(decided, against: held) == .holds
    }

    /// Whether a fact of the site's record stands in this relation: `holds(_:)` its value, and an
    /// amount typed under a limit only at the limit's own number, as the rule reads it.
    public func holds(_ held: Fact) -> Bool {
        guard let decided, isSpan(held.value) == nil else { return holds(held.value) }
        return Rule.check(decided, against: held) == .holds
    }

    /// Whether a held span is the one expected, by both its ends (milestone 9: a stay's); nil unless
    /// it's expected to be one. The rule reads a held window as its start alone.
    private func isSpan(_ held: Fact.Value) -> Bool? {
        guard relation == .equal, case .held(.window(let from, let to, _))? = values.first, case .window(let start, let end, _) = held else { return nil }
        return from == start && to == end
    }

    /// A value's own words, for `mentions`.
    static func words(_ value: DecidedFact.Value) -> String {
        if case .held(let held) = value, let words = held.words { return words }
        return value.shown
    }
}
