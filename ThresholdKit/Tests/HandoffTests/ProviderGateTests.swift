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
        try log.record(provider: name, request: request, body: Data("request \(request.step)".utf8))
        whileAnswering()
        return .endTurn("step \(request.step)")
    }
}

/// A provider with a way out of its own, as the local executor's wire is.
@MainActor
private final class ClosingProvider: StepProvider, ClosesAtTheSeal {
    let name = "closing"
    private(set) var closes = 0

    func close() { closes += 1 }

    func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        .endTurn("step \(request.step)")
    }
}

@MainActor
struct ProviderGateTests {
    @Test("Sealing shuts a provider's own way out (milestone 7, A3: the local executor's wire); a provider without one is untouched")
    func theSealClosesTheProvidersWire() async throws {
        let provider = ClosingProvider()
        let gate = ProviderGate(provider)
        _ = try await gate.step(request(1), log: log())
        #expect(provider.closes == 0)
        gate.seal()
        gate.seal()
        #expect(provider.closes == 1 && gate.isSealed)
        await #expect(throws: ProviderGate.Sealed(step: 2, replyDropped: false)) { try await gate.step(request(2), log: log()) }
    }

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

    // MARK: - Milestone 7, A2

    @Test func theGateCountsItsOwnTime() async throws {
        let provider = CountingProvider()
        provider.whileAnswering = { usleep(20_000) }
        let gate = ProviderGate(provider)
        _ = try await gate.step(request(1), log: try log())
        _ = try await gate.step(request(2), log: try log())
        #expect(gate.busy >= .milliseconds(40) && gate.busy < .seconds(5))
    }

    @Test func thePlannersGateSealsAsTheProvidersDoes() async throws {
        let gate = PlanGate(ScriptedPlanner(plan: "the plan"))
        let requests = try log()
        #expect(try await gate.plan(PlanRequest(brief: "the brief"), log: requests) == "the plan")
        #expect(gate.name == "scripted" && requests.records.count == 1)
        gate.seal()
        let first = gate.sealedAt
        gate.seal()
        #expect(gate.sealedAt == first)
        await #expect(throws: ProviderGate.Sealed(step: 1, replyDropped: false)) {
            _ = try await gate.plan(PlanRequest(brief: "the brief"), log: requests)
        }
        #expect(requests.records.count == 1, "a sealed planner is never asked")
        // Every agent's seal answers the same questions.
        let seals: [any AgentSeal] = [gate, ProviderGate(CountingProvider())]
        #expect(seals.map { $0.sealedAt != nil } == [true, false])
    }
    private var oversight: OversightRequest {
        OversightRequest(point: .checkpoint, step: 5, brief: "the brief", given: "", report: "", frame: Frame(png: Data("screen".utf8), width: 1280, height: 800))
    }

    @Test("The planner's gate passes oversight through its seal as it does a plan; with no overseer it goes on, asking nothing (milestone 7, A4)")
    func oversightThroughTheSeal() async throws {
        let requests = try log()
        #expect(try await PlanGate(ScriptedPlanner()).oversee(oversight, log: requests, step: 2) == .goOn)
        #expect(requests.records.isEmpty)

        let overseer = AnsweringOverseer()
        let gate = PlanGate(ScriptedPlanner(), overseer: overseer)
        #expect(try await gate.oversee(oversight, log: requests, step: 2) == .stepIn("Choose size M."))
        #expect(overseer.asked == 1)
        overseer.whileAnswering = { gate.seal() }
        await #expect(throws: ProviderGate.Sealed(step: 3, replyDropped: true)) { _ = try await gate.oversee(self.oversight, log: requests, step: 3) }
        await #expect(throws: ProviderGate.Sealed(step: 4, replyDropped: false)) { _ = try await gate.oversee(self.oversight, log: requests, step: 4) }
        #expect(overseer.asked == 2, "a sealed overseer is never asked")
        #expect(overseer.closes == 1, "the seal shuts the overseer's own way out, once")
    }

    @Test("A planner that oversees too is closed once at the seal")
    func onePlannerClosedOnce() {
        let both = ClosingOverseer()
        let gate = PlanGate(both, overseer: both)
        gate.seal()
        gate.seal()
        #expect(both.closes == 1)
    }
}

/// An overseer that steps in, with a way out of its own.
@MainActor
private final class AnsweringOverseer: Overseer, ClosesAtTheSeal {
    let name = "answering"
    private(set) var asked = 0
    private(set) var closes = 0
    var whileAnswering: () -> Void = {}

    func close() { closes += 1 }

    func oversee(_ request: OversightRequest, log: RequestLog, step: Int) async throws -> Oversight {
        asked += 1
        whileAnswering()
        return .stepIn("Choose size M.")
    }
}

/// A planner that oversees too, with one way out.
@MainActor
private final class ClosingOverseer: PlanProvider, Overseer, ClosesAtTheSeal {
    let name = "both"
    private(set) var closes = 0

    func close() { closes += 1 }
    func plan(_ request: PlanRequest, log: RequestLog) async throws -> String { "1. Go." }
    func oversee(_ request: OversightRequest, log: RequestLog, step: Int) async throws -> Oversight { .goOn }
}
