import Foundation
import MCP
@testable import Providers
import Testing

@Suite("The inert MCP server")
struct InertMCPServerTests {
    private func post(_ url: URL, _ body: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("2025-06-18", forHTTPHeaderField: "MCP-Protocol-Version")
        request.httpBody = Data(body.utf8)
        return request
    }

    @Test("It lists Threshold's tools, hands a call to the step without answering it, and stops promptly with the call in flight")
    func callInFlight() async throws {
        let server = try await InertMCPServer.start(tools: ToolSet.mcpTools)
        #expect(server.url.host == "127.0.0.1" && server.url.path.hasPrefix("/mcp-") && server.url.path.count == 5 + 32)

        let initialize = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"0"}}}"#
        _ = try await URLSession.shared.data(for: post(server.url, initialize))
        let (listed, _) = try await URLSession.shared.data(for: post(server.url, #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        for name in ToolSet.definitions.map(\.name) {
            #expect(String(decoding: listed, as: UTF8.self).contains(#""name":"\#(name)""#))
        }

        let url = server.url
        let request = post(url, #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"click","arguments":{"x":262,"y":268}}}"#)
        let inFlight = Task { try? await URLSession.shared.data(for: request) }
        var calls = server.calls.makeAsyncIterator()
        let call = await calls.next()
        #expect(call == ToolCall(name: "click", arguments: ["x": 262, "y": 268]))
        // Held, never answered. The handler parks just after handing the call over.
        let deadline = ContinuousClock.now + .seconds(2)
        while server.heldCalls == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(server.heldCalls == 1)

        let stopping = ContinuousClock.now
        await server.stop()
        let took = stopping.duration(to: .now)
        #expect(took < .milliseconds(500), "stop took \(took)")
        #expect(server.heldCalls == 0)
        _ = await inFlight.value
    }
}
