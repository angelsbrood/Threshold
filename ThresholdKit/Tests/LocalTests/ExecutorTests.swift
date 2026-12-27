import Foundation
@testable import Local
import MCP
import Providers
import Synchronization
import Testing

/// The local executor (milestone 7, A3), against oMLX's answers as probe 1 recorded them, trimmed:
/// Inkling's tool call with its reasoning, Qwen4's with words beside it, a call Qwen4 wrote as
/// text, oMLX's unreadable tool call, and its memory guard (whose unload and retry are
/// `MemoryRetryTests`'). Nothing here reaches oMLX.
@MainActor
struct ExecutorTests {
    static let inklingCall = Data(#"{"id":"chatcmpl-1","object":"chat.completion","model":"Inkling-2-Mini-oQ4e-mtp","choices":[{"index":0,"message":{"role":"assistant","reasoning_content":"The brief asks for size L. Next: add to cart.","tool_calls":[{"id":"call_becb6897","type":"function","function":{"name":"click","arguments":"{\"x\":441,\"y\":441}"}}]},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":2347,"completion_tokens":70,"total_tokens":2417,"completion_tokens_details":{"reasoning_tokens":36}}}"#.utf8)
    static let qwenCall = Data(#"{"id":"chatcmpl-2","object":"chat.completion","model":"Qwen4-35B-A3B-oQ4e-mtp","choices":[{"index":0,"message":{"role":"assistant","content":"I'll click the XS size button.","tool_calls":[{"id":"call_7d8acbbc","type":"function","function":{"name":"click","arguments":"{\"x\": 406, \"y\": 384}"}}]},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":3546,"completion_tokens":53,"total_tokens":3599}}"#.utf8)
    static let callAsText = Data(#"{"id":"chatcmpl-3","object":"chat.completion","model":"Qwen4-35B-A3B-oQ4e-mtp","choices":[{"index":0,"message":{"role":"assistant","content":"{\"response\": \"click(x: 440, y: 444)\"}","reasoning_content":"XS is selected. Next: add to cart."},"finish_reason":"stop"}]}"#.utf8)
    static let invalidCall = Data(#"{"error": {"message": "Model output contains an unrecoverable tool call. Previously delivered tool calls must not be executed again on retry.", "type": "server_error", "param": null, "code": "invalid_tool_call"}}"#.utf8)
    static let memoryGuard = Data(#"{"error":{"message":"oMLX prefill memory guard rejected this prompt: Prefill would require ~36.17 GB peak but the prefill limit is 35.85 GB.","type":"invalid_request_error","param":null,"code":"prefill_memory_exceeded","omlx_code":"prefill_memory_exceeded"},"type":"error"}"#.utf8)
    static let done = Data(#"{"id":"chatcmpl-4","object":"chat.completion","model":"Qwen4-35B-A3B-oQ4e-mtp","choices":[{"index":0,"message":{"role":"assistant","content":"The checkout asks for the person's delivery details, so I stop here."},"finish_reason":"stop"}]}"#.utf8)

    /// oMLX, answering each request with the next canned answer and status, and keeping each body.
    final class FakeOMLX: Sendable {
        let answers: Mutex<[(Data, Int)]>
        let bodies = Mutex<[Data]>([])
        let delay: Duration

        init(_ answers: [(Data, Int)], delay: Duration = .zero) {
            self.answers = Mutex(answers)
            self.delay = delay
        }

        var transport: LocalWire.Transport {
            { request in
                self.bodies.withLock { $0.append(request.httpBody ?? Data()) }
                if self.delay > .zero { try await Task.sleep(for: self.delay) }
                let (body, status) = self.answers.withLock { $0.isEmpty ? (Data(), 599) : $0.removeFirst() }
                return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
        }

        func body(_ index: Int) throws -> [String: Any] {
            try #require(try JSONSerialization.jsonObject(with: bodies.withLock { $0[index] }) as? [String: Any])
        }
    }

    static func frame(_ byte: UInt8) -> Frame {
        Frame(png: Data([0x89, 0x50, 0x4E, 0x47, byte]), width: 1280, height: 800)
    }

    static func request(step: Int, brief: String = "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.") -> StepRequest {
        let history = (1..<step).map { previous in
            HistoryEntry(step: previous, call: ToolCall(name: "click", arguments: ["x": .int(100 + previous), "y": .int(200)]),
                         outcome: "Clicked at (\(100 + previous), 200).", screenshot: frame(UInt8(previous)))
        }
        return StepRequest(step: step, instructions: "Threshold's instructions.", brief: brief, history: history,
                           screenshot: history.last?.screenshot ?? frame(0))
    }

    static func executor(_ fake: FakeOMLX, settings: OMLXExecutor.Settings = .init(model: "Qwen4-35B-A3B-oQ4e-mtp")) throws -> (OMLXExecutor, RequestLog) {
        let wire = try LocalWire(endpoint: settings.endpoint, log: try temporaryLog("executor.jsonl"), transport: fake.transport)
        let log = try RequestLog(url: try temporaryLog("requests.jsonl"), tripwire: ["CANARY-7f3a"], screen: ["Tobin"])
        return (OMLXExecutor(settings: settings, key: "k", wire: wire), log)
    }

    @Test("What it said when it ended its turn goes back as its own turn, with what it thought, and Threshold's reply as the next; with nothing said the request is what it was, byte for byte")
    func itsOwnWords() async throws {
        let ended = Data(#"{"choices":[{"message":{"role":"assistant","content":"It's sold out.","reasoning_content":"No sizes left."}}]}"#.utf8)
        let fake = FakeOMLX([(ended, 200), (Self.qwenCall, 200)]), (executor, log) = try Self.executor(fake)
        #expect(try await executor.step(Self.request(step: 3), log: log) == .endTurn("It's sold out."))
        let plain = Self.request(step: 3)
        let said = StepRequest(step: 4, instructions: plain.instructions, brief: plain.brief, history: plain.history, screenshot: plain.screenshot,
                               said: [Saying(step: 3, words: "It's sold out.", reply: "Go on.")])
        _ = try await executor.step(said, log: log)
        let messages = try #require(try fake.body(1)["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String ?? "" } == ["system", "user", "assistant", "tool", "user", "assistant", "tool", "assistant", "user", "user"])
        let own = messages[7]
        #expect(own["content"] as? String == "It's sold out." && own["reasoning_content"] as? String == "No sizes left." && own["tool_calls"] == nil)
        #expect(messages[8]["content"] as? String == "Go on." && messages[1]["content"] as? String == plain.brief)
        let before = try JSONSerialization.data(withJSONObject: try #require(try fake.body(0)["messages"] as? [[String: Any]]), options: .sortedKeys)
        let unsaid = StepRequest(step: 3, instructions: plain.instructions, brief: plain.brief, history: plain.history, screenshot: plain.screenshot, said: [])
        #expect(try JSONSerialization.data(withJSONObject: OMLXExecutor.messages(unsaid, turns: [:], screens: 3), options: .sortedKeys) == before)
    }

    @Test("A step: the instructions, the brief, each step as the model's turn and its result, the last three screens, the tools from the tool set, and the reply's tool call")
    func theRequest() async throws {
        let fake = FakeOMLX([(Self.qwenCall, 200)])
        let (executor, log) = try Self.executor(fake, settings: .init(model: "Qwen4-35B-A3B-oQ4e-mtp", effort: "low"))
        let request = Self.request(step: 5)
        let reply = try await executor.step(request, log: log)
        #expect(reply == .toolCall(ToolCall(name: "click", arguments: ["x": .int(406), "y": .int(384)])))

        let body = try fake.body(0)
        #expect(body["model"] as? String == "Qwen4-35B-A3B-oQ4e-mtp" && body["tool_choice"] as? String == "auto")
        #expect(body["enable_thinking"] as? Bool == true && body["reasoning_effort"] as? String == "low")
        let tools = try #require(body["tools"] as? [[String: Any]])
        #expect(tools.compactMap { ($0["function"] as? [String: Any])?["name"] as? String } == ToolSet.definitions.map(\.name))
        let click = try #require(tools.first { ($0["function"] as? [String: Any])?["name"] as? String == "click" }?["function"] as? [String: Any])
        #expect((click["parameters"] as? [String: Any])?["additionalProperties"] as? Bool == false)

        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String ?? "" }
            == ["system", "user"] + ["assistant", "tool", "assistant", "tool", "user", "assistant", "tool", "user", "assistant", "tool", "user"])
        #expect(messages[0]["content"] as? String == request.instructions && messages[1]["content"] as? String == request.brief)
        let call = try #require((messages[2]["tool_calls"] as? [[String: Any]])?.first)
        #expect(call["id"] as? String == "call_1" && messages[3]["tool_call_id"] as? String == "call_1")
        #expect((call["function"] as? [String: Any])?["arguments"] as? String == #"{"x":101,"y":200}"#)
        #expect(messages[3]["content"] as? String == "Clicked at (101, 200).")
        // Three screens: after steps 2 and 3, then the one now (after step 4).
        let images = messages.flatMap { ($0["content"] as? [[String: Any]]) ?? [] }.filter { $0["type"] as? String == "image_url" }
        #expect(images.count == 3)
        #expect(((messages[6]["content"] as? [[String: Any]])?.first?["text"] as? String) == "The screen after step 2:")
        #expect(((messages[9]["content"] as? [[String: Any]])?.first?["text"] as? String) == "The screen after step 3:")

        let record = try #require(log.records.first)
        #expect(log.records.count == 1 && record.step == 5 && record.retry == nil && record.provider == "Qwen4-35B-A3B-oQ4e-mtp")
        #expect(record.frames == [Self.frame(2), Self.frame(3), Self.frame(4)].map(\.sha256))
        #expect(executor.wire.records.map(\.outcome) == [.sent] && executor.wire.records.first?.images == 3)
        #expect(executor.records.map(\.reply) == ["toolCall"] && executor.records.first?.statuses == [200] && executor.records.first?.retried == [])
    }

    @Test("A step whose screen comes without its picture is told of like any other, and no request holds a picture of nothing")
    func aStepWithoutItsPicture() async throws {
        let fake = FakeOMLX([(Self.done, 200)]), (executor, log) = try Self.executor(fake), plain = Self.request(step: 4)
        var history = plain.history
        history[1] = HistoryEntry(step: 2, call: history[1].call, outcome: history[1].outcome, screenshot: Frame(png: Data(), width: 0, height: 0))
        _ = try await executor.step(StepRequest(step: 4, instructions: plain.instructions, brief: plain.brief, history: history, screenshot: plain.screenshot), log: log)
        let messages = try #require(try fake.body(0)["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String ?? "" } == ["system", "user"] + ["assistant", "tool", "user", "assistant", "tool", "assistant", "tool", "user"])
        let images = messages.flatMap { ($0["content"] as? [[String: Any]]) ?? [] }.compactMap { ($0["image_url"] as? [String: Any])?["url"] as? String }
        #expect(images == [Self.frame(1), Self.frame(3)].map { "data:image/png;base64," + $0.png.base64EncodedString() })
        #expect(log.records.first?.frames == [Self.frame(1), Self.frame(3)].map(\.sha256))
    }

    @Test("The first step carries one screen; thinking off and the model's default are sent as such")
    func theFirstStepAndEffort() async throws {
        for (effort, thinking, named) in [("off", false as Bool?, nil as String?), (nil, nil, nil)] {
            let fake = FakeOMLX([(Self.done, 200)])
            let (executor, log) = try Self.executor(fake, settings: .init(model: "Inkling-2-Mini-oQ4e-mtp", effort: effort))
            let reply = try await executor.step(Self.request(step: 1), log: log)
            #expect(reply == .endTurn("The checkout asks for the person's delivery details, so I stop here."))
            let body = try fake.body(0)
            #expect(body["enable_thinking"] as? Bool == thinking && body["reasoning_effort"] as? String == named)
            #expect((body["messages"] as? [[String: Any]])?.count == 3 && log.records.first?.frames.count == 1)
        }
    }

    @Test("Each step's own turn goes back as the model gave it: Inkling's reasoning and Qwen4's words")
    func theModelsOwnTurns() async throws {
        let fake = FakeOMLX([(Self.inklingCall, 200), (Self.qwenCall, 200), (Self.done, 200)])
        let (executor, log) = try Self.executor(fake)
        _ = try await executor.step(Self.request(step: 1), log: log)
        _ = try await executor.step(Self.request(step: 2), log: log)
        _ = try await executor.step(Self.request(step: 3), log: log)
        let messages = try #require(try fake.body(2)["messages"] as? [[String: Any]])
        let turns = messages.filter { $0["role"] as? String == "assistant" }
        #expect(turns.count == 2)
        #expect(turns[0]["reasoning_content"] as? String == "The brief asks for size L. Next: add to cart." && turns[0]["content"] as? String == "")
        #expect(turns[1]["content"] as? String == "I'll click the XS size button." && turns[1]["reasoning_content"] == nil)
        #expect(log.records.map(\.step) == [1, 2, 3])
    }

    @Test("oMLX's unreadable tool call: the same request once more, logged as the step's retry; a second ends the step")
    func invalidToolCall() async throws {
        let fake = FakeOMLX([(Self.invalidCall, 500), (Self.inklingCall, 200)])
        let (executor, log) = try Self.executor(fake)
        let reply = try await executor.step(Self.request(step: 2), log: log)
        #expect(reply == .toolCall(ToolCall(name: "click", arguments: ["x": .int(441), "y": .int(441)])))
        #expect(log.records.map(\.step) == [2, 2] && log.records.map(\.retry) == [nil, true])
        #expect(log.records[0].sha256 == log.records[1].sha256)
        #expect(executor.records.first?.statuses == [500, 200] && executor.records.first?.retried == ["invalidToolCall"])
        #expect(executor.wire.records.count == 2)

        let twice = FakeOMLX([(Self.invalidCall, 500), (Self.invalidCall, 500)])
        let (again, againLog) = try Self.executor(twice)
        await #expect(throws: OMLXExecutor.Failure.status(500)) { try await again.step(Self.request(step: 1), log: againLog) }
        #expect(againLog.records.count == 2 && again.records.first?.reply == "status 500")
    }

    @Test("A call written as text: once more with one sentence asking for a tool, logged as the step's retry")
    func callAsText() async throws {
        let fake = FakeOMLX([(Self.callAsText, 200), (Self.qwenCall, 200)])
        let (executor, log) = try Self.executor(fake)
        let reply = try await executor.step(Self.request(step: 8), log: log)
        #expect(reply == .toolCall(ToolCall(name: "click", arguments: ["x": .int(406), "y": .int(384)])))
        let last = try #require((try fake.body(1)["messages"] as? [[String: Any]])?.last)
        #expect(last["role"] as? String == "user" && last["content"] as? String == OMLXExecutor.useATool)
        #expect(log.records.map(\.retry) == [nil, true] && log.records[0].sha256 != log.records[1].sha256)
        #expect(executor.records.first?.retried == ["callAsText"])

        // Written as text twice: the words end the turn, as any answer without a tool does.
        let twice = FakeOMLX([(Self.callAsText, 200), (Self.callAsText, 200)])
        let (again, againLog) = try Self.executor(twice)
        #expect(try await again.step(Self.request(step: 1), log: againLog) == .endTurn(#"{"response": "click(x: 440, y: 444)"}"#))
    }

    @Test("Which words are a call written as text, and which are a sentence")
    func writtenCalls() {
        #expect(OMLXExecutor.writesACall(#"{"response": "click(x: 440, y: 444)"}"#))
        #expect(OMLXExecutor.writesACall("screenshot()") && OMLXExecutor.writesACall(#"type(text="plain white")"#))
        #expect(!OMLXExecutor.writesACall("I'll wait (the page is loading) and look again."))
        #expect(!OMLXExecutor.writesACall("The cart holds one item; the checkout asks for the person's details."))
        #expect(!OMLXExecutor.writesACall("doubleclick(x: 1)"))
    }

    @Test("Threshold's prefix comes off a tool's name; arguments given as an object read the same")
    func namesAndArguments() throws {
        let prefixed = Data(#"{"choices":[{"message":{"content":"","tool_calls":[{"function":{"name":"mcp__threshold__scroll","arguments":{"x":10,"y":20,"direction":"down"}}}]}}]}"#.utf8)
        let answer = try #require(OMLXExecutor.answer(prefixed))
        #expect(answer.call == ToolCall(name: "scroll", arguments: ["x": .int(10), "y": .int(20), "direction": .string("down")]))
        #expect(OMLXExecutor.answer(Data(#"{"error":{"code":"x"}}"#.utf8)) == nil)
        #expect(OMLXExecutor.errorCode(Self.invalidCall) == "invalid_tool_call" && OMLXExecutor.errorCode(Self.qwenCall) == nil)
    }

    /// Milestone 9's dry run, chatter-a2 and hollerbox-a2.
    @Test("The screen reads what the agent typed, not the typing tool's own argument", arguments: [("text", false), ("hello", true)])
    func theToolsOwnWords(word: String, stops: Bool) async throws {
        let (executor, _) = try Self.executor(FakeOMLX([(Self.qwenCall, 200)]))
        let log = try RequestLog(url: try temporaryLog("requests.jsonl"), screen: [word])
        let typed = HistoryEntry(step: 1, call: ToolCall(name: "type", arguments: ["text": "hello"]), outcome: "done", screenshot: Self.frame(1))
        _ = try? await executor.step(StepRequest(step: 2, instructions: "i", brief: "b", history: [typed], screenshot: Self.frame(1)), log: log)
        #expect(log.trips.count == (stops ? 1 : 0) && log.records.count == (stops ? 0 : 1))
    }

    @Test("Nothing passes the request log's tripwire or screen, and nothing passes the closed wire")
    func theLogAndTheSeal() async throws {
        let fake = FakeOMLX([(Self.qwenCall, 200), (Self.qwenCall, 200)])
        let (executor, log) = try Self.executor(fake)
        await #expect(throws: RequestLog.Tripped.self) { try await executor.step(Self.request(step: 1, brief: "Wrap it for Tobin."), log: log) }
        await #expect(throws: RequestLog.Tripped.self) { try await executor.step(Self.request(step: 1, brief: "Use CANARY-7f3a."), log: log) }
        #expect(fake.bodies.withLock(\.count) == 0 && executor.wire.records.isEmpty && log.trips.map(\.kind) == [.screen, .tripwire])

        executor.close()
        await #expect(throws: (any Error).self) { try await executor.step(Self.request(step: 1), log: log) }
        #expect(fake.bodies.withLock(\.count) == 0 && executor.wire.records.map(\.outcome) == [.closed] && executor.wire.isClosed)
    }

    @Test("A step that takes too long ends as timed out")
    func timeout() async throws {
        // It ends when its 200 ms are up, and doesn't wait for the answer: that's a minute away, and
        // the bound is half of one, so a Mac too busy to be on time doesn't fail it.
        let fake = FakeOMLX([(Self.qwenCall, 200)], delay: .seconds(60))
        let (executor, log) = try Self.executor(fake, settings: .init(model: "Qwen4-35B-A3B-oQ4e-mtp", timeout: .milliseconds(200)))
        let started = ContinuousClock.now
        await #expect(throws: OMLXExecutor.Failure.timedOut(.milliseconds(200))) { try await executor.step(Self.request(step: 1), log: log) }
        #expect(started.duration(to: .now) < .seconds(30))
    }

    @Test("A researcher's executor is offered propose too, and its words writing propose as a call count as one (milestone 7, A5)")
    func researcherTools() {
        let names = OMLXExecutor.tools(.researcher).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        #expect(names == ToolSet.researcher.map(\.name))
        #expect(OMLXExecutor.tools.count == ToolSet.definitions.count)
        #expect(OMLXExecutor.writesACall("propose()", tools: .researcher) && !OMLXExecutor.writesACall("propose()"))
    }

    @Test("A researcher's request offers propose, and its reply's propose comes back as the call")
    func researcherRequest() async throws {
        let call = #"{"choices":[{"message":{"role":"assistant","content":"","tool_calls":[{"id":"c1","type":"function","function":{"name":"propose","arguments":"{}"}}]},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":10,"completion_tokens":2}}"#
        let fake = FakeOMLX([(Data(call.utf8), 200)])
        var settings = OMLXExecutor.Settings(model: "Qwen4-35B-A3B-oQ4e-mtp", effort: "low")
        settings.tools = .researcher
        let (executor, log) = try Self.executor(fake, settings: settings)
        #expect(try await executor.step(Self.request(step: 1), log: log) == .toolCall(ToolCall(name: "propose", arguments: [:])))
        let tools = try #require(try fake.body(0)["tools"] as? [[String: Any]])
        #expect(tools.compactMap { ($0["function"] as? [String: Any])?["name"] as? String }.last == "propose")
    }

    @Test("make sets the screens each request carries (B7: decision 2 gives Inkling 5), and 3 when not given")
    func makeSetsTheScreens() throws {
        let log = FileManager.default.temporaryDirectory.appending(path: "executor-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        let layer = LocalLayer.Setup.omlx(key: "a-test-key", models: OMLXModels())
        #expect(try OMLXExecutor.make(model: Engine.inkling, effort: "minimal", screens: 5, layer: layer, log: log).settings.screens == 5)
        #expect(try OMLXExecutor.make(model: Engine.inkling, effort: nil, layer: layer, log: log).settings.screens == 3)
    }
}
