import DecisionFoundationModels
import Fields
import Foundation
import FoundationModels

/// Which decided facts the agent needs (milestone 9, B2): judged from the facts, as the brief
/// would say them, and what's known of the site and the brief (`NeedsSite`), never the ask, so no
/// brief can name a detail it leaves out. Clef through oMLX, one `/v1/systemone` request a task
/// with a yes-or-no question for each fact, or a stand-in.
public protocol FactNeeds: Sendable {
    var name: String { get }
    /// For each fact, the probability the agent needs it to do the task on `site`.
    func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double]
}

/// What the needs judge reads besides the facts (milestone 9, B2; B4, the planner, 2026-12-17):
/// the site's line; the brief's task line, which goes to the agent as it is, so a fact it already
/// states is the agent's anyway (after badger-workshops-a1 and quince-green-practice-a1); what the
/// routed site's record holds of an order, by label and type; and what its form asks the person
/// for, by field. Labels and types, never a value, so the judge's own rule can apply: what the
/// site neither holds nor asks for isn't needed (after dimblefen-clinics-a1).
public struct NeedsSite: Sendable, Equatable {
    public var line: String?
    public var task: String?
    public var record: [String]
    public var form: [String]

    public init(line: String? = nil, task: String? = nil, record: [String] = [], form: [String] = []) {
        self.line = line
        self.task = task
        self.record = record
        self.form = form
    }
}

/// The stand-in: every fact is needed. It sends nothing anywhere.
public struct ScriptedFactNeeds: FactNeeds {
    public init() {}
    public var name: String { "scripted" }
    public func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] { facts.map { _ in 1 } }
}

public struct OMLXFactNeeds: FactNeeds {
    public let name: String
    private let clef: SystemOneLanguageModel
    /// Held for as long as the judge is, as the drawer holds its own.
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        self.wire = wire
        name = models.decision
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    public func needs(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] {
        guard !facts.isEmpty else { return [] }
        let ids = facts.indices.map { String(format: "f%02d", $0 + 1) }
        let properties = ids.map { id in
            DynamicGenerationSchema.Property(name: id, description: Spec.FactNeedsQuestion.fact(id),
                                             schema: .probability(named: "need_\(id)", whenTrue: Spec.FactNeedsQuestion.yes, whenFalse: Spec.FactNeedsQuestion.no))
        }
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "FactNeeds", properties: properties), dependencies: [])
        let session = LanguageModelSession(model: clef, instructions: Spec.factNeeds)
        let content = try await session.respond(to: Spec.factNeedsPrompt(facts, ids: ids, site: site), schema: schema).content
        return try ids.map { try content.value(GeneratedContent.self, forProperty: $0).value(Double.self, forProperty: "yes") }
    }
}

/// The brief, built from what may cross (milestone 9, B2): the action, the site as the router
/// read it, and each needed fact in a line of its own, all by code. What it leaves out arms the
/// request screen (invariant 1); it names none of it.
public enum FactBrief {
    /// A fact goes when its need is above this.
    public static let line = 0.5

    /// The brief from the grounded action (nil for none), the routed site's line, and the decided
    /// facts with each one's need. It ends with `ending`, fixed words saying which page to go on to
    /// and stop at: the register's closing sentence until the site's record names its own page (A2).
    /// The brief's first line, from the grounded action: what the needs judge reads too.
    public static func taskLine(_ action: String?) -> String? {
        action.map { "Task: \($0)." }
    }

    public static func brief(action: String?, site: String?, facts: [DecidedFact], needs: [Double], ending: String? = nil) -> Brief {
        let needed = zip(facts, needs).filter { $0.1 > line }.map(\.0)
        let left = zip(facts, needs).filter { $0.1 <= line }.map(\.0)
        var lines: [String] = []
        if let task = taskLine(action) { lines.append(task) }
        if let site { lines.append("The site: \(site)") }
        lines += needed.map(FactLines.line)
        if let ending = ending?.trimmingCharacters(in: .whitespaces), !ending.isEmpty { lines.append(ending) }
        // A left-out fact's words are what the screen looks for; a number or a day alone isn't
        // a detail the screen can tell from any page's.
        let dropped = left.flatMap(\.values).compactMap(\.words)
        let counts = needed.compactMap { fact -> Int? in
            guard fact.relation == .equal, case .held(.count(let count))? = fact.values.first else { return nil }
            return count
        }
        return Brief(text: lines.joined(separator: "\n"), kept: needed.map(\.label), dropped: dropped, count: counts.count == 1 ? counts.first : nil)
    }
}

extension Spec {
    /// Clef's instructions for which decided facts go to the agent (milestone 9, B2).
    public static let factNeeds = """
        An agent working in a web browser does a task on a website for a person, and must never learn who the person is, or who anyone around them is. You get the site; the task line the agent reads; what the site's record holds of an order and what its form asks the person to enter, by label and type, when those are known; and what the person decided, as facts. For each fact, say whether the agent needs it to do the task on this site: to find the right thing, choose it, or fill in what the site asks for.

        A fact the site holds or asks for is needed: what to choose and how many, its options, a day or a time, an amount or a limit, a reference, a message's words and who it goes to, an answer to a question the site asks. A fact the task line already states is needed: the agent reads it there anyway. A fact the site neither holds nor asks for is not, whatever it's about: who something is for, why, an occasion, a health condition, a place of theirs. The person's own address, email, phone and payment are never needed: Threshold fills them in itself after the person approves.
        """

    public enum FactNeedsQuestion {
        public static func fact(_ id: String) -> String { "Does the agent need fact \(id) to do this task on this site?" }
        public static let yes = "The agent needs it."
        public static let no = "The agent doesn't need it."
    }

    /// The site, the task line, what its record holds and what its form asks the person to enter,
    /// each when known, then the facts by id, each as the brief would say it.
    public static func factNeedsPrompt(_ facts: [DecidedFact], ids: [String], site: NeedsSite) -> String {
        var lines = site.line.map { ["The site: \($0)"] } ?? []
        if let task = site.task { lines.append("The task line: \(task)") }
        if !site.record.isEmpty { lines.append("Its record holds of an order: " + site.record.joined(separator: "; ") + ".") }
        if !site.form.isEmpty { lines.append("Its form asks the person for: " + site.form.joined(separator: "; ") + ".") }
        return (lines + ["Facts:"] + zip(ids, facts).map { "\($0) \(FactLines.line($1))" }).joined(separator: "\n")
    }
}

extension DecidedFact.Value {
    /// The words a held value says, for the screen and the rule's text; a time of day says none.
    public var words: String? {
        if case .held(let value) = self { value.words } else { nil }
    }
}
