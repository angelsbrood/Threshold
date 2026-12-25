import Foundation
import Hummingbird
import HummingbirdCore
import Logging
import ServiceLifecycle

/// One listener: its application in a service group, so it can be shut down gracefully.
/// Cancelling Hummingbird's server works too, but it logs the cancellation as an error.
public struct EndpointServer: Sendable {
    let group: ServiceGroup
    let task: Task<Void, any Error>

    /// Listens on 127.0.0.1 at a port the system picks, and returns the port. With `socket`, it answers a WebSocket there too.
    public static func listen<Context: RequestContext>(_ router: Router<Context>, socket: EndpointSocket? = nil) async throws -> (Int, EndpointServer)
    where Context.Source == ApplicationRequestContextSource {
        let (ports, continuation) = AsyncStream<Int?>.makeStream()
        var logger = Logger(label: "MockShop")
        logger.logLevel = .warning
        let application = Application(
            router: router,
            server: socket.map { socket in HTTPServerBuilder { SocketOrHTTP(http: HTTP1Channel(responder: $0), socket: socket) } } ?? .http1(),
            configuration: .init(address: .hostname("127.0.0.1", port: 0)),
            onServerRunning: { channel in
                continuation.yield(channel.localAddress?.port)
                continuation.finish()
            },
            logger: logger
        )
        // No signals: whoever runs the endpoint decides when it stops.
        let group = ServiceGroup(configuration: .init(services: [application], logger: logger))
        let task = Task {
            // If the server fails before it runs, say so rather than wait for a port forever.
            defer { continuation.finish() }
            try await group.run()
        }
        var iterator = ports.makeAsyncIterator()
        guard let port = await iterator.next() ?? nil else {
            task.cancel()
            if case .failure(let error) = await task.result { throw error }
            throw EndpointError.notListening
        }
        return (port, EndpointServer(group: group, task: task))
    }

    /// Shuts the listeners down gracefully: open connections close once their requests are
    /// answered. Any still running after 3 s are cancelled.
    public static func stop(_ servers: [EndpointServer]) async {
        for server in servers { await server.group.triggerGracefulShutdown() }
        let fallback = Task {
            try await Task.sleep(for: .seconds(3))
            for server in servers { server.task.cancel() }
        }
        for server in servers { _ = await server.task.result }
        fallback.cancel()
    }
}

public enum EndpointError: Error, CustomStringConvertible {
    case notListening

    public var description: String {
        switch self {
        case .notListening: "the endpoint's listener didn't report a port"
        }
    }
}
