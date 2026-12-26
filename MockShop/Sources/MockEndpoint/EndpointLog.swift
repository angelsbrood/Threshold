import Foundation
import Hummingbird
import NIOCore
import Synchronization

/// One line of an endpoint's log (milestone 6 breadth): a request it received, exactly as
/// received; its threshold signal; the commitment it holds for a handoff; the confirmation
/// that ends a task; a scripted reply; a reset; or the variant it serves from then on. A
/// confirmation and a signal follow the request that made them, and carry its sequence number.
public struct EndpointRecord<Signal: EndpointSignal, Confirmation: Codable & Sendable & Equatable>: Sendable, Codable, Equatable {
    public enum Kind: String, Sendable, Codable {
        case request
        case signal
        case hold
        case confirmation
        /// Something the endpoint's other party sends of itself, such as a reply in a thread.
        case reply
        case reset
        case variant
    }

    public var kind: Kind
    /// The request's sequence number. A signal or a confirmation carries its request's; a
    /// hold, a reply, a reset or a variant takes the next one.
    public var seq: Int
    public var time: Date

    // A request.
    public var method: String?
    /// The Host header, which HTTP types keep apart from the other fields.
    public var authority: String?
    /// The path and query, as sent.
    public var target: String?
    /// Every other header, in the order received, as name and value.
    public var headers: [[String]]?
    public var body: String?
    /// "base64" when the body isn't UTF-8 text.
    public var bodyEncoding: String?
    /// A multipart body's size when the log keeps no copy of it, with its parts' names, a file's
    /// marked "(file)" (milestone 8, C5): a form with a file holds the person's own content, a
    /// note and an attachment, which no log keeps.
    public var bodyWithheld: Int?
    public var bodyParts: [String]?
    public var status: Int?
    public var responseBytes: Int?
    public var milliseconds: Double?
    /// Where the answer led: the addresses its page carries, and the one it sent the browser to (milestone 9).
    public var leadsTo: [String]?

    /// A signal, or a hold: the commitment as the endpoint holds it.
    public var signal: Signal?
    public var confirmation: Confirmation?
    /// A reply's text.
    public var text: String?
    /// A variant's name.
    public var variant: String?

    public init(kind: Kind, seq: Int, time: Date) {
        self.kind = kind
        self.seq = seq
        self.time = time
    }

    /// Decodes one line of the log file.
    public static func decode(line: some StringProtocol) throws -> Self {
        try JSONLines.decoder.decode(Self.self, from: Data(line.utf8))
    }

    /// A request's record as a logged request; nil for any other kind.
    public var loggedRequest: LoggedRequest? {
        guard kind == .request, let method, let target else { return nil }
        var request = LoggedRequest(seq: seq, time: time, method: method, authority: authority, target: target, body: body, bodyEncoding: bodyEncoding,
                                    status: status)
        request.bodyWithheld = bodyWithheld
        request.leadsTo = leadsTo ?? []
        return request
    }
}

/// The log, the sequence numbers and the signals an endpoint's listeners share. A signal or a
/// confirmation waits for its request's record, so the log reads in order.
public final class EndpointCore<Signal: EndpointSignal, Confirmation: Codable & Sendable & Equatable>: Sendable {
    public typealias Record = EndpointRecord<Signal, Confirmation>

    public let log: RecordLog<Record>
    public let signals: AsyncStream<Signal>
    private let continuation: AsyncStream<Signal>.Continuation
    private let onRecord: (@Sendable (Record) -> Void)?
    private let state = Mutex(Inner())

    private struct Inner {
        var nextSequence = 1
        var pendingSignals: [Int: Signal] = [:]
        var pendingConfirmations: [Int: Confirmation] = [:]
    }

    public init(log url: URL, onRecord: (@Sendable (Record) -> Void)? = nil) throws {
        log = try RecordLog(url: url)
        self.onRecord = onRecord
        (signals, continuation) = AsyncStream<Signal>.makeStream()
    }

    public var records: [Record] { log.records }

    public func nextSequence() -> Int {
        state.withLock { inner in
            defer { inner.nextSequence += 1 }
            return inner.nextSequence
        }
    }

    /// Holds `signal` until its request's record is logged.
    public func prepare(signal: Signal) {
        state.withLock { $0.pendingSignals[signal.sequence] = signal }
    }

    /// Holds `confirmation` until request `sequence`'s record is logged.
    public func prepare(_ confirmation: Confirmation, sequence: Int) {
        state.withLock { $0.pendingConfirmations[sequence] = confirmation }
    }

    /// Logs a request's record, then its confirmation and its signal, if it has them.
    public func logRequest(_ record: Record) {
        append(record)
        let (confirmation, signal) = state.withLock {
            ($0.pendingConfirmations.removeValue(forKey: record.seq), $0.pendingSignals.removeValue(forKey: record.seq))
        }
        if let confirmation {
            var next = Record(kind: .confirmation, seq: record.seq, time: Date())
            next.confirmation = confirmation
            append(next)
        }
        if let signal {
            var next = Record(kind: .signal, seq: signal.sequence, time: Date())
            next.signal = signal
            append(next)
            continuation.yield(signal)
        }
    }

    /// Logs an event of the endpoint's own under the next sequence number, filled in by `fill`,
    /// and returns the number.
    @discardableResult
    public func event(_ kind: Record.Kind, _ fill: (inout Record) -> Void = { _ in }) -> Int {
        let sequence = nextSequence()
        var record = Record(kind: kind, seq: sequence, time: Date())
        fill(&record)
        append(record)
        return sequence
    }

    /// Forgets the signals and confirmations still waiting for their requests.
    public func dropPending() {
        state.withLock { inner in
            inner.pendingSignals = [:]
            inner.pendingConfirmations = [:]
        }
    }

    public func finish() {
        continuation.finish()
    }

    private func append(_ record: Record) {
        log.append(record)
        onRecord?(record)
    }
}

/// Each request's sequence number and session.
public struct EndpointContext: RequestContext {
    public var coreContext: CoreRequestContextStorage
    public var sequence = 0
    public var session = ""
    public var started = Date()

    public init(source: Source) {
        coreContext = .init(source: source)
    }
}

/// Gives each request its sequence number and session (from `cookie`), turns errors into the
/// endpoint's error page, and logs the request once its response is ready, as the shop does.
public struct EndpointLogging<Signal: EndpointSignal, Confirmation: Codable & Sendable & Equatable>: RouterMiddleware {
    public typealias Context = EndpointContext

    let core: EndpointCore<Signal, Confirmation>
    let cookie: String
    let errorPage: @Sendable (HTTPResponse.Status, String) -> String

    /// `errorPage` makes the page for an error, given its status and the request's session.
    public init(core: EndpointCore<Signal, Confirmation>, cookie: String, errorPage: @escaping @Sendable (HTTPResponse.Status, String) -> String) {
        self.core = core
        self.cookie = cookie
        self.errorPage = errorPage
    }

    public func handle(_ request: Request, context: EndpointContext, next: (Request, EndpointContext) async throws -> Response) async throws -> Response {
        let clock = ContinuousClock()
        let started = clock.now
        var context = context
        context.sequence = core.nextSequence()
        context.started = Date()
        let existing = request.cookies[cookie].map(\.value).flatMap { SessionID.isValid($0) ? $0 : nil }
        context.session = existing ?? SessionID.make()

        var request = request
        var body: ByteBuffer?
        var response: Response
        do {
            body = try await request.collectBody(upTo: Form.maxBody)
            response = try await next(request, context)
        } catch {
            let status = (error as? any HTTPResponseError)?.status ?? .internalServerError
            response = html(errorPage(status, context.session), status: status)
        }
        if existing == nil {
            response.headers[.setCookie] = "\(cookie)=\(context.session); Path=/; HttpOnly; SameSite=Lax"
        }

        var record = EndpointRecord<Signal, Confirmation>(kind: .request, seq: context.sequence, time: context.started)
        record.method = request.method.rawValue
        record.authority = request.head.authority
        record.target = request.head.path
        record.headers = request.headers.map { [$0.name.rawName, $0.value] }
        if let body, body.readableBytes > 0 {
            let bytes = Array(body.readableBytesView)
            if let boundary = Multipart.boundary(request.headers[.contentType]) {
                // A form with a file: its size and its parts' names, never its content.
                record.bodyWithheld = bytes.count
                record.bodyParts = Multipart.parse(Data(bytes), boundary: boundary)?.parts.map { $0.filename == nil ? $0.name : "\($0.name) (file)" } ?? []
            } else if let text = String(validating: bytes, as: UTF8.self) {
                record.body = text
            } else {
                record.body = Data(bytes).base64EncodedString()
                record.bodyEncoding = "base64"
            }
        }
        record.status = response.status.code
        record.responseBytes = response.body.contentLength ?? 0
        record.milliseconds = (started.duration(to: clock.now) / .milliseconds(1)).rounded(toPlaces: 2)
        record.leadsTo = await addresses(of: response)
        core.logRequest(record)
        return response
    }
}
