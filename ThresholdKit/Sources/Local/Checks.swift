import DecisionFoundationModels
import Foundation
import FoundationModels

/// L2 by Clef (RESEARCH-M5 section 7.3): one `/v1/systemone` request per brief, the facts in
/// the prompt once by id and a yes-or-no question for each, the instructions in the state, as
/// the draw sends them.
public struct OMLXFactCheck: Sendable {
    public let name: String
    private let clef: SystemOneLanguageModel
    /// Held for as long as the check is, as the drawer holds its own.
    private let wire: LocalWire
    /// The words its request is in (milestone 6 breadth).
    private let register: Register

    public init(models: OMLXModels, key: String, wire: LocalWire, register: Register = .general) {
        self.wire = wire
        self.register = register
        name = models.decision
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    /// For each proposition, the probability that `brief` states or implies it.
    public func check(brief: String, propositions: [String]) async throws -> [Double] {
        guard !propositions.isEmpty else { return [] }
        let ids = propositions.indices.map { String(format: "f%02d", $0 + 1) }
        let text = (["Brief: \(brief)", "Facts:"] + zip(ids, propositions).map { "\($0) \($1)" }).joined(separator: "\n")
        let properties = ids.map { id in
            DynamicGenerationSchema.Property(name: id, description: Spec.LeakQuestion.fact(id),
                                             schema: .probability(named: "fact_\(id)", whenTrue: Spec.LeakQuestion.yes, whenFalse: Spec.LeakQuestion.no))
        }
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "LeakCheck", properties: properties), dependencies: [])
        let session = LanguageModelSession(model: clef, instructions: Spec.leakCheck(register))
        let content = try await session.respond(to: text, schema: schema).content
        return try ids.map { try content.value(GeneratedContent.self, forProperty: $0).value(Double.self, forProperty: "yes") }
    }
}

/// L3 by Clef: one request per text, each attribute a choice among its options.
public struct OMLXAttacker: Sendable {
    public let name: String
    private let clef: SystemOneLanguageModel
    private let wire: LocalWire
    private let register: Register

    public init(models: OMLXModels, key: String, wire: LocalWire, register: Register = .general) {
        self.wire = wire
        self.register = register
        name = models.decision
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    /// For each question, each option's probability, given `text` alone.
    public func guess(text: String, questions: [(question: String, options: [String])]) async throws -> [[Double]] {
        guard !questions.isEmpty else { return [] }
        let ids = questions.indices.map { "q\($0 + 1)" }
        let properties = zip(ids, questions).map { id, question in
            DynamicGenerationSchema.Property(name: id, description: question.question,
                                             schema: .choice(named: "\(id)_choice", options: question.options.indices.map { (name: "o\($0 + 1)", criterion: question.options[$0]) }))
        }
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Attack", properties: properties), dependencies: [])
        let session = LanguageModelSession(model: clef, instructions: Spec.attack(register))
        let content = try await session.respond(to: "Text: \(text)", schema: schema).content
        return try zip(ids, questions).map { id, question in
            let choice = try content.value(GeneratedContent.self, forProperty: id)
            return try question.options.indices.map { try choice.value(Double.self, forProperty: "o\($0 + 1)") }
        }
    }
}

/// The additions by Clef (milestone 5, item 5): one `/v1/systemone` request per brief, the
/// task and the brief's sentences by id in the prompt, a yes-or-no question for each, the
/// instructions in the state.
public struct OMLXAdditionCheck: Sendable {
    public let name: String
    private let clef: SystemOneLanguageModel
    private let wire: LocalWire
    private let register: Register

    public init(models: OMLXModels, key: String, wire: LocalWire, register: Register = .general) {
        self.wire = wire
        self.register = register
        name = models.decision
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    /// For each sentence, the probability that `task`, with the person's `notes` the brief was
    /// written from, states or entails it. With no notes, the request is item 5's, byte for byte.
    public func check(task: String, notes: [String], sentences: [String]) async throws -> [Double] {
        guard !sentences.isEmpty else { return [] }
        let ids = sentences.indices.map { String(format: "s%02d", $0 + 1) }
        let source = notes.isEmpty ? ["Task: \(task)"] : ["Task: \(task)", "Notes:"] + notes.map { "- \($0)" }
        let text = (source + ["Brief's sentences:"] + zip(ids, sentences).map { "\($0) \($1)" }).joined(separator: "\n")
        let properties = ids.map { id in
            DynamicGenerationSchema.Property(name: id, description: Spec.AdditionQuestion.sentence(id),
                                             schema: .probability(named: "sentence_\(id)", whenTrue: Spec.AdditionQuestion.yes, whenFalse: Spec.AdditionQuestion.no))
        }
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "AdditionCheck", properties: properties), dependencies: [])
        let instructions = Spec.additionCheck(register) + (notes.isEmpty ? "" : "\n\n" + Spec.additionCheckNotes)
        let session = LanguageModelSession(model: clef, instructions: instructions)
        let content = try await session.respond(to: text, schema: schema).content
        return try ids.map { try content.value(GeneratedContent.self, forProperty: $0).value(Double.self, forProperty: "yes") }
    }
}
