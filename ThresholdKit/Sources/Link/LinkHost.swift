import CryptoKit
import Envelope
import Foundation
import Network
@preconcurrency import Security
import Synchronization

/// The Mac's side of the link: a listener with mutual TLS pinned to Threshold's CA, and the
/// session protocol on each stream. It admits only the paired phone's leaf, at TLS.
///
/// The first frame must be `Hello`. The stream then gets `HelloAck`, with the CA's hash and
/// the Mac's roads, and a `Pong` for each `Ping`. Every other frame is checked against the
/// wire's rules (`LinkWire.refusal`: its dialect, sender and channel) and the tripwire, and
/// then goes to the desk (`LinkDesk`), if there is one. A frame the rules refuse gets
/// `ErrorFrame("unexpected-frame")` or `ErrorFrame("wire-version")`, and the peer's whole
/// tunnel ends; one the tripwire or the desk refuses gets its `ErrorFrame`, and the stream
/// ends. A type outside the vocabulary, or a length over the cap, ends the tunnel at the
/// frame's header. The host never pings; QUIC's idle timeout ends a silent peer.
///
/// The desk's frames go out through one writer per stream, in order, after the same rules
/// (from the Mac's side) and the tripwire. One they refuse is logged `withheld`, and not sent.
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
    private let admitted: Admitted
    private let server: LinkServer
    private let desk: LinkDesk?
    private let tripwire: LinkTripwire

    public var log: LinkLog { server.log }

    /// `clientAnchors` is the CA the phones' certificates must chain to; `caHash` is its hash.
    /// `admitted` holds the fingerprints (`LinkWire.fingerprint`) of the leaves it admits:
    /// the paired phone's, or none.
    public init(
        identity: SecIdentity,
        clientAnchors: [SecCertificate],
        caHash: String,
        admitted: Set<String>,
        log: LinkLog,
        grace: Duration = .seconds(1),
        desk: LinkDesk? = nil,
        tripwire: LinkTripwire = .profile,
        roads: @escaping @Sendable (UInt16) -> [LinkWire.Road] = Roads.current(port:)
    ) {
        self.desk = desk
        self.tripwire = tripwire
        self.identity = identity
        self.clientAnchors = clientAnchors
        self.caHash = caHash
        self.admitted = Admitted(admitted)
        self.roads = roads
        server = LinkServer(log: log, grace: grace)
    }

    /// Binds `port` (0: any free port), waits until it's bound, and advertises it. Returns
    /// the bound port. `prohibitTunnels` keeps it off VPN interfaces.
    @discardableResult
    public func start(port: UInt16 = LinkWire.port, prohibitTunnels: Bool = true, advertise: Advertisement?) async throws -> UInt16 {
        let admitted = admitted
        let options = LinkTLS.serverOptions(identity: identity, clientAnchors: clientAnchors, admits: { admitted.contains(LinkWire.fingerprint($0)) })
        return try await server.start(options, port: port, prohibitTunnels: prohibitTunnels,
                                      advertise: advertise.map { ($0.name, $0.type, LinkWire.txt(caHash: caHash)) }) { [self] stream, tunnel in
            await serve(stream, on: tunnel)
        }
    }

    /// Stops listening and ends every tunnel.
    public func stop() {
        server.stop()
    }

    /// Admits only `fingerprints` from now on, and ends every tunnel, so a replaced phone's
    /// sessions end with its pairing.
    public func admit(only fingerprints: Set<String>) {
        admitted.set(fingerprints)
        server.endTunnels()
    }

    public var tunnelCount: Int {
        server.tunnelCount
    }

    // MARK: - One stream

    private func serve(_ stream: LinkStream, on tunnel: LinkTunnel) async {
        let session = log.newSession()
        var frames = stream.frames.makeAsyncIterator()

        guard case .frame(let first) = await server.read(&frames, session, stream, tunnel) else { return }
        guard first.type == .hello, let hello = try? first.decode(LinkWire.Hello.self) else {
            return await server.refuse(stream, tunnel, session, code: LinkWire.Code.unexpectedFrame, "a session opens with Hello, not \(first.type)")
        }
        guard let version = LinkWire.negotiate(offered: hello.versions) else {
            return await server.refuse(stream, nil, session, code: LinkWire.Code.wireVersion,
                                       "this Mac speaks dialect \(LinkWire.dialects.map(String.init).joined(separator: ", ")); the phone offered \(hello.versions.map(String.init).joined(separator: ", "))")
        }
        // Read after the first frame: before it, on this side, the chain may not be there yet.
        // TLS has already required, pinned and admitted it; this is a second lock on the same door.
        guard let leaf = stream.peerCertificateDER(), admitted.contains(LinkWire.fingerprint(leaf)) else {
            return await server.refuse(stream, tunnel, session, code: LinkWire.Code.unauthenticated, "the session carries no certificate this Mac admits")
        }
        let peer = Data(SHA256.hash(data: leaf)).prefix(6).map { String(format: "%02x", $0) }.joined()
        do {
            try await server.send(LinkWire.HelloAck(version: version, cluster: caHash, roads: roads(server.port)), on: stream, session)
        } catch {
            return log.event(session, .ended, code: "send-failed")
        }
        log.event(session, .opened, peer: peer)

        let (outbox, post) = AsyncStream<any WireFrame<LinkWire.FrameType>>.makeStream()
        let writer = Task { [server, log, tripwire] in
            for await frame in outbox {
                let type = type(of: frame).frameType
                if let code = LinkWire.refusal(of: type, from: .mac, on: .session, dialect: version) {
                    log.event(session, .withheld, code: code)
                } else if !tripwire.admits(frame) {
                    log.event(session, .withheld, code: LinkWire.Code.tripwire)
                } else if (try? await server.send(frame, on: stream, session)) == nil {
                    return log.event(session, .ended, code: "send-failed")
                }
            }
        }
        let attached = await desk?.attach({ post.yield($0) }, fields: hello.fields, push: hello.push, sources: hello.sources, siteTimes: hello.siteTimes, boxes: hello.boxes)
        await converse(&frames, version: version, post: post, attached: attached, session, stream, tunnel)
        if let attached { await desk?.detach(attached) }
        post.finish()
        await writer.value
    }

    /// The frames after `HelloAck`, until the stream ends or one is refused.
    private func converse(
        _ frames: inout AsyncThrowingStream<RawFrame<LinkWire.FrameType>, Error>.AsyncIterator,
        version: UInt8,
        post: AsyncStream<any WireFrame<LinkWire.FrameType>>.Continuation,
        attached: Int?,
        _ session: Int, _ stream: LinkStream, _ tunnel: LinkTunnel
    ) async {
        while true {
            guard case .frame(let raw) = await server.read(&frames, session, stream, tunnel) else { return }
            if let code = LinkWire.refusal(of: raw.type, from: .phone, on: .session, dialect: version) {
                return await server.refuse(stream, tunnel, session, code: code, "the Mac doesn't take \(raw.type) from the phone in a session")
            }
            guard tripwire.admits(raw.type, body: raw.body) else {
                return await server.refuse(stream, nil, session, code: LinkWire.Code.tripwire, "a \(raw.type) frame held a value the vault could release; it was dropped")
            }
            switch raw.type {
            case .ping:
                guard let ping = try? raw.decode(LinkWire.Ping.self) else {
                    return await server.refuse(stream, tunnel, session, code: LinkWire.Code.unexpectedFrame, "a ping frame didn't decode")
                }
                post.yield(LinkWire.Pong(nonce: ping.nonce))
            case .errorFrame:
                // The phone refused something of ours, and ends the stream. Its code is logged
                // only if it's one of the wire's own.
                let code = (try? raw.decode(LinkWire.ErrorFrame.self))?.code
                log.event(session, .ended, code: "peer-refused" + (code.flatMap { LinkWire.Code.all.contains($0) ? ": \($0)" : nil } ?? ""))
                return stream.cancel()
            case .hello:
                return await server.refuse(stream, tunnel, session, code: LinkWire.Code.unexpectedFrame, "a session has one Hello")
            default:
                guard let desk else {
                    return await server.refuse(stream, tunnel, session, code: LinkWire.Code.unexpectedFrame, "only Ping is answered in a session, not \(raw.type)")
                }
                if case .refuse(let code, let message) = await desk.receive(raw, session: attached) {
                    return await server.refuse(stream, nil, session, code: code, message)
                }
            }
        }
    }
}

/// The leaves a host admits, read by TLS's verify block on its own queue.
final class Admitted: Sendable {
    private let fingerprints: Mutex<Set<String>>

    init(_ fingerprints: Set<String>) {
        self.fingerprints = Mutex(fingerprints)
    }

    func contains(_ fingerprint: String) -> Bool {
        fingerprints.withLock { $0.contains(fingerprint) }
    }

    func set(_ new: Set<String>) {
        fingerprints.withLock { $0 = new }
    }
}
