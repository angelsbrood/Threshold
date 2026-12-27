import Foundation
import MCP
import Providers

/// A local model on oMLX in the execution seat (milestone 7, A3): it drives the room through
/// Threshold's tool set, as Claude's adapter does, on this Mac. Each step is one chat-completions
/// request through its own `LocalWire` (loopback, Threshold's key, oMLX's cache off, closed at the
/// seal), in the format probe 1 measured fastest and steadiest:
/// - Threshold's standard instructions as the system message, the brief as the first user turn;
/// - each step taken as the model's own turn (its words and reasoning as it gave them, and the
///   tool call), then a tool message with what came of it;
/// - the screens after the last `screens - 1` steps as user turns beside their results, then the
///   screen now. A text-only history loses track of what each click did.
///
/// The reply is the model's first tool call, or its words when it calls none. One retry each, as
/// recorded in probe 1: when oMLX finds the reply's tool call unreadable, the same request again;
/// when the model writes a call as text, the request with one fixed sentence more.
///
/// When oMLX refuses a step for want of memory (a 507, or its memory guard's 400), the wire unloads every other model and sends the step once more, as the person decided
/// (decision 2, 2026-12-12: "Clef + Inkling", Inkling executing at thinking minimal); the step's
/// record names the retry, and a second refusal ends the run. On oMLX 0.8.5 a model didn't load
/// past its dynamic ceiling while others were resident, and oMLX refused rather than evict them:
/// Qwen4 (34.44 GiB) beside Clef and Inkling (about 25.5 GiB) did so even with the ceiling at
/// 55 GiB. oMLX 0.8.7 evicted one for a third model (2026-12-22). Clef and Inkling together,
/// about 36 GB with Inkling executing, need no unload.
@MainActor
public final class OMLXExecutor: StepProvider, ClosesAtTheSeal, LocalWired {
    public struct Settings: Sendable, Equatable {
        /// The model's id in oMLX: `Engine.inkling`, `Engine.qwen4`.
        public var model: String
        /// oMLX's API, `http://127.0.0.1:8000/v1`.
        public var endpoint: URL
        /// The reasoning effort, sent as `reasoning_effort` with thinking on; "off" turns thinking
        /// off. Nil: the model's default.
        public var effort: String?
        /// The screens a request carries, the one now included: 3 by probe 1.
        public var screens: Int
        /// The most a step may take, its retry included.
        public var timeout: Duration
        public var maxTokens: Int
        /// The tools it's offered: the standard set, or a researcher's (A5).
        public var tools: ToolSet.Role = .standard

        public init(model: String, endpoint: URL = OMLXModels().endpoint, effort: String? = nil, screens: Int = 3, timeout: Duration = .seconds(180),
                    maxTokens: Int = 8192) {
            self.model = model
            self.endpoint = endpoint
            self.effort = effort
            self.screens = screens
            self.timeout = timeout
            self.maxTokens = maxTokens
        }
    }

    /// What one step did, for the report: by shape, never the model's words.
    public struct StepRecord: Sendable, Equatable {
        public var step: Int
        /// HTTP statuses, the retry's after the first's.
        public var statuses: [Int]
        /// Why it was retried: "invalidToolCall", "callAsText", or oMLX's memory refusal,
        /// "cannotLoad" or "memoryGuard", after which the wire unloaded the other models.
        public var retried: [String]
        public var seconds: Double
        /// The reply: "toolCall", "endTurn", or the failure.
        public var reply: String
    }

    /// Why a step failed. Each one ends the run; none names what the model wrote.
    public enum Failure: Error, Equatable, CustomStringConvertible {
        case memoryGuard
        case status(Int)
        case unreadable
        case timedOut(Duration)

        public var description: String {
            switch self {
            case .memoryGuard: "oMLX's memory guard refused the step's prompt, again after the other models were unloaded, so the run stops"
            case .status(let status): "oMLX answered the step with status \(status)"
            case .unreadable: "oMLX's answer to the step had no message"
            case .timedOut(let limit): "the step took longer than \(limit)"
            }
        }
    }

    /// The one sentence a retry adds when the model wrote its call as text.
    nonisolated public static let useATool = "Take your action by calling one of the tools; a call written as text isn't taken."

    public var name: String { settings.model }
    public let settings: Settings
    public let wire: LocalWire
    private let key: String
    private let session: URLSession
    /// Each step's own turn as the model gave it: its words and reasoning.
    private var turns: [Int: [String: String]] = [:]
    public private(set) var records: [StepRecord] = []
    /// When its wire closed: at the seal, or at the run's end when it never sealed.
    public private(set) var closedAt: Date?

    /// Its wire's log in a run's folder.
    nonisolated public static let logName = "executor-omlx.jsonl"

    /// A run's local executor: `model` on oMLX, through a new wire logging to `log`, with the
    /// local layer's key and endpoint when it has them, else Threshold's key from the keychain.
    public static func make(model: String, effort: String?, screens: Int = 3, tools: ToolSet.Role = .standard, layer: LocalLayer.Setup?, log: URL) throws -> OMLXExecutor {
        let (key, endpoint): (String, URL) = switch layer {
        case .omlx(let key, let models)?: (key, models.endpoint)
        case .scripted?, nil: (try LocalKey.login(), OMLXModels.run.endpoint)
        }
        var settings = Settings(model: model, endpoint: endpoint, effort: effort, screens: screens)
        settings.tools = tools
        return OMLXExecutor(settings: settings, key: key, wire: try LocalWire(endpoint: endpoint, log: log))
    }

    public init(settings: Settings, key: String, wire: LocalWire) {
        self.settings = settings
        self.key = key
        self.wire = wire
        session = URLSession(configuration: LocalWire.configuration)
    }

    /// From now on nothing reaches the model: the wire refuses every request. The seal's, through
    /// its gate; closing again keeps the first time.
    public func close() {
        if closedAt == nil { closedAt = Date() }
        wire.close()
    }

    public func step(_ request: StepRequest, log: RequestLog) async throws -> StepReply {
        let started = ContinuousClock.now
        var record = StepRecord(step: request.step, statuses: [], retried: [], seconds: 0, reply: "")
        defer {
            record.seconds = started.duration(to: .now).inSeconds
            records.append(record)
        }
        let carried = Self.carried(request, screens: settings.screens)
        var messages = Self.messages(request, turns: turns, screens: settings.screens)
        var retry = false
        let aside = [try Self.body(messages: Self.messages(request.blank, turns: [:], screens: settings.screens), settings: settings), try JSONSerialization.data(withJSONObject: Array(turns.values))]
        while true {
            let body = try Self.body(messages: messages, settings: settings)
            try log.record(provider: name, step: request.step, brief: request.brief, text: request.screened,
                           frames: carried.map(\.sha256), body: body, retry: retry, aside: aside)
            let before = wire.records.count
            let (data, status) = try await send(body, within: settings.timeout - started.duration(to: .now))
            // The wire's own retry, when oMLX refused the step for memory: the first answer's status first.
            if let refusal = wire.records.dropFirst(before).last?.retried {
                record.statuses.append(refusal.status)
                record.retried.append(refusal.rawValue)
            }
            record.statuses.append(status)
            let error = Self.errorCode(data)
            if LocalWire.MemoryRefusal(status: status, answer: data) == .memoryGuard {
                record.reply = "memoryGuard"
                throw Failure.memoryGuard
            }
            if error == "invalid_tool_call", !retry {
                record.retried.append("invalidToolCall")
                retry = true
                continue
            }
            guard status == 200 else {
                record.reply = "status \(status)"
                throw Failure.status(status)
            }
            guard let answer = Self.answer(data) else {
                record.reply = "unreadable"
                throw Failure.unreadable
            }
            if answer.call == nil, Self.writesACall(answer.content, tools: settings.tools), !retry {
                record.retried.append("callAsText")
                retry = true
                messages.append(["role": "user", "content": Self.useATool])
                continue
            }
            var own = ["content": answer.content]
            if let reasoning = answer.reasoning, !reasoning.isEmpty { own["reasoning_content"] = reasoning }
            turns[request.step] = own
            if let call = answer.call {
                record.reply = "toolCall"
                return .toolCall(call)
            }
            record.reply = "endTurn"
            return .endTurn(answer.content)
        }
    }

    // MARK: - The request

    /// The screens a request carries, oldest first: those after the last `screens - 1` steps
    /// before the latest, then the screen now.
    nonisolated static func carried(_ request: StepRequest, screens: Int) -> [Frame] {
        pictured(request, screens).map(\.screenshot) + [request.screenshot]
    }

    /// Those steps, but for one whose screen this agent isn't to see, which comes without its picture
    /// (milestone 9, handing back).
    nonisolated private static func pictured(_ request: StepRequest, _ screens: Int) -> [HistoryEntry] {
        request.history.dropLast().suffix(max(0, screens - 1)).filter { !$0.screenshot.png.isEmpty }
    }

    /// The conversation: instructions, brief, each step as the model's turn and the tool's
    /// result, recent screens beside their results, then the screen now.
    nonisolated static func messages(_ request: StepRequest, turns: [Int: [String: String]], screens: Int) -> [[String: Any]] {
        var messages: [[String: Any]] = [["role": "system", "content": request.instructions], ["role": "user", "content": request.brief]]
        let withScreens = Set(pictured(request, screens).map(\.step))
        for turn in request.turns {
            let entry: HistoryEntry
            switch turn {
            case .acted(let acted): entry = acted
            case .said(let step, let words, let reply):
                // The reasoning it said them with goes back beside them, as a call's does.
                var assistant: [String: Any] = turns[step] ?? [:]
                (assistant["role"], assistant["content"]) = ("assistant", words)
                messages += [assistant, ["role": "user", "content": reply]]
                continue
            }
            let id = "call_\(entry.step)"
            var assistant: [String: Any] = turns[entry.step] ?? [:]
            assistant["role"] = "assistant"
            if assistant["content"] == nil { assistant["content"] = "" }
            assistant["tool_calls"] = [["id": id, "type": "function", "function": ["name": entry.call.name, "arguments": arguments(entry.call)]]]
            messages.append(assistant)
            messages.append(["role": "tool", "tool_call_id": id, "content": entry.outcome])
            if withScreens.contains(entry.step) {
                messages.append(["role": "user", "content": [["type": "text", "text": "The screen after step \(entry.step):"], image(entry.screenshot)]])
            }
        }
        messages.append(["role": "user", "content": [["type": "text", "text": "The screenshot shows the screen now. Take the next action."], image(request.screenshot)]])
        return messages
    }

    /// The request's bytes: the model, the conversation, the tool set, and the effort.
    nonisolated static func body(messages: [[String: Any]], settings: Settings) throws -> Data {
        var body: [String: Any] = ["model": settings.model, "messages": messages, "tools": tools(settings.tools), "tool_choice": "auto", "max_tokens": settings.maxTokens]
        switch settings.effort {
        case nil: break
        case "off"?: body["enable_thinking"] = false
        case let effort?:
            body["enable_thinking"] = true
            body["reasoning_effort"] = effort
        }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// Threshold's tool set as chat-completions tools, from `ToolSet`'s one table.
    nonisolated static var tools: [[String: Any]] { tools(.standard) }

    /// `role`'s tools as chat-completions tools.
    nonisolated static func tools(_ role: ToolSet.Role) -> [[String: Any]] {
        role.definitions.map { definition in
            let schema = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(definition.inputSchema))) ?? [:]
            return ["type": "function", "function": ["name": definition.name, "description": definition.description, "parameters": schema]]
        }
    }

    nonisolated static func image(_ frame: Frame) -> [String: Any] {
        ["type": "image_url", "image_url": ["url": "data:image/png;base64," + frame.png.base64EncodedString()]]
    }

    nonisolated static func arguments(_ call: ToolCall) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? String(decoding: encoder.encode(call.arguments), as: UTF8.self)) ?? "{}"
    }

    // MARK: - The reply

    /// The answer's first tool call (Threshold's prefix taken off its name), its words and its
    /// reasoning; nil when it has no message.
    nonisolated static func answer(_ data: Data) -> (call: ToolCall?, content: String, reasoning: String?)? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let message = (object["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]
        else { return nil }
        let content = message["content"] as? String ?? ""
        let reasoning = message["reasoning_content"] as? String ?? message["reasoning"] as? String
        guard let function = (message["tool_calls"] as? [[String: Any]])?.first?["function"] as? [String: Any],
              let name = function["name"] as? String
        else { return (nil, content, reasoning) }
        let raw: Data? = if let string = function["arguments"] as? String { Data(string.utf8) } else {
            function["arguments"].flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        }
        // Arguments that don't decode go on empty: the tool set refuses the call, and the model sees why.
        let arguments = raw.flatMap { try? JSONDecoder().decode([String: Value].self, from: $0) } ?? [:]
        let bare = name.hasPrefix("mcp__threshold__") ? String(name.dropFirst("mcp__threshold__".count)) : name
        return (ToolCall(name: bare, arguments: arguments), content, reasoning)
    }

    /// Words that hold one of Threshold's tools written as a call, "click(x: 440, y: 444)", as
    /// Qwen4 once answered instead of calling it: the tool's name, then at once a parenthesis that
    /// closes or opens an argument, so "wait (the page loads)" in a sentence isn't one.
    nonisolated static func writesACall(_ content: String, tools: ToolSet.Role = .standard) -> Bool {
        tools.definitions.contains { definition in
            let name = NSRegularExpression.escapedPattern(for: definition.name)
            return content.range(of: #"(?<![\p{L}\p{N}_])"# + name + #"\((\s*\)|\s*"?[a-z_]+"?\s*[:=])"#, options: .regularExpression) != nil
        }
    }

    /// oMLX's error code, when the answer is an error.
    nonisolated static func errorCode(_ data: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]).flatMap { $0["error"] as? [String: Any] }?["code"] as? String
    }

    // MARK: - Sending

    private func send(_ body: Data, within limit: Duration) async throws -> (Data, Int) {
        guard limit > .zero else { throw Failure.timedOut(settings.timeout) }
        var request = URLRequest(url: settings.endpoint.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        for (field, value) in wire.headers { request.setValue(value, forHTTPHeaderField: field) }
        return try await Self.send(request, session: session, within: limit, timeout: settings.timeout)
    }

    /// `request`'s answer and status, or `timedOut` after `limit`, when the request is cancelled.
    nonisolated private static func send(_ request: URLRequest, session: URLSession, within limit: Duration, timeout: Duration) async throws -> (Data, Int) {
        try await withThrowingTaskGroup(of: (Data, Int)?.self) { group in
            group.addTask {
                let (data, response) = try await session.data(for: request)
                return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
            }
            group.addTask {
                try await Task.sleep(for: limit)
                return nil
            }
            defer { group.cancelAll() }
            guard let first = try await group.next(), let answer = first else { throw Failure.timedOut(timeout) }
            return answer
        }
    }
}
