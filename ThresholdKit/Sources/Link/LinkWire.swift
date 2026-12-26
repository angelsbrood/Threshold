// The link between Threshold for macOS and Threshold for iPhone: its frames and constants.
//
// Ported from Reach (angelsbrood/Reach b36e9e2): ReachWire's session frames, at Reach's
// numbers, in item 1's envelope. What Reach's HelloAck carries for its models, its legacy
// address list and its relays doesn't come over.

import CryptoKit
import Envelope
import Fields
import Foundation
import Grants

public enum LinkWire {
    /// The link's vocabulary, at Reach's numbers where Reach has them: the session's frames,
    /// the pairing ceremony's band (30–35, `LinkPairing.swift`), which runs on its own ALPN
    /// and listener, and Threshold's own bands for tasks (50–52), cards (55–56),
    /// authorization (60–64, `LinkFrames.swift`), the person's context (65–68,
    /// `ContextFrames.swift`), a task's Live Activity (69, milestone 6) and grants (70–71,
    /// `GrantFrames.swift`, milestone 6). Bands leave gaps so each can grow. Each
    /// type names the dialect that may send it, the side that sends it, and its channel
    /// (`introducedIn`, `sender`, `channels`), and both ends check all three. Any other type
    /// byte ends the connection at its header.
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
        case taskSubmit = 50
        case taskAccepted = 51
        case taskCancel = 52
        case cardsSubscribe = 55
        case card = 56
        case authorizationAsk = 60
        case authorizationDecline = 61
        case release = 62
        case releaseCleared = 63
        case authorizationWithdrawn = 64
        case contextAsk = 65
        case contextGrant = 66
        case drawQuestion = 67
        case drawAnswer = 68
        case activityToken = 69
        case grantAsk = 70
        case grantAnswer = 71
        case choiceAsk = 72
        case choiceAnswer = 73
        case boxAsk = 74
        case boxAnswer = 75

        public static let channel = "the link"

        /// The first dialect that may send it (Reach's second wire rule). Nothing has shipped,
        /// so every type is in dialect 1 but the ask, whose body is a commitment since dialect 2
        /// (milestone 6 breadth), as typed parts since dialect 3 (milestone 7, B4), the choice
        /// mid-task, new in dialect 3 (milestone 7, A5), and the grant's ask and answer, whose
        /// grant may be for Health since dialect 4 (milestone 8, C4). A site's open boxes are new in
        /// dialect 5 (milestone 9), and go to an iPhone whose `Hello` says it shows them.
        public var introducedIn: UInt8 {
            switch self {
            case .hello, .helloAck, .ping, .pong, .errorFrame,
                 .enrollBegin, .enrollChallenge, .enrollCertRequest, .enrollGrant, .enrollComplete, .enrollConfirmed,
                 .taskSubmit, .taskAccepted, .taskCancel, .cardsSubscribe, .card,
                 .authorizationDecline, .release, .releaseCleared, .authorizationWithdrawn,
                 .contextAsk, .contextGrant, .drawQuestion, .drawAnswer, .activityToken:
                1
            case .authorizationAsk, .choiceAsk, .choiceAnswer:
                3
            case .grantAsk, .grantAnswer:
                4
            case .boxAsk, .boxAnswer:
                5
            }
        }

        /// Who may send it.
        public var sender: Sender {
            switch self {
            case .hello, .enrollBegin, .enrollCertRequest, .enrollComplete, .taskSubmit, .taskCancel, .cardsSubscribe,
                 .authorizationDecline, .release, .contextGrant, .drawAnswer, .activityToken, .grantAnswer, .choiceAnswer, .boxAnswer:
                .phone
            case .helloAck, .enrollChallenge, .enrollGrant, .enrollConfirmed, .taskAccepted, .card,
                 .authorizationAsk, .releaseCleared, .authorizationWithdrawn, .contextAsk, .drawQuestion, .grantAsk, .choiceAsk, .boxAsk:
                .mac
            case .ping, .pong, .errorFrame:
                .either
            }
        }

        /// The channels it may cross.
        public var channels: Set<Channel> {
            switch self {
            case .errorFrame:
                [.session, .ceremony]
            case .enrollBegin, .enrollChallenge, .enrollCertRequest, .enrollGrant, .enrollComplete, .enrollConfirmed:
                [.ceremony]
            case .hello, .helloAck, .ping, .pong, .taskSubmit, .taskAccepted, .taskCancel, .cardsSubscribe, .card,
                 .authorizationAsk, .authorizationDecline, .release, .releaseCleared, .authorizationWithdrawn,
                 .contextAsk, .contextGrant, .drawQuestion, .drawAnswer, .activityToken, .grantAsk, .grantAnswer, .choiceAsk, .choiceAnswer,
                 .boxAsk, .boxAnswer:
                [.session]
            }
        }
    }

    public enum Side: Sendable, Equatable {
        case phone, mac
    }

    public enum Sender: Sendable, Equatable {
        case phone, mac, either

        func includes(_ side: Side) -> Bool {
            switch self {
            case .either: true
            case .phone: side == .phone
            case .mac: side == .mac
            }
        }
    }

    /// The session (`threshold/0`) or the ceremony (`threshold-enroll/0`).
    public enum Channel: Sendable, Hashable {
        case session, ceremony
    }

    /// Why a `type` from `side` may not cross `channel` in `dialect`, as the `ErrorFrame`
    /// code to answer with, or nil if it may. The sender checks before it sends, and the
    /// receiver again when it arrives.
    public static func refusal(of type: FrameType, from side: Side, on channel: Channel, dialect: UInt8) -> String? {
        guard type.channels.contains(channel), type.sender.includes(side) else { return Code.unexpectedFrame }
        guard type.introducedIn <= dialect else { return Code.wireVersion }
        return nil
    }

    /// The largest frame the link carries, type byte included. Nothing on the link is an
    /// image. The largest is a context grant: 40 entries of 280 four-byte characters come to
    /// about 81% of it (milestone 5's probe 6), and the phone refuses to send a larger one.
    public static let maxFrameLength: UInt32 = 64 * 1024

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

    /// The JSON dialects this build speaks, in preference order. One: dialect 5 (milestone 9, A1),
    /// whose commitment is the site's facts and what the phone makes, signed by
    /// `threshold-release/7`; whose card's answer and status are facts; whose draw question
    /// carries the fields the site will ask for in place of a kind; and whose choice's options
    /// are facts. Dialect 4's grants may be for Health (milestone 8, C4); dialect 3's ask carried
    /// a commitment as its kind's id and typed parts, signed `/6` (milestone 7, B4); dialect 2's
    /// carried the first kinds' fields and signed `/5`; dialect 1's carried an order and signed
    /// `/4`. The phone and the Mac update together, so a build of either that speaks only an
    /// older dialect is refused at `Hello` (`wire-version`) rather than at a frame it can't read.
    public static let dialects: [UInt8] = [5]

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
        /// A frame the exchange doesn't allow where it came: anything but `Hello` first, a
        /// frame from the wrong side or the ceremony's band, or one a desk doesn't take.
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
        /// A frame other than `Release` held a value: it's dropped.
        public static let tripwire = "tripwire"
        /// A `Release` for a request that isn't open (unknown, answered, withdrawn or
        /// expired): its values were never read.
        public static let releaseNotOpen = "release-not-open"

        public static let all: Set<String> = [
            wireVersion, unexpectedFrame, unauthenticated, enrollSequence, enrollToken, enrollProof, enrollInternal, tripwire, releaseNotOpen,
        ]
    }

    // MARK: - Frames

    /// Phone → Mac, first on every session stream.
    public struct Hello: WireFrame, Equatable {
        public static let frameType = FrameType.hello
        public var versions: [UInt8]
        /// The client's build, for the log on the Mac: "Threshold for iPhone 0.3 (1)".
        public var client: String
        /// The fields the phone's vault answers: names only, never a value.
        public var fields: [AutofillField]
        /// The phone's APNs device token, once it has one (work item 6): the Mac's way to
        /// tell the phone an ask is waiting while the app is closed. An address, not a value.
        public var push: Data?
        /// The sources the phone can run grants on (milestone 6): written only when there are
        /// some, and a source this build doesn't know is left out.
        public var sources: [GrantSource]
        /// Whether the phone can say which of a site's own times the person is free for first
        /// (milestone 9), as this build's does with its calendar. Written only when it can: an
        /// older phone's never says so, and the Mac doesn't ask it.
        public var siteTimes: Bool
        /// Whether the phone shows what a site's form needs and nobody said (`BoxAsk`, milestone 9). Written only when it
        /// does: an older phone's never says so, and the Mac doesn't ask it.
        public var boxes: Bool

        public init(versions: [UInt8] = LinkWire.dialects, client: String, fields: [AutofillField] = [], push: Data? = nil,
                    sources: [GrantSource] = [], siteTimes: Bool? = nil, boxes: Bool = false) {
            self.versions = versions
            self.client = client
            self.fields = fields
            self.push = push
            self.sources = sources
            self.siteTimes = siteTimes ?? sources.contains(.calendar)
            self.boxes = boxes
        }

        private enum CodingKeys: String, CodingKey { case versions, client, fields, push, sources, siteTimes, boxes }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            versions = try container.decode([UInt8].self, forKey: .versions)
            client = try container.decode(String.self, forKey: .client)
            fields = try container.decode([AutofillField].self, forKey: .fields)
            push = try container.decodeIfPresent(Data.self, forKey: .push)
            sources = try (container.decodeIfPresent([String].self, forKey: .sources) ?? []).compactMap(GrantSource.init(rawValue:))
            siteTimes = try container.decodeIfPresent(Bool.self, forKey: .siteTimes) ?? false
            boxes = try container.decodeIfPresent(Bool.self, forKey: .boxes) ?? false
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(versions, forKey: .versions)
            try container.encode(client, forKey: .client)
            try container.encode(fields, forKey: .fields)
            try container.encodeIfPresent(push, forKey: .push)
            if !sources.isEmpty { try container.encode(sources, forKey: .sources) }
            if siteTimes { try container.encode(true, forKey: .siteTimes) }
            if boxes { try container.encode(true, forKey: .boxes) }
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
