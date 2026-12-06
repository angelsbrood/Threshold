import CryptoKit
import Envelope
import Foundation
import Network
@preconcurrency import Security
import Synchronization

/// The Mac's side of the link: a listener with mutual TLS pinned to Threshold's CA, and the
/// session protocol on each stream.
///
/// The first frame must be `Hello`. The stream then gets `HelloAck`, with the CA's hash and
/// the Mac's roads, and a `Pong` for each `Ping`. Anything else gets
/// `ErrorFrame("unexpected-frame")` and the stream ends. A type outside the vocabulary, or a
/// length over the cap, ends it at the frame's header. Each of those ends the peer's whole
/// tunnel. The host never pings; QUIC's idle timeout ends a silent peer.
public final class LinkHost: Sendable {
    public struct Advertisement: Sendable {
        public var name: String
        public var type: String

        public init(name: String, type: String = LinkWire.bonjourType) {
            self.name = name
            self.type = type
        }
    }

    private let identity: SecIdentity
    private let clientAnchors: [SecCertificate]
    private let caHash: String
    private let roads: @Sendable (UInt16) -> [LinkWire.Road]
    /// How long a refused stream has to read its `ErrorFrame` before it's cancelled.
    private let grace: Duration
    public let log: LinkLog

    private struct State {
        var listener: LinkListener?
        var accepting: Task<Void, Never>?
        var tunnels: [ObjectIdentifier: LinkTunnel] = [:]
        var port: UInt16 = 0
    }

    private let state = Mutex(State())

    /// `clientAnchors` is the CA the phones' certificates must chain to; `caHash` is its hash.
    public init(
        identity: SecIdentity,
        clientAnchors: [SecCertificate],
        caHash: String,
        log: LinkLog,
        grace: Duration = .seconds(1),
        roads: @escaping @Sendable (UInt16) -> [LinkWire.Road] = Roads.current(port:)
    ) {
        self.identity = identity
        self.clientAnchors = clientAnchors
        self.caHash = caHash
        self.log = log
        self.grace = grace
        self.roads = roads
    }

    /// Binds `port` (0: any free port), waits until it's bound, and advertises it. Returns
    /// the bound port. `prohibitTunnels` keeps it off VPN interfaces.
    @discardableResult
    public func start(port: UInt16 = LinkWire.port, prohibitTunnels: Bool = true, advertise: Advertisement?) async throws -> UInt16 {
        let options = LinkTLS.serverOptions(identity: identity, clientAnchors: clientAnchors)
        let listener = try LinkListener(port: port, parameters: LinkTLS.parameters(options, prohibitTunnels: prohibitTunnels))
        try await listener.waitUntilReady()
        let bound = listener.port ?? port
        if let advertise {
            listener.advertise(name: advertise.name, type: advertise.type, txt: LinkWire.txt(caHash: caHash))
        }
        let accepting = Task { [self] in
            do {
                for try await tunnel in listener.tunnels {
                    accept(tunnel)
                }
            } catch {}
        }
        state.withLock { state in
            state.listener = listener
            state.accepting = accepting
            state.port = bound
        }
        return bound
    }

    /// Stops listening and ends every tunnel.
    public func stop() {
        let (listener, accepting, tunnels) = state.withLock { state in
            defer {
                state.listener = nil
                state.accepting = nil
                state.tunnels = [:]
            }
            return (state.listener, state.accepting, Array(state.tunnels.values))
        }
        listener?.cancel()
        accepting?.cancel()
        tunnels.forEach { $0.cancel() }
    }

    public var tunnelCount: Int {
        state.withLock { $0.tunnels.count }
    }

    private func accept(_ tunnel: LinkTunnel) {
        let id = ObjectIdentifier(tunnel)
        state.withLock { $0.tunnels[id] = tunnel }
        Task { [self] in
            for await stream in tunnel.streams {
                Task { await serve(stream, on: tunnel) }
            }
            _ = state.withLock { $0.tunnels.removeValue(forKey: id) }
        }
    }

    // MARK: - One stream

    private func serve(_ stream: LinkStream, on tunnel: LinkTunnel) async {
        let session = log.newSession()
        var frames = stream.frames.makeAsyncIterator()

        guard case .frame(let first) = await read(&frames, session, stream, tunnel) else { return }
        guard first.type == .hello, let hello = try? first.decode(LinkWire.Hello.self) else {
            return await refuse(stream, tunnel, session, code: LinkWire.Code.unexpectedFrame, "a session opens with Hello, not \(first.type)")
        }
        guard let version = LinkWire.negotiate(offered: hello.versions) else {
            return await refuse(stream, nil, session, code: LinkWire.Code.wireVersion,
                                "this Mac speaks dialect \(LinkWire.dialects.map(String.init).joined(separator: ", ")); the phone offered \(hello.versions.map(String.init).joined(separator: ", "))")
        }
        // Read after the first frame: before it, on this side, the chain may not be there yet.
        // TLS has already required and pinned it; this is a second lock on the same door.
        guard let leaf = stream.peerCertificateDER() else {
            return await refuse(stream, tunnel, session, code: LinkWire.Code.unauthenticated, "the session carries no certificate")
        }
        let peer = Data(SHA256.hash(data: leaf)).prefix(6).map { String(format: "%02x", $0) }.joined()
        let port = state.withLock { $0.port }
        do {
            try await send(LinkWire.HelloAck(version: version, cluster: caHash, roads: roads(port)), on: stream, session)
        } catch {
            return log.event(session, .ended, code: "send-failed")
        }
        log.event(session, .opened, peer: peer)

        while true {
            guard case .frame(let raw) = await read(&frames, session, stream, tunnel) else { return }
            guard raw.type == .ping, let ping = try? raw.decode(LinkWire.Ping.self) else {
                return await refuse(stream, tunnel, session, code: LinkWire.Code.unexpectedFrame, "only Ping is answered in a session, not \(raw.type)")
            }
            do {
                try await send(LinkWire.Pong(nonce: ping.nonce), on: stream, session)
            } catch {
                return log.event(session, .ended, code: "send-failed")
            }
        }
    }

    /// The next frame, logged. Any other ending is logged and ends the stream; a protocol
    /// violation (a type outside the vocabulary, an over-cap length) ends the tunnel too.
    private func read(
        _ frames: inout AsyncThrowingStream<RawFrame<LinkWire.FrameType>, Error>.AsyncIterator,
        _ session: Int, _ stream: LinkStream, _ tunnel: LinkTunnel
    ) async -> FrameEnding {
        let ending = await FrameEnding.next(from: &frames)
        switch ending {
        case .frame(let raw):
            log.frame(session, .in, raw.type, bodySize: raw.body.count)
        case .closed:
            log.event(session, .ended, code: "closed")
            stream.cancel()
        case .broke(let error):
            switch error as? EnvelopeError {
            case .unknownFrameType?:
                log.event(session, .ended, code: "unknown-frame-type")
                tunnel.cancel()
            case .frameTooLarge?:
                log.event(session, .ended, code: "frame-too-large")
                tunnel.cancel()
            case .malformedFrame?:
                log.event(session, .ended, code: "malformed-frame")
                tunnel.cancel()
            default:
                log.event(session, .ended, code: "broke")
            }
            stream.cancel()
        }
        return ending
    }

    private func send(_ frame: some WireFrame<LinkWire.FrameType>, on stream: LinkStream, _ session: Int) async throws {
        let size = try await stream.send(frame)
        log.frame(session, .out, type(of: frame).frameType, size: size)
    }

    /// Sends `ErrorFrame`, finishes sending, and after the grace cancels the stream, and the
    /// tunnel if one is given.
    private func refuse(_ stream: LinkStream, _ tunnel: LinkTunnel?, _ session: Int, code: String, _ message: String) async {
        try? await send(LinkWire.ErrorFrame(code: code, message: message), on: stream, session)
        stream.finishSending()
        log.event(session, .refused, code: code)
        try? await Task.sleep(for: grace)
        stream.cancel()
        tunnel?.cancel()
    }
}
