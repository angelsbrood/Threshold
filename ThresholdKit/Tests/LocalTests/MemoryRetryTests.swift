import Foundation
@testable import Local
import MCP
import Providers
import Synchronization
import Testing

/// oMLX with models resident: its admin routes list them and unload them, and each chat request
/// gets the next canned answer. It keeps the chat bodies and, in order, the admin calls with the
/// authorization each carried.
final class ResidentOMLX: Sendable {
    let loaded: Mutex<[String]>
    let answers: Mutex<[(Data, Int)]>
    let bodies = Mutex<[Data]>([])
    let admin = Mutex<[String]>([])
    let authorizations = Mutex<Set<String>>([])
    /// Called at each unload, as oMLX takes the model out.
    let onUnload: @Sendable () -> Void

    init(loaded: [String], answers: [(Data, Int)], onUnload: @escaping @Sendable () -> Void = {}) {
        self.loaded = Mutex(loaded)
        self.answers = Mutex(answers)
        self.onUnload = onUnload
    }

    var transport: LocalWire.Transport {
        { request in
            let path = request.url?.path ?? ""
            let answer: (Data, Int)
            if path.hasSuffix("/models/status") || path.hasSuffix("/unload") {
                self.authorizations.withLock { _ = $0.insert(request.value(forHTTPHeaderField: "Authorization") ?? "none") }
            }
            if path.hasSuffix("/models/status") {
                self.admin.withLock { $0.append("status") }
                let models = self.loaded.withLock { $0 }.map { ["id": $0, "loaded": true] as [String: Any] }
                answer = (try JSONSerialization.data(withJSONObject: ["models": models]), 200)
            } else if path.hasSuffix("/unload") {
                let id = path.split(separator: "/").dropLast().last.map(String.init) ?? ""
                self.admin.withLock { $0.append("unload \(id)") }
                self.loaded.withLock { $0.removeAll { $0 == id } }
                self.onUnload()
                answer = (Data("{}".utf8), 200)
            } else {
                self.bodies.withLock { $0.append(request.httpBody ?? Data()) }
                answer = self.answers.withLock { $0.isEmpty ? (Data(), 599) : $0.removeFirst() }
            }
            return (answer.0, HTTPURLResponse(url: request.url!, statusCode: answer.1, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
    }
}

/// oMLX's answers here, as probe 1 and the planner's probes recorded them, trimmed.
enum MemoryAnswers {
    static let clef = "clef-oQ4e"
    static let inkling = "Inkling-2-Mini-oQ4e-mtp"
    static let cannotLoad = Data(#"{"error":{"message":"Cannot load Inkling-2-Mini-oQ4e-mtp: projected memory 61.2 GB exceeds the dynamic ceiling 55.0 GB","type":"server_error","param":null,"code":null}}"#.utf8)
    static let memoryGuard = Data(#"{"error":{"message":"oMLX prefill memory guard rejected this prompt: Prefill would require ~36.17 GB peak but the prefill limit is 35.85 GB.","type":"invalid_request_error","param":null,"code":"prefill_memory_exceeded","omlx_code":"prefill_memory_exceeded"},"type":"error"}"#.utf8)
    /// 0.8.7's other 507, from its source (server.py, 2026-12-22): it names no model it can't load.
    static let pressure = Data(#"{"error":{"message":"Request aborted before scheduling because process memory pressure requested this model to unload. Retry with a shorter context or after memory pressure drops.","type":"server_error","param":null,"code":null}}"#.utf8)
    static let invalidCall = Data(#"{"error": {"message": "Model output contains an unrecoverable tool call.", "type": "server_error", "param": null, "code": "invalid_tool_call"}}"#.utf8)
    static let otherServerError = Data(#"{"error":{"message":"The model is busy.","type":"server_error"}}"#.utf8)
}

/// oMLX refusing a request for want of memory (decision 2, 2026-12-12): the wire unloads every
/// other model and sends the same bytes once more, for the executor's steps and the layer's
/// requests alike, and a second refusal stands. Nothing here reaches oMLX.
@MainActor
struct MemoryRetryTests {
    static let clef = MemoryAnswers.clef
    static let inkling = MemoryAnswers.inkling
    static let cannotLoad = MemoryAnswers.cannotLoad
    static let otherServerError = MemoryAnswers.otherServerError

    static func executor(_ fake: ResidentOMLX) throws -> (OMLXExecutor, RequestLog) {
        let settings = OMLXExecutor.Settings(model: inkling, effort: "minimal")
        let wire = try LocalWire(endpoint: settings.endpoint, log: try temporaryLog("executor.jsonl"), transport: fake.transport, unloadPause: .milliseconds(10))
        let log = try RequestLog(url: try temporaryLog("requests.jsonl"), tripwire: ["CANARY-7f3a"], screen: ["Tobin"])
        return (OMLXExecutor(settings: settings, key: "k", wire: wire), log)
    }

    @Test("A step oMLX refuses for memory: the wire unloads the other models, sends the same bytes once more, and the step's record names the retry")
    func aStepSentAgain() async throws {
        for (answer, status, refusal) in [(MemoryAnswers.memoryGuard, 400, LocalWire.MemoryRefusal.memoryGuard), (Self.cannotLoad, 507, .cannotLoad),
                                         (MemoryAnswers.pressure, 507, .cannotLoad)] {
            let fake = ResidentOMLX(loaded: [Self.clef, Self.inkling], answers: [(answer, status), (ExecutorTests.inklingCall, 200)])
            let (executor, log) = try Self.executor(fake)
            let reply = try await executor.step(ExecutorTests.request(step: 3), log: log)
            #expect(reply == .toolCall(ToolCall(name: "click", arguments: ["x": .int(441), "y": .int(441)])), "\(refusal)")
            let bodies = fake.bodies.withLock { $0 }
            #expect(bodies.count == 2 && bodies[0] == bodies[1], "the same bytes, \(refusal)")
            #expect(fake.admin.withLock { $0 } == ["status", "unload \(Self.clef)", "status"], "\(refusal)")
            #expect(fake.authorizations.withLock { $0 } == ["Bearer k"], "\(refusal)")
            #expect(executor.records.first?.statuses == [status, 200] && executor.records.first?.retried == [refusal.rawValue], "\(refusal)")
            #expect(executor.records.first?.reply == "toolCall", "\(refusal)")
            let record = try #require(executor.wire.records.only)
            #expect(record.retried == refusal && record.unloaded == [Self.clef] && record.status == 200 && record.outcome == .sent, "\(refusal)")
            #expect(log.records.count == 1, "the step was asked once; the wire sent it again, \(refusal)")
        }
    }

    @Test("A second refusal ends the run: one retry for memory, never two, and its record says so")
    func refusedTwice() async throws {
        let guarded = ResidentOMLX(loaded: [Self.clef, Self.inkling], answers: [(MemoryAnswers.memoryGuard, 400), (MemoryAnswers.memoryGuard, 400)])
        let (executor, log) = try Self.executor(guarded)
        await #expect(throws: OMLXExecutor.Failure.memoryGuard) { try await executor.step(ExecutorTests.request(step: 12), log: log) }
        #expect(guarded.bodies.withLock(\.count) == 2)
        #expect(executor.records.first?.statuses == [400, 400] && executor.records.first?.retried == ["memoryGuard"] && executor.records.first?.reply == "memoryGuard")
        #expect(OMLXExecutor.Failure.memoryGuard.description.contains("again after the other models were unloaded"))

        let full = ResidentOMLX(loaded: [Self.clef, Self.inkling], answers: [(Self.cannotLoad, 507), (Self.cannotLoad, 507)])
        let (again, againLog) = try Self.executor(full)
        await #expect(throws: OMLXExecutor.Failure.status(507)) { try await again.step(ExecutorTests.request(step: 1), log: againLog) }
        #expect(full.bodies.withLock(\.count) == 2 && again.records.first?.statuses == [507, 507] && again.records.first?.retried == ["cannotLoad"])
    }

    @Test("Only a model alone stays: with nothing else loaded, the wire sends again at once; any other status goes back as it came")
    func nothingElseLoaded() async throws {
        let alone = ResidentOMLX(loaded: [Self.inkling], answers: [(Self.cannotLoad, 507), (ExecutorTests.inklingCall, 200)])
        let (executor, log) = try Self.executor(alone)
        _ = try await executor.step(ExecutorTests.request(step: 1), log: log)
        #expect(alone.admin.withLock { $0 } == ["status"] && executor.wire.records.only?.unloaded == [])

        let busy = ResidentOMLX(loaded: [Self.clef, Self.inkling], answers: [(Self.otherServerError, 503)])
        let (other, otherLog) = try Self.executor(busy)
        await #expect(throws: OMLXExecutor.Failure.status(503)) { try await other.step(ExecutorTests.request(step: 1), log: otherLog) }
        #expect(busy.admin.withLock { $0 }.isEmpty && busy.bodies.withLock(\.count) == 1 && other.records.first?.retried == [])
        #expect(other.wire.records.only?.retried == nil)
    }
}

/// The layer's requests (the draw, the brief, the judgment and the deliberation) reach oMLX through
/// a session on the wire's configuration: the same one retry.
struct LayerMemoryRetryTests {
    static func send(_ model: String, on wire: LocalWire) async -> Int? {
        var request = URLRequest(url: OMLXModels().endpoint.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.httpBody = Data(#"{"model":"\#(model)","messages":[]}"#.utf8)
        request.setValue("Bearer layer-key", forHTTPHeaderField: "Authorization")
        for (field, value) in wire.headers { request.setValue(value, forHTTPHeaderField: field) }
        let answer = try? await URLSession(configuration: LocalWire.configuration).data(for: request)
        return (answer?.1 as? HTTPURLResponse)?.statusCode
    }

    @Test("A layer request oMLX refuses for memory goes once more after the other models are out, with the request's own authorization")
    func sentAgain() async throws {
        let fake = ResidentOMLX(loaded: [MemoryAnswers.inkling, MemoryAnswers.clef], answers: [(MemoryAnswers.cannotLoad, 507), (Data("{}".utf8), 200)])
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: fake.transport, unloadPause: .milliseconds(10))
        #expect(await Self.send(MemoryAnswers.clef, on: wire) == 200)
        #expect(fake.admin.withLock { $0 } == ["status", "unload \(MemoryAnswers.inkling)", "status"])
        #expect(fake.authorizations.withLock { $0 } == ["Bearer layer-key"])
        let record = try #require(wire.records.only)
        #expect(record.model == MemoryAnswers.clef && record.retried == .cannotLoad && record.unloaded == [MemoryAnswers.inkling] && record.status == 200)
    }

    @Test("The close that comes while models go out: nothing more is sent, the unloads included, and the record is the closed one")
    func closedWhileUnloading() async throws {
        let holder = Mutex<LocalWire?>(nil)
        let fake = ResidentOMLX(loaded: [MemoryAnswers.inkling, MemoryAnswers.clef], answers: [(MemoryAnswers.memoryGuard, 400), (Data("{}".utf8), 200)],
                                onUnload: { holder.withLock { $0?.close() } })
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: fake.transport, unloadPause: .milliseconds(10))
        holder.withLock { $0 = wire }
        #expect(await Self.send(MemoryAnswers.clef, on: wire) == nil)
        #expect(fake.bodies.withLock(\.count) == 1, "not sent again")
        #expect(fake.admin.withLock { $0 } == ["status", "unload \(MemoryAnswers.inkling)"], "no status asked after the close")
        let record = try #require(wire.records.only)
        #expect(record.outcome == .closed && record.retried == .memoryGuard && record.status == 400)
    }

    @Test("Which answers are memory refusals; a request sent once logs neither field")
    func refusals() throws {
        #expect(LocalWire.MemoryRefusal(status: 507, answer: MemoryAnswers.cannotLoad) == .cannotLoad)
        #expect(LocalWire.MemoryRefusal(status: 400, answer: MemoryAnswers.memoryGuard) == .memoryGuard)
        #expect(LocalWire.MemoryRefusal(status: 400, answer: Data(#"{"error":{"message":"oMLX prefill memory guard rejected this prompt"}}"#.utf8)) == .memoryGuard)
        #expect(LocalWire.MemoryRefusal(status: 507, answer: MemoryAnswers.otherServerError) == .cannotLoad, "any 507, whatever its words")
        #expect(LocalWire.MemoryRefusal(status: 500, answer: MemoryAnswers.cannotLoad) == nil)
        #expect(LocalWire.MemoryRefusal(status: 400, answer: MemoryAnswers.invalidCall) == nil)
        #expect(LocalWire.MemoryRefusal.cannotLoad.status == 507 && LocalWire.MemoryRefusal.memoryGuard.status == 400)

        let once = LocalWire.Record(time: Date(timeIntervalSince1970: 0), model: "clef-oQ4e", path: "/v1/systemone", bytes: 10, sha256: "ab", images: 1,
                                    outcome: .sent, status: 200, seconds: 1)
        let line = String(decoding: try JSONEncoder().encode(once), as: UTF8.self)
        #expect(!line.contains("retried") && !line.contains("unloaded"))
    }
}

private extension Array {
    /// The one element, when there's exactly one.
    var only: Element? { count == 1 ? first : nil }
}
