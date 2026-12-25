import Foundation
import MCP

/// A step's model request as Claude Code made it, read by code (milestone 9). Claude Code writes
/// each request's body into a folder of the step's own (`OTEL_LOG_RAW_API_BODIES=file:`, with no
/// telemetry and no exporter switched on), and the step takes it from there before the folder goes.
///
/// An allow list: Threshold's instructions, tools and message, word for word, today's date, and the
/// three fixed texts Claude Code adds of its own. Anything else is named by kind and ends the run.
/// `ClaudeStepModule` keeps the rest out before the request goes; this says, after it went, that it did.
enum ClaudeRequest {
    /// What Claude Code opens every system text with: its version, for billing, and one line on itself.
    private static let ownLine = "You are a Claude agent, built on Anthropic's Claude Agent SDK."
    private static var billing: Regex<Substring> { /x-anthropic-billing-header:(?: cc[a-z_]*=[A-Za-z0-9._\-]{1,40};)+/ }
    /// The date as it reaches Claude.
    private static var date: Regex<Substring> { /Today's date is \d{4}-\d{2}-\d{2}\./ }
    /// An empty tool Claude Code adds whenever there are any.
    private static var placeholder: NSDictionary {
        ["name": "DeferredToolPlaceholder", "description": "Reserved placeholder that keeps deferred tool loading active; never call this tool.",
         "input_schema": ["type": "object", "properties": [String: Any]()] as [String: Any], "defer_loading": true]
    }
    /// The request's settings, each with the names it may hold inside: numbers, yes or no, and one-word
    /// values (`isSetting`). An address, a path or a sentence fits none of them.
    private static let settings: [String: Set<String>] = [
        "model": [], "max_tokens": [], "stream": [], "betas": [], "thinking": ["type", "display", "budget_tokens"],
        "context_management": ["edits", "type", "keep"], "output_config": ["effort"],
    ]
    /// The mark that says how far the API may cache.
    private static let mark: Set<String> = ["type", "ttl", "scope"]

    /// What it may say of the request before, to the API and not to the model (Anthropic's cache
    /// diagnostics): that there was none, since every step is a session of its own.
    private static var noneBefore: NSDictionary { ["previous_message_id": NSNull()] }

    /// The kinds in `body` that Threshold didn't put there and doesn't allow, never their words.
    /// `lines` are the step's own stream-json lines.
    static func strangers(in body: Data, instructions: String, lines: [Data], tools: [Tool]) -> [String] {
        guard let request = object(body) else { return ["a request that couldn't be read"] }
        var strangers = request.keys.sorted().compactMap { field -> String? in
            switch field {
            case "system", "messages", "metadata": nil
            case "tools": request[field] is [[String: Any]] ? nil : "tools of another form"
            case "diagnostics": request[field] as? NSDictionary == noneBefore ? nil : "a field named diagnostics"
            default: settings[field].map { isSetting(request[field], names: $0) } == true ? nil : "a field named \(field)"
            }
        }

        // Who asks, to Anthropic and not to the model: the account's and this Mac's numbers, no name and no address.
        if let metadata = request["metadata"], !isNumbered(metadata) { strangers.append("a field of its metadata") }

        let system = blocks(request["system"])
        for block in system {
            guard let text = text(block) else { strangers.append("a system text of another form"); continue }
            if text != instructions, text != ownLine, text.wholeMatch(of: billing) == nil { strangers.append("a system text") }
        }
        if !system.contains(where: { text($0) == instructions }) { strangers.append("other instructions than the step's") }

        let own = lines.compactMap { object($0)?["message"] as? [String: Any] }.map { Self.message($0) }
        var arrived = Set<Int>()
        for message in request["messages"] as? [[String: Any]] ?? [] {
            for (field, value) in message where field != "role" && field != "content" && !(field == "output_config" && isSetting(value, names: settings[field] ?? [])) {
                strangers.append("a field of a message: \(field)")
            }
            if let index = own.firstIndex(of: Self.message(message)) { arrived.insert(index); continue }
            for block in blocks(message["content"]) where text(block)?.wholeMatch(of: date) == nil {
                strangers.append(text(block) == nil ? "a part of another form in the conversation" : "a text in the conversation")
            }
        }
        if arrived.count != own.count { strangers.append("another message than the step's") }

        let ours = tools.compactMap { tool -> NSDictionary? in
            guard let schema = try? JSONEncoder().encode(tool.inputSchema), let schema = object(schema) else { return nil }
            return ["name": "mcp__threshold__" + tool.name, "description": tool.description ?? "", "input_schema": schema]
        }
        for tool in request["tools"] as? [[String: Any]] ?? [] {
            let tool = without(tool)
            if !ours.contains(tool), tool != placeholder { strangers.append("a tool or words of its own in one: \(tool["name"] as? String ?? "unnamed")") }
        }
        return strangers.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// What `body` gave the model, to keep: its system text, messages and tools, each picture as its
    /// checksum. Not its `metadata`, which names the account and this Mac to Anthropic.
    static func kept(_ body: Data) -> String? {
        guard let request = object(body) else { return nil }
        func plain(_ value: Any) -> Any {
            if let list = value as? [Any] { return list.map(plain) }
            guard let object = value as? [String: Any] else { return value }
            if object["type"] as? String == "base64", let data = (object["data"] as? String).flatMap({ Data(base64Encoded: $0) }) {
                return ["type": "sha256", "media_type": object["media_type"] ?? "", "data": data.sha256]
            }
            return object.mapValues(plain)
        }
        let given = request.filter { ["model", "system", "messages", "tools", "output_config", "thinking"].contains($0.key) }
        return (try? JSONSerialization.data(withJSONObject: plain(given), options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) }
    }

    // MARK: - Its parts

    private static func object(_ data: Data) -> [String: Any]? { try? JSONSerialization.jsonObject(with: data) as? [String: Any] }

    /// A content's blocks: a plain string is one text.
    private static func blocks(_ content: Any?) -> [[String: Any]] {
        if let text = content as? String { return [["type": "text", "text": text]] }
        guard let content else { return [] }
        // A form nobody knows is still a block: it's counted, not passed over.
        return content as? [[String: Any]] ?? [["type": "unknown"]]
    }

    /// A text block's words; nil for any other block, or one that carries more than its words.
    private static func text(_ block: [String: Any]) -> String? {
        let block = without(block)
        return block.count == 2 && block["type"] as? String == "text" ? block["text"] as? String : nil
    }

    /// Without the mark that says how far the API may cache, when that's all the mark says.
    private static func without(_ block: [String: Any]) -> NSDictionary { block.filter { $0.key != "cache_control" || !isSetting($0.value, names: mark) } as NSDictionary }

    /// Numbers, yes or no, nothing, and one-word values, in lists and under `names` alone.
    private static func isSetting(_ value: Any?, names: Set<String>) -> Bool {
        switch value {
        case let text as String: text.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._\-]{0,63}/) != nil
        case is NSNumber, is NSNull: true
        case let list as [Any]: list.allSatisfy { isSetting($0, names: names) }
        case let object as [String: Any]: object.allSatisfy { names.contains($0.key) && isSetting($0.value, names: names) }
        default: false
        }
    }

    /// One `user_id`, that holds this Mac's, the account's and the session's numbers and no more.
    private static func isNumbered(_ metadata: Any) -> Bool {
        guard let metadata = metadata as? [String: Any], metadata.count == 1, let numbers = (metadata["user_id"] as? String).flatMap({ object(Data($0.utf8)) }) else { return false }
        return numbers.allSatisfy { ["device_id", "account_uuid", "session_id"].contains($0.key) && ($0.value as? String)?.wholeMatch(of: /[0-9a-f\-]{0,64}/) != nil }
    }

    private static func message(_ message: [String: Any]) -> NSArray {
        [message["role"] as? String ?? "", blocks(message["content"]).map(without)]
    }
}
