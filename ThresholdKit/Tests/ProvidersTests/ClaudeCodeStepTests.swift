import Darwin
import Foundation
import MCP
@testable import Providers
import Testing

private let click = ToolCall(name: "click", arguments: ["x": 262, "y": 268])
private let typing = ToolCall(name: "type", arguments: ["text": "t-shirt"])

private func steer(_ signals: [ClaudeCodeStep.Signal], batches: Int = 1) -> [ClaudeCodeStep.Steering.Action] {
    var steering = ClaudeCodeStep.Steering(batches: batches)
    return signals.map { steering.handle($0) }
}

@Suite("A Claude Code step's signals")
struct ClaudeCodeStepTests {
    @Test("A tool call is held until the step's rate-limit event, then stopped")
    func holdForRateLimit() {
        // The event came first: stop at once.
        #expect(steer([.rateLimit, .toolCall(click)]) == [.wait, .stop(.toolCall(click))])
        // The call came first: hold it, and stop when the event arrives.
        #expect(steer([.toolCall(click), .rateLimit]) == [.holdCall, .stop(.toolCall(click))])
        // No event in time: stop when the grace is over.
        #expect(steer([.toolCall(click), .graceOver]) == [.holdCall, .stop(.toolCall(click))])
        // A grace that ends with nothing held changes nothing.
        #expect(steer([.graceOver, .rateLimit]) == [.wait, .wait])
    }

    @Test("While a call is held, overage and timeouts still stop the step, and a second call is ignored")
    func whileHeld() {
        #expect(steer([.toolCall(click), .overage("line")]) == [.holdCall, .stop(.overage("line"))])
        #expect(steer([.toolCall(click), .timedOut]) == [.holdCall, .stop(.timedOut)])
        #expect(steer([.toolCall(click), .toolCall(typing), .rateLimit]) == [.holdCall, .wait, .stop(.toolCall(click))])
        #expect(steer([.toolCall(click), .outputClosed]) == [.holdCall, .finish(.exited)])
        #expect(steer([.toolCall(click), .result]) == [.holdCall, .stop(.toolCall(click))])
    }

    @Test("Batches: each result writes the next, the last result finishes, and each request waits for its own rate-limit event")
    func batches() {
        #expect(steer([.rateLimit, .result, .rateLimit, .result], batches: 2) == [.wait, .writeNextBatch, .wait, .finish(.result)])
        #expect(steer([.rateLimit, .result, .toolCall(click), .rateLimit], batches: 2) == [.wait, .writeNextBatch, .holdCall, .stop(.toolCall(click))])
        #expect(steer([.unexpectedTool("Bash")]) == [.stop(.unexpectedTool("Bash"))])
    }

    @Test("A cancelled step stops its process by SIGTERM at once, while it waits for its module's word and after", arguments: [false, true])
    func cancelled(saysTheWord: Bool) async throws {
        // A stand-in for Claude Code that ignores its arguments and waits.
        let folder = URL.temporaryDirectory.appending(path: "threshold-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let executable = folder.appending(path: "stand-in")
        let word = saysTheWord ? "printf '{\"module\":\"\(ClaudeStepModule.version)\",\"claude\":\"2.1.334\"}' > in-place\n" : ""
        try "#!/bin/sh\n\(word)exec /bin/sleep 30\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)

        let server = try await InertMCPServer.start(tools: ToolSet.mcpTools)
        let configuration = ClaudeCodeStep.Configuration(executable: executable, configDirectory: folder, systemPrompt: "test", timeout: .seconds(60))
        let step = Task { try await ClaudeCodeStep.run(configuration, server: server, batches: [[Data("{}".utf8)]]) }
        try await Task.sleep(for: .milliseconds(300))
        let cancelling = ContinuousClock.now
        step.cancel()
        let report = try await step.value
        let took = cancelling.duration(to: .now)
        await server.stop()

        #expect(report.ending == .cancelled)
        #expect(report.terminatedBySignal && report.terminationStatus == SIGTERM)
        #expect(report.survivors.isEmpty && kill(report.pid, 0) != 0)
        #expect(took < .seconds(2), "took \(took)")
    }

    @Test("Rate-limit events are classified as the plan or as extra usage")
    func classify() {
        let plan = #"{"type":"rate_limit_event","rate_limit_info":{"isUsingOverage":false,"status":"allowed"}}"#
        let extra = #"{"type":"rate_limit_event","rate_limit_info":{"isUsingOverage":true,"status":"allowed_warning"}}"#
        #expect(ClaudeCodeStep.signal(for: plan) == .rateLimit)
        #expect(ClaudeCodeStep.signal(for: extra) == .overage(extra))
        #expect(ClaudeCodeStep.signal(for: #"{"type":"result","subtype":"success"}"#) == .result)
        #expect(ClaudeCodeStep.signal(for: #"{"type":"system","subtype":"init"}"#) == nil)
    }
}
