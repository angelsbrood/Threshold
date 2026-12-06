import Envelope
import Foundation
import Network
import Security
import Synchronization

// QUIC streams carrying the link's frames. Ported from Reach's `QUIC.swift` (angelsbrood/Reach
// b36e9e2), keeping its route through `NWListener.newConnectionGroupHandler` and one
// `NWConnection` per stream on shared parameters, which probes 1 and 2 proved on these OSes.
// Network's newer Swift QUIC API isn't used: it's unproven here.

public enum LinkTransportError: Error, Sendable, Equatable, CustomStringConvertible {
    case connectionFailed(String)
    case streamClosed
    case sendFailed(String)
    case listenerFailed(String)
    /// The listener never bound, which is a different thing from one that stopped.
    case couldNotBind(port: UInt16, detail: String)

    public var description: String {
        switch self {
        case .connectionFailed(let detail): "the connection didn't open: \(detail)"
        case .streamClosed: "the stream closed before the exchange finished"
        case .sendFailed(let detail): "the connection dropped mid-send: \(detail)"
        case .listenerFailed(let detail): "the listener stopped accepting connections: \(detail)"
        case .couldNotBind(let port, let detail):
            "nothing can listen on udp/\(port == 0 ? "any" : String(port)): \(detail). Usually another process holds the port."
        }
    }
}

let linkQueue = DispatchQueue(label: "moon.Threshold.link", qos: .userInitiated)

// MARK: - Stream

/// One QUIC stream carrying the link's frames. Servers accept streams through the connection
/// group (Reach's spike S1a); clients open each as its own connection on shared parameters.
public final class LinkStream: Sendable {
    private let connection: NWConnection
    /// Frames as they arrive, in order, until the peer finishes or the stream fails. An
    /// unknown type or an over-cap length fails it at the frame's header, and cancels it.
    public let frames: AsyncThrowingStream<RawFrame<LinkWire.FrameType>, Error>

    init(connection: NWConnection, started: Bool) {
        self.connection = connection
        let (stream, continuation) = AsyncThrowingStream<RawFrame<LinkWire.FrameType>, Error>.makeStream()
        frames = stream
        connection.stateUpdateHandler = { state in
            switch state {
            case .failed(let error): continuation.finish(throwing: LinkTransportError.connectionFailed("\(error)"))
            case .cancelled: continuation.finish()
            default: break
            }
        }
        if !started {
            connection.start(queue: linkQueue)
        }
        Self.pump(connection, continuation, FrameReassembler(maxFrameLength: LinkWire.maxFrameLength))
    }

    /// Starts `connection` and waits for it to be ready. Cancelling the waiting task cancels
    /// the connection, so a race's losers tear down at once, not at their timeout.
    static func open(connection: NWConnection, timeout: Double) async throws -> LinkStream {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let once = ResumeOnce(continuation)
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: once.resume(.success(LinkStream(connection: connection, started: true)))
                    case .failed(let error): once.resume(.failure(LinkTransportError.connectionFailed("\(error)")))
                    case .waiting(let error):
                        // A refused handshake waits to retry rather than failing; the
                        // standing connection does its own retrying, so it ends here.
                        if once.resume(.failure(LinkTransportError.connectionFailed("\(error)"))) {
                            connection.cancel()
                        }
                    case .cancelled: once.resume(.failure(LinkTransportError.streamClosed))
                    default: break
                    }
                }
                connection.start(queue: linkQueue)
                linkQueue.asyncAfter(deadline: .now() + timeout) {
                    // Only a real timeout cancels: a stream that opened in time outlives this
                    // timer (Reach found the unconditional cancel killing live streams).
                    if once.resume(.failure(LinkTransportError.connectionFailed("no answer in \(timeout) s"))) {
                        connection.cancel()
                    }
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    private static func pump(
        _ connection: NWConnection,
        _ continuation: AsyncThrowingStream<RawFrame<LinkWire.FrameType>, Error>.Continuation,
        _ reassembler: FrameReassembler<LinkWire.FrameType>
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) { data, _, isComplete, error in
            var reassembler = reassembler
            if let data, !data.isEmpty {
                do {
                    for frame in try reassembler.feed(data) {
                        continuation.yield(frame)
                    }
                } catch {
                    continuation.finish(throwing: error)
                    connection.cancel()
                    return
                }
            }
            if let error {
                continuation.finish(throwing: LinkTransportError.connectionFailed("\(error)"))
                return
            }
            if isComplete {
                continuation.finish()
                return
            }
            pump(connection, continuation, reassembler)
        }
    }

    /// Sends one frame, and returns its size on the wire. A frame over the link's cap is
    /// refused here, as the peer would refuse it.
    @discardableResult
    public func send(_ frame: some WireFrame<LinkWire.FrameType>) async throws -> Int {
        let data = try FrameCodec.encode(frame)
        guard data.count - 4 <= Int(LinkWire.maxFrameLength) else { throw EnvelopeError.frameTooLarge(UInt32(clamping: data.count - 4)) }
        return try await send(data)
    }

    /// Sends bytes that are already framed (or, in tests, aren't).
    @discardableResult
    public func send(_ data: Data) async throws -> Int {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: LinkTransportError.sendFailed("\(error)"))
                } else {
                    continuation.resume()
                }
            })
        }
        return data.count
    }

    /// Half-close: this side is done sending. Call it before `cancel()`.
    public func finishSending() {
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
    }

    public func cancel() {
        connection.cancel()
    }

    /// The remote address as the transport saw it.
    public var remoteEndpoint: NWEndpoint? {
        connection.currentPath?.remoteEndpoint
    }

    /// DER of the peer's leaf, on a mutually authenticated tunnel. Read it after the first
    /// frame: before that, on the listener's side, it may not be there yet (probe 1).
    public func peerCertificateDER() -> Data? {
        guard let metadata = connection.metadata(definition: NWProtocolQUIC.definition) as? NWProtocolQUIC.Metadata else {
            return nil
        }
        var der: Data?
        sec_protocol_metadata_access_peer_certificate_chain(metadata.securityProtocolMetadata) { certificate in
            if der == nil {
                der = SecCertificateCopyData(sec_certificate_copy_ref(certificate).takeRetainedValue()) as Data
            }
        }
        return der
    }
}

// MARK: - Tunnel

/// One QUIC connection from a peer, accepted by the listener; its streams multiplex over it.
public final class LinkTunnel: Sendable {
    private let group: NWConnectionGroup
    /// Streams the peer opens.
    public let streams: AsyncStream<LinkStream>
    /// Every stream handed out: cancelling the group doesn't cancel them.
    private let accepted = Accepted()

    private final class Accepted: Sendable {
        let streams = Mutex<[LinkStream]>([])
    }

    init(accepted group: NWConnectionGroup) {
        self.group = group
        let (streams, continuation) = AsyncStream<LinkStream>.makeStream()
        self.streams = streams
        group.newConnectionHandler = { [accepted] connection in
            connection.start(queue: linkQueue)
            let stream = LinkStream(connection: connection, started: true)
            accepted.streams.withLock { $0.append(stream) }
            continuation.yield(stream)
        }
        group.stateUpdateHandler = { state in
            switch state {
            case .failed, .cancelled: continuation.finish()
            default: break
            }
        }
        group.start(queue: linkQueue)
    }

    /// Ends every stream, then the connection.
    public func cancel() {
        accepted.streams.withLock { streams in
            defer { streams.removeAll() }
            return streams
        }.forEach { $0.cancel() }
        group.cancel()
    }
}

/// The dialler's side of a tunnel: each stream is a plain QUIC connection on one shared
/// `NWParameters`, which the system puts on one tunnel. (Dialling through a connection
/// group never reaches ready on these OSes.)
public final class LinkDialer: Sendable {
    public let endpoint: NWEndpoint
    private let parameters: NWParameters

    public init(endpoint: NWEndpoint, parameters: NWParameters) {
        self.endpoint = endpoint
        self.parameters = parameters
    }

    public func openStream(timeout: Double = 10) async throws -> LinkStream {
        try await LinkStream.open(connection: NWConnection(to: endpoint, using: parameters), timeout: timeout)
    }
}

// MARK: - Listener

/// Yields one tunnel per inbound QUIC connection.
public final class LinkListener: Sendable {
    private let listener: NWListener
    private let requestedPort: UInt16
    private let readiness = Latch<Void>()
    public let tunnels: AsyncThrowingStream<LinkTunnel, Error>

    /// Starts listening on `port`; 0 takes any free port. Call `waitUntilReady()` next: a
    /// port another process holds doesn't fail here, only later.
    public init(port: UInt16, parameters: NWParameters) throws {
        listener = try NWListener(using: parameters, on: port == 0 ? .any : NWEndpoint.Port(rawValue: port)!)
        requestedPort = port
        let (stream, continuation) = AsyncThrowingStream<LinkTunnel, Error>.makeStream()
        tunnels = stream
        listener.newConnectionGroupHandler = { group in
            continuation.yield(LinkTunnel(accepted: group))
        }
        let readiness = readiness
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                readiness.settle(.success(()))
            case .failed(let error):
                readiness.settle(.failure(LinkTransportError.couldNotBind(port: port, detail: "\(error)")))
                continuation.finish(throwing: LinkTransportError.listenerFailed("\(error)"))
            case .cancelled:
                readiness.settle(.failure(LinkTransportError.couldNotBind(port: port, detail: "it was stopped before it bound")))
                continuation.finish()
            default:
                break
            }
        }
        listener.start(queue: linkQueue)
    }

    /// The bound port, once ready.
    public var port: UInt16? {
        listener.port?.rawValue
    }

    /// Waits until the port is bound, or throws saying it isn't (and stops the listener).
    public func waitUntilReady(timeout: Duration = .seconds(10)) async throws {
        let readiness = readiness
        let port = requestedPort
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                defer { group.cancelAll() }
                group.addTask { try await readiness.value() }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw LinkTransportError.couldNotBind(port: port, detail: "it neither bound nor failed in \(timeout)")
                }
                try await group.next()
            }
        } catch {
            listener.cancel()
            throw error
        }
    }

    /// Advertises the listener over Bonjour.
    public func advertise(name: String, type: String = LinkWire.bonjourType, txt: [String: String]) {
        var record = NWTXTRecord()
        for (key, value) in txt {
            record[key] = value
        }
        listener.service = NWListener.Service(name: name, type: type, domain: nil, txtRecord: record.data)
    }

    public func cancel() {
        listener.cancel()
    }
}

// MARK: - Reading

/// How a read of the next frame ended. A stream that closes returns nil from `next()`, but
/// one that was reset or cancelled throws, and a throw never reaches a `guard`'s `else`.
/// This reads both as values, so a caller's `guard case .frame` covers every ending.
/// (Reach's `FrameEnding`.)
public enum FrameEnding: Sendable {
    case frame(RawFrame<LinkWire.FrameType>)
    case closed
    case broke(any Error)

    public static func next(from iterator: inout AsyncThrowingStream<RawFrame<LinkWire.FrameType>, Error>.AsyncIterator) async -> FrameEnding {
        do {
            guard let raw = try await iterator.next() else { return .closed }
            return .frame(raw)
        } catch {
            return .broke(error)
        }
    }
}

// MARK: - One-shot results

/// A continuation that resumes once. `resume` says whether this call was the one, so a late
/// timer knows it lost.
final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private var continuation: CheckedContinuation<T, Error>?
    private let lock = NSLock()

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    @discardableResult
    func resume(_ result: Result<T, Error>) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let continuation else { return false }
        continuation.resume(with: result)
        self.continuation = nil
        return true
    }
}

/// A result that may settle before anyone asks for it, as a listener's state does: it
/// arrives on the network queue and often beats the caller to the question.
final class Latch<T: Sendable>: @unchecked Sendable {
    private final class Waiter: @unchecked Sendable {
        let id = UUID()
        var cancelled = false
        var continuation: CheckedContinuation<T, Error>?
    }

    private var settled: Result<T, Error>?
    private var waiting: [UUID: Waiter] = [:]
    private let lock = NSLock()

    /// The result, if it has settled.
    var result: Result<T, Error>? { lock.withLock { settled } }

    func settle(_ result: Result<T, Error>) {
        lock.lock()
        guard settled == nil else { return lock.unlock() }
        settled = result
        let pending = waiting.values.compactMap { waiter -> CheckedContinuation<T, Error>? in
            defer { waiter.continuation = nil }
            return waiter.continuation
        }
        waiting.removeAll()
        lock.unlock()
        for continuation in pending { continuation.resume(with: result) }
    }

    private func cancel(_ waiter: Waiter) {
        lock.lock()
        waiter.cancelled = true
        waiting.removeValue(forKey: waiter.id)
        let continuation = waiter.continuation
        waiter.continuation = nil
        lock.unlock()
        continuation?.resume(throwing: CancellationError())
    }

    func value() async throws -> T {
        let waiter = Waiter()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if waiter.cancelled || Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                } else if let settled {
                    lock.unlock()
                    continuation.resume(with: settled)
                } else {
                    waiter.continuation = continuation
                    waiting[waiter.id] = waiter
                    lock.unlock()
                }
            }
        } onCancel: {
            self.cancel(waiter)
        }
    }
}

/// Runs `body`, or throws `error` once `seconds` pass.
func within<T: Sendable>(_ seconds: Double, or error: Error, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await body() }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw error
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}
