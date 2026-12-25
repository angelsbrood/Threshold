import Foundation
import Hummingbird
import Logging
import MockEndpoint
import NIOEmbedded
import Synchronization

/// A kit site with no listener (milestone 7, B2): its router, logging middleware included,
/// answering requests in process. The self-check walks it so: hundreds of sites, one after
/// another or many at once, need no ports, and a request never waits on a socket. (Many
/// short-lived listeners walked at once through URLSession in one process left a request now
/// and then with no connection at all, until it timed out.)
public struct KitInProcess: Sendable {
    public let site: KitSite
    let transport: InProcess<EndpointContext>

    /// `spec`'s site, logging to `log`, ready to answer in process.
    public static func start(spec: KitSpec, log: URL, options: KitSite.Options = KitSite.Options()) throws -> KitInProcess {
        let state = try KitState(spec: spec, log: log, options: options)
        return KitInProcess(site: KitSite(spec: spec, state: state), transport: InProcess(host: spec.host, router: kitRouter(state)))
    }

    /// One request, as a browser at the site's host sends it.
    public func send(_ method: String, _ path: String, headers: [String: String], body: String?) async throws -> KitBrowser.Answer {
        try await transport.send(method, path, headers: headers, body: body)
    }

    /// A browser on this site.
    public func browser() -> KitBrowser { transport.browser() }
}

/// Any site's router answering in process, as `host`: the kit's sites, and in tests the
/// originals' (item B3), walked alike.
public struct InProcess<Context: RequestContext>: Sendable where Context.Source == ApplicationRequestContextSource {
    public let host: String
    let responder: RouterResponder<Context>
    let logger: Logger

    public init(host: String, router: Router<Context>) {
        self.host = host
        responder = router.buildResponder()
        var logger = Logger(label: "MockKit")
        logger.logLevel = .warning
        self.logger = logger
    }

    /// One request, as a browser at the host sends it, with its `Cookie`, `Content-Type` and `Upgrade`:
    /// the status, `Location` and `Set-Cookie`, and the page.
    public func send(_ method: String, _ path: String, headers: [String: String], body: String?) async throws -> KitBrowser.Answer {
        var fields = HTTPFields()
        if let cookie = headers["Cookie"] { fields[.cookie] = cookie }
        if let type = headers["Content-Type"] { fields[.contentType] = type }
        if let upgrade = headers["Upgrade"] { fields[.upgrade] = upgrade }
        let bytes = body.map { ByteBuffer(string: $0) } ?? ByteBuffer()
        if body != nil { fields[.contentLength] = String(bytes.readableBytes) }
        let request = Request(head: HTTPRequest(method: HTTPRequest.Method(method) ?? .get, scheme: "http", authority: host, path: path, headerFields: fields),
                              body: RequestBody(buffer: bytes))
        let context = Context(source: ApplicationRequestContextSource(channel: NIOAsyncTestingChannel(), logger: logger))
        let response = try await responder.respond(to: request, context: context)
        let collector = Collector()
        try await response.body.write(collector)
        var answer = KitBrowser.Answer(status: Int(response.status.code), headers: [:], body: collector.text)
        if let location = response.headers[.location] { answer.headers["Location"] = location }
        if let cookie = response.headers[.setCookie] { answer.headers["Set-Cookie"] = cookie }
        return answer
    }

    /// A browser on this host.
    public func browser() -> KitBrowser {
        KitBrowser { method, path, headers, body in try await send(method, path, headers: headers, body: body) }
    }
}

/// Collects a response's body.
private struct Collector: ResponseBodyWriter {
    let buffer = Box()

    final class Box: Sendable {
        let bytes = Mutex(ByteBuffer())
    }

    var text: String { buffer.bytes.withLock { String(buffer: $0) } }

    mutating func write(_ buffer: ByteBuffer) async throws {
        _ = self.buffer.bytes.withLock { $0.writeImmutableBuffer(buffer) }
    }

    consuming func finish(_ trailingHeaders: HTTPFields?) async throws {}
}
