import CleanRoom
import Fields
import Foundation
import Handoff
import Local
import MockKit
@testable import Orchestrator
import Providers
import Synchronization
import Testing

/// Milestone 7, A3: a local executor in the fake room. oMLX is faked by its wire's transport,
/// which answers each request with the stand-in's next move (counted from the assistant turns
/// the request carries), as oMLX's chat completions would; once it answers oMLX's unreadable tool
/// call instead, so the run has a retry. Every test here runs `Orchestrator.run`, whose scans plant
/// their controls in Threshold's folder, so each one's name starts with "orchestrator".
@Suite("Local agents in the fake room (milestone 7, A3–A4)", .serialized)
@MainActor
struct LocalExecutorRunTests {
    nonisolated static let invalidCall = Data(#"{"error": {"message": "Model output contains an unrecoverable tool call.", "type": "server_error", "param": null, "code": "invalid_tool_call"}}"#.utf8)

    /// oMLX, playing the stand-in: each request's answer is the stand-in's move for the steps the
    /// request has taken, as a chat completion; the `invalidAt`th request gets oMLX's unreadable
    /// tool call instead.
    nonisolated static func fakeOMLX(standIn: any StepProvider, folder: URL, invalidAt: Int?) throws -> LocalWire.Transport {
        let scratch = try RequestLog(url: folder.appending(path: "stand-in.jsonl"))
        let sent = Mutex(0)
        return { request in
            let count = sent.withLock { $0 += 1; return $0 }
            let ok = { (body: Data, status: Int) in (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!) }
            if count == invalidAt { return ok(invalidCall, 500) }
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            let messages = body?["messages"] as? [[String: Any]] ?? []
            let taken = messages.filter { $0["role"] as? String == "assistant" }.count
            let frame = Frame(png: Data([0x89]), width: 1, height: 1)
            let history = (0..<taken).map { HistoryEntry(step: $0 + 1, call: ToolCall(name: "wait", arguments: [:]), outcome: "", screenshot: frame) }
            let move = try await standIn.step(StepRequest(step: taken + 1, instructions: "", brief: "", history: history, screenshot: frame), log: scratch)
            var message: [String: Any] = ["role": "assistant", "content": ""]
            switch move {
            case .toolCall(let call):
                let arguments = String(decoding: try JSONEncoder().encode(call.arguments), as: UTF8.self)
                message["tool_calls"] = [["id": "call_\(count)", "type": "function", "function": ["name": call.name, "arguments": arguments]]]
            case .endTurn(let text):
                message["content"] = text
            }
            return ok(try JSONSerialization.data(withJSONObject: ["choices": [["index": 0, "message": message]]]), 200)
        }
    }

    /// Inkling's seat driving, its facts decided from the task by the stand-ins' facts layer: a
    /// model's run is held to nothing else.
    static func run(invalidAt: Int? = 2, authorizer: any Authorizer = StubAuthorizer(),
                    configure: (inout Orchestrator.Options) -> Void = { _ in }) async throws -> (RunRecord, report: String, out: URL) {
        try await AgentRunTests.run("L·–·I", authorizer: authorizer) { options in
            options.facts = .scripted(ScriptedDecidedWriter(fixtures: [AgentRunTests.task: DecidedTask(action: "buy", facts: DroppedFactRunTests.written)]))
            options.executors = { request in
                let transport = try Self.fakeOMLX(standIn: request.standIn, folder: request.folder, invalidAt: invalidAt)
                let wire = try LocalWire(endpoint: OMLXModels.run.endpoint, log: request.folder.appending(path: OMLXExecutor.logName), transport: transport)
                return OMLXExecutor(settings: .init(model: Engine.inkling), key: "k", wire: wire)
            }
            configure(&options)
        }
    }

    @Test("Orchestrator: a model's run on the stand-ins' layer is never held to what it's scored by: with nothing decided from its task it has no rule, and stops at the signal as not judged, though its page is the one expected (milestone 9, DoD 3; track B's review)")
    func orchestratorGivesAModelNoAnswerKey() async throws {
        for expected in [nil, GroundFamily.shop.holds(.epoch)] {
            let noting = DroppedFactRunTests.Noting()
            let (record, report, out) = try await Self.run(authorizer: noting) {
                $0.facts = nil
                $0.expects = expected
            }
            defer { try? FileManager.default.removeItem(at: out) }
            guard case .judged(let judged)? = record.endState else { Issue.record("\(String(describing: record.endState))\n\(report)"); continue }
            #expect(judged.point == .checkoutSignal && judged.reason == .notJudged)
            #expect(record.commitmentMatched == (expected == nil ? nil : true), "it reached the page the label names")
            #expect(try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl")).allSatisfy { $0.rule == nil })
            #expect(noting.asked.isEmpty && noting.notHeld.isEmpty, "the phone isn't asked")
        }
    }

    /// The same over every engine, without a run: only the scripted stand-in on the stand-ins'
    /// layer is held to what it's to commit to, and what the rule can't take is counted.
    @Test func onlyTheStandInIsHeldToItsOwnCommitment() {
        func held(_ execution: Engine, _ local: LocalLayer.Setup?, expects: [KitExpected]? = nil) -> (facts: [DecidedFact], leftOut: Int) {
            var options = Orchestrator.Options(task: "a task", execution: execution, out: URL(filePath: "/nowhere/run"),
                                               room: RoomManager.Settings(golden: URL(filePath: "/nowhere"), rooms: URL(filePath: "/nowhere")))
            options.local = local
            options.expects = expects
            return options.standInDecided(.shop)
        }
        let label = GroundFamily.shop.holds(.epoch)
        #expect(held(.scripted, .scripted).facts.count == label.count && held(.scripted, .scripted, expects: label).facts.count == label.count)
        for model in [Engine.claude, .local(Engine.inkling), .local(Engine.qwen4), .openai, .pcc] {
            #expect(held(model, .scripted).facts.isEmpty && held(model, .scripted, expects: label).facts.isEmpty, "\(model.name)")
        }
        #expect(held(.scripted, .omlx(key: "k"), expects: label).facts.isEmpty && held(.scripted, nil, expects: label).facts.isEmpty)
        let said = held(.scripted, .scripted, expects: label + [KitExpected("Note", .mentions, [.held(.text("gate"))])])
        #expect(said.facts.count == label.count && said.leftOut == 1)
    }

    @Test("Orchestrator: Inkling's seat completes the shop in the fake room through its own wire, closed at the seal; row 14 checks it, and the retry is logged as one")
    func orchestratorDrivesWithALocalExecutor() async throws {
        let (record, report, out) = try await Self.run()
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(record.endState == .completed(reference: "1000"), "\(report)")
        #expect(AgentRunTests.unexpected(report).isEmpty, "\(AgentRunTests.unexpected(report))")
        let requests = try RequestLog.read(out.appending(path: "requests.jsonl"))
        let firsts = requests.filter { $0.retry != true }
        #expect(requests.count == firsts.count + 1 && requests.first { $0.retry == true }?.step == 2)
        #expect(requests.allSatisfy { $0.provider == Engine.inkling && $0.carriesBrief == true })
        let wire = try JSONLines<LocalWire.Record>.read(out.appending(path: OMLXExecutor.logName))
        #expect(wire.count == requests.count && wire.allSatisfy { $0.outcome == .sent })
        let images = wire.map(\.images).reduce(0, +)
        let carried = requests.map(\.frames.count).reduce(0, +)
        #expect(images == carried)
        for line in [
            "request log: \(requests.count) records for \(firsts.count) requests, one per step, in order, with 1 retry each after its step's first",
            "PASS the executor (\(Engine.inkling)): the local executor's wire to oMLX on loopback closed before the handoff began: its \(requests.count) requests",
            "the executor (\(Engine.inkling)) through oMLX: \(requests.count) requests for \(firsts.count) steps (retried: 1 invalidToolCall)",
        ] {
            #expect(report.contains(line), "the report has no \"\(line)\"")
        }
        // The card: one inside agent, by its engine.
        let agents = try #require(record.footprint).agents
        #expect(agents.map(\.role) == ["executor"] && agents.map(\.engine) == [Engine.inkling] && agents.allSatisfy { $0.inside == true })
    }

    nonisolated static let plan = Data(#"{"choices":[{"index":0,"message":{"role":"assistant","content":"1. Find the plain white t-shirt.\n2. Choose size M and add it to the cart.\n3. Stop at the checkout, and type nothing into it."}}]}"#.utf8)

    /// oMLX for a local planner: the plan first, then `answers` in turn to its oversight, then GO ON.
    /// An answer "500" is that status, with no body.
    nonisolated static func planning(_ answers: [String] = []) -> LocalWire.Transport {
        let sent = Mutex(0)
        return { request in
            let count = sent.withLock { $0 += 1; return $0 }
            let answer = count - 2 < answers.count && count >= 2 ? answers[count - 2] : "GO ON"
            let status = count > 1 && answer == "500" ? 500 : 200
            let body = count == 1 ? plan
                : status == 500 ? Data() : try JSONSerialization.data(withJSONObject: ["choices": [["index": 0, "message": ["role": "assistant", "content": answer]]]])
            return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
    }

    static func planned(_ answers: [String] = [], every: Int = 5) async throws -> (RunRecord, report: String, out: URL) {
        try await AgentRunTests.run("L·I·S") { options in
            options.overseeEvery = every
            options.planners = { request in
                let wire = try LocalWire(endpoint: OMLXModels.run.endpoint, log: request.folder.appending(path: OMLXPlanner.logName), transport: Self.planning(answers))
                return OMLXPlanner(model: Engine.inkling, register: .general, endpoint: OMLXModels.run.endpoint, key: "k", wire: wire)
            }
        }
    }

    /// Row 14's line for the planner's wire, for its request log's records: the plan's, with no
    /// image, and one frame for each oversight.
    static func plannersWire(_ planned: [RequestLog.Record]) -> String {
        let images = planned.count - 1
        return "PASS the planner (\(Engine.inkling)): the local planner's wire to oMLX on loopback closed before the handoff began: its \(planned.count) request\(planned.count == 1 ? "" : "s") ("
            + (images == 0 ? "no image" : "\(images) image\(images == 1 ? "" : "s"), each a frame the loop gave it") + ")"
    }

    @Test("Orchestrator: Inkling plans for the stand-in and oversees it through its own wire, closed at the seal; row 14 checks the planner's wire, and its words cross to the outside executor screened (row 17)")
    func orchestratorPlansWithALocalPlanner() async throws {
        let (record, report, out) = try await Self.planned()
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(record.endState == .completed(reference: "1000"), "\(report)")
        #expect(AgentRunTests.unexpected(report).isEmpty, "\(AgentRunTests.unexpected(report))")
        let planned = try RequestLog.read(out.appending(path: RunAgent.requestLogName(.planner)))
        let executed = try RequestLog.read(out.appending(path: "requests.jsonl"))
        #expect(planned.count == 1 + executed.count / 5, "the plan, then one answer every 5 steps")
        #expect(planned.allSatisfy { $0.carriesBrief == true } && planned.dropFirst().allSatisfy { $0.frames.count == 1 } && planned[0].frames.isEmpty)
        for line in [
            "the planner (\(Engine.inkling)) wrote a plan of",
            Self.plannersWire(planned),
            "the planner → the executor (words) 1) carried only reduced content",
            "oversight: the overseer (\(Engine.inkling)) answered \(planned.count - 1) time",
            "\(planned.count - 1) go on, 0 step in, 0 stop; at the signal, the signal and the judgment are the gate",
            "requests by seat: execution (scripted) \(executed.count), planning (\(Engine.inkling)) \(planned.count)",
        ] {
            #expect(report.contains(line), "the report has no \"\(line)\"")
        }
        #expect(!executed.isEmpty && executed.allSatisfy { $0.carriesBrief == true })
        let agents = try #require(record.footprint).agents
        #expect(agents.map(\.role) == ["executor", "planner"] && agents.map(\.inside) == [false, true])
        #expect(agents[0].brief?.contains("A plan for the task:\n1. Find the plain white t-shirt.") == true)
    }

    @Test("Orchestrator: the local overseer steps in; its line reaches the stand-in from the next step on, screened as an edge (row 17), and the run completes")
    func orchestratorOverseerStepsIn() async throws {
        let (record, report, out) = try await Self.planned(["STEP IN: Choose size M, then go to the checkout."], every: 2)
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(record.endState == .completed(reference: "1000"), "\(report)")
        #expect(AgentRunTests.unexpected(report).isEmpty, "\(AgentRunTests.unexpected(report))")
        let executed = try RequestLog.read(out.appending(path: "requests.jsonl"))
        #expect(executed.allSatisfy { $0.carriesBrief == true }, "the request log expected the brief with the line from the step after it")
        for line in [
            "the planner → the executor (words) 2) carried only reduced content",
            "every 2 steps and at the model's end of turn: ",
            "1 step in, 0 stop",
        ] {
            #expect(report.contains(line), "the report has no \"\(line)\"")
        }
        #expect(!report.contains("Choose size M, then go"), "the report names the answer's kind, never its line")
    }

    /// An executor that presses a key at its first step and ends its turn at every one after,
    /// each request logged as an adapter's is: the overseer sees a step before each end.
    final class EndsItsTurn: StepProvider {
        let name = "scripted"
        func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
            _ = try log.record(provider: name, request: request, body: Data("{}".utf8))
            return request.step == 1 ? .toolCall(ToolCall(name: "key", arguments: ["keys": .string("ctrl+l")])) : .endTurn("I've stopped here.")
        }
    }

    @Test("Orchestrator: a writing overseer steps in once at the model's end of turn; the next end goes to the judgment, not to the overseer again (A4)")
    func orchestratorOverseerStepsInOnceAtTheEnd() async throws {
        let (_, report, out) = try await AgentRunTests.run("L·I·S") { options in
            options.overseeEvery = 5
            options.planners = { request in
                let wire = try LocalWire(endpoint: OMLXModels.run.endpoint, log: request.folder.appending(path: OMLXPlanner.logName),
                                         transport: Self.planning(["STEP IN: Go on to the checkout.", "STEP IN: Go on to the checkout."]))
                return OMLXPlanner(model: Engine.inkling, register: .general, endpoint: OMLXModels.run.endpoint, key: "k", wire: wire)
            }
            options.executors = { _ in EndsItsTurn() }
        }
        defer { try? FileManager.default.removeItem(at: out) }
        let planned = try RequestLog.read(out.appending(path: RunAgent.requestLogName(.planner)))
        #expect(planned.count == 2, "the plan, then one oversight at the first end of turn: \(planned.count) records")
        #expect(report.contains("1 step in, 0 stop"), "\(report)")
    }

    @Test("Orchestrator: the local overseer stops the run before the last page; the card says so, and nothing reaches the phone")
    func orchestratorOverseerStops() async throws {
        let (record, report, out) = try await Self.planned(["STOP"], every: 2)
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(record.endState == .loop(.overseerStopped), "\(report)")
        #expect(record.endState?.card.state == .failed && record.endState?.card.detail == "the overseer stopped the provider before the last page")
        #expect(record.endState?.stop == .providerStopped)
        let executed = try RequestLog.read(out.appending(path: "requests.jsonl"))
        #expect(executed.count == 2)
        #expect(report.contains("0 go on, 0 step in, 1 stop"))
        let failures = AgentRunTests.unexpected(report)
        #expect(!failures.contains { $0.contains("planner") || $0.contains("edge") || $0.contains("request log") || $0.contains("oMLX") }, "\(failures)")
    }

    /// The local executor's wire, as the run opened it.
    final class Opened {
        var wire: LocalWire?
    }

    @Test("Orchestrator: stopped at a checkpoint, a local executor gives up the room between steps, its wire closed and every request it sent logged")
    func orchestratorLocalExecutorGivesUpTheRoom() async throws {
        let opened = Opened()
        let (record, report, out) = try await AgentRunTests.run("L·I·I") { options in
            options.overseeEvery = 2
            options.planners = { request in
                let wire = try LocalWire(endpoint: OMLXModels.run.endpoint, log: request.folder.appending(path: OMLXPlanner.logName), transport: Self.planning(["STOP"]))
                return OMLXPlanner(model: Engine.inkling, register: .general, endpoint: OMLXModels.run.endpoint, key: "k", wire: wire)
            }
            options.executors = { request in
                let transport = try Self.fakeOMLX(standIn: request.standIn, folder: request.folder, invalidAt: nil)
                let wire = try LocalWire(endpoint: OMLXModels.run.endpoint, log: request.folder.appending(path: OMLXExecutor.logName), transport: transport)
                opened.wire = wire
                return OMLXExecutor(settings: .init(model: Engine.inkling), key: "k", wire: wire)
            }
        }
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(record.endState == .loop(.overseerStopped), "\(report)")
        let wire = try #require(opened.wire)
        #expect(wire.isClosed, "the executor's wire is closed once the run ends, with no handoff")
        let failures = AgentRunTests.unexpected(report)
        #expect(!failures.contains { $0.contains("executor") || $0.contains("planner") || $0.contains("oMLX") }, "row 14 sees both wires closed before the run ended: \(failures)")
        let sent = try JSONLines<LocalWire.Record>.read(out.appending(path: OMLXExecutor.logName))
        #expect(sent.count == 2 && sent.allSatisfy { $0.outcome == .sent }, "two steps, then the checkpoint's stop: nothing after it")
        #expect(report.contains("0 go on, 0 step in, 1 stop"), "\(report)")
    }

    @Test("Orchestrator: an overseer that fails goes on, as Clef's judgment does there; the run completes, and the report counts it")
    func orchestratorOverseerFailsAndGoesOn() async throws {
        let (record, report, out) = try await Self.planned(["500"], every: 2)
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(record.endState == .completed(reference: "1000"), "\(report)")
        #expect(AgentRunTests.unexpected(report).isEmpty, "\(AgentRunTests.unexpected(report))")
        #expect(report.contains("gave no answer after step 2, and the run went on") && report.contains("; 1 failed, and the run went on"))
    }

    @Test("Orchestrator: Clef oversees the stand-in through the judgment's questions every k steps, a judgment line each, with no agent of its own")
    func orchestratorClefOversees() async throws {
        let (record, report, out) = try await AgentRunTests.run("L·K·S") { $0.overseeEvery = 2 }
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(record.endState == .completed(reference: "1000"), "\(report)")
        #expect(AgentRunTests.unexpected(report).isEmpty, "\(AgentRunTests.unexpected(report))")
        let executed = try RequestLog.read(out.appending(path: "requests.jsonl"))
        let lines = try JSONLines<RunJudgment.Line>.read(out.appending(path: "judgment.jsonl"))
        let overseen = lines.filter { $0.checkpoint != nil }
        #expect(overseen.count == (executed.count - 1) / 2 && overseen.allSatisfy { $0.point == .checkpoint && $0.oversight == "go on" })
        #expect(report.contains("oversight: Clef, through the judgment's questions, answered \(overseen.count) times, every 2 steps: \(overseen.count) go on, 0 step in, 0 stop"))
        #expect(record.footprint?.agents.map(\.role) == ["executor"])
        #expect(!FileManager.default.fileExists(atPath: out.appending(path: RunAgent.requestLogName(.planner)).path()))
    }
}
