import DecisionFoundationModels
import Foundation
import FoundationModels

// Milestone 8, C3: a choice on a page behind a sign-in that the agent can't read (its options
// aren't all listed words) is the local layer's to make, inside the trust domain, from the
// person's ask: the reason for a visit, a doctor by their focus, a ticket type. The page's words
// reach Clef over its own wire on loopback, before any handoff, and never a released value
// (row 14). When nothing clearly fits, the person picks on the phone.

/// What a chooser picked: the probability of each option, in order, and of none.
public struct OptionChoice: Sendable, Equatable, Codable {
    public var options: [Double]
    public var none: Double

    public init(options: [Double], none: Double) {
        self.options = options
        self.none = none
    }

    /// The least probability a pick needs, above none's: below it the person picks.
    public static let least = 0.5

    /// The option picked: the likeliest, when it's at least `least` and above none; else nil.
    public var picked: Int? { picked(atLeast: Self.least) }

    /// The option picked where a pick needs `line`.
    public func picked(atLeast line: Double) -> Int? {
        guard let best = options.indices.max(by: { options[$0] < options[$1] }), options[best] >= line, options[best] > none else { return nil }
        return best
    }
}

/// What one of the site's choices is read from, all at once (milestone 9, B1; the planner's one
/// call, 2026-12-17): the person's ask, the notes the draw sent from their records, and the site's
/// own facts about its options ("Weekly veg box, Feeds: Small 1, Medium 2, Large 4").
public struct OptionRequest: Sendable, Equatable {
    public var ask: String
    /// The choice's label in the site's record, or the heading above its options; may be empty.
    public var question: String
    public var options: [String]
    /// The drawn entries' words, in the order they were sent.
    public var notes: [String]
    /// The site's facts about the options, each in words.
    public var facts: [String]
    /// What only a judge of the pick is told besides (`SecondYesChooser`); nil: these options are all there are.
    public var offered: Offered?

    /// All a site has where these options are, those code left out too, in its own order.
    public struct Offered: Sendable, Equatable {
        public var options: [String]
        /// Which of them each of the request's options is.
        public var places: [Int]
        /// What the site's records say of each of `options`; empty where they say nothing.
        public var says: [String]

        public init(options: [String], places: [Int], says: [String] = []) { (self.options, self.places, self.says) = (options, places, says) }
        init(_ request: OptionRequest) { self.init(options: request.options, places: Array(request.options.indices)) }
    }

    public init(ask: String, question: String, options: [String], notes: [String] = [], facts: [String] = [], offered: Offered? = nil) {
        self.offered = offered
        self.ask = ask
        self.question = question
        self.options = options
        self.notes = notes
        self.facts = facts
    }
}

/// A choice and what it follows from: the option's scores, and each source's probability, in
/// order the ask, each note, each site fact, with nothing given's beside them. A pick that names
/// no source is none, which goes down the choice path: the ask's silence never picks an option.
public struct SourcedChoice: Sendable, Equatable, Codable {
    public var scores: OptionChoice
    /// The ask's, each note's and each site fact's, in that order.
    public var sources: [Double]
    /// That nothing given says which option.
    public var unsourced: Double
    /// What came of judging the pick once more by itself (`SecondYesChooser`); nil where nobody did.
    public var second: SecondYes?

    public init(scores: OptionChoice, sources: [Double], unsourced: Double) {
        self.scores = scores
        self.sources = sources
        self.unsourced = unsourced
    }

    /// The source named, by its index in `sources`: the likeliest, when it's likelier than
    /// nothing given; else nil.
    public var source: Int? {
        guard let best = sources.indices.max(by: { sources[$0] < sources[$1] }), sources[best] > unsourced else { return nil }
        return best
    }

    /// The option picked, when the scores pick one and a source is named, and it was let in where it was judged; else nil.
    public var picked: Int? { if let second { second.picked } else { source == nil ? nil : scores.picked } }
}

public protocol OptionChooser: Sendable {
    var name: String { get }
    /// Which of `facts`, the person's decided facts that fit a page's box, each with its value, is the
    /// answer to what the box asks by its `label` (milestone 9, C3; `BoxSpec`). `others`: the labels of
    /// the page's other boxes.
    func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice
    /// The one call for a site's choice: the ask, the notes and the site's facts read together,
    /// the pick naming what it follows from.
    func choose(_ request: OptionRequest) async throws -> SourcedChoice
}

/// The chooser's words to Clef (a new configuration: nothing pinned changes).
public enum OptionSpec {
    /// The one call (milestone 9, B1): the ask, the notes and the site's facts read together, and
    /// the pick's source named.
    public static let sourced = """
        You choose for a person on a website they asked you to use. The site offers options. Read the person's ask \
        together with the notes from their own records and the site's own facts about its options. Choose the one option \
        they lead to, and say what leads to it: the ask's own words, a note, or one of the site's facts read with the \
        ask. When none of them says which option, choose none: an option is never chosen because the ask leaves the \
        matter out.
        """
    public static let sourcedQuestion = "Which option do the ask, the notes and the site's facts lead to?"
    public static let sourcedNone = "None: nothing given tells the options apart."
    public static let source = "What leads to that option?"
    public static let fromAsk = "The ask's own words."
    public static let unsourced = "Nothing given: the ask, the notes and the site's facts don't say which option."
}

/// Clef, through the local layer's wire.
public struct OMLXOptionChooser: OptionChooser {
    public let name: String
    private let clef: SystemOneLanguageModel
    /// Held for as long as the chooser is.
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        self.wire = wire
        name = models.decision
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    public func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice {
        let ids = facts.indices.map { String(format: "f%02d", $0 + 1) }
        let answers = zip(ids, facts).map { (name: $0, criterion: $1) } + [(name: "none", criterion: BoxSpec.none)]
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Box", properties: [
            .init(name: "answer", description: BoxSpec.question, schema: .choice(named: "answer_choice", options: answers)),
        ]), dependencies: [])
        let session = LanguageModelSession(model: clef, instructions: BoxSpec.instructions)
        let content = try await session.respond(to: BoxSpec.prompt(label, ask: ask, others: others), schema: schema).content
        let answer = try content.value(GeneratedContent.self, forProperty: "answer")
        return OptionChoice(options: try ids.map { try answer.value(Double.self, forProperty: $0) }, none: try answer.value(Double.self, forProperty: "none"))
    }

    public func choose(_ request: OptionRequest) async throws -> SourcedChoice {
        let ids = request.options.indices.map { String(format: "o%02d", $0 + 1) }
        let notes = request.notes.indices.map { String(format: "n%02d", $0 + 1) }
        let facts = request.facts.indices.map { String(format: "f%02d", $0 + 1) }
        var lines = ["Ask: \(request.ask)"]
        if !notes.isEmpty { lines += ["Notes from the person's records:"] + zip(notes, request.notes).map { "\($0) \($1)" } }
        if !facts.isEmpty { lines += ["The site's facts:"] + zip(facts, request.facts).map { "\($0) \($1)" } }
        if !request.question.isEmpty { lines.append("On the page: \(request.question)") }
        lines += ["Options:"] + zip(ids, request.options).map { "\($0) \($1)" }
        let options = ids.map { (name: $0, criterion: "") } + [(name: "none", criterion: OptionSpec.sourcedNone)]
        let sources = [(name: "ask", criterion: OptionSpec.fromAsk)] + (notes + facts).map { (name: $0, criterion: "") }
            + [(name: "none", criterion: OptionSpec.unsourced)]
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "SourcedOption", properties: [
            .init(name: "option", description: OptionSpec.sourcedQuestion, schema: .choice(named: "option_choice", options: options)),
            .init(name: "source", description: OptionSpec.source, schema: .choice(named: "source_choice", options: sources)),
        ]), dependencies: [])
        let session = LanguageModelSession(model: clef, instructions: OptionSpec.sourced)
        let content = try await session.respond(to: lines.joined(separator: "\n"), schema: schema).content
        let option = try content.value(GeneratedContent.self, forProperty: "option")
        let source = try content.value(GeneratedContent.self, forProperty: "source")
        return SourcedChoice(scores: OptionChoice(options: try ids.map { try option.value(Double.self, forProperty: $0) },
                                                  none: try option.value(Double.self, forProperty: "none")),
                             sources: try (["ask"] + notes + facts).map { try source.value(Double.self, forProperty: $0) },
                             unsourced: try source.value(Double.self, forProperty: "none"))
    }
}

/// The stand-in chooser, no model: the option sharing the most words with the ask (in the one
/// call, then with each note), when one alone shares the most; else none. Threshold's own code,
/// for the stand-ins' runs.
public struct ScriptedOptionChooser: OptionChooser {
    public let name = "the stand-in (the option sharing the most of the ask's words)"

    public init() {}

    /// The fact sharing the most of the ask's words, whatever the box says: the stand-in has no meaning
    /// to read a label with.
    public func answer(to label: String, ask: String, others: [String], facts: [String]) async throws -> OptionChoice { Self.sharing(ask, facts) }

    private static func sharing(_ ask: String, _ options: [String]) -> OptionChoice {
        let asked = Self.words(ask)
        let shared = options.map { Self.words($0).intersection(asked).count }
        guard let most = shared.max(), most > 0, shared.filter({ $0 == most }).count == 1 else {
            return OptionChoice(options: options.map { _ in 0 }, none: 1)
        }
        return OptionChoice(options: shared.map { $0 == most ? 1 : 0 }, none: 0)
    }

    /// The ask's words first, then each note's in turn; the first that picks is the source. The
    /// site's facts aren't read: the stand-in has no meaning to read them with.
    public func choose(_ request: OptionRequest) async throws -> SourcedChoice {
        let count = 1 + request.notes.count + request.facts.count
        for (index, words) in ([request.ask] + request.notes).enumerated() {
            let scores = Self.sharing(words, request.options)
            if scores.picked != nil {
                return SourcedChoice(scores: scores, sources: (0..<count).map { $0 == index ? 1 : 0 }, unsourced: 0)
            }
        }
        return SourcedChoice(scores: OptionChoice(options: request.options.map { _ in 0 }, none: 1), sources: Array(repeating: 0, count: count), unsourced: 1)
    }

    /// Lower-case words of three letters or more, a plural's s taken off.
    static func words(_ text: String) -> Set<String> {
        var words = Set<String>()
        for piece in text.lowercased().split(whereSeparator: { !$0.isLetter }) where piece.count >= 3 {
            let word = String(piece)
            words.insert(word.count > 3 && word.hasSuffix("s") ? String(word.dropLast()) : word)
        }
        return words
    }
}
