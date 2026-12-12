import CleanRoom
import Foundation
import Handoff
import Local
@testable import Orchestrator
import Providers
import Synchronization
import Testing

/// Milestone 7, A3: a local executor in the fake room. oMLX is faked by its wire's transport,
/// which answers each request with the stand-in's next move (counted from the assistant turns
/// the request carries), as oMLX's chat completions would; once it answers oMLX's unreadable tool
/// call instead, so the run has a retry. Every test here runs `Orchestrator.run`, whose scans plant
/// their controls in Threshold's folder, so each one's name starts with "orchestrator".
@Suite("A local executor in the fake room (milestone 7, A3)", .serialized)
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

    static func run(invalidAt: Int? = 2) async throws -> (RunRecord, report: String, out: URL) {
        try await AgentRunTests.run("L·–·I") { options in
            options.executors = { request in
                let transport = try Self.fakeOMLX(standIn: request.standIn, folder: request.folder, invalidAt: invalidAt)
                let wire = try LocalWire(endpoint: OMLXModels.run.endpoint, log: request.folder.appending(path: OMLXExecutor.logName), transport: transport)
                return OMLXExecutor(settings: .init(model: Engine.inkling), key: "k", wire: wire)
            }
        }
    }

    @Test("Orchestrator: Inkling's seat completes the shop in the fake room through its own wire, closed at the seal; row 14 checks it, and the retry is logged as one")
    func orchestratorDrivesWithALocalExecutor() async throws {
        let (record, report, out) = try await Self.run()
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(record.endState == .completed(reference: "1000", kind: .order), "\(report)")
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
}
