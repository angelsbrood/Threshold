import DecisionFoundationModels
import Fields
import Foundation
import FoundationModels

/// The rule's pairing (milestone 9, B3): each decided fact with the one fact the site holds that
/// says the same thing, by meaning, or none: a scored choice among the held facts' labels and
/// values, plus none. And for a decided text or party whose words differ from the held value's
/// after folding, whether the page's value is what the person decided: the judgment of meaning,
/// which decides the pair (the person's choice, 2026-12-17). Clef through oMLX, or a stand-in. One
/// request for the pairs and, when any texts differ, one for the judgments.
public protocol Pairer: Sendable {
    var name: String { get }
    /// For each decided fact, the probability of each held fact, in order, then of none.
    func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]]
    /// For each pair, the probability that the decided text and the held text say the same thing.
    func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double]
    /// The same, each held value read with what the site's record says of it (`about[i]` for pair
    /// i, possibly empty): the planner's reading of 2026-12-17, after P5's Where stops.
    func same(_ pairs: [(decided: DecidedFact, held: Fact)], about: [[String]]) async throws -> [Double]
    /// For each decided fact, the probability that it names each of the site's `items`, in order,
    /// then that it names none of them (milestone 9, B4: the item chosen, read against the site's
    /// own items; the planner, 2026-12-18). One request for them all.
    func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]]
}

extension Pairer {
    /// A pairer with no use for what the site says reads the pairs alone.
    public func same(_ pairs: [(decided: DecidedFact, held: Fact)], about: [[String]]) async throws -> [Double] {
        try await same(pairs)
    }

    /// A pairer with no choice of its own names an item only by its words, equal after folding,
    /// else none: the stand-in's reading, which sends nothing anywhere.
    public func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] {
        decided.map { fact in
            let words = Set(fact.values.compactMap(\.words).map(Rule.folded))
            let named = items.map { words.contains(Rule.folded($0)) ? 1.0 : 0 }
            return named + [named.contains(1) ? 0 : 1]
        }
    }
}

/// The stand-in: a decided fact pairs with the held fact of the same label, folded (where lines
/// share a label, the first whose value it holds of that no decided fact before it took, else the
/// first it holds of, else the first), else none; texts are the same only when equal after folding.
/// It sends nothing anywhere. So one item decided twice, in two sizes, pairs both its lines.
public struct ScriptedPairer: Pairer {
    public init() {}
    public var name: String { "scripted" }

    public func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
        var taken: Set<Int> = []
        return decided.map { fact in
            let named = held.indices.filter { Rule.folded(held[$0].label) == Rule.folded(fact.label) }
            let holding = named.filter { Rule.check(fact, against: held[$0]) == .holds }
            let index = holding.first { !taken.contains($0) } ?? holding.first ?? named.first
            if let index, holding.contains(index) { taken.insert(index) }
            return (0...held.count).map { $0 == (index ?? held.count) ? 1 : 0 }
        }
    }

    public func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] {
        pairs.map { pair in
            let words = pair.decided.values.compactMap(\.words).map(Rule.folded)
            return pair.held.value.words.map { words.contains(Rule.folded($0)) ? 1 : 0 } ?? 0
        }
    }
}

public struct OMLXPairer: Pairer {
    public let name: String
    private let clef: SystemOneLanguageModel
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        self.wire = wire
        name = models.decision
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    public func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
        guard !decided.isEmpty else { return [] }
        let ids = Spec.pairingIDs(decided: decided.count, held: held.count)
        let options = ids.held.map { (name: $0, criterion: Spec.PairingQuestion.held($0)) } + [(name: "none", criterion: Spec.PairingQuestion.none)]
        let properties = ids.decided.map { id in
            DynamicGenerationSchema.Property(name: id, description: Spec.PairingQuestion.decided(id), schema: .choice(named: "pair_\(id)", options: options))
        }
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Pairing", properties: properties), dependencies: [])
        let session = LanguageModelSession(model: clef, instructions: Spec.pairing)
        let content = try await session.respond(to: Spec.pairingPrompt(decided, held: held), schema: schema).content
        return try ids.decided.map { id in
            let choice = try content.value(GeneratedContent.self, forProperty: id)
            return try (ids.held + ["none"]).map { try choice.value(Double.self, forProperty: $0) }
        }
    }

    public func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] {
        try await same(pairs, about: [])
    }

    public func same(_ pairs: [(decided: DecidedFact, held: Fact)], about: [[String]]) async throws -> [Double] {
        guard !pairs.isEmpty else { return [] }
        let ids = pairs.indices.map { String(format: "p%02d", $0 + 1) }
        let properties = ids.map { id in
            DynamicGenerationSchema.Property(name: id, description: Spec.SameQuestion.pair(id),
                                             schema: .probability(named: "same_\(id)", whenTrue: Spec.SameQuestion.yes, whenFalse: Spec.SameQuestion.no))
        }
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Same", properties: properties), dependencies: [])
        let session = LanguageModelSession(model: clef, instructions: Spec.same)
        let content = try await session.respond(to: Spec.samePrompt(pairs, ids: ids, about: about), schema: schema).content
        return try ids.map { try content.value(GeneratedContent.self, forProperty: $0).value(Double.self, forProperty: "yes") }
    }

    public func named(_ decided: [DecidedFact], items: [String]) async throws -> [[Double]] {
        guard !decided.isEmpty else { return [] }
        let ids = Spec.namingIDs(decided: decided.count, items: items.count)
        let options = ids.items.map { (name: $0, criterion: Spec.NamingQuestion.item($0)) } + [(name: "none", criterion: Spec.NamingQuestion.none)]
        let properties = ids.decided.map { id in
            DynamicGenerationSchema.Property(name: id, description: Spec.NamingQuestion.decided(id), schema: .choice(named: "item_\(id)", options: options))
        }
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Naming", properties: properties), dependencies: [])
        let session = LanguageModelSession(model: clef, instructions: Spec.naming)
        let content = try await session.respond(to: Spec.namingPrompt(decided, items: items), schema: schema).content
        return try ids.decided.map { id in
            let choice = try content.value(GeneratedContent.self, forProperty: id)
            return try (ids.items + ["none"]).map { try choice.value(Double.self, forProperty: $0) }
        }
    }
}

extension Spec {
    /// Clef's instructions for the pairing (milestone 9, B3). A fact in words pairs with the site's
    /// fact that answers it, whatever that fact's type (the planner's (1), 2026-12-17), and a typed
    /// fact with a site's fact in words that gives it (the fix to (2)): the judgment of meaning
    /// then decides whether it fits. Which pairs the rule takes is code's (`RuleCheck`).
    public static let pairing = """
        A person decided some things about a task on a website; the site now holds what it is about to commit to. For each decided fact, choose the one fact the site holds that is about the same thing, whatever its words: the same item, the same day or time, the same amount, the same recipient, the same answer. A decided fact in words that says what the person wants, why, or when is about the site's fact that answers it: the service or item chosen for it, the time booked for it. A decided day, time, count or amount is about a site's fact in words that gives one for the same thing among other words. Read each decided fact's relation with its label: one that rules something out ("not …") is about the site's fact that would hold the thing it rules out, such as the item, the option or the provider chosen, whatever its label says. Choose none when the site holds nothing about it. Choose by what each fact is about, not by whether its value agrees: a check later compares the values.
        """

    public enum PairingQuestion {
        public static func decided(_ id: String) -> String { "Which fact the site holds is about the same thing as decided fact \(id)?" }
        public static func held(_ id: String) -> String { "The site's fact \(id)." }
        public static let none = "None of the site's facts is about it."
    }

    /// "d01", "d02"… and "h01", "h02"….
    static func pairingIDs(decided: Int, held: Int) -> (decided: [String], held: [String]) {
        ((0..<decided).map { String(format: "d%02d", $0 + 1) }, (0..<held).map { String(format: "h%02d", $0 + 1) })
    }

    /// The decided facts as the brief says them, then the site's, each as label and value.
    public static func pairingPrompt(_ decided: [DecidedFact], held: [Fact]) -> String {
        let ids = pairingIDs(decided: decided.count, held: held.count)
        return (["Decided:"] + zip(ids.decided, decided).map { "\($0) \(FactLines.line($1))" }
                + ["The site holds:"] + zip(ids.held, held).map { "\($0) \($1.label): \(FactLines.value($1.value))" }).joined(separator: "\n")
    }

    /// Clef's instructions for the judgment of meaning (milestone 9, B3): whether the page's value
    /// fits what the person said, as the person chose on 2026-12-17 and B3 writes it (the planner,
    /// 2026-12-17, after B4's tune: asking "the same" was narrower than what was approved, and
    /// stopped right pages where the person named the thing a service is for). Since P5 the held
    /// value is read with what the site's record says of it, and one general sentence says how a
    /// party is named, kept only while every party control still stops.
    public static let same = """
        For each pair, a person decided the first text and a website holds the second, about the same thing; what the site says of its value may follow. Say whether the site's value fits what the person said: consistent with it, whether it names that in other words or is a service or item for the thing they named; not when it's a different thing, a different size or kind, or someone else. Read the site's value with what the site says of it. \(sameParty)
        """

    /// The one sentence the planner allowed for the Where stops (2026-12-17); dropped first if any
    /// party control gets through.
    public static let sameParty = "A person may name a party by part of its name, by its trade or by what it does; it fits when the held party is that one."

    /// Clef's instructions for the item chosen (milestone 9, B4; the planner, 2026-12-18): which of
    /// the site's own items a decided fact names, shaped like the option chooser's, in place of the
    /// judgment of meaning for a pair whose held fact is the item chosen.
    public static let naming = """
        A person decided some things about a task on a website. The site offers several items. For each decided fact, choose the one item the person's words name or point to, or none when they name or point to none of the items.
        """

    public enum NamingQuestion {
        public static func decided(_ id: String) -> String { "Which of the site's items does decided fact \(id) name?" }
        public static func item(_ id: String) -> String { "The site's item \(id)." }
        public static let none = "None: the decided fact names none of the items."
    }

    /// "d01", "d02"… and "i01", "i02"….
    static func namingIDs(decided: Int, items: Int) -> (decided: [String], items: [String]) {
        ((0..<decided).map { String(format: "d%02d", $0 + 1) }, (0..<items).map { String(format: "i%02d", $0 + 1) })
    }

    /// The decided facts as the brief says them, then the site's items by name.
    public static func namingPrompt(_ decided: [DecidedFact], items: [String]) -> String {
        let ids = namingIDs(decided: decided.count, items: items.count)
        return (["Decided:"] + zip(ids.decided, decided).map { "\($0) \(FactLines.line($1))" }
                + ["The site offers:"] + zip(ids.items, items).map { "\($0) \($1)" }).joined(separator: "\n")
    }

    public enum SameQuestion {
        public static func pair(_ id: String) -> String { "Does the site's value in pair \(id) fit what the person said?" }
        public static let yes = "It fits what the person said."
        public static let no = "It doesn't: it's something else."
    }

    /// Each pair on its line, the site's value followed by what its record says of it, if anything.
    public static func samePrompt(_ pairs: [(decided: DecidedFact, held: Fact)], ids: [String], about: [[String]] = []) -> String {
        zip(ids, pairs).enumerated().map { index, idAndPair in
            let (id, pair) = idAndPair
            let says = about.indices.contains(index) && !about[index].isEmpty ? " (the site says of it: " + about[index].joined(separator: "; ") + ")" : ""
            return "\(id) decided \(pair.decided.label): \(FactLines.said(pair.decided)); the site holds \(pair.held.label): \(FactLines.value(pair.held.value))" + says
        }.joined(separator: "\n")
    }
}
