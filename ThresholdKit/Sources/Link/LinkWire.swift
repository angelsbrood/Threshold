// The link between Threshold for macOS and Threshold for iPhone: its frames and constants.
//
// Ported from Reach (angelsbrood/Reach b36e9e2): ReachWire's session frames, at Reach's
// numbers, in item 1's envelope. What Reach's HelloAck carries for its models, its legacy
// address list and its relays doesn't come over.

import CryptoKit
import Envelope
import Foundation

public enum LinkWire {
    /// The link's vocabulary, at Reach's numbers: the session's frames, and the pairing
    /// ceremony's band (30–35, `LinkPairing.swift`), which runs on its own ALPN and listener.
    /// Each host refuses the other's frames. Threshold's own frames come with item 5. Any
    /// other type byte ends the connection at its header.
    public enum FrameType: UInt8, FrameVocabulary, Codable {
        case hello = 1
        case helloAck = 2
        case ping = 10
        case pong = 11
        case errorFrame = 12
        case enrollBegin = 30
        case enrollChallenge = 31
        case enrollCertRequest = 32
        case enrollGrant = 33
        case enrollComplete = 34
        case enrollConfirmed = 35

        public static let channel = "the link"
    }

    // MARK: - Constants

    /// ALPN for sessions. The number is the envelope's generation, not the JSON dialect's,
    /// which `Hello` negotiates.
    public static let alpn = "threshold/0"
    /// ALPN for the pairing ceremony's listener (work item 4).
    public static let enrollALPN = "threshold-enroll/0"
    /// The session listener's UDP port. Reach's 47808–47823 is BACnet's, so it isn't used.
    public static let port: UInt16 = 47390
    /// The ceremony's port (work item 4).
    public static let enrollPort: UInt16 = 47391
    public static let bonjourType = "_threshold._udp"
    public static let enrollBonjourType = "_threshold-enroll._udp"
    /// TXT key: the base64url SHA-256 of the CA's DER, unpadded.
    public static let txtCAKey = "ca"
    /// TXT key: the dialects this Mac speaks, comma-separated.
    public static let txtDialectsKey = "v"

    /// The JSON dialects this build speaks, in preference order. One so far.
    public static let dialects: [UInt8] = [1]

    /// The most preferred of `supported` that the peer offered, or nil.
    public static func negotiate(offered: [UInt8], supported: [UInt8] = dialects) -> UInt8? {
        supported.first(where: Set(offered).contains)
    }

    /// The CA's hash, as the TXT record, `HelloAck` and the pairing QR carry it.
    public static func caHash(der: Data) -> String {
        fingerprint(der)
    }

    /// A certificate's name in Threshold: the base64url SHA-256 of its DER, unpadded. The
    /// CA's is its hash; a phone's leaf's is how the Mac admits it.
    public static func fingerprint(_ der: Data) -> String {
        base64url(Data(SHA256.hash(data: der)))
    }

    /// Unpadded base64url.
    public static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The bytes of unpadded base64url, or nil if `text` isn't that.
    public static func data(base64url text: String) -> Data? {
        guard text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }

    /// The Bonjour name: "Threshold" and the start of the CA's hash. It never names the
    /// person or the Mac.
    public static func serviceName(caHash: String, prefix: String = "Threshold") -> String {
        "\(prefix) \(caHash.prefix(6))"
    }

    public static func txt(caHash: String) -> [String: String] {
        [txtCAKey: caHash, txtDialectsKey: dialects.map(String.init).joined(separator: ",")]
    }

    /// The `ErrorFrame` codes the host sends before it ends a stream.
    public enum Code {
        /// `Hello` offered no dialect this Mac speaks.
        public static let wireVersion = "wire-version"
        /// A frame the exchange doesn't allow where it came: anything but `Hello` first, or
        /// anything but `Ping` after it.
        public static let unexpectedFrame = "unexpected-frame"
        /// The stream's tunnel carries no client certificate, or not the paired phone's. TLS
        /// refuses those first, so this is only ever a second lock.
        public static let unauthenticated = "unauthenticated"
        /// The ceremony: a frame out of its order.
        public static let enrollSequence = "enroll-sequence"
        /// The ceremony: the QR's token is spent, expired or unknown. One answer for all three.
        public static let enrollToken = "enroll-token"
        /// The ceremony: the proof of possession didn't verify.
        public static let enrollProof = "enroll-pop"
        /// The ceremony: the Mac couldn't issue the certificate or keep the record.
        public static let enrollInternal = "enroll-internal"
    }

    // MARK: - Frames

    /// Phone → Mac, first on every session stream.
    public struct Hello: WireFrame, Equatable {
        public static let frameType = FrameType.hello
        public var versions: [UInt8]
        /// The client's build, for the log on the Mac: "Threshold for iPhone 0.3 (1)".
        public var client: String

        public init(versions: [UInt8] = LinkWire.dialects, client: String) {
            self.versions = versions
            self.client = client
        }
    }

    /// One address the Mac answers on, with its port.
    public struct Road: Codable, Sendable, Hashable {
        public var host: String
        public var port: UInt16

        public init(host: String, port: UInt16) {
            self.host = host
            self.port = port
        }
    }

    /// Mac → phone: the session is open.
    public struct HelloAck: WireFrame, Equatable {
        public static let frameType = FrameType.helloAck
        /// The dialect chosen.
        public var version: UInt8
        /// The CA's hash, as in the TXT record.
        public var cluster: String
        /// Every address the Mac answers on. They arrive over the authenticated stream, so
        /// dialling them later trusts nothing that mutual TLS didn't already.
        public var roads: [Road]

        public init(version: UInt8, cluster: String, roads: [Road]) {
            self.version = version
            self.cluster = cluster
            self.roads = roads
        }
    }

    public struct Ping: WireFrame, Equatable {
        public static let frameType = FrameType.ping
        public var nonce: UInt64

        public init(nonce: UInt64) {
            self.nonce = nonce
        }
    }

    public struct Pong: WireFrame, Equatable {
        public static let frameType = FrameType.pong
        public var nonce: UInt64

        public init(nonce: UInt64) {
            self.nonce = nonce
        }
    }

    /// Either way, then the stream ends.
    public struct ErrorFrame: WireFrame, Equatable {
        public static let frameType = FrameType.errorFrame
        public var code: String
        public var message: String

        public init(code: String, message: String) {
            self.code = code
            self.message = message
        }
    }
}
