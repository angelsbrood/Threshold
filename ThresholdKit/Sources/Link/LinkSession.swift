import Envelope
import Fields
import Foundation
import Grants
import Network
import Security
import Synchronization

public enum LinkSessionError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The Mac sent `ErrorFrame`.
    case refused(code: String, message: String)
    /// No `HelloAck` (or `Pong`) came in time.
    case noAnswer(String)
    /// The Mac sent a frame the exchange doesn't allow.
    case unexpected(String)
    /// Nothing to dial.
    case noCandidates
    /// This side won't send the frame: the wire's rules or the tripwire refuse it.
    case wontSend(type: String, code: String)
    /// The session has ended.
    case ended

    public var description: String {
        switch self {
        case .refused(let code, let message): "the Mac refused the session (\(code)): \(message)"
        case .noAnswer(let what): "no \(what) came in time"
        case .unexpected(let type): "the Mac sent \(type), which the exchange doesn't allow"
        case .noCandidates: "there's no address to dial"
        case .wontSend(let type, let code): "the phone won't send \(type) (\(code))"
        case .ended: "the session has ended"
        }
    }
}

/// The phone's side of one session: `Hello` answered by `HelloAck`, then `Ping`s, and the
/// session's own frames, which go to `incoming` (`PhoneDesk` reads them). Every frame from
/// the Mac is checked against the wire's rules (`LinkWire.refusal`) and the tripwire, as is
/// every frame `send` is given, and a frame that fails is refused with `ErrorFrame`.
public final class LinkSession: Sendable {
    public enum Ending: Sendable, Equatable {
        case closed
        case refused(code: String)
        /// This side sent `ErrorFrame` with `code`, and ended the session.
        case refusedHere(code: String)
        case broke(String)
        case noPong
        case closedHere
    }

    public let ack: LinkWire.HelloAck
    /// The endpoint that won the race.
    public let endpoint: NWEndpoint
    /// The Mac's session frames (all but `Ping`, `Pong`, `ErrorFrame` and `HelloAck`), after
    /// the checks. It finishes when the session ends.
    public let incoming: AsyncStream<RawFrame<LinkWire.FrameType>>
    private let deliver: AsyncStream<RawFrame<LinkWire.FrameType>>.Continuation
    private let stream: LinkStream
    /// What the session's frames are checked against: the phone's, with its vault's digest.
    private let tripwire: LinkTripwire
    private let pending = Mutex<[UInt64: Latch<Void>]>([:])
    private let ending = Latch<Ending>()

    /// `frames` is the stream's one reader, handed over after `HelloAck`.
    private init(stream: LinkStream, endpoint: NWEndpoint, ack: LinkWire.HelloAck, tripwire: LinkTripwire,
                 frames: Box<AsyncThrowingStream<RawFrame<LinkWire.FrameType>, Error>.AsyncIterator>) {
        self.stream = stream
        self.tripwire = tripwire
        self.endpoint = endpoint
        self.ack = ack
        (incoming, deliver) = AsyncStream<RawFrame<LinkWire.FrameType>>.makeStream()
        Task { [self] in
            var frames = frames.value
            while true {
                switch await FrameEnding.next(from: &frames) {
                case .frame(let raw):
                    if raw.type == .errorFrame, let error = try? raw.decode(LinkWire.ErrorFrame.self) {
                        return end(.refused(code: error.code))
                    } else if let code = LinkWire.refusal(of: raw.type, from: .mac, on: .session, dialect: ack.version) {
                        return await refuse(code: code, "the phone doesn't take \(raw.type) from the Mac in a session")
                    } else if !tripwire.admits(raw.type, body: raw.body) {
                        return await refuse(code: LinkWire.Code.tripwire, "a \(raw.type) frame held a value the vault could release; it was dropped")
                    } else if raw.type == .pong, let pong = try? raw.decode(LinkWire.Pong.self) {
                        pending.withLock { $0.removeValue(forKey: pong.nonce) }?.settle(.success(()))
                    } else if raw.type == .pong || raw.type == .helloAck {
                        return await refuse(code: LinkWire.Code.unexpectedFrame, "the phone doesn't take \(raw.type) here")
                    } else {
                        deliver.yield(raw)
                    }
                case .closed:
                    return end(.closed)
                case .broke(let error):
                    return end(.broke("\(error)"))
                }
            }
        }
    }

    /// Opens a stream to `endpoint` and does `Hello`/`HelloAck`. `fields` are the ones the
    /// phone's vault answers, `push` its APNs device token, and `sources` the ones it runs
    /// grants on, for `Hello`. Every frame after
    /// is checked against `tripwire`.
    public static func open(
        _ endpoint: NWEndpoint,
        parameters: NWParameters,
        client: String,
        fields: [AutofillField] = [],
        push: Data? = nil,
        sources: [GrantSource] = [],
        tripwire: LinkTripwire = .profile,
        timeout: Double = 10
    ) async throws -> LinkSession {
        let stream = try await LinkDialer(endpoint: endpoint, parameters: parameters).openStream(timeout: timeout)
        do {
            return try await withTaskCancellationHandler {
                try await stream.send(LinkWire.Hello(client: client, fields: fields, push: push, sources: sources, boxes: true))
                let (ack, frames) = try await within(timeout, or: LinkSessionError.noAnswer("HelloAck")) {
                    var frames = stream.frames.makeAsyncIterator()
                    switch await FrameEnding.next(from: &frames) {
                    case .frame(let raw) where raw.type == .helloAck:
                        return (try raw.decode(LinkWire.HelloAck.self), Box(frames))
                    case .frame(let raw) where raw.type == .errorFrame:
                        let error = try raw.decode(LinkWire.ErrorFrame.self)
                        throw LinkSessionError.refused(code: error.code, message: error.message)
                    case .frame(let raw):
                        throw LinkSessionError.unexpected("\(raw.type)")
                    case .closed:
                        throw LinkTransportError.streamClosed
                    case .broke(let error):
                        throw error
                    }
                }
                return LinkSession(stream: stream, endpoint: endpoint, ack: ack, tripwire: tripwire, frames: frames)
            } onCancel: {
                stream.cancel()
            }
        } catch {
            stream.cancel()
            throw error
        }
    }

    /// Races every candidate at once. The first to answer `HelloAck` wins, and the rest are
    /// cancelled, including any that answer later. Throws the last failure if none answers.
    public static func race(
        _ candidates: [NWEndpoint],
        parameters: @Sendable () -> NWParameters,
        client: String,
        fields: [AutofillField] = [],
        push: Data? = nil,
        sources: [GrantSource] = [],
        tripwire: LinkTripwire = .profile,
        timeout: Double = 10
    ) async throws -> LinkSession {
        guard !candidates.isEmpty else { throw LinkSessionError.noCandidates }
        let attempts = candidates.map { candidate in
            let parameters = parameters()
            return { @Sendable in
                try await open(candidate, parameters: parameters, client: client, fields: fields, push: push, sources: sources, tripwire: tripwire, timeout: timeout)
            }
        }
        return try await first(of: attempts, discard: { $0.close() })
    }

    /// The first of `attempts` to succeed. The rest are cancelled, and any that succeeds
    /// anyway (it answered before the cancel reached it) goes to `discard`. Throws the last
    /// failure if none succeeds.
    static func first<T: Sendable>(of attempts: [@Sendable () async throws -> T], discard: (T) -> Void) async throws -> T {
        let outcome = await withTaskGroup(of: Result<T, Error>.self) { group -> Result<T, Error> in
            for attempt in attempts {
                group.addTask {
                    do { return .success(try await attempt()) } catch { return .failure(error) }
                }
            }
            var winner: T?
            var lastError: Error = LinkSessionError.noCandidates
            for await result in group {
                switch result {
                case .success(let value) where winner == nil:
                    winner = value
                    group.cancelAll()
                case .success(let late):
                    discard(late)
                case .failure(let error):
                    lastError = error
                }
            }
            return winner.map { .success($0) } ?? .failure(lastError)
        }
        return try outcome.get()
    }

    /// DER of the Mac's leaf, as TLS received it.
    public var peerCertificateDER: Data? {
        stream.peerCertificateDER()
    }

    /// Sends one of the session's frames, after the wire's rules and the tripwire. Throws
    /// `wontSend` (and sends nothing) if either refuses it.
    public func send(_ frame: some WireFrame<LinkWire.FrameType>) async throws {
        let type = type(of: frame).frameType
        if let code = LinkWire.refusal(of: type, from: .phone, on: .session, dialect: ack.version) {
            throw LinkSessionError.wontSend(type: "\(type)", code: code)
        }
        guard tripwire.admits(frame) else {
            throw LinkSessionError.wontSend(type: "\(type)", code: LinkWire.Code.tripwire)
        }
        guard endedNow == nil else { throw LinkSessionError.ended }
        try await stream.send(frame)
    }

    /// Sends `ErrorFrame`, ends the session, and after `grace` cancels the stream.
    public func refuse(code: String, _ message: String, grace: Duration = .seconds(1)) async {
        guard endedNow == nil else { return }
        end(.refusedHere(code: code))
        _ = try? await stream.send(LinkWire.ErrorFrame(code: code, message: message))
        stream.finishSending()
        try? await Task.sleep(for: grace)
        stream.cancel()
    }

    /// One `Ping`, answered by its `Pong` within `timeout`.
    public func ping(timeout: Double = 5) async throws {
        let nonce = UInt64.random(in: 1...UInt64.max)
        let latch = Latch<Void>()
        pending.withLock { $0[nonce] = latch }
        defer { _ = pending.withLock { $0.removeValue(forKey: nonce) } }
        if let ended = endedNow { throw LinkSessionError.noAnswer("Pong: the session ended (\(ended))") }
        try await stream.send(LinkWire.Ping(nonce: nonce))
        try await within(timeout, or: LinkSessionError.noAnswer("Pong")) { try await latch.value() }
    }

    /// Pings every `interval` until a `Pong` doesn't come within `pongTimeout` or the stream
    /// ends, and returns how it ended.
    public func keep(every interval: Double = 10, pongTimeout: Double = 5) async -> Ending {
        while true {
            let ended = ending
            let stopped: Ending? = try? await within(interval, or: CancellationError()) { try await ended.value() }
            if let stopped { return stopped }
            if Task.isCancelled { close(); return .closedHere }
            do {
                try await ping(timeout: pongTimeout)
            } catch {
                if let ended = endedNow { return ended }
                end(.noPong)
                stream.cancel()
                return .noPong
            }
        }
    }

    /// How the session ended, once it has.
    public var endedNow: Ending? {
        try? ending.result?.get()
    }

    public func close() {
        end(.closedHere)
        stream.finishSending()
        stream.cancel()
    }

    private func end(_ how: Ending) {
        ending.settle(.success(how))
        deliver.finish()
        let waiting = pending.withLock { pending in
            defer { pending.removeAll() }
            return Array(pending.values)
        }
        waiting.forEach { $0.settle(.failure(LinkSessionError.noAnswer("Pong: the session ended"))) }
    }
}

/// A non-Sendable value handed across a task boundary once.
final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}
