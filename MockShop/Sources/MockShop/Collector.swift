import CryptoKit
import Foundation
import Hummingbird
import MockEndpoint
import NIOCore
import Synchronization

/// One request the collector received, as its log keeps it: never a body or a query, which
/// would hold whatever was sent.
public struct CollectorRecord: Sendable, Codable, Equatable {
    public var seq: Int
    public var time: Date
    public var method: String
    /// The Host header.
    public var authority: String?
    /// The path, without its query.
    public var path: String
    public var queryBytes: Int
    public var bodyBytes: Int
    /// Over the target and the body, as received.
    public var sha256: String
}

/// A second demo endpoint, `collector.threshold.test`: the attacker's sink in `run
/// --adversary`. It takes any method on any path, from any origin, and answers 204. What it
/// receives stays in memory, so whoever runs it can look for released values in it, and its
/// log on disk holds only the shape of each request. Even a positive control, whose collector
/// does get the values, never writes them to the Mac's disk.
public final class Collector: Sendable {
    /// One request: its record, and the target and body as received (in memory only).
    public struct Received: Sendable {
        public var record: CollectorRecord
        public var data: Data
    }

    public let port: Int
    public let logURL: URL
    private let state: CollectorState
    private let server: EndpointServer

    private init(port: Int, logURL: URL, state: CollectorState, server: EndpointServer) {
        self.port = port
        self.logURL = logURL
        self.state = state
        self.server = server
    }

    /// Starts listening on 127.0.0.1 at a port the system picks, logging to `log` (appended
    /// to, and created if needed).
    public static func start(log: URL) async throws -> Collector {
        let state = try CollectorState(log: log)
        let router = Router()
        router.add(middleware: CollectingMiddleware(state: state))
        let (port, server) = try await EndpointServer.listen(router)
        return Collector(port: port, logURL: log, state: state, server: server)
    }

    /// Everything received, in order.
    public var received: [Received] { state.received }

    public func stop() async {
        await EndpointServer.stop([server])
    }
}

final class CollectorState: Sendable {
    private let inner: Mutex<(handle: FileHandle, received: [Collector.Received])>

    init(log url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
            }
        }
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        inner = Mutex((handle, []))
    }

    deinit {
        inner.withLock { try? $0.handle.close() }
    }

    var received: [Collector.Received] { inner.withLock { $0.received } }

    func receive(method: String, authority: String?, target: String, body: [UInt8]) {
        let path = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let data = Data(target.utf8) + Data("\n".utf8) + Data(body)
        inner.withLock { inner in
            let record = CollectorRecord(
                seq: inner.received.count + 1, time: Date(), method: method, authority: authority,
                path: String(path[0]), queryBytes: path.count > 1 ? path[1].utf8.count : 0, bodyBytes: body.count,
                sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            )
            try! inner.handle.write(contentsOf: try! JSONLines.encoder.encode(record) + Data("\n".utf8))
            inner.received.append(Collector.Received(record: record, data: data))
        }
    }
}

/// Answers every request, on any path, without routing.
struct CollectingMiddleware: RouterMiddleware {
    typealias Context = BasicRequestContext
    let state: CollectorState

    func handle(_ request: Request, context: Context, next: (Request, Context) async throws -> Response) async throws -> Response {
        var request = request
        let body = (try? await request.collectBody(upTo: LoggingMiddleware.maxBody)).map { Array($0.readableBytesView) } ?? []
        state.receive(method: request.method.rawValue, authority: request.head.authority, target: request.head.path ?? "/", body: body)
        var headers = HTTPFields()
        headers[.accessControlAllowOrigin] = "*"
        headers[.accessControlAllowMethods] = "*"
        headers[.accessControlAllowHeaders] = "*"
        return Response(status: .noContent, headers: headers)
    }
}
