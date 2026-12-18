import Foundation
import FoundationModels
import OMLXFoundationModels

/// What the person decided, as the local model writes it from the ask and the entries the draw
/// sent (milestone 9, B1), before code reads and grounds it (`Grounding`): a label in the
/// person's terms, a relation, a type from a closed set, a value in that type's written form,
/// and where it came from. One general request for every site: the site's own line is a hint the
/// model reads, never a code path.
public struct WrittenFact: Sendable, Equatable, Hashable, Codable {
    /// How the site's value must stand to this one.
    public enum Relation: String, Sendable, Codable, CaseIterable {
        case equal = "is"
        case atMost = "at most"
        case atLeast = "at least"
        case within
        case oneOf = "one of"
        /// What the person rules out (milestone 9; the planner, 2026-12-17).
        case noneOf = "none of"
    }

    /// The value's type: the plan's closed set, with a clock time (a time of day) beside a date.
    public enum ValueType: String, Sendable, Codable, CaseIterable {
        case text, number, quantity, money, count, date
        case clock = "clock time"
        case window, duration, party, reference
        case yesNo = "yes or no"
        case option
    }

    /// The person's terms: "Day", "Maximum bid", "Size".
    public var label: String
    public var relation: Relation
    public var type: ValueType
    /// In the type's written form (`Spec.decidedForms`); code reads it (`Grounding.read`).
    public var value: String
    /// "ask", or "note N" for the draw's Nth note as the request numbered it.
    public var source: String

    public init(label: String, relation: Relation, type: ValueType, value: String, source: String = "ask") {
        self.label = label
        self.relation = relation
        self.type = type
        self.value = value
        self.source = source
    }
}

/// What a writer wrote for a task: the action, as a few of the ask's words ("book a haircut"),
/// and the decided facts, before code grounds either.
public struct DecidedTask: Sendable, Equatable, Codable {
    public var action: String?
    public var facts: [WrittenFact]

    public init(action: String? = nil, facts: [WrittenFact] = []) {
        self.action = action
        self.facts = facts
    }
}

/// Writes a task's decided facts: Inkling through oMLX, or a stand-in.
public protocol DecidedWriter: Sendable {
    var name: String { get }
    /// The action and the facts `ask` and the draw's `notes` decide, read on `today` in
    /// `calendar`'s zone (the person's), for the routed site `site` (its name and line, as the
    /// router read it), when there is one.
    func decide(ask: String, notes: [String], today: Date, site: String?, calendar: Calendar) async throws -> DecidedTask
}

extension DecidedWriter {
    /// Read in UTC, a scenario's own zone (its day is noon, UTC).
    public func decide(ask: String, notes: [String], today: Date, site: String?) async throws -> DecidedTask {
        try await decide(ask: ask, notes: notes, today: today, site: site, calendar: Grounding.calendar)
    }
}

/// The stand-in: a fixture's action and facts for an ask it knows, else none. It sends nothing
/// anywhere.
public struct ScriptedDecidedWriter: DecidedWriter {
    public var fixtures: [String: DecidedTask]

    public init(fixtures: [String: DecidedTask] = [:]) {
        self.fixtures = fixtures
    }

    public var name: String { "scripted" }

    public func decide(ask: String, notes: [String], today: Date, site: String?, calendar: Calendar) async throws -> DecidedTask {
        fixtures[ask] ?? DecidedTask()
    }
}

/// Inkling writes the decided facts, reasoning before its guided answer, at `effort`.
public struct OMLXDecidedWriter: DecidedWriter {
    public let name: String
    private let model: OMLXLanguageModel
    /// Held for as long as the writer is, as the brief writer holds its own.
    private let wire: LocalWire
    private let effort: ContextOptions.ReasoningLevel?

    public init(models: OMLXModels, key: String, wire: LocalWire, effort: ContextOptions.ReasoningLevel? = .moderate) {
        self.wire = wire
        self.effort = effort
        name = models.reasoning
        model = OMLXLanguageModel(name: models.reasoning, url: models.endpoint, apiKey: key, additionalHeaders: wire.headers,
                                  structuredOutput: .afterReasoning, urlSessionConfiguration: LocalWire.configuration)
    }

    public func decide(ask: String, notes: [String], today: Date, site: String?, calendar: Calendar) async throws -> DecidedTask {
        let session = LanguageModelSession(model: model, instructions: Spec.decided)
        let prompt = Spec.decidedPrompt(ask: ask, notes: notes, today: today, site: site, calendar: calendar)
        let answer = try await session.respond(to: prompt, schema: try Self.schema(), contextOptions: ContextOptions(reasoningLevel: effort)).content
        let action = try answer.value(String.self, forProperty: "action")
        return DecidedTask(action: action, facts: try answer.value([GeneratedContent].self, forProperty: "facts").map { fact in
            WrittenFact(label: try fact.value(String.self, forProperty: "label"),
                        relation: WrittenFact.Relation(rawValue: try fact.value(String.self, forProperty: "relation")) ?? .equal,
                        type: WrittenFact.ValueType(rawValue: try fact.value(String.self, forProperty: "type")) ?? .text,
                        value: try fact.value(String.self, forProperty: "value"),
                        source: try fact.value(String.self, forProperty: "source"))
        })
    }

    /// The answer's schema: a list of facts, each with its relation and type from the closed sets.
    static func schema() throws -> GenerationSchema {
        let string = DynamicGenerationSchema(type: String.self)
        let fact = DynamicGenerationSchema(name: "DecidedFact", properties: [
            .init(name: "label", description: Spec.DecidedField.label, schema: string),
            .init(name: "relation", description: Spec.DecidedField.relation,
                  schema: DynamicGenerationSchema(name: "Relation", anyOf: WrittenFact.Relation.allCases.map(\.rawValue))),
            .init(name: "type", description: Spec.DecidedField.type,
                  schema: DynamicGenerationSchema(name: "ValueType", anyOf: WrittenFact.ValueType.allCases.map(\.rawValue))),
            .init(name: "value", description: Spec.DecidedField.value, schema: string),
            .init(name: "source", description: Spec.DecidedField.source, schema: string),
        ])
        let root = DynamicGenerationSchema(name: "DecidedFacts", properties: [
            .init(name: "action", description: Spec.DecidedField.action, schema: string),
            .init(name: "facts", description: Spec.DecidedField.facts, schema: DynamicGenerationSchema(arrayOf: fact)),
        ])
        return try GenerationSchema(root: root, dependencies: [])
    }
}

extension Spec {
    /// Inkling's instructions for the decided facts (milestone 9, B1): one for every site. Its
    /// example is generic: no development or sealed ask's.
    public static let decided = """
        You read what a person asked an agent to do on a website, and write down what they decided: each thing the result must match, as a typed fact. An agent working in a web browser carries out the task, and a check later compares what the site holds against these facts, so a fact must say exactly what the person said, no more.

        First the action: what the person wants done, as a verb with the thing it acts on when the ask names one, in at most five of the ask's own words, with no person or place in it, and nothing about who it's for or why ("hire a kayak", "tell", "return the boots"). A person or a place the ask names is a fact below, never part of the action.

        Then, for each thing the person decided, write one fact:
        - label: a short name for what the fact is about, in the person's terms, such as "Item", "Day", "Start time", "Price", "Size", "Recipient", "Reference": the thing itself, never how the site's value must stand to it. A fact that rules something out is labelled by the kind of thing it rules out, as Colour is below, never by its relation ("Excluded", "Avoid", "Not"): the relation says "none of".
        - relation: "is" when it must be exactly this; "at most" or "at least" for a limit; "within" for a window of dates or times with both ends; "one of" when any of a few will do; "none of" for what the person rules out.
        - type and value, the value written in the type's form:
        \(decidedForms)
        - source: "ask" when the ask says it, or "note N" when the person's note N says it.

        Write a fact only for what the ask or a note says. Never guess or fill in a value: when the person leaves something open ("soon", "something nice"), write it as text in their own words, or leave it out. A part of the day is a clock-time limit at its edge: the morning at most "11:59", the afternoon at least "12:00", the evening at least "18:00". A time given in words that name no part of the day ("first thing", "before work") is text in the person's words, never a clock time. When to act, such as straight away or once a site opens its bookings, is no fact of the result: leave it out. Work out days against today's date: "tomorrow", "on Friday" and "next Tuesday" become a date; "next week" or "this month" a window of dates, Monday to Sunday or the month's first day to its last. A day and a time of day are two facts: a date, and a clock time.
        One value to a fact: a number inside a phrase is a fact of its own, as the kayak's seats below. A message to send is one fact, Message, its words exactly as the ask gives them. A text value is the fewest words of the ask or the note that say what was decided: never a whole sentence, and nothing more about the person than the task needs.
        The person's own name, address, email, phone and payment are filled in later from their vault, after they approve: never write them as facts.
        A date that says when something happens to the person or someone they know, such as a birthday, an anniversary, a party or a trip, is no deadline and no fact: leave it out, and the occasion with it.

        For "Hire a two-person kayak for Sunday, going out after 9 in the morning, for no more than $50, any colour but yellow", with Sunday the 20th: the action is "hire a kayak"; Item is text "kayak"; Seats is count 2; Day is date for the 20th; Start time at least clock time "09:00"; Price at most money "50.00 USD"; Colour none of option "yellow".
        For "Tell Ana: I'll bring the tent": the action is "tell"; Recipient is party "Ana"; Message is text "I'll bring the tent".
        """

    /// Each type's written form, as `Grounding.read` reads it.
    public static let decidedForms = """
        - text, party (a person, a business or a place), reference (a booking or order number), option (one of a site's choices, such as a size, even one named as a range, "age 7–8"): the words as the ask or the note says them;
        - count: a whole number, "2";
        - number: a number, "2.5";
        - quantity: a number and its unit, "2 kg", or a span of days, nights, weeks, months or years, "2 months";
        - money: an amount and its currency code, "50.00 USD";
        - date: "2026-12-20";
        - clock time: on a 24-hour clock, "13:30";
        - window: two dates, two clock times, or two of a date and a clock time ("2026-12-20 09:00"), joined by " to ";
        - duration: minutes, "90", for a length of time on the clock;
        - yes or no: "yes" or "no".
        For "one of" and "none of", the values joined by " | ".
        """

    /// The decided facts' fields, described in the schema.
    public enum DecidedField {
        public static let action = "What the person wants done: a verb with the thing it acts on when the ask names one, in at most five of the ask's words, with no person or place."
        public static let facts = "Every fact the ask and the notes decide, each on its own."
        public static let label = "A short name for what the fact is about, in the person's terms, never its relation."
        public static let relation = "How the site's value must stand to this one."
        public static let type = "The value's type."
        public static let value = "The value, in its type's form."
        public static let source = "\"ask\", or \"note N\"."
    }

    /// The writer's prompt: today (its day in `calendar`'s zone), the routed site when there is
    /// one, the ask, then each note numbered.
    public static func decidedPrompt(ask: String, notes: [String], today: Date, site: String?, calendar: Calendar = Grounding.calendar) -> String {
        var lines = ["Today: \(Grounding.day(today, calendar: calendar))."]
        if let site { lines.append("The site: \(site)") }
        lines += ["", "Ask: \(ask)"]
        if !notes.isEmpty { lines += ["", "Notes:"] + notes.enumerated().map { "\($0.offset + 1). \($0.element)" } }
        return lines.joined(separator: "\n")
    }
}
