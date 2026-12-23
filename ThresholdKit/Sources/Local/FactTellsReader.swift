import DecisionFoundationModels
import Fields
import Foundation
import FoundationModels

/// Clef's answers to the second question about a fact (`Spec.factTells`), which the needs judge asks
/// after its first (`FactNeeds.judged`; milestone 9, B2).
public struct OMLXFactTells: Sendable {
    private let clef: SystemOneLanguageModel
    private let wire: LocalWire

    public init(models: OMLXModels, key: String, wire: LocalWire) {
        self.wire = wire
        clef = SystemOneLanguageModel(name: models.decision, url: models.endpoint, apiKey: key, server: .omlx,
                                      instructionsPlacement: .state(key: "instructions"), additionalHeaders: wire.headers,
                                      urlSessionConfiguration: LocalWire.configuration)
    }

    /// For each fact, the probability that it helps tell which of the site's things is the right one.
    public func tells(_ facts: [DecidedFact], site: NeedsSite) async throws -> [Double] {
        guard !facts.isEmpty else { return [] }
        let ids = facts.indices.map { String(format: "f%02d", $0 + 1) }
        let options = [(name: "yes", criterion: Spec.FactTellsQuestion.yes), (name: "no", criterion: Spec.FactTellsQuestion.no)]
        let properties = ids.map { DynamicGenerationSchema.Property(name: $0, description: Spec.FactTellsQuestion.fact($0), schema: .choice(named: "tells_\($0)", options: options)) }
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "FactTells", properties: properties), dependencies: [])
        let content = try await LanguageModelSession(model: clef, instructions: Spec.factTells(taskLine: site.task != nil))
            .respond(to: Spec.factTellsPrompt(facts, ids: ids, site: site), schema: schema).content
        return try ids.map { try content.value(GeneratedContent.self, forProperty: $0).value(Double.self, forProperty: "yes") }
    }
}
