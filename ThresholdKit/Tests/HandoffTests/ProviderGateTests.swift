import Foundation
@testable import Handoff
import Providers
import Testing

/// A provider that answers every step with an end of turn, and counts its calls.
@MainActor
private final class CountingProvider: StepProvider {
    let name = "counting"
    private(set) var calls = 0
    /// Runs while each step is being answered.
    var whileAnswering: () -> Void = {}

    func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        calls += 1
        try log.record(provider: name, step: request.step, body: Data("request \(request.step)".utf8), frames: [request.screenshot])
        whileAnswering()
        return .endTurn("step \(request.step)")
    }
}

@MainActor
struct ProviderGateTests {
    private func request(_ step: Int) -> StepRequest {
        StepRequest(step: step, instructions: "", brief: "", history: [], screenshot: Frame(png: Data("frame".utf8), width: 1, height: 1))
    }

    private func log() throws -> RequestLog {
        try RequestLog(url: FileManager.default.temporaryDirectory.appending(path: "gate-\(UUID().uuidString).jsonl"))
    }

    @Test func anOpenGatePassesStepsThrough() async throws {
        let provider = CountingProvider()
        let gate = ProviderGate(provider)
        let requests = try log()
        #expect(try await gate.step(request(1), log: requests) == .endTurn("step 1"))
        #expect(gate.name == "counting")
        #expect(!gate.isSealed)
        #expect(provider.calls == 1)
        #expect(requests.records.count == 1)
    }

    @Test func aSealedGateNeverReachesTheProvider() async throws {
        let provider = CountingProvider()
        let gate = ProviderGate(provider)
        let requests = try log()
        _ = try await gate.step(request(1), log: requests)
        gate.seal()
        for step in 2...4 {
            await #expect(throws: ProviderGate.Sealed(step: step, replyDropped: false)) {
                _ = try await gate.step(request(step), log: requests)
            }
        }
        #expect(provider.calls == 1)
        #expect(requests.records.map(\.step) == [1])
    }

    @Test func aReplyThatArrivesAfterTheSealIsDropped() async throws {
        let provider = CountingProvider()
        let gate = ProviderGate(provider)
        provider.whileAnswering = { gate.seal() }
        await #expect(throws: ProviderGate.Sealed(step: 1, replyDropped: true)) {
            _ = try await gate.step(request(1), log: try log())
        }
        #expect(provider.calls == 1)
    }

    @Test func theSealIsOneWayAndKeepsItsFirstTime() async throws {
        var clock = Date(timeIntervalSince1970: 1_000)
        let gate = ProviderGate(CountingProvider(), now: { clock })
        gate.seal()
        clock = Date(timeIntervalSince1970: 2_000)
        gate.seal()
        #expect(gate.sealedAt == Date(timeIntervalSince1970: 1_000))
        #expect(gate.isSealed)
    }
}
