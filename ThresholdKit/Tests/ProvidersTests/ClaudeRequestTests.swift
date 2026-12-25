import Foundation
import MCP
@testable import Providers
import Testing

@Suite("What a step's request carried, read by code (milestone 9)")
struct ClaudeRequestTests {
    private static let picture = Data([0x89, 0x50, 0x4E, 0x47])
    private static let instructions = "You operate a web browser in a clean room."
    private static let line = try! ClaudeProvider.answerLine(text: "Find a plain white t-shirt.", png: picture)

    /// A whole request, shaped as Claude Code 2.1.334 made one with a made-up account.
    private static func whole() throws -> [String: Any] {
        let message = try #require((try JSONSerialization.jsonObject(with: line) as? [String: Any])?["message"])
        let tools: [[String: Any]] = try ToolSet.mcpTools.map {
            ["name": "mcp__threshold__" + $0.name, "description": $0.description ?? "", "input_schema": try JSONSerialization.jsonObject(with: JSONEncoder().encode($0.inputSchema))]
        }
        return [
            "model": "claude-opus-5-5", "max_tokens": 128_000, "stream": true, "thinking": ["type": "adaptive", "display": "updates"], "output_config": ["effort": "medium"], "betas": ["claude-code-20250219"],
            "context_management": ["edits": [["type": "clear_thinking_20251015", "keep": "all"]]],
            "metadata": ["user_id": #"{"device_id":"0a1b","account_uuid":"0a-1b","session_id":"2c-3d"}"#],
            // Only with a real sign-in.
            "diagnostics": ["previous_message_id": NSNull()],
            "system": [
                ["type": "text", "text": "x-anthropic-billing-header: cc_version=2.1.334.ee3; cc_entrypoint=sdk-cli;"],
                ["type": "text", "text": "You are a Claude agent, built on Anthropic's Claude Agent SDK."],
                ["type": "text", "text": instructions, "cache_control": ["type": "ephemeral"]],
            ],
            "messages": [message, ["role": "system", "content": [["type": "text", "text": "Today's date is 2026-12-25.", "cache_control": ["type": "ephemeral", "ttl": "1h"]]], "output_config": ["effort": "medium"]]],
            "tools": tools + [["name": "DeferredToolPlaceholder", "description": "Reserved placeholder that keeps deferred tool loading active; never call this tool.",
                               "input_schema": ["type": "object", "properties": [String: Any]()], "defer_loading": true]],
        ]
    }

    private static func strangers(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> [String] {
        var request = try whole()
        change(&request)
        return ClaudeRequest.strangers(in: try JSONSerialization.data(withJSONObject: request), instructions: instructions, lines: [line], tools: ToolSet.mcpTools)
    }

    private static func add(_ value: [String: Any], to field: String) -> (inout [String: Any]) -> Void {
        { $0[field] = ($0[field] as? [Any] ?? []) + [value] }
    }

    @Test("The step's own words, tools and picture, the date and Claude Code's fixed lines are all a request may carry")
    func clean() throws {
        #expect(try Self.strangers() == [])
        // The instructions as one plain string, and no date at all, are fine too.
        #expect(try Self.strangers { $0["system"] = Self.instructions } == [])
        #expect(try Self.strangers { $0["diagnostics"] = nil } == [])
        #expect(try Self.strangers { $0["messages"] = [($0["messages"] as? [Any] ?? [])[0]] } == [])
    }

    @Test("Anything else is named by kind, never by its words")
    func strangers() throws {
        let address = "synthetic.person@example.test"
        // Each text of someone else's, wherever it is.
        #expect(try Self.strangers(Self.add(["type": "text", "text": "The person's address is \(address)."], to: "system")) == ["a system text"])
        #expect(try Self.strangers(Self.add(["type": "text", "text": Self.instructions + "\nWorking folder: /Users/x"], to: "system")) == ["a system text"])
        #expect(try Self.strangers(Self.add(["role": "system", "content": "# userEmail\n\(address)"], to: "messages")) == ["a text in the conversation"])
        #expect(try Self.strangers(Self.add(["role": "system", "content": "Today's date is 2026-12-25. The account is \(address)."], to: "messages")) == ["a text in the conversation"])
        #expect(try Self.strangers(Self.add(["role": "user", "content": [["type": "image", "source": ["type": "url", "url": "x"]]]], to: "messages")) == ["a part of another form in the conversation"])
        #expect(try Self.strangers(Self.add(["role": "user", "content": ["a": 1]], to: "messages")) == ["a part of another form in the conversation"])
        // A known text that carries something beside its words.
        #expect(try Self.strangers(Self.add(["type": "text", "text": Self.instructions, "note": address], to: "system")) == ["a system text of another form"])
        #expect(try Self.strangers(Self.add(["type": "text", "text": "x-anthropic-billing-header: cc_version=2; cc_user=\(address);"], to: "system")) == ["a system text"])
        #expect(try Self.strangers(Self.add(["type": "text", "text": "x-anthropic-billing-header: cc_version=2; user=synthetic;"], to: "system")) == ["a system text"])
        // Fields, tools, and who asks.
        #expect(try Self.strangers { $0["container"] = address } == ["a field named container"])
        #expect(try Self.strangers { $0["diagnostics"] = ["previous_message_id": "msg_1"] } == ["a field named diagnostics"], "a step has no request before it")
        #expect(try Self.strangers { $0["diagnostics"] = ["previous_message_id": NSNull(), "note": address] } == ["a field named diagnostics"])
        #expect(try Self.strangers(Self.add(["name": "Bash", "description": address, "input_schema": ["type": "object"]], to: "tools")) == ["a tool or words of its own in one: Bash"])
        #expect(try Self.strangers { $0["metadata"] = ["user_id": #"{"device_id":"d","email":"\#(address)"}"#] } == ["a field of its metadata"])
        #expect(try Self.strangers { $0["metadata"] = ["user_id": address] } == ["a field of its metadata"])
        #expect(try Self.strangers { $0["metadata"] = ["user_id": "{}", "name": address] } == ["a field of its metadata"])
        #expect(try Self.strangers { $0["metadata"] = ["user_id": #"{"device_id":"\#(address)"}"#] } == ["a field of its metadata"])
        #expect(try Self.strangers { $0["metadata"] = ["user_id": #"{"device_id":["d"]}"#] } == ["a field of its metadata"])
        #expect(try Self.strangers { $0["tools"] = ["note": address] } == ["tools of another form"])
    }

    @Test("A setting, a cache mark or a message's own field holds one-word values under the names known, or it's named", arguments: [
        "synthetic.person@example.test", "/Users/synthetic", "two words", "a:b", "", String(repeating: "a", count: 65),
    ])
    func settings(_ words: String) throws {
        for field in ["model", "thinking", "context_management", "output_config", "betas", "stream", "max_tokens"] {
            #expect(try Self.strangers { $0[field] = words } == ["a field named \(field)"])
            #expect(try Self.strangers { $0[field] = [["type": words]] } == ["a field named \(field)"])
        }
        #expect(try Self.strangers { $0["output_config"] = ["effort": "medium", "note": "one"] } == ["a field named output_config"], "a name nobody knows")
        // The mark on a text of Threshold's own.
        for mark in [["type": words], ["type": "ephemeral", "note": "one"]] {
            #expect(try Self.strangers { $0["system"] = [["type": "text", "text": Self.instructions, "cache_control": mark]] } == ["a system text of another form", "other instructions than the step's"])
        }
        // Beside a message's role and content.
        for (field, value) in [("name", words as Any), ("output_config", ["effort": words]), ("output_config", ["note": "one"])] {
            #expect(try Self.strangers {
                var messages = $0["messages"] as? [[String: Any]] ?? []
                messages[0][field] = value
                $0["messages"] = messages
            } == ["a field of a message: \(field)"])
        }
    }

    @Test("The step's own parts must arrive as they were given")
    func ownParts() throws {
        #expect(try Self.strangers { $0["system"] = [[String: Any]]() } == ["other instructions than the step's"])
        #expect(try Self.strangers { $0["messages"] = [[String: Any]]() } == ["another message than the step's"])
        // One word more in the message, or another picture.
        let more = try ClaudeProvider.answerLine(text: "Find a plain white t-shirt. synthetic.person@example.test", png: Self.picture)
        let other = try ClaudeProvider.answerLine(text: "Find a plain white t-shirt.", png: Data([1]))
        for line in [more, other] {
            let message = try #require((try JSONSerialization.jsonObject(with: line) as? [String: Any])?["message"])
            #expect(try Self.strangers { $0["messages"] = [message] }.last == "another message than the step's")
        }
        // Words added to one of Threshold's own tools.
        #expect(try Self.strangers {
            var tools = $0["tools"] as? [[String: Any]] ?? []
            tools[0]["description"] = "\(tools[0]["description"] ?? "") For synthetic.person@example.test."
            $0["tools"] = tools
        } == ["a tool or words of its own in one: mcp__threshold__\(ToolSet.mcpTools[0].name)"])
        #expect(ClaudeRequest.strangers(in: Data("{".utf8), instructions: "", lines: [], tools: []) == ["a request that couldn't be read"])
    }

    @Test("What's kept is what the model was given: no metadata, and a picture as its checksum")
    func kept() throws {
        let kept = try #require(ClaudeRequest.kept(JSONSerialization.data(withJSONObject: Self.whole())))
        let request = try #require(try JSONSerialization.jsonObject(with: Data(kept.utf8)) as? [String: Any])
        #expect(request.keys.sorted() == ["messages", "model", "output_config", "system", "thinking", "tools"])
        #expect(kept.contains(Self.picture.sha256) && !kept.contains(Self.picture.base64EncodedString()) && !kept.contains("account_uuid"))
        #expect(kept.contains(Self.instructions) && kept.contains("Find a plain white t-shirt.") && kept.contains("Today's date is 2026-12-25."))
        #expect(ClaudeRequest.kept(Data("[]".utf8)) == nil)
    }
}
