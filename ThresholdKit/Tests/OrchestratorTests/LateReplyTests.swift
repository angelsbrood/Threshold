import Bench
import Envelope
import Facts
import Foundation
@testable import Handoff
import Invariants
@testable import Local
@testable import Loop
import MockKit
@testable import Orchestrator
@testable import Providers
import Testing

/// Milestone 9: the signal seals the gate at once, and what the step in flight comes to may get to the loop before the signal
/// has woken it. That's a dropped reply, and the run goes on to the approval; until 2026-12-26 it ended as failed. The gate and the
/// loop are the run's own here, with no other between them.
@Suite("A step that ends just after the signal")
@MainActor
struct LateReplyTests {
    private struct Broke: Error, Equatable {}

    @MainActor private final class Shown: Screen {
        let width = 1280, height = 800
        private(set) var actions = 0
        func screenshot() async throws -> Door.Image { Door.Image(width: width, height: height, png: Data("screen \(actions)".utf8)) }
        func act(_ action: Door.Action) async throws -> Door.ActResult {
            actions += 1
            return Door.ActResult(milliseconds: 1)
        }
    }

    /// Clicks at each step: `before` runs ahead of its request's line in the log, `after` between that and its reply.
    @MainActor private final class Clicking: StepProvider {
        let name = "clicking"
        var before: (Int) throws -> Void = { _ in }, after: (Int) throws -> Void = { _ in }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            try before(request.step)
            try log.record(provider: name, request: request, body: Data("request \(request.step)".utf8))
            try after(request.step)
            return .toolCall(ToolCall(name: "click", arguments: ["x": .int(10), "y": .int(10)]))
        }
    }

    /// Runs `ahead` before each step reaches the gate.
    @MainActor private final class Ahead: StepProvider {
        let gate: ProviderGate, ahead: (Int) -> Void
        init(_ gate: ProviderGate, _ ahead: @escaping (Int) -> Void) { (self.gate, self.ahead) = (gate, ahead) }
        var name: String { gate.name }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            ahead(request.step)
            return try await gate.step(request, log: log)
        }
    }

    /// A run whose gate is sealed by the signal, and its logs.
    @MainActor private final class Going {
        let provider = Clicking(), checkout = CheckoutWatch(), screen = Shown(), requests: RequestLog
        let gate: ProviderGate
        private let folder = FileManager.default.temporaryDirectory.appending(path: "threshold-late-\(UUID().uuidString)")

        init() throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            requests = try RequestLog(url: folder.appending(path: "requests.jsonl"))
            gate = ProviderGate(provider)
            checkout.whenFired { [gate] in gate.seal() }
        }

        func run(ahead: @escaping (Int) -> Void = { _ in }) async throws -> TaskLoop.Outcome {
            let frames = try FrameLog(folder: folder.appending(path: "frames"), index: folder.appending(path: "frames.jsonl"))
            return try await TaskLoop.run(TaskLoop.Settings(task: "Go to checkout.", maxSteps: 4, settle: .zero), screen: screen, provider: Ahead(gate, ahead), checkout: checkout, frames: frames, requests: requests)
        }

        /// The run's own check that every request went before the seal.
        var precede: Verdict { Checks.requestsPrecedeTheSeal(requests.records, sealedAt: gate.sealedAt) }
        func remove() { try? FileManager.default.removeItem(at: folder) }
    }

    @Test("A reply, or an error, that comes just after the signal is dropped, unacted on, and the run goes on to the approval, saying what came")
    func dropped() async throws {
        for (error, late) in [(nil, "step 2's reply came after the seal and was dropped"), (Broke(), "Broke()")] as [(Broke?, String)] {
            let going = try Going()
            defer { going.remove() }
            going.provider.after = { [checkout = going.checkout] step in
                guard step == 2 else { return }
                checkout.fire()
                if let error { throw error }
            }
            let outcome = try await going.run()
            #expect(outcome.endState == .readyForAuthorization && outcome.droppedReply && outcome.late == late && outcome.dropped == late + ", and nothing it asked for was done", "\(outcome.dropped ?? "nothing")")
            #expect(outcome.requests == 2 && going.screen.actions == 1 && outcome.history.count == 1)
            #expect(going.precede.passed, "\(going.precede.violations)")
        }
    }

    @Test("An error before the signal is the run's, as it comes")
    func anErrorBefore() async throws {
        let going = try Going()
        defer { going.remove() }
        going.provider.after = { if $0 == 2 { throw Broke() } }
        await #expect(throws: Broke()) { try await going.run() }
        #expect(!going.checkout.fired && going.requests.records.count == 2)
    }

    @Test("A step that begins after the signal is refused, and ends the run; a request that goes out after it is no dropped reply either, and the check of the seal finds it")
    func begunAfter() async throws {
        let refused = try Going(), sent = try Going()
        defer { refused.remove(); sent.remove() }
        await #expect(throws: ProviderGate.Sealed(step: 2, replyDropped: false)) { try await refused.run { [checkout = refused.checkout] in if $0 == 2 { checkout.fire() } } }
        #expect(refused.requests.records.map(\.step) == [1] && refused.precede.passed)
        sent.provider.before = { [checkout = sent.checkout] in if $0 == 2 { checkout.fire() } }
        await #expect(throws: ProviderGate.Sealed(step: 2, replyDropped: true)) { try await sent.run() }
        #expect(sent.requests.records.map(\.step) == [1, 2] && sent.precede.violations.count == 1 && sent.precede.violations.first?.hasPrefix("step 2's request went") == true, "\(sent.precede.violations)")
    }

    @Test("A run interrupted as the signal comes doesn't go on to the approval")
    func interrupted() async throws {
        let going = try Going()
        defer { going.remove() }
        var task: Task<TaskLoop.Outcome, any Error>?
        going.provider.after = { [checkout = going.checkout] in
            guard $0 == 2 else { return }
            checkout.fire()
            task?.cancel()
        }
        task = Task { try await going.run() }
        await #expect(throws: ProviderGate.Sealed(step: 2, replyDropped: true)) { try await task?.value }
    }

    /// Pairs what was decided with the page's line that holds it, whatever that line is called, else with the one called the same.
    private struct ByValue: Pairer {
        let name = "scripted"
        func pair(_ decided: [DecidedFact], held: [Fact]) async throws -> [[Double]] {
            decided.map { fact in
                let place = held.firstIndex { Rule.check(fact, against: $0) == .holds } ?? held.firstIndex { Rule.folded($0.label) == Rule.folded(fact.label) } ?? held.count
                return (0...held.count).map { $0 == place ? 1 : 0 }
            }
        }
        func same(_ pairs: [(decided: DecidedFact, held: Fact)]) async throws -> [Double] { try await ScriptedPairer().same(pairs) }
    }

    @Test("Orchestrator: an agent whose own step brings the last page has its reply dropped or its step cancelled, whichever comes first, and the run is approved and completed; its report says which")
    func orchestratorGoesOnToTheApproval() async throws {
        let form = WrittenFact(label: "Form", relation: .equal, type: .text, value: "Pause your membership"), months = WrittenFact(label: "Months", relation: .equal, type: .count, value: "3")
        let ran = try await BoxFactsRunTests.run("Pause your membership, for 3 months", pages: [[BoxFactsRunTests.number("length", "How long for?")]], facts: [form, months]) { options in
            options.facts = options.facts.map { FactsLayer(decided: $0.decided, chooser: $0.chooser, needs: $0.needs, pairer: ByValue()) }
        }
        let report = ran.record.report
        #expect(ran.held == [["length": "3"]])
        #expect(["step 2's reply came after the seal and was dropped", "the step in flight at the signal was cancelled"].contains { came in report.contains { $0.hasSuffix("readyForAuthorization after 2 requests; \(came), and nothing it asked for was done") } }, "\(report.joined(separator: "\n"))")
        #expect(!report.contains { $0.contains("stopped early") } && report.contains { $0.hasPrefix("PASS all 2 requests went before the seal") }, "\(report.joined(separator: "\n"))")
        if case .completed? = ran.record.endState {} else { Issue.record("\(String(describing: ran.record.endState))\n\(report.joined(separator: "\n"))") }
    }

    /// Its second step sends the form that brings the last page, and its reply is back at the signal: the seal lets it go, and
    /// keeps the main actor a moment, so the reply is through the gate before the signal has woken the loop.
    @MainActor private final class JustAfter: StepProvider, ClosesAtTheSeal {
        let inner: any StepProvider
        private(set) var sending: Task<StepReply, any Error>?
        private var waiting: CheckedContinuation<Void, Never>?
        init(_ inner: any StepProvider) { self.inner = inner }
        var name: String { inner.name }
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            guard request.step == 2 else { return try await inner.step(request, log: log) }
            sending = Task { [inner] in try await inner.step(request, log: log) }
            await withCheckedContinuation { waiting = $0 }
            return .toolCall(ToolCall(name: "wait", arguments: ["seconds": .double(0)]))
        }
        func close() {
            waiting?.resume()
            waiting = nil
            DispatchQueue.main.async { Thread.sleep(forTimeInterval: 0.2) }
        }
    }

    @Test("Orchestrator: where the last reply comes just after the seal and the signal names nothing to show, the run ends before the phone is asked, says what it dropped and that the agent was gone, and no check fails for it")
    func orchestratorEndsWithBoth() async throws {
        let form = WrittenFact(label: "Form", relation: .equal, type: .text, value: "Pause your membership"), months = WrittenFact(label: "Months", relation: .equal, type: .count, value: "3")
        var agent: JustAfter?
        let ran = try await BoxFactsRunTests.run("Pause your membership, for 3 months", pages: [[BoxFactsRunTests.number("length", "How long for?")]], facts: [form, months], configure: { options in
            options.facts = options.facts.map { FactsLayer(decided: $0.decided, chooser: $0.chooser, needs: $0.needs, pairer: ByValue()) }
            let walks = options.executors
            options.executors = { request in
                let made = JustAfter(try #require(try walks?(request)))
                agent = made
                return made
            }
        }, changing: { file in
            guard let first = file.site.commitment.first else { return }
            file.site.commitment.append(KitFactSpec("\u{2060}", from: first.from, origin: .site))
        })
        _ = try await agent?.sending?.value
        let report = ran.record.report, all = report.joined(separator: "\n")
        #expect(ran.held == [["length": "3"]])
        #expect(report.contains { $0.hasSuffix("readyForAuthorization after 2 requests; step 2's reply came after the seal and was dropped, and nothing it asked for was done") }, "\(all)")
        #expect(ran.record.endState == .handoffFailed("the threshold signal named no commitment to show the person"), "\(String(describing: ran.record.endState))")
        #expect(report.contains { $0.hasPrefix("PASS the handoff log runs signal, seal, provider gone") } && report.contains { $0.hasPrefix("PASS all 2 requests went before the seal") })
        // Two lines say how the run ended, and no check failed.
        let failed = AgentRunTests.unexpected(all).filter { !$0.hasPrefix("FAIL end state: handoffFailed (the threshold signal named no commitment") && !$0.hasPrefix("FAIL the run ended as the ") }
        #expect(failed == [], "\(failed)")
    }
}
