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
    private let admitted: Admitted
    private let server: LinkServer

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
        roads: @escaping @Sendable (UInt16) -> [LinkWire.Road] = Roads.current(port:)
    ) {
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

        while true {
            guard case .frame(let raw) = await server.read(&frames, session, stream, tunnel) else { return }
            guard raw.type == .ping, let ping = try? raw.decode(LinkWire.Ping.self) else {
                return await server.refuse(stream, tunnel, session, code: LinkWire.Code.unexpectedFrame, "only Ping is answered in a session, not \(raw.type)")
            }
            do {
                try await server.send(LinkWire.Pong(nonce: ping.nonce), on: stream, session)
            } catch {
                return log.event(session, .ended, code: "send-failed")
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
