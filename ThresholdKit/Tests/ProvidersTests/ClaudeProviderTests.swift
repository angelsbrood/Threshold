import Darwin
import Foundation
import MCP
@testable import Providers
import Testing

// Synthetic stream-json lines, shaped like probe 11's.

private func json(_ object: [String: Any]) -> String {
    String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
}

private func initEvent(
    tools: [String] = ClaudeProvider.expectedTools,
    servers: [[String: String]] = [["name": "threshold", "status": "connected", "source": "dynamic"]],
    apiKeySource: String? = "none"
) -> String {
    var event: [String: Any] = ["type": "system", "subtype": "init", "tools": tools, "mcp_servers": servers, "model": "claude-opus-5-5"]
    if let apiKeySource { event["apiKeySource"] = apiKeySource }
    return json(event)
}

private func assistant(_ requestID: String, tool: String = "mcp__threshold__click") -> String {
    json(["type": "assistant", "request_id": requestID, "message": ["id": "msg_\(requestID)", "content": [["type": "tool_use", "name": tool, "input": ["x": 262, "y": 268]]]]])
}

private func assistantText(_ requestID: String, _ text: String) -> String {
    json(["type": "assistant", "request_id": requestID, "message": ["id": "msg_\(requestID)", "content": [["type": "text", "text": text]]]])
}

private func rateLimit(overage: Bool = false, fiveHour: Double = 0.08, sevenDay: Double = 0.3) -> String {
    json(["type": "rate_limit_event", "rate_limit_info": [
        "isUsingOverage": overage, "status": "allowed",
        "unifiedWindows": ["five_hour": ["utilization": fiveHour], "seven_day": ["utilization": sevenDay]],
    ]])
}

private let closedConnection = json(["type": "user", "message": ["content": [["type": "tool_result", "content": "MCP server \"threshold\" connection closed before the tool call was answered."]]]])

private func result(_ subtype: String = "success", isError: Bool = false, text: String = "The cart is at checkout.") -> String {
    json(["type": "result", "subtype": subtype, "is_error": isError, "result": text])
}

private let click = ToolCall(name: "click", arguments: ["x": 262, "y": 268])

/// A tool step as probe 10 saw it: init, one assistant message, the rate limit, the
/// synthetic tool_result and error_max_turns result after the SIGTERM.
private let toolStep = [initEvent(), assistant("req_1"), rateLimit(), closedConnection, result("error_max_turns", isError: true, text: "")]

private func report(
    _ ending: ClaudeCodeStep.Ending,
    _ events: [String],
    status: Int32 = 143,
    bySignal: Bool = false,
    survivors: [pid_t] = []
) -> ClaudeCodeStep.Report {
    ClaudeCodeStep.Report(
        pid: 4242, ending: ending, events: events, standardError: "", terminationStatus: status,
        terminatedBySignal: bySignal, descendants: survivors, survivors: survivors, arguments: [],
        // Every request the stream shows was read.
        requests: ClaudeStream(lines: events).requestIDs.map { _ in "{}" }
    )
}

private func verdict(_ report: ClaudeCodeStep.Report, leftover: [pid_t] = []) throws(ClaudeStepError) -> StepReply {
    try ClaudeProvider.reply(to: report, stream: ClaudeStream(lines: report.events), leftover: leftover)
}

@Suite("The Claude adapter")
struct ClaudeProviderTests {
    @Test("The step's stdin is one user message: the brief and history as text, then the screenshot")
    func message() throws {
        let frame = Frame(png: Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]), width: 1280, height: 800)
        let history = [HistoryEntry(step: 1, call: click, outcome: "done", screenshot: frame)]
        let request = StepRequest(step: 2, instructions: "Threshold's instructions", brief: "Find a plain white t-shirt.", history: history, screenshot: frame)
        let line = try ClaudeProvider.message(for: request)
        #expect(!line.contains(UInt8(ascii: "\n")))

        let object = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
        #expect(object["type"] as? String == "user")
        #expect(object["parent_tool_use_id"] is NSNull)
        let message = try #require(object["message"] as? [String: Any])
        #expect(message["role"] as? String == "user")
        let content = try #require(message["content"] as? [[String: Any]])
        #expect(content.map { $0["type"] as? String } == ["text", "image"])
        #expect(content[0]["text"] as? String == """
            Find a plain white t-shirt.

            What you've done so far:
            Step 1: click(x: 262, y: 268) → done

            The screenshot shows the screen now. Take the next action.
            """)
        let source = try #require(content[1]["source"] as? [String: Any])
        #expect(source["type"] as? String == "base64" && source["media_type"] as? String == "image/png")
        #expect(Data(base64Encoded: source["data"] as? String ?? "") == frame.png)
        // Threshold's instructions travel as --system-prompt, not in the message.
        #expect(!String(decoding: line, as: UTF8.self).contains("Threshold's instructions"))
    }

    /// The request log screens a request's brief and history (milestone 4, item 3), so nothing
    /// else in the message's text may vary from request to request.
    @Test("Besides the brief and the history, the step's text is Threshold's own wording, the same every step")
    func messageTextIsTheScreenedText() throws {
        let frame = Frame(png: Data([0x89, 0x50, 0x4E, 0x47, 4, 5, 6]), width: 1280, height: 800)
        func text(_ request: StepRequest) throws -> String {
            let object = try #require(try JSONSerialization.jsonObject(with: ClaudeProvider.message(for: request)) as? [String: Any])
            let content = try #require((object["message"] as? [String: Any])?["content"] as? [[String: Any]])
            #expect(content.filter { $0["type"] as? String == "text" }.count == 1)
            return try #require(content.first { $0["type"] as? String == "text" }?["text"] as? String)
        }
        let requests = [
            StepRequest(step: 1, instructions: "i", brief: "Find a plain white t-shirt in size M.", history: [], screenshot: frame),
            StepRequest(step: 3, instructions: "other instructions", brief: "A blue hoodie, size S.\n\nThe browser is already open at http://shop/.",
                        history: [HistoryEntry(step: 1, call: click, outcome: "done", screenshot: frame),
                                  HistoryEntry(step: 2, call: click, outcome: "refused: off the screen", screenshot: frame)], screenshot: frame),
        ]
        let rest = try requests.map { request in
            try text(request).replacingOccurrences(of: request.brief, with: "<brief>").replacingOccurrences(of: request.historyText, with: "<history>")
        }
        #expect(rest == Array(repeating: "<brief>\n\nWhat you've done so far:\n<history>\n\nThe screenshot shows the screen now. Take the next action.", count: 2))
    }

    @Test("A clean tool step gives its tool call")
    func cleanToolStep() throws {
        #expect(try verdict(report(.toolCall(click), toolStep)) == .toolCall(click))
        // Killed by the signal itself rather than exiting 143 is a stop by SIGTERM too.
        #expect(try verdict(report(.toolCall(click), toolStep, status: SIGTERM, bySignal: true)) == .toolCall(click))
        // One request spread over two assistant events is still one model turn.
        let split = [initEvent(), assistantText("req_1", "I'll click the search box."), assistant("req_1"), rateLimit()]
        #expect(try verdict(report(.toolCall(click), split)) == .toolCall(click))
    }

    @Test("A call to a tool Threshold doesn't offer, which Claude Code answers itself, is the step's call all the same; any other error result fails (milestone 9)")
    func aToolNotOffered() throws {
        let answered = json(["type": "user", "message": ["content": [["type": "tool_result", "is_error": true, "content": "<tool_use_error>Error: No such tool available</tool_use_error>"]]]])
        func ended(_ tool: String, _ subtype: String = "error_max_turns", rate: String = rateLimit(), more: [String] = []) -> ClaudeCodeStep.Report {
            report(.result, [initEvent(), assistant("req_1", tool: tool), answered] + more + [rate, result(subtype, isError: true, text: "")], status: 1)
        }
        let triple = ToolCall(name: "triple_click", arguments: click.arguments)
        #expect(try verdict(ended("mcp__threshold__triple_click")) == .toolCall(triple))
        // One it does offer never got here, so nobody can say what came of it; and an error of the service is no call.
        for failed in [ended("mcp__threshold__click"), ended("mcp__threshold__triple_click", "error_during_execution")] {
            #expect(throws: ClaudeStepError.self) { try verdict(failed) }
        }
        #expect(throws: ClaudeStepError.overage("a rate-limit event shows the step drawing on extra usage")) { try verdict(ended("mcp__threshold__triple_click", rate: rateLimit(overage: true))) }
        #expect(throws: ClaudeStepError.modelRequests(["req_1", "req_2"])) { try verdict(ended("mcp__threshold__triple_click", more: [assistantText("req_2", "Then.")])) }
        // An answer by one tool isn't given by another.
        let events = [initEvent(tools: ["mcp__threshold__brief"]), assistant("req_1", tool: "mcp__threshold__summary"), answered, rateLimit(), result("error_max_turns", isError: true, text: "")]
        #expect(throws: ClaudeStepError.failed("the model asked for summary, not brief")) {
            try ClaudeProvider.answerArguments(to: report(.result, events, status: 1), stream: ClaudeStream(lines: events), leftover: [], tool: "brief")
        }
    }

    @Test("The init event must list Threshold's tools and server only, and no API key", arguments: [
        (initEvent(tools: ClaudeProvider.expectedTools + ["Bash"]), "tools that aren't Threshold's: [\"Bash\"]"),
        (initEvent(tools: Array(ClaudeProvider.expectedTools.dropLast())), "Threshold's tools missing: [\"mcp__threshold__wait\"]"),
        (initEvent(servers: [["name": "threshold", "status": "connected"], ["name": "other", "status": "connected"]]), "MCP servers [\"threshold\", \"other\"], not only threshold"),
        (initEvent(servers: [["name": "threshold", "status": "failed"]]), "the threshold server is failed"),
        (initEvent(apiKeySource: "ANTHROPIC_API_KEY"), "apiKeySource is ANTHROPIC_API_KEY, not none"),
        (initEvent(apiKeySource: nil), "apiKeySource is missing, not none"),
        ("", "there's no init event"),
    ])
    func initEventChecked(_ line: String, _ problem: String) {
        let events = [line, assistant("req_1"), rateLimit()].filter { !$0.isEmpty }
        #expect(throws: ClaudeStepError.initEvent([problem])) { try verdict(report(.toolCall(click), events)) }
    }

    @Test("More than one model request in a step is refused")
    func oneModelRequest() {
        let events = [initEvent(), assistantText("req_1", "Let me look."), assistant("req_2"), rateLimit()]
        #expect(throws: ClaudeStepError.modelRequests(["req_1", "req_2"])) { try verdict(report(.toolCall(click), events)) }
        // The same holds when the step ends in a result rather than a tool call.
        let answered = [initEvent(), assistantText("req_1", "Let me look."), assistantText("req_2", "Done."), rateLimit(), result()]
        #expect(throws: ClaudeStepError.modelRequests(["req_1", "req_2"])) { try verdict(report(.result, answered, status: 0)) }
        // A tool call with no model request in the stream isn't trusted either.
        #expect(throws: ClaudeStepError.modelRequests([])) { try verdict(report(.toolCall(click), [initEvent(), rateLimit()])) }
    }

    @Test("Overage stops the run, however the step ended")
    func overage() {
        let line = rateLimit(overage: true)
        #expect(throws: ClaudeStepError.overage(line)) { try verdict(report(.overage(line), [initEvent(), line])) }
        #expect(throws: ClaudeStepError.overage("a rate-limit event shows the step drawing on extra usage")) {
            try verdict(report(.toolCall(click), [initEvent(), assistant("req_1"), line]))
        }
    }

    @Test("A tool step must end by SIGTERM, leaving nothing running")
    func stoppedAndGone() {
        #expect(throws: ClaudeStepError.notStopped(status: 0, bySignal: false)) { try verdict(report(.toolCall(click), toolStep, status: 0)) }
        #expect(throws: ClaudeStepError.notStopped(status: SIGKILL, bySignal: true)) { try verdict(report(.toolCall(click), toolStep, status: SIGKILL, bySignal: true)) }
        #expect(throws: ClaudeStepError.leftover([77])) { try verdict(report(.toolCall(click), toolStep, survivors: [77])) }
        #expect(throws: ClaudeStepError.leftover([88])) { try verdict(report(.toolCall(click), toolStep), leftover: [88]) }
    }

    @Test("A result is the end of the turn, unless it's an error")
    func results() throws {
        let ended = [initEvent(), assistantText("req_1", "The cart is at checkout."), rateLimit(), result()]
        #expect(try verdict(report(.result, ended, status: 0)) == .endTurn("The cart is at checkout."))
        let failed = [initEvent(), rateLimit(), result("error_during_execution", isError: true, text: "API Error")]
        #expect(throws: ClaudeStepError.failed("the step ended with an error result: error_during_execution API Error")) {
            try verdict(report(.result, failed, status: 1))
        }
        #expect(throws: ClaudeStepError.self) { try verdict(report(.exited, [initEvent()], status: 1)) }
        #expect(throws: ClaudeStepError.self) { try verdict(report(.timedOut, [initEvent()])) }
        #expect(throws: ClaudeStepError.failed("the model asked for Bash, which isn't one of Threshold's tools")) {
            try verdict(report(.unexpectedTool("Bash"), [initEvent(), assistant("req_1", tool: "Bash")]))
        }
    }

    @Test("A step held back says why, whatever its stream lacks; a result with no model request isn't an end of turn (milestone 9)")
    func heldBackStep() {
        #expect(throws: ClaudeStepError.heldBack("why")) { try verdict(report(.heldBack("why"), [], status: SIGTERM, bySignal: true)) }
        #expect(throws: ClaudeStepError.leftover([77])) { try verdict(report(.heldBack("why"), [], survivors: [77])) }
        #expect(throws: ClaudeStepError.failed("the step ended with a result but no model request")) { try verdict(report(.result, [initEvent(), result(text: "")], status: 0)) }
        // Held back though its stream shows a request: it's counted all the same.
        for (events, nothing) in [([initEvent()], true), ([initEvent(), assistant("req_1")], false), ([initEvent(), rateLimit()], false)] {
            let step = report(.heldBack("why"), events)
            #expect(ClaudeStepRecord(step: 1, report: step, stream: ClaudeStream(lines: events), took: .seconds(1), leftover: []).sentNothing == nothing)
        }
        // So is one its stream doesn't show, but Claude Code wrote down as made: a request of its own on the side.
        var aside = report(.heldBack("why"), [initEvent()])
        aside.requests = ["{}"]
        #expect(!ClaudeStepRecord(step: 1, report: aside, stream: ClaudeStream(lines: [initEvent()]), took: .seconds(1), leftover: []).sentNothing)
    }

    @Test("A request that carried more, or that nobody could read, ends the run however the step ended, but after overage (milestone 9)")
    func requestRead() {
        for (ending, events) in [(ClaudeCodeStep.Ending.toolCall(click), toolStep), (.cancelled, [initEvent(), assistant("req_1")]), (.heldBack("why"), [initEvent(), assistant("req_1")])] {
            var more = report(ending, events)
            more.strangers = ["a system text"]
            #expect(throws: ClaudeStepError.carriedMore(["a system text"])) { try verdict(more) }
            var unread = report(ending, events)
            unread.requests = []
            #expect(throws: ClaudeStepError.failed("the step's model request couldn't be read, so nobody can say what it carried")) { try verdict(unread) }
        }
        var overage = report(.overage("line"), [initEvent(), rateLimit(overage: true)])
        overage.strangers = ["a system text"]
        #expect(throws: ClaudeStepError.overage("line")) { try verdict(overage) }
        let step = ClaudeStepRecord(step: 1, report: report(.toolCall(click), toolStep), stream: ClaudeStream(lines: toolStep), took: .seconds(1), leftover: [])
        #expect(step.requestsRead == 1 && step.strangers.isEmpty)
    }

    @Test("A cancelled step ends the run as cancelled, unless it left a process running")
    func cancelledStep() {
        // Cancelled before the init event: the cancellation is the reason, not the missing init.
        #expect(throws: ClaudeStepError.cancelled) { try verdict(report(.cancelled, [], status: SIGTERM, bySignal: true)) }
        #expect(throws: ClaudeStepError.leftover([77])) { try verdict(report(.cancelled, [], survivors: [77])) }
        #expect(throws: ClaudeStepError.leftover([88])) { try verdict(report(.cancelled, []), leftover: [88]) }
    }

    @Test("The record reads the exit, the requests and the plan's use")
    func record() {
        let step = report(.toolCall(click), toolStep)
        let record = ClaudeStepRecord(step: 3, report: step, stream: ClaudeStream(lines: step.events), took: .seconds(2), leftover: [])
        #expect(record.exit == "SIGTERM (143)")
        #expect(record.requestIDs == ["req_1"])
        #expect(record.fiveHour == 0.08 && record.sevenDay == 0.3 && record.rateLimitSeen && !record.overage)
        #expect(record.initProblems.isEmpty && record.leftover.isEmpty)
        // A step stopped before its rate-limit event can't show whether it drew on extra usage.
        let blind = report(.toolCall(click), [initEvent(), assistant("req_1"), closedConnection])
        #expect(!ClaudeStepRecord(step: 4, report: blind, stream: ClaudeStream(lines: blind.events), took: .seconds(2), leftover: []).rateLimitSeen)
    }

    @Test("An answer step gives its one tool's arguments, once it passes every check a provider's step does")
    func answerStep() throws {
        let tools = ["mcp__threshold__brief"]
        let call = ToolCall(name: "brief", arguments: ["text": "Find a plain white t-shirt in M.", "count": 1])
        let clean = [initEvent(tools: tools), assistant("req_1", tool: tools[0]), rateLimit(), closedConnection, result("error_max_turns", isError: true, text: "")]
        func answer(_ report: ClaudeCodeStep.Report, leftover: [pid_t] = []) throws(ClaudeStepError) -> [String: Value] {
            try ClaudeProvider.answerArguments(to: report, stream: ClaudeStream(lines: report.events), leftover: leftover, tool: "brief")
        }
        #expect(try answer(report(.toolCall(call), clean)) == call.arguments)
        let step = report(.toolCall(call), clean)
        #expect(ClaudeStepRecord(step: 1, report: step, stream: ClaudeStream(lines: step.events), took: .seconds(2), leftover: [], expectedTools: tools)
            .initProblems.isEmpty)

        // Another tool, words instead of the call: neither is an answer.
        #expect(throws: ClaudeStepError.failed("the model asked for judgment, not brief")) {
            try answer(report(.toolCall(ToolCall(name: "judgment", arguments: [:])), clean))
        }
        let words = [initEvent(tools: tools), assistantText("req_1", "A white t-shirt."), rateLimit(), result(text: "A white t-shirt.")]
        #expect(throws: ClaudeStepError.failed("the model answered in words, without calling brief")) { try answer(report(.result, words, status: 0)) }
        // A provider step's checks hold: one request, no extra usage, stopped, nothing left running.
        let twice = [initEvent(tools: tools), assistantText("req_1", "Let me think."), assistant("req_2", tool: tools[0]), rateLimit()]
        #expect(throws: ClaudeStepError.modelRequests(["req_1", "req_2"])) { try answer(report(.toolCall(call), twice)) }
        #expect(throws: ClaudeStepError.overage("a rate-limit event shows the step drawing on extra usage")) {
            try answer(report(.toolCall(call), [initEvent(tools: tools), assistant("req_1", tool: tools[0]), rateLimit(overage: true)]))
        }
        #expect(throws: ClaudeStepError.notStopped(status: 0, bySignal: false)) { try answer(report(.toolCall(call), clean, status: 0)) }
        #expect(throws: ClaudeStepError.leftover([88])) { try answer(report(.toolCall(call), clean), leftover: [88]) }
        // The init event must list the answer's tool alone, not the provider's set.
        let error = #expect(throws: ClaudeStepError.self) { try answer(report(.toolCall(call), toolStep)) }
        if case .initEvent = error {} else { Issue.record("expected an init-event refusal, got \(String(describing: error))") }
    }

    @Test("The process check counts processes of the given executable that carry Threshold's tag, and only those")
    func processCheck() throws {
        // cat reads the open pipe until it closes, so it stays up with the tag in its arguments.
        let tagged = Process()
        tagged.executableURL = URL(filePath: "/bin/cat")
        tagged.arguments = ["-", "mcp__threshold__test-\(UUID().uuidString)"]
        let input = Pipe()
        tagged.standardInput = input
        tagged.standardOutput = FileHandle.nullDevice
        tagged.standardError = FileHandle.nullDevice
        try tagged.run()
        let pid = tagged.processIdentifier

        #expect(ClaudeProvider.executablePath(of: pid) == "/bin/cat")
        #expect(ClaudeProvider.thresholdProcesses(executable: URL(filePath: "/bin/cat")).contains(pid))
        // A process that only mentions the tag isn't one of Threshold's Claude Code processes.
        #expect(!ClaudeProvider.thresholdProcesses(executable: URL(filePath: "/opt/claude-elsewhere")).contains(pid))

        try input.fileHandleForWriting.close()
        tagged.waitUntilExit()
        #expect(!ClaudeProvider.thresholdProcesses(executable: URL(filePath: "/bin/cat")).contains(pid))
    }

    @Test("Each adapter's check follows its own steps' process trees: two stand-ins side by side don't trip each other (milestone 7, A2)")
    func processTrees() throws {
        // Two stand-ins for two Claude agents' steps, each the leader of its own process group, as
        // Foundation starts every process; and a child left in the first's group after it's gone.
        func standIn(_ arguments: [String], executable: String = "/bin/cat") throws -> (Process, Pipe) {
            let process = Process()
            process.executableURL = URL(filePath: executable)
            process.arguments = arguments
            let input = Pipe()
            process.standardInput = input
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            return (process, input)
        }
        let tag = "mcp__threshold__test-\(UUID().uuidString)"
        let (first, firstInput) = try standIn(["-", tag])
        let (second, secondInput) = try standIn(["-", tag])
        defer {
            try? firstInput.fileHandleForWriting.close()
            try? secondInput.fileHandleForWriting.close()
        }
        let a = first.processIdentifier, b = second.processIdentifier
        #expect(getpgid(a) == a && getpgid(b) == b, "each process leads its own group")
        #expect(ClaudeProvider.processTree(group: a) == [a])
        #expect(ClaudeProvider.processes(in: [.init(group: a)]) == [a], "the first agent's check sees only its own")
        #expect(ClaudeProvider.processes(in: [.init(group: b)]) == [b])
        // The global check every run used before sees both, so one would fail the other.
        let global = ClaudeProvider.thresholdProcesses(executable: URL(filePath: "/bin/cat"))
        #expect(global.contains(a) && global.contains(b))
        try firstInput.fileHandleForWriting.close()
        first.waitUntilExit()
        #expect(ClaudeProvider.processes(in: [.init(group: a)]).isEmpty, "gone once it has ended")
        #expect(ClaudeProvider.processes(in: [.init(group: b)]) == [b])

        // A child stays in its parent's group after the parent has gone, and a descendant noted
        // at the stop is followed whatever its group.
        let (shell, _) = try standIn(["-c", "sleep 30 & echo $!; wait"], executable: "/bin/sh")
        let group = shell.processIdentifier
        var child: [pid_t] = []
        let deadline = Date().addingTimeInterval(5)
        while child.isEmpty, Date() < deadline {
            child = ClaudeProvider.processTree(group: group).filter { $0 != group }
            if child.isEmpty { usleep(20_000) }
        }
        #expect(child.count == 1)
        kill(group, SIGKILL)
        shell.waitUntilExit()
        #expect(ClaudeProvider.processTree(group: group) == child, "the child outlives its parent in the group")
        #expect(ClaudeProvider.processTree(group: 0, descendants: child) == child)
        for pid in child { kill(pid, SIGKILL) }
        let gone = Date().addingTimeInterval(5)
        while !ClaudeProvider.processTree(group: group).isEmpty, Date() < gone { usleep(20_000) }
        #expect(ClaudeProvider.processTree(group: group).isEmpty)
    }

    @Test("Sign-in status: only a Claude plan counts, and only four fields are kept")
    func authStatus() throws {
        let signedIn = Data(#"{"loggedIn":true,"authMethod":"claude.ai","subscriptionType":"pro","loginExpiresAt":"2027-01-01T00:00:00.000Z","email":"someone@example.com","orgName":"Org","orgId":"x"}"#.utf8)
        let status = try ClaudeCodeStep.AuthStatus.decode(signedIn)
        #expect(status == ClaudeCodeStep.AuthStatus(loggedIn: true, authMethod: "claude.ai", subscriptionType: "pro", loginExpiresAt: "2027-01-01T00:00:00.000Z"))
        #expect(status.onClaudePlan)
        #expect(Mirror(reflecting: status).children.map(\.label) == ["loggedIn", "authMethod", "subscriptionType", "loginExpiresAt"])

        let console = try ClaudeCodeStep.AuthStatus.decode(Data(#"{"loggedIn":true,"authMethod":"console"}"#.utf8))
        #expect(!console.onClaudePlan)
        let signedOut = try ClaudeCodeStep.AuthStatus.decode(Data(#"{"loggedIn":false}"#.utf8))
        #expect(!signedOut.onClaudePlan)
        // A login that's gone, such as an expired one, doesn't count even if the method is still named.
        let lapsed = try ClaudeCodeStep.AuthStatus.decode(Data(#"{"loggedIn":false,"authMethod":"claude.ai"}"#.utf8))
        #expect(!lapsed.onClaudePlan)
    }
}
