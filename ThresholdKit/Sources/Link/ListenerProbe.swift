import Envelope
import Foundation
import Network

/// The listener's positive control in every run (work item 8): a client with no certificate
/// dials the Mac's listener, as the phone would, and must be refused at TLS.
///
/// With TLS 1.3 the client's half of the handshake finishes before the listener checks its
/// certificate, so the refusal shows as the connection dropped right after the handshake,
/// with nothing sent back, though the client sent `Hello` (measured on this Mac on
/// 2026-12-06: ready after 20 ms, dropped 1 ms later). Any bytes back mean the first lock
/// didn't hold: `HelloAck`, or the second lock's `ErrorFrame`.
public enum ListenerProbe {
    public enum Answer: Sendable, Equatable, CustomStringConvertible {
        /// The handshake finished, and the listener dropped the connection with nothing sent back.
        case refusedAfterHandshake
        /// The handshake itself failed with a TLS error.
        case refusedInHandshake(String)
        /// The listener sent bytes back: the first lock didn't hold.
        case answered(bytes: Int)
        /// Nothing listens on the port.
        case notListening
        /// Nothing came back in time.
        case silent
        /// Something else failed first.
        case failed(String)

        /// Refused at TLS, one way or the other.
        public var refused: Bool {
            switch self {
            case .refusedAfterHandshake, .refusedInHandshake: true
            default: false
            }
        }

        public var description: String {
            switch self {
            case .refusedAfterHandshake: "refused at TLS: dropped right after the handshake, with nothing sent back"
            case .refusedInHandshake(let error): "refused at TLS, in the handshake (\(error))"
            case .answered(let bytes): "answered with \(bytes) bytes"
            case .notListening: "nothing listens there"
            case .silent: "no answer in time"
            case .failed(let error): "the dial failed (\(error))"
            }
        }
    }

    /// Dials `host` on `port` with no client certificate, accepting any server, and says how
    /// the listener answered.
    public static func dialWithoutCertificate(host: String, port: UInt16 = LinkWire.port, timeout: Double = 5) async -> Answer {
        let options = NWProtocolQUIC.Options(alpn: [LinkWire.alpn])
        sec_protocol_options_set_verify_block(options.securityProtocolOptions, { _, _, complete in complete(true) }, linkQueue)
        options.idleTimeout = Int(timeout * 1000)
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return .failed("port \(port)") }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: NWParameters(quic: options))
        let hello = (try? FrameCodec.encode(LinkWire.Hello(client: "Threshold's listener check"))) ?? Data()
        let answer = try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Answer, any Error>) in
            let once = ResumeOnce(continuation)
            let finish: @Sendable (Answer) -> Void = { answer in
                if once.resume(.success(answer)) { connection.cancel() }
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: hello, completion: .contentProcessed { _ in })
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, _, _ in
                        if let data, !data.isEmpty {
                            finish(.answered(bytes: data.count))
                        } else {
                            finish(.refusedAfterHandshake)
                        }
                    }
                case .waiting(let error), .failed(let error):
                    switch error {
                    case .posix(.ECONNREFUSED): finish(.notListening)
                    case .tls: finish(.refusedInHandshake("\(error)"))
                    default: finish(.failed("\(error)"))
                    }
                default:
                    break
                }
            }
            connection.start(queue: linkQueue)
            linkQueue.asyncAfter(deadline: .now() + timeout) { finish(.silent) }
        }
        return answer ?? .failed("the dial ended without an answer")
    }
}
