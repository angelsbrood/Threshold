// Milestone 1 probes 9–12: one request-scoped Claude Code step against an inert
// MCP server. Diagnostics only. They're removed when the milestone lands.

import ArgumentParser
import Foundation
import MCP
import Providers

extension Probe {
    struct Claude: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Run one Claude Code step against an inert MCP server, and report what happened."
        )

        enum Route: String, ExpressibleByArgument {
            /// The history as text, with the screenshot as an image, in one user message (documented input).
            case documented
            /// The history as assistant tool_use and user tool_result frames (undocumented, as Hermes does it).
            case replay
        }

        @Option(help: "The task, or the whole message for a step with no history.") var prompt: String
        @Option(help: "A screenshot (PNG) taken at the previous step.") var image: String?
        @Option(help: "How the history is carried when --image is given.") var route: Route = .documented
        @Option(help: "Directory for the events, stderr and report.") var out: String
        @Option(help: "Claude Code executable.") var claude: String = NSHomeDirectory() + "/.local/bin/claude"
        @Option(help: "Threshold's Claude Code configuration directory.")
        var configDir: String = ThresholdPaths.root.appending(path: "claude-config").path
        @Option(help: "Model.") var model: String = "claude-opus-5-5"
        @Option(help: "Seconds the step may take.") var timeout: Int = 180
        @Flag(help: "Write Claude Code's debug log into --out (local only).") var debug = false

        func validate() throws {
            if route == .replay, image == nil {
                throw ValidationError("--route replay needs --image: the history it replays is a screenshot step.")
            }
        }

        func run() async throws {
            try await claudeProbe(self)
        }
    }
}

private let systemPrompt = """
    You operate a web browser in a clean room, one action at a time, using only the threshold tools. \
    The screen is 1280×800 pixels, and coordinates are in screenshot pixels. \
    Take exactly one action per turn. If no action is needed, reply in one short sentence.
    """

/// The probe subset of Threshold's tool set.
private let probeTools: [Tool] = [
    Tool(
        name: "screenshot",
        description: "Take a screenshot of the browser (1280×800).",
        inputSchema: .object(["type": "object", "properties": .object([:])])
    ),
    Tool(
        name: "click",
        description: "Click at a point on the screen, in screenshot pixels.",
        inputSchema: .object([
            "type": "object",
            "properties": .object(["x": .object(["type": "integer"]), "y": .object(["type": "integer"])]),
            "required": .array(["x", "y"]),
        ])
    ),
    Tool(
        name: "type",
        description: "Type text into the focused element.",
        inputSchema: .object([
            "type": "object",
            "properties": .object(["text": .object(["type": "string"])]),
            "required": .array(["text"]),
        ])
    ),
]

private func claudeProbe(_ options: Probe.Claude) async throws {
    let out = URL(filePath: options.out)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let executable = URL(filePath: options.claude).resolvingSymlinksInPath()
    report("claude: \(executable.path)")

    let server = try await InertMCPServer.start(tools: probeTools)
    report("inert MCP server at 127.0.0.1:\(server.url.port ?? 0) with a random path")

    let batches = try inputBatches(options)
    try batches.flatMap { $0 }.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
        .write(to: out.appending(path: "input.jsonl"), atomically: true, encoding: .utf8)
    let started = ContinuousClock.now
    let step = try await ClaudeCodeStep.run(
        .init(
            executable: executable,
            configDirectory: URL(filePath: options.configDir),
            model: options.model,
            systemPrompt: systemPrompt,
            timeout: .seconds(options.timeout),
            debugFile: options.debug ? out.appending(path: "claude-debug.log") : nil
        ),
        server: server,
        batches: batches
    )
    let took = started.duration(to: .now)
    await server.stop()

    try step.events.joined(separator: "\n").write(to: out.appending(path: "events.jsonl"), atomically: true, encoding: .utf8)
    try step.standardError.write(to: out.appending(path: "stderr.txt"), atomically: true, encoding: .utf8)

    var lines: [String] = []
    lines.append("ending: \(step.ending)")
    lines.append("took: \(took)")
    lines.append("exit: \(step.terminatedBySignal ? "signal" : "status") \(step.terminationStatus)")
    lines.append("descendants at stop: \(step.descendants), survivors: \(step.survivors)")
    let events = step.events.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    lines.append("events: " + events.map { [$0["type"], $0["subtype"]].compactMap { $0 as? String }.joined(separator: "/") }.joined(separator: ", "))
    if let initEvent = events.first(where: { $0["type"] as? String == "system" && $0["subtype"] as? String == "init" }) {
        lines.append("init keys: \(initEvent.keys.sorted())")
        for key in ["model", "apiKeySource", "permissionMode", "claude_code_version", "output_style", "tools", "mcp_servers", "slash_commands", "agents", "skills", "plugins", "cwd"] {
            if let value = initEvent[key] { lines.append("init \(key): \(compact(value))") }
        }
    }
    for event in events where event["type"] as? String == "rate_limit_event" {
        lines.append("rate limit: \(compact(event["rate_limit_info"] ?? [:]))")
    }
    let assistantIndices = events.indices.filter { events[$0]["type"] as? String == "assistant" }
    lines.append("assistant messages: \(assistantIndices.count)")
    for index in assistantIndices {
        let content = (events[index]["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        for block in content {
            switch block["type"] as? String {
            case "text": lines.append("  text: \(block["text"] as? String ?? "")")
            case "tool_use": lines.append("  tool_use: \(block["name"] as? String ?? "") \(compact(block["input"] ?? [:]))")
            case let other: lines.append("  \(other ?? "?") block")
            }
        }
    }
    if let last = assistantIndices.last {
        lines.append("after the last assistant message: " + events[(last + 1)...].map { [$0["type"], $0["subtype"]].compactMap { $0 as? String }.joined(separator: "/") }.joined(separator: ", "))
    }
    for event in events where event["type"] as? String == "result" {
        let keys = ["subtype", "is_error", "num_turns", "duration_ms", "duration_api_ms", "total_cost_usd", "stop_reason", "result"]
        lines.append("result: " + keys.compactMap { key in event[key].map { "\(key)=\(compact($0))" } }.joined(separator: " "))
        if let usage = event["usage"] { lines.append("result usage: \(compact(usage))") }
        if let usage = event["modelUsage"] { lines.append("result modelUsage: \(compact(usage))") }
    }
    if !step.standardError.isEmpty { lines.append("stderr: \(step.standardError.prefix(2000))") }
    let summary = lines.joined(separator: "\n")
    try summary.write(to: out.appending(path: "report.txt"), atomically: true, encoding: .utf8)
    report(summary)
}

/// The stream-json input. The documented route sends one user message; the replay
/// route sends the task without starting a turn, then the screenshot step as an
/// assistant tool_use and a user tool_result, which starts the turn.
private func inputBatches(_ options: Probe.Claude) throws -> [[Data]] {
    func frame(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }
    func user(_ content: [[String: Any]], query: Bool = true) -> [String: Any] {
        var message: [String: Any] = [
            "type": "user",
            "message": ["role": "user", "content": content],
            "parent_tool_use_id": NSNull(),
        ]
        if !query { message["shouldQuery"] = false }
        return message
    }
    let text: [String: Any] = ["type": "text", "text": options.prompt]
    guard let path = options.image else {
        return [[try frame(user([text]))]]
    }
    let image: [String: Any] = [
        "type": "image",
        "source": ["type": "base64", "media_type": "image/png", "data": try Data(contentsOf: URL(filePath: path)).base64EncodedString()],
    ]
    switch options.route {
    case .documented:
        let history: [String: Any] = ["type": "text", "text": "Step 1: you took a screenshot. Here it is, as the screen looks now. Take the next action."]
        return [[try frame(user([text, history, image]))]]
    case .replay:
        let id = "toolu_threshold_probe_1"
        let toolUse: [String: Any] = [
            "type": "assistant",
            "message": ["role": "assistant", "content": [["type": "tool_use", "id": id, "name": "mcp__threshold__screenshot", "input": [String: Any]()]]],
            "parent_tool_use_id": NSNull(),
        ]
        let toolResult = user([["type": "tool_result", "tool_use_id": id, "content": [image]]])
        return [[try frame(user([text], query: false))], [try frame(toolUse), try frame(toolResult)]]
    }
}

private func compact(_ value: Any) -> String {
    guard JSONSerialization.isValidJSONObject(value) || value is String || value is NSNumber else { return "\(value)" }
    if let string = value as? String { return string }
    if let number = value as? NSNumber { return number.stringValue }
    return (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]))
        .map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
}
