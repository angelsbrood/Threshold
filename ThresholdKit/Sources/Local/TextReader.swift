import DecisionFoundationModels
import Foundation
import FoundationModels
import OMLXFoundationModels

/// One text put to one local model in given words: Inkling answers in the fields asked for, or Clef scores
/// one question (milestone 9, "It needs to understand"). A run's reader of the last page (`OMLXPageReader`)
/// and `local eval read` both ask by it, so what's measured is what runs.
public struct TextReader: Sendable {
    /// The probe's words. With `fields` Inkling writes an answer; with `yes` and `no`, Clef scores one question.
    public struct Words: Codable, Sendable {
        public struct Field: Codable, Sendable {
            public var name: String
            public var description: String
            /// The only answers there are; any words when nil.
            public var choices: [String]?
            /// With these, a list of rows, each with these fields.
            public var rows: [Field]?
        }
        public var instructions: String
        public var fields: [Field]?
        public var question: String?
        public var yes: String?
        public var no: String?
    }

    public let name: String
    private let words: Words
    private let effort: DeliberationEffort?
    private let models: OMLXModels
    private let key: String
    /// Held for as long as the reader is.
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire, words: Words, effort: DeliberationEffort?) {
        (self.models, self.key, self.wire, self.words, self.effort) = (models, key, wire, words, effort)
        name = words.fields == nil ? models.decision : models.reasoning
    }

    /// One reading: the answer's JSON (the fields, or `{"yes": …}`, the question's probability), and what
    /// Inkling thought before it, kept when the answer couldn't be read too. Clef gives no thinking.
    public struct Reading: Sendable {
        public var answer: Result<String, any Error>
        public var thinking: String?
    }

    public func read(_ prompt: String) async throws -> Reading {
        guard let fields = words.fields else {
            let clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                              instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers, urlSessionConfiguration: LocalWire.configuration)
            let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Reading", properties: [
                .init(name: "answer", description: words.question ?? "", schema: .probability(named: "reading_answer", whenTrue: words.yes ?? "", whenFalse: words.no ?? "")),
            ]), dependencies: [])
            let content = try await LanguageModelSession(model: clef, instructions: words.instructions).respond(to: prompt, schema: schema).content
            let yes = try content.value(GeneratedContent.self, forProperty: "answer").value(Double.self, forProperty: "yes")
            return Reading(answer: .success("{\"yes\": \(yes)}"))
        }
        let inkling = OMLXLanguageModel(name: models.reasoning, url: models.endpoint, apiKey: key, additionalHeaders: wire.headers,
                                        structuredOutput: .afterReasoning, urlSessionConfiguration: LocalWire.configuration)
        let schema = try GenerationSchema(root: Self.schema("Reading", fields), dependencies: [])
        let session = LanguageModelSession(model: inkling, instructions: words.instructions)
        var reading = Reading(answer: .success(""))
        do { reading.answer = .success(try await session.respond(to: prompt, schema: schema, contextOptions: ContextOptions(reasoningLevel: effort?.level)).content.jsonString) } catch { reading.answer = .failure(error) }
        let thought = session.transcript.flatMap { entry -> [String] in
            guard case .reasoning(let reasoning) = entry else { return [] }
            return reasoning.segments.compactMap { if case .text(let text) = $0 { text.content } else { nil } }
        }
        if !thought.isEmpty { reading.thinking = thought.joined() }
        return reading
    }

    private static func schema(_ name: String, _ fields: [Words.Field]) -> DynamicGenerationSchema {
        DynamicGenerationSchema(name: name, properties: fields.map { field in
            let type = "\(name)_\(field.name)"
            let schema = field.rows.map { DynamicGenerationSchema(arrayOf: Self.schema(type, $0)) }
                ?? field.choices.map { DynamicGenerationSchema(name: type, anyOf: $0) } ?? DynamicGenerationSchema(type: String.self)
            return .init(name: field.name, description: field.description, schema: schema)
        })
    }
}
