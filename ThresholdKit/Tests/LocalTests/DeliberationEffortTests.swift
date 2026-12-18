import Foundation
@testable import Local
import Testing

/// Inkling's thinking effort for a judgment (milestone 7, A8): sent only when set, and changing
/// nothing else of its request. Rendered offline, as the request pins are.
@Suite("The judge's deliberation effort")
struct DeliberationEffortTests {
    static func body(_ models: OMLXModels) async throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: try await RequestSkeleton.body(.judgmentInkling, models: models)) as? [String: Any])
    }

    @Test("Minimal, low and medium send Inkling's judgment its effort and nothing else; none is the stock request, and a run's is unchanged")
    func sent() async throws {
        let stock = try await Self.body(OMLXModels())
        #expect(stock["reasoning_effort"] == nil)
        for effort in DeliberationEffort.allCases {
            var models = OMLXModels()
            models.deliberationEffort = effort
            var body = try await Self.body(models)
            #expect(body["reasoning_effort"] as? String == effort.rawValue, "\(effort)")
            body["reasoning_effort"] = nil
            body["enable_thinking"] = nil
            var plain = stock
            plain["enable_thinking"] = nil
            #expect(NSDictionary(dictionary: body).isEqual(to: plain), "\(effort)")
        }
        #expect(OMLXModels.run.deliberationEffort == nil)
        #expect(try await RequestSkeleton.pin(.judgmentInkling, models: .run) == PromptPinTests.factsPins[.judgmentInkling])
    }

    @Test("A configuration names the effort only when it's set")
    func named() {
        var models = OMLXModels()
        #expect(models.identity["deliberationEffort"] == nil)
        models.deliberationEffort = .medium
        #expect(models.identity["deliberationEffort"] == "medium")
        #expect(OMLXModels.run.identity["deliberationEffort"] == nil)
    }
}
