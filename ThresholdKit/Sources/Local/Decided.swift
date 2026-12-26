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
    /// On a site that commits to nothing: what the person wants to find out, in the ask's own
    /// words, in the action's place.
    public var question: String?
    public var facts: [WrittenFact]

    public init(action: String? = nil, question: String? = nil, facts: [WrittenFact] = []) {
        self.action = action
        self.question = question
        self.facts = facts
    }
}

/// Writes a task's decided facts: Inkling through oMLX, or a stand-in.
public protocol DecidedWriter: Sendable {
    var name: String { get }
    /// The action and the facts `ask` and the draw's `notes` decide, read on `today` in
    /// `calendar`'s zone (the person's), for the routed site `site` (its name and line, as the
    /// router read it), when there is one. A site that commits to nothing (`commits` false) gets
    /// the question in the action's place: with no default, so no caller forgets which it is.
    func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask
    /// One more try at a question code didn't keep, told why: one request, or nil from a writer
    /// that makes none. Code checks what comes back as it did the first.
    func question(ask: String, site: String?, refused: String, fault: Grounding.QuestionFault) async throws -> String?
    /// The ask with what tells of someone left out, for the brief's first line (milestone 9, the sieve): one request, or
    /// nil from a writer that makes none.
    func leavingOut(_ ask: String, site: String?) async throws -> String?
}

extension DecidedWriter {
    public func question(ask: String, site: String?, refused: String, fault: Grounding.QuestionFault) async throws -> String? { nil }

    /// Read in UTC, a scenario's own zone (its day is noon, UTC).
    public func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool) async throws -> DecidedTask {
        try await decide(ask: ask, notes: notes, today: today, site: site, commits: commits, calendar: Grounding.calendar)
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

    public func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
        fixtures[ask] ?? DecidedTask()
    }
}

/// Inkling writes the decided facts, reasoning before its guided answer, at `effort`.
public struct OMLXDecidedWriter: DecidedWriter {
    public let name: String
    let model: OMLXLanguageModel
    /// Held for as long as the writer is, as the brief writer holds its own.
    private let wire: LocalWire
    let effort: ContextOptions.ReasoningLevel?
    private let options: GenerationOptions

    public init(models: OMLXModels, key: String, wire: LocalWire, effort: ContextOptions.ReasoningLevel? = .moderate) {
        self.wire = wire
        self.effort = effort
        options = models.greedyFacts ? GenerationOptions(samplingMode: .greedy) : GenerationOptions()
        name = models.reasoning
        model = OMLXLanguageModel(name: models.reasoning, url: models.endpoint, apiKey: key, additionalHeaders: wire.headers,
                                  structuredOutput: .afterReasoning, urlSessionConfiguration: LocalWire.configuration)
    }

    public func decide(ask: String, notes: [String], today: Date, site: String?, commits: Bool, calendar: Calendar) async throws -> DecidedTask {
        let session = LanguageModelSession(model: model, instructions: commits ? Spec.decided : Spec.decidedQuestion)
        let prompt = Spec.decidedPrompt(ask: ask, notes: notes, today: today, site: site, calendar: calendar)
        let answer = try await session.respond(to: prompt, schema: try Self.schema(commits: commits), options: options, contextOptions: ContextOptions(reasoningLevel: effort)).content
        let action = commits ? try answer.value(String.self, forProperty: "action") : nil
        let question = commits ? nil : try answer.value(String.self, forProperty: "question")
        return DecidedTask(action: action, question: question, facts: try answer.value([GeneratedContent].self, forProperty: "facts").map { fact in
            WrittenFact(label: try fact.value(String.self, forProperty: "label"),
                        relation: WrittenFact.Relation(rawValue: try fact.value(String.self, forProperty: "relation")) ?? .equal,
                        type: WrittenFact.ValueType(rawValue: try fact.value(String.self, forProperty: "type")) ?? .text,
                        value: try fact.value(String.self, forProperty: "value"),
                        source: try fact.value(String.self, forProperty: "source"))
        })
    }

    public func question(ask: String, site: String?, refused: String, fault: Grounding.QuestionFault) async throws -> String? {
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Question", properties: [
            .init(name: "question", description: Spec.DecidedField.question, schema: DynamicGenerationSchema(type: String.self)),
        ]), dependencies: [])
        return try await LanguageModelSession(model: model, instructions: Spec.questionAgain)
            .respond(to: Spec.questionAgainPrompt(ask: ask, site: site, refused: refused, fault: fault), schema: schema, options: options, contextOptions: ContextOptions(reasoningLevel: effort))
            .content.value(String.self, forProperty: "question")
    }

    /// The answer's schema: the action, or on a site that commits to nothing the question, then a
    /// list of facts, each with its relation and type from the closed sets.
    static func schema(commits: Bool) throws -> GenerationSchema {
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
            commits ? .init(name: "action", description: Spec.DecidedField.action, schema: string)
                : .init(name: "question", description: Spec.DecidedField.question, schema: string),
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

    /// The same instructions for a site that commits to nothing (milestone 9, before G2; the
    /// planner, 2026-12-22): the question in the action's place, and examples of its own. The
    /// facts' own rules are `decided`'s, word for word.
    public static let decidedQuestion: String = {
        let parts = decided.components(separatedBy: "\n\n")
        // The opening, the action, then every rule of the facts, then the examples.
        return ([decidedQuestionOpening, decidedQuestionFirst] + parts.dropFirst(2).dropLast() + [decidedQuestionExamples]).joined(separator: "\n\n")
    }()

    static let decidedQuestionOpening = """
        You read what a person asked an agent to find out on a website, and write down the question and what they decided, each thing as a typed fact. An agent working in a web browser looks for the page that answers it and stops there, and reads only the question and the facts you write, never the person's own message.
        """

    static let decidedQuestionFirst = """
        First the question: everything the person wants to find out, in at most twenty-four words. Take the ask's own words, in the ask's order, and leave parts out; never change a word, add one or turn a question round: a question the ask opens with "does", "is" or "how" keeps that word, and one it opens with "find out whether" or "check if" starts at the "whether" or the "if", whichever the ask says. When the ask wants more than one thing found out, keep every one. Someone who never saw the ask should know the whole answer when they see it, so keep the thing asked about and whatever else the answer turns on, such as how many, a day or a place on the way. Leave out everything about the person and anyone they know that the answer doesn't turn on: who it's for, why they ask, a health condition, an occasion, a relative or a friend, money trouble. A detail about the person stays only when the site would answer something else without it. A reason for asking is never part of the question.
        """

    /// The writer's instructions for its second try at the question alone, in the first's words.
    public static let questionAgain = [
        decidedQuestionOpening.replacing("write down the question and what they decided, each thing as a typed fact.", with: "write down the question.")
            .replacing("reads only the question and the facts you write", with: "reads only the question you write"),
        decidedQuestionFirst.replacing("First the question: ", with: "The question is "),
    ].joined(separator: "\n\n")

    /// What was wrong is code's to say: a word that isn't the ask's, or too many of them.
    public static func questionAgainPrompt(ask: String, site: String?, refused: String, fault: Grounding.QuestionFault) -> String {
        var wrong: [String] = []
        if !fault.foreign.isEmpty { wrong.append("the ask never says " + fault.foreign.map { "\"\($0)\"" }.joined(separator: " or ")) }
        if fault.words > Grounding.longest { wrong.append("it has \(fault.words) words, not counting \"a\" and \"the\", and twenty-four is the most") }
        let why = wrong.isEmpty ? "" : " It can't be used: " + wrong.joined(separator: ", and ") + "."
        return ((site.map { ["The site: \($0)", ""] } ?? []) + ["Ask: \(ask)", "", "You wrote the question \"\(refused)\".\(why) Write it again, in the ask's own words alone."]).joined(separator: "\n")
    }

    static let decidedQuestionExamples = """
        For "My son's just had his cast off, so find out whether the boathouse hires out a two-person kayak on Sunday, any colour but yellow", with Sunday the 20th: the question is "whether the boathouse hires out a two-person kayak on Sunday"; Item is text "kayak"; Seats is count 2; Day is date for the 20th; Colour none of option "yellow". The son and the cast are left out, and are no facts.
        For "How much is it to moor a boat overnight? I'm short this month": the question is "How much is it to moor a boat overnight"; Item is text "moor a boat overnight". Being short of money is left out, and is no fact.
        For "Loud noises upset my nephew, so check if the karting track lends out ear defenders": the question is "if the karting track lends out ear defenders", with the ask's own "if"; Item is text "ear defenders". The nephew and what upsets him are left out, and are no facts.
        For "I'm left-handed and my brother's bought me a lesson for my birthday. Does the archery club lend bows, and what do they cost to hire?": the question is "I'm left-handed. Does the archery club lend bows, and what do they cost to hire"; Item is text "bows"; Hand is text "left-handed". Both things asked are kept, and being left-handed too, since it decides which bows would do. The brother, the lesson and the birthday are left out, and are no facts.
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
        public static let question = "Everything the person wants to find out, in at most twenty-four of the ask's own words: enough to know the whole answer when it's seen, with nothing about the person or anyone they know that the answer doesn't turn on."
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
