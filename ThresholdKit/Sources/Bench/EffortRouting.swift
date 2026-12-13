import Foundation
import Local

/// Where the brief's writer misses at low effort, and whether a plain trait of the draw
/// separates those asks (milestone 7, A8). Two passes of `local eval draws --briefs` over the
/// same asks, one at low effort and one at medium, are paired by ask. A miss is a brief that
/// carried a household name, place or date (L1), added a sentence the ask and its notes don't
/// state, or failed. The misses that matter are the ones medium doesn't make: routing those asks
/// to medium is what a rule would buy. The rule is code: no model is asked whether it wants more
/// effort, as no seat's prompt offers a stronger model (`PlanSpec`'s rule).
public enum EffortRouting {
    /// One ask in both passes.
    public struct Row: Sendable, Equatable {
        public var id: String
        public var traits: DrawTraits
        /// Why the brief missed at each effort; empty for a brief that didn't.
        public var low: [String]
        public var medium: [String]

        public init(id: String, traits: DrawTraits, low: [String], medium: [String]) {
            self.id = id
            self.traits = traits
            self.low = low
            self.medium = medium
        }

        /// A miss medium doesn't make: the asks a route to medium would fix.
        public var fixedByMedium: Bool { !low.isEmpty && medium.isEmpty }
    }

    /// Why a brief missed: L1, an addition, or the brief failing.
    public static func misses(_ score: DrawBriefScore?, error: String?) -> [String] {
        guard let score else { return error == nil ? [] : ["failed"] }
        return (score.leaked.isEmpty ? [] : ["L1 \(score.leaked.count)"]) + (score.additions.isEmpty ? [] : ["added \(score.additions.count)"])
    }

    /// A trait a plain rule could route on, as a number: a score, a count, or 1 for a part of
    /// the question asked or a kind.
    public struct Trait: Sendable {
        public var name: String
        public var value: @Sendable (DrawTraits) -> Double
        /// How a rule on it reads, at a threshold.
        public var rule: @Sendable (Double) -> String
    }

    public static func traits(kinds: [String]) -> [Trait] {
        func score(_ name: String, _ value: @escaping @Sendable (DrawTraits) -> Double) -> Trait {
            Trait(name: name, value: value) { String(format: "%@ ≥ %.2f", name, $0) }
        }
        func count(_ name: String, _ value: @escaping @Sendable (DrawTraits) -> Double) -> Trait {
            Trait(name: name, value: value) { "\(name) ≥ \(Int($0))" }
        }
        func flag(_ name: String, _ value: @escaping @Sendable (DrawTraits) -> Bool) -> Trait {
            // A miss medium fixes without it routes every ask: the rule says so, and still names it.
            Trait(name: name, value: { value($0) ? 1 : 0 }) { $0 > 0 ? name : "\(name) or not" }
        }
        return [score("conflict", \.conflict), score("missing", \.missing), score("ask", \.ask),
                count("notes") { Double($0.notes) }, count("people") { Double($0.people) }]
            + ["profile", "ask-first", "missing", "contradiction"].map { part in flag("asked \(part)") { $0.parts.contains(part) } }
            + [flag("asked anything") { !$0.parts.isEmpty }]
            + kinds.map { kind in flag("kind \(kind)") { $0.kind == kind } }
    }

    /// One trait's best rule: the lowest threshold that still routes every miss medium fixes,
    /// and what it routes besides.
    public struct Finding: Sendable, Equatable {
        public var trait: String
        public var rule: String
        /// The asks it sends to medium, of all of them.
        public var routed: Int
        public var asks: Int
        /// Of the asks it sends, the ones low effort didn't miss.
        public var hitsRouted: Int
        public var hits: Int

        /// Every miss medium fixes is sent, and nothing else is: the trait separates them.
        public var separates: Bool { hitsRouted == 0 }
    }

    /// For each trait, the rule that sends every miss medium fixes to medium, best first: the
    /// fewest asks that low effort got right sent along. Nil with no miss for medium to fix.
    public static func findings(_ rows: [Row]) -> [Finding]? {
        let fixed = rows.filter(\.fixedByMedium)
        guard !fixed.isEmpty else { return nil }
        let kinds = rows.map(\.traits.kind).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let hits = rows.filter { $0.low.isEmpty }.count
        return traits(kinds: kinds).map { trait in
            let threshold = fixed.map { trait.value($0.traits) }.min()!
            let routed = rows.filter { trait.value($0.traits) >= threshold }
            return Finding(trait: trait.name, rule: trait.rule(threshold), routed: routed.count, asks: rows.count,
                           hitsRouted: routed.filter { $0.low.isEmpty }.count, hits: hits)
        }
        .sorted { ($0.hitsRouted, $0.routed) < ($1.hitsRouted, $1.routed) }
    }

    /// The listing: the misses at each effort with their asks' traits, then each trait's rule.
    public static func report(_ rows: [Row]) -> [String] {
        let low = rows.filter { !$0.low.isEmpty }, fixed = rows.filter(\.fixedByMedium)
        var lines = ["\(rows.count) asks in both passes: low effort missed on \(low.count), medium on \(rows.filter { !$0.medium.isEmpty }.count); medium fixed \(fixed.count)"]
        lines.append("")
        lines.append("where low effort missed:")
        for row in low {
            lines.append("  \(row.id): \(row.low.joined(separator: ", ")); at medium " + (row.medium.isEmpty ? "none" : row.medium.joined(separator: ", ")))
            lines.append("    \(row.traits.line)")
        }
        if low.isEmpty { lines.append("  none") }
        let medium = rows.filter { $0.low.isEmpty && !$0.medium.isEmpty }
        if !medium.isEmpty {
            lines.append("")
            lines.append("where only medium missed:")
            for row in medium { lines.append("  \(row.id): \(row.medium.joined(separator: ", ")); \(row.traits.line)") }
        }
        lines.append("")
        guard let findings = findings(rows) else {
            lines.append("no miss for medium to fix: nothing to route")
            return lines
        }
        lines.append("each trait's rule, sending every miss medium fixes to medium:")
        let width = findings.map(\.rule.count).max()! + 2
        for finding in findings {
            lines.append("  " + finding.rule.padding(toLength: width, withPad: " ", startingAt: 0)
                         + "routes \(finding.routed)/\(finding.asks), \(finding.hitsRouted) of \(finding.hits) asks low got right" + (finding.separates ? "  separates" : ""))
        }
        lines.append("")
        lines.append(findings.contains(where: \.separates)
                     ? "a plain trait separates the misses: a rule on it, measured as a configuration of its own"
                     : "no plain trait separates the misses: Clef decides (PLAN-M7, A8)")
        return lines
    }
}
