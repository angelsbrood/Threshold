import Foundation
import HTTPTypes
import Hummingbird
import Logging
import MCP
import NIOCore
import NIOFoundationCompat
import ServiceLifecycle
import Synchronization

/// Threshold's tool set, offered over MCP to one request-scoped provider process.
///
/// It's inert: it lists the tools and never answers a call. A `tools/call` is
/// handed to the step through `calls`, and the step stops the process. The
/// actions themselves run in the clean room, under the loop's control.
///
/// It listens on 127.0.0.1 only, at a random port and a random path that are
/// new for every step.
public final class InertMCPServer: Sendable {
    /// The server's address, for the provider's MCP configuration.
    public let url: URL
    /// Every `tools/call` that arrives, in order. None is ever answered.
    public let calls: AsyncStream<ToolCall>
    /// The tools it offers.
    let tools: [Tool]

    private let server: Server
    private let gate: Gate
    private let group: ServiceGroup
    private let application: Task<Void, any Error>

    private init(url: URL, calls: AsyncStream<ToolCall>, tools: [Tool], server: Server, gate: Gate, group: ServiceGroup, application: Task<Void, any Error>) {
        self.url = url
        self.calls = calls
        self.tools = tools
        self.server = server
        self.gate = gate
        self.group = group
        self.application = application
    }

    public static func start(name: String = "threshold", tools: [Tool]) async throws -> InertMCPServer {
        let (calls, callContinuation) = AsyncStream<ToolCall>.makeStream()
        let gate = Gate()

        let server = Server(
            name: name,
            version: "0.1.0",
            capabilities: .init(tools: .init(listChanged: false))
        )
        await server.withMethodHandler(ListTools.self) { _ in
            ListTools.Result(tools: tools)
        }
        await server.withMethodHandler(CallTool.self) { parameters in
            callContinuation.yield(ToolCall(name: parameters.name, arguments: parameters.arguments ?? [:]))
            // Never answered: the step stops the process. The call waits here until the
            // server stops, and then gets an error that nobody is left to read.
            await gate.wait()
            throw MCPError.internalError("a Threshold tool call is never answered")
        }
        let transport = StatelessHTTPServerTransport()
        try await server.start(transport: transport)

        let path = "/mcp-" + randomHex(bytes: 16)
        let router = Router()
        router.on(RouterPath(path), method: .post) { request, _ in
            try await respond(to: request, path: path, through: transport)
        }
        router.on(RouterPath(path), method: .get) { request, _ in
            try await respond(to: request, path: path, through: transport)
        }
        router.on(RouterPath(path), method: .delete) { request, _ in
            try await respond(to: request, path: path, through: transport)
        }

        let (ports, portContinuation) = AsyncStream<Int?>.makeStream()
        var logger = Logger(label: "Threshold.InertMCPServer")
        logger.logLevel = .warning
        let application = Application(
            router: router,
            configuration: .init(address: .hostname("127.0.0.1", port: 0)),
            onServerRunning: { channel in
                portContinuation.yield(channel.localAddress?.port)
                portContinuation.finish()
            },
            logger: logger
        )
        // No signals: the step decides when it stops.
        let group = ServiceGroup(configuration: .init(services: [application], logger: logger))
        let running = Task {
            // If the server fails before it runs, say so rather than wait for a port forever.
            defer { portContinuation.finish() }
            try await group.run()
        }

        var iterator = ports.makeAsyncIterator()
        guard let port = await iterator.next() ?? nil else {
            running.cancel()
            gate.open()
            await server.stop()
            throw InertMCPServerError.notListening
        }
        return InertMCPServer(
            url: URL(string: "http://127.0.0.1:\(port)\(path)")!,
            calls: calls,
            tools: tools,
            server: server,
            gate: gate,
            group: group,
            application: running
        )
    }

    /// Releases every unanswered call, so no handler is left waiting, and closes the
    /// transport, then shuts the HTTP server down gracefully. Anything still running
    /// after 1 s is cancelled.
    public func stop() async {
        gate.open()
        await server.stop()
        await group.triggerGracefulShutdown()
        let application = self.application
        let fallback = Task {
            try await Task.sleep(for: .seconds(1))
            application.cancel()
        }
        _ = await application.result
        fallback.cancel()
    }

    /// Tool calls held unanswered right now.
    var heldCalls: Int { gate.waiting }

    /// Where unanswered calls wait until the server stops.
    private final class Gate: Sendable {
        private let state = Mutex<(open: Bool, waiting: [CheckedContinuation<Void, Never>])>((false, []))

        func wait() async {
            await withCheckedContinuation { continuation in
                let resumeNow = state.withLock { state in
                    if state.open { return true }
                    state.waiting.append(continuation)
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        }

        var waiting: Int {
            state.withLock { $0.waiting.count }
        }

        func open() {
            let waiting = state.withLock { state in
                state.open = true
                defer { state.waiting = [] }
                return state.waiting
            }
            waiting.forEach { $0.resume() }
        }
    }

    private static func respond(to request: Request, path: String, through transport: StatelessHTTPServerTransport) async throws -> Response {
        var headers: [String: String] = [:]
        for field in request.headers {
            let name = field.name.canonicalName
            headers[name] = headers[name].map { "\($0), \(field.value)" } ?? field.value
        }
        let body = try await request.body.collect(upTo: 4 << 20)
        let answer = await transport.handleRequest(MCP.HTTPRequest(
            method: request.method.rawValue,
            headers: headers,
            body: Data(buffer: body),
            path: path
        ))
        var fields = HTTPFields()
        for (name, value) in answer.headers {
            if let name = HTTPField.Name(name) { fields[name] = value }
        }
        let bytes = answer.bodyData.map { ByteBuffer(data: $0) } ?? ByteBuffer()
        return Response(status: .init(code: answer.statusCode), headers: fields, body: .init(byteBuffer: bytes))
    }

    private static func randomHex(bytes count: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
    }
}

public enum InertMCPServerError: Error {
    case notListening
}
