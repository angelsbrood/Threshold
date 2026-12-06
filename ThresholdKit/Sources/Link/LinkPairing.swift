// The pairing ceremony: the phone scans the Mac's QR, proves it holds its keys, and leaves
// with a certificate from the Mac's CA that the session listener admits.
//
// Ported from Reach (angelsbrood/Reach b36e9e2): reachd's `EnrollmentService` and
// `PairCommand`, and Keeper's `EnrollmentClient`, with these differences, each for a reason:
// - The token lives in the Mac app's memory, never in a file: Reach's `reachd pair` and its
//   daemon are separate processes, and here one process owns both.
// - Nothing is admitted before `EnrollComplete`. Reach's session listener trusts any leaf
//   its CA signed; Threshold's admits only the paired phone's leaf.
// - The release key (item 6) takes the place of Reach's mesh key in the proof, which gains a
//   context prefix.
// - The phone's leaf names a random id, never the device; there's no WireGuard provision.

import CryptoKit
import Envelope
import Fields
import Foundation
import Network
@preconcurrency import Security
import Synchronization

// MARK: - Frames

extension LinkWire {
    /// Phone → Mac, first on the ceremony's stream.
    public struct EnrollBegin: WireFrame, Equatable {
        public static let frameType = FrameType.enrollBegin
        /// The QR's token. The ceremony's log records this frame's size, never its body.
        public var token: String
        /// The generic name iOS gives without the user-assigned name entitlement: "iPhone".
        public var deviceName: String
        public var versions: [UInt8]

        public init(token: String, deviceName: String, versions: [UInt8] = LinkWire.dialects) {
            self.token = token
            self.deviceName = deviceName
            self.versions = versions
        }
    }

    public struct EnrollChallenge: WireFrame, Equatable {
        public static let frameType = FrameType.enrollChallenge
        /// 32 random bytes.
        public var nonce: Data
        public var version: UInt8

        public init(nonce: Data, version: UInt8) {
            self.nonce = nonce
            self.version = version
        }
    }

    public struct EnrollCertRequest: WireFrame, Equatable {
        public static let frameType = FrameType.enrollCertRequest
        /// The device key's public key, X9.63 (65 bytes): the session certificate's key.
        public var devicePub: Data
        /// The release key's public key, X9.63: Face ID gates every use (item 6).
        public var releasePub: Data
        /// The device key's DER ECDSA signature over `PairingProof.message`.
        public var proof: Data

        public init(devicePub: Data, releasePub: Data, proof: Data) {
            self.devicePub = devicePub
            self.releasePub = releasePub
            self.proof = proof
        }
    }

    public struct EnrollGrant: WireFrame, Equatable {
        public static let frameType = FrameType.enrollGrant
        public var deviceCertDER: Data
        public var caCertDER: Data

        public init(deviceCertDER: Data, caCertDER: Data) {
            self.deviceCertDER = deviceCertDER
            self.caCertDER = caCertDER
        }
    }

    /// Phone → Mac: the identity is stored (`ok`), or it couldn't be.
    public struct EnrollComplete: WireFrame, Equatable {
        public static let frameType = FrameType.enrollComplete
        public var ok: Bool

        public init(ok: Bool) {
            self.ok = ok
        }
    }

    /// Mac → phone: the Mac keeps the record, and admits the certificate from now on.
    public struct EnrollConfirmed: WireFrame, Equatable {
        public static let frameType = FrameType.enrollConfirmed

        public init() {}
    }
}

// MARK: - The QR

/// The pairing QR's content, schema version 1 of Threshold's own: sorted-keys JSON in raw
/// UTF-8. It names the cluster by its CA's hash, as `HelloAck` does.
public struct PairingPayload: Codable, Sendable, Equatable {
    public static let schema = 1

    public var v: Int
    /// The Bonjour service's name: "Threshold" and the start of the hash.
    public var name: String
    /// The Mac's addresses, as the roads give them.
    public var addrs: [String]
    /// The ceremony's port.
    public var port: UInt16
    /// The session listener's port.
    public var sport: UInt16
    /// The CA's hash, base64url, as the TXT record has it.
    public var ca: String
    /// The one-time token, base64url of 32 bytes.
    public var token: String

    public init(name: String, addrs: [String], port: UInt16 = LinkWire.enrollPort, sport: UInt16 = LinkWire.port, ca: String, token: String) {
        v = Self.schema
        self.name = name
        self.addrs = addrs
        self.port = port
        self.sport = sport
        self.ca = ca
        self.token = token
    }

    /// The QR's bytes.
    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Strings, integers and arrays of them: encoding can't fail.
        return try! encoder.encode(self)
    }

    /// A scanned QR's text, checked. The error says what's wrong, never a value.
    public static func parse(_ text: String) throws -> PairingPayload {
        guard let payload = try? JSONDecoder().decode(PairingPayload.self, from: Data(text.utf8)) else {
            throw LinkPairingError.badPayload("it isn't a Threshold pairing code")
        }
        guard payload.v == schema else {
            throw LinkPairingError.badPayload("its schema is version \(payload.v), and this build reads \(schema)")
        }
        guard LinkWire.data(base64url: payload.ca)?.count == 32 else {
            throw LinkPairingError.badPayload("its CA hash isn't 32 bytes")
        }
        guard payload.token.count == 43, LinkWire.data(base64url: payload.token)?.count == 32 else {
            throw LinkPairingError.badPayload("its token isn't 32 bytes")
        }
        guard !payload.addrs.isEmpty, payload.addrs.allSatisfy({ IPv4Address($0) != nil || IPv6Address($0) != nil }) else {
            throw LinkPairingError.badPayload("it names no address to dial")
        }
        guard payload.port != 0, payload.sport != 0, !payload.name.isEmpty, payload.name.count <= 64 else {
            throw LinkPairingError.badPayload("its ports or name are out of range")
        }
        return payload
    }
}

// MARK: - The proof

/// The proof of possession: one signature by the device key over the nonce and both public
/// keys, so one gesture binds both keys to this ceremony.
public enum PairingProof {
    /// The context, so the device key's signature can't be lifted into another protocol.
    public static let context = Data("threshold-enroll/0 proof".utf8)

    public static func message(nonce: Data, devicePub: Data, releasePub: Data) -> Data {
        context + nonce + devicePub + releasePub
    }

    /// True only if both keys are P-256 X9.63 points and `request.proof` is the device key's
    /// signature over this ceremony's message.
    public static func verify(_ request: LinkWire.EnrollCertRequest, nonce: Data) -> Bool {
        guard nonce.count == 32,
              let device = try? P256.Signing.PublicKey(x963Representation: request.devicePub),
              (try? P256.Signing.PublicKey(x963Representation: request.releasePub)) != nil,
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: request.proof)
        else { return false }
        return device.isValidSignature(signature, for: message(nonce: nonce, devicePub: request.devicePub, releasePub: request.releasePub))
    }
}

// MARK: - The token

/// The QR's one-time token, in this process's memory only. One is live at a time, for 10
/// minutes, and minting another replaces it. It's spent when it's presented, so a ceremony
/// that dies after `EnrollBegin` leaves the QR spent, as in Reach. Only its digest is kept.
public final class PairingTokens: Sendable {
    public static let lifetime: TimeInterval = 600

    private let clock: @Sendable () -> Date
    private let live = Mutex<(digest: Data, deadline: Date)?>(nil)

    public init(clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
    }

    /// A new token, replacing any live one, and its deadline.
    public func mint(lifetime: TimeInterval = PairingTokens.lifetime) -> (token: String, deadline: Date) {
        var bytes = [UInt8](repeating: 0, count: 32)
        precondition(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess)
        let token = LinkWire.base64url(Data(bytes))
        let deadline = clock().addingTimeInterval(lifetime)
        live.withLock { $0 = (Data(SHA256.hash(data: Data(token.utf8))), deadline) }
        return (token, deadline)
    }

    /// Spends `token`: true only if it's the live token, before its deadline. A presented
    /// live token is spent either way; any other leaves the live one as it was.
    public func spend(_ token: String) -> Bool {
        let digest = Data(SHA256.hash(data: Data(token.utf8)))
        let now = clock()
        return live.withLock { live in
            guard let current = live, current.digest == digest else { return false }
            live = nil
            return now < current.deadline
        }
    }

    /// No token is live from now on.
    public func revoke() {
        live.withLock { $0 = nil }
    }

    /// The live token's deadline, or nil once it's spent or revoked.
    public var deadline: Date? {
        live.withLock { $0?.deadline }
    }
}

// MARK: - The Mac's record

/// The paired phone, as the Mac keeps it. One at a time: pairing again replaces it.
public struct PairedDevice: Codable, Sendable, Equatable {
    /// The random id in the leaf's `threshold://device/<id>`.
    public var id: UUID
    /// "iPhone": iOS's generic name.
    public var name: String
    public var devicePub: Data
    /// What every release must be signed with (item 6).
    public var releasePub: Data
    /// `LinkWire.fingerprint` of the leaf it was granted: what the session listener admits.
    public var leaf: String
    public var pairedAt: Date
    /// The fields its vault answers, and its APNs device token, from its latest `Hello`
    /// (item 6), so a run can ask, and the push can reach it, before the phone connects.
    public var fields: [AutofillField]?
    public var push: Data?

    public init(id: UUID, name: String, devicePub: Data, releasePub: Data, leaf: String, pairedAt: Date) {
        self.id = id
        self.name = name
        self.devicePub = devicePub
        self.releasePub = releasePub
        self.leaf = leaf
        self.pairedAt = pairedAt
    }
}

// MARK: - The Mac's side

/// The ceremony's listener on the Mac: server-authenticated TLS (the CA in its chain), up
/// only while a token is live.
///
/// `EnrollBegin` (the dialect, then the token, which is spent), `EnrollChallenge`,
/// `EnrollCertRequest` (the proof), `EnrollGrant` (a leaf from `issue`), `EnrollComplete`
/// (then `commit`, and only then is anything admitted), `EnrollConfirmed`.
public final class LinkPairingHost: Sendable {
    /// What the pairing window shows.
    public enum Event: Sendable, Equatable {
        /// A phone presented the live token.
        case presented
        /// A ceremony was refused with `code`.
        case refused(code: String)
        /// A ceremony ended before `EnrollComplete(ok: true)`: nothing was admitted.
        case abandoned
        /// The record is committed, and the phone is admitted.
        case paired
    }

    /// What `issue` is asked to certify.
    public struct Request: Sendable, Equatable {
        public let id: UUID
        public let deviceName: String
        public let devicePub: Data
        public let releasePub: Data
    }

    private let identity: SecIdentity
    private let ca: SecCertificate
    private let caDER: Data
    private let tokens: PairingTokens
    private let clock: @Sendable () -> Date
    private let issue: @Sendable (Request) throws -> Data
    private let commit: @Sendable (PairedDevice) async throws -> Void
    private let events: @Sendable (Event) -> Void
    private let server: LinkServer

    public var log: LinkLog { server.log }

    /// `identity` is the session listener's; `ca` goes in its chain. `issue` returns a client
    /// leaf's DER for the request; `commit` keeps the record and admits its leaf.
    public init(
        identity: SecIdentity,
        ca: SecCertificate,
        tokens: PairingTokens,
        log: LinkLog,
        grace: Duration = .seconds(1),
        clock: @escaping @Sendable () -> Date = { Date() },
        issue: @escaping @Sendable (Request) throws -> Data,
        commit: @escaping @Sendable (PairedDevice) async throws -> Void,
        events: @escaping @Sendable (Event) -> Void = { _ in }
    ) {
        self.identity = identity
        self.ca = ca
        caDER = SecCertificateCopyData(ca) as Data
        self.tokens = tokens
        self.clock = clock
        self.issue = issue
        self.commit = commit
        self.events = events
        server = LinkServer(log: log, grace: grace)
    }

    /// Binds `port` (0: any free port), advertises `_threshold-enroll._udp` as `name` if it's
    /// given, and returns the bound port.
    @discardableResult
    public func start(port: UInt16 = LinkWire.enrollPort, prohibitTunnels: Bool = true, advertise name: String?) async throws -> UInt16 {
        let caHash = LinkWire.fingerprint(caDER)
        return try await server.start(LinkTLS.enrollServerOptions(identity: identity, ca: ca), port: port, prohibitTunnels: prohibitTunnels,
                                      advertise: name.map { ($0, LinkWire.enrollBonjourType, LinkWire.txt(caHash: caHash)) }) { [self] stream, tunnel in
            await serve(stream, on: tunnel)
        }
    }

    public func stop() {
        server.stop()
    }

    private func serve(_ stream: LinkStream, on tunnel: LinkTunnel) async {
        let session = log.newSession()
        var frames = stream.frames.makeAsyncIterator()

        guard case .frame(let first) = await server.read(&frames, session, stream, tunnel) else { return }
        guard first.type == .enrollBegin, let begin = try? first.decode(LinkWire.EnrollBegin.self) else {
            return await server.refuse(stream, tunnel, session, code: LinkWire.Code.enrollSequence, "the ceremony opens with EnrollBegin, not \(first.type)")
        }
        // Before the token: a phone that speaks no dialect here keeps its QR.
        guard let version = LinkWire.negotiate(offered: begin.versions) else {
            return await server.refuse(stream, nil, session, code: LinkWire.Code.wireVersion,
                                       "this Mac speaks dialect \(LinkWire.dialects.map(String.init).joined(separator: ", ")); the phone offered \(begin.versions.map(String.init).joined(separator: ", "))")
        }
        guard tokens.spend(begin.token) else {
            events(.refused(code: LinkWire.Code.enrollToken))
            return await server.refuse(stream, nil, session, code: LinkWire.Code.enrollToken,
                                       "this QR is spent or expired: open Threshold on the Mac for a new one")
        }
        events(.presented)

        var nonce = [UInt8](repeating: 0, count: 32)
        precondition(SecRandomCopyBytes(kSecRandomDefault, nonce.count, &nonce) == errSecSuccess)
        guard (try? await server.send(LinkWire.EnrollChallenge(nonce: Data(nonce), version: version), on: stream, session)) != nil else {
            return abandon(session, stream)
        }
        guard case .frame(let second) = await server.read(&frames, session, stream, tunnel) else { return events(.abandoned) }
        guard second.type == .enrollCertRequest, let request = try? second.decode(LinkWire.EnrollCertRequest.self) else {
            events(.abandoned)
            return await server.refuse(stream, tunnel, session, code: LinkWire.Code.enrollSequence, "after EnrollChallenge comes EnrollCertRequest, not \(second.type)")
        }
        guard PairingProof.verify(request, nonce: Data(nonce)) else {
            events(.refused(code: LinkWire.Code.enrollProof))
            return await server.refuse(stream, nil, session, code: LinkWire.Code.enrollProof, "the proof of possession didn't verify")
        }

        let id = UUID()
        let name = String(begin.deviceName.prefix(64))
        let leaf: Data
        do {
            leaf = try issue(Request(id: id, deviceName: name, devicePub: request.devicePub, releasePub: request.releasePub))
        } catch {
            events(.refused(code: LinkWire.Code.enrollInternal))
            return await server.refuse(stream, nil, session, code: LinkWire.Code.enrollInternal, "the Mac couldn't issue the certificate")
        }
        guard (try? await server.send(LinkWire.EnrollGrant(deviceCertDER: leaf, caCertDER: caDER), on: stream, session)) != nil else {
            return abandon(session, stream)
        }

        guard case .frame(let third) = await server.read(&frames, session, stream, tunnel) else { return events(.abandoned) }
        guard third.type == .enrollComplete, let complete = try? third.decode(LinkWire.EnrollComplete.self) else {
            events(.abandoned)
            return await server.refuse(stream, tunnel, session, code: LinkWire.Code.enrollSequence, "the ceremony ends with EnrollComplete, not \(third.type)")
        }
        guard complete.ok else {
            log.event(session, .ended, code: "not-installed")
            return abandon(session, stream, logged: true)
        }
        let device = PairedDevice(id: id, name: name, devicePub: request.devicePub, releasePub: request.releasePub,
                                  leaf: LinkWire.fingerprint(leaf), pairedAt: clock())
        do {
            try await commit(device)
        } catch {
            events(.refused(code: LinkWire.Code.enrollInternal))
            return await server.refuse(stream, nil, session, code: LinkWire.Code.enrollInternal, "the Mac couldn't keep the pairing")
        }
        log.event(session, .paired)
        events(.paired)
        try? await server.send(LinkWire.EnrollConfirmed(), on: stream, session)
        stream.finishSending()
    }

    private func abandon(_ session: Int, _ stream: LinkStream, logged: Bool = false) {
        if !logged { log.event(session, .ended, code: "send-failed") }
        stream.cancel()
        events(.abandoned)
    }
}

// MARK: - The phone's side

/// The phone's two keys for a ceremony. Threshold for iPhone makes both in the Secure Enclave
/// (software keys stand in in the Simulator); tests use software keys.
public protocol PairingKeys: Sendable {
    /// X9.63 of the device key: the session certificate's key.
    var devicePublicKey: Data { get }
    /// X9.63 of the release key.
    var releasePublicKey: Data { get }
    /// A DER ECDSA P-256 SHA-256 signature by the device key.
    func signWithDeviceKey(_ message: Data) throws -> Data
}

public enum LinkPairingError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The scanned code isn't a usable pairing QR; the reason names no value.
    case badPayload(String)
    /// The Mac sent `ErrorFrame`.
    case refused(code: String, message: String)
    /// The Mac sent a frame the ceremony doesn't allow there.
    case unexpected(String)
    /// The grant's CA isn't the one the QR named.
    case wrongCA
    /// The granted leaf doesn't carry this phone's device key, or doesn't chain to the CA.
    case wrongLeaf(String)
    /// The phone couldn't store its identity, and told the Mac so.
    case notInstalled(String)
    /// No answer in time, or none at all.
    case noAnswer(String)

    public var description: String {
        switch self {
        case .badPayload(let why): "the code can't be used: \(why)"
        case .refused(let code, let message): "the Mac refused the pairing (\(code)): \(message)"
        case .unexpected(let type): "the Mac sent \(type), which the ceremony doesn't allow there"
        case .wrongCA: "the Mac's CA isn't the one the code named"
        case .wrongLeaf(let why): "the Mac's certificate can't be used: \(why)"
        case .notInstalled(let why): "this phone couldn't keep its certificate: \(why)"
        case .noAnswer(let what): "no \(what) came in time"
        }
    }
}

public enum LinkPairing {
    /// The certificate the Mac granted, and its CA.
    public struct Grant: Sendable, Equatable {
        public let leafDER: Data
        public let caDER: Data
    }

    /// Runs the ceremony against `payload`'s Mac. It races the QR's addresses with the
    /// Bonjour service whose TXT names the QR's CA, and runs the ceremony on the first stream
    /// that opens; the token is single-use, so only the dial is raced. `install` stores the
    /// identity; the Mac admits it only once the phone says it did.
    public static func pair(
        _ payload: PairingPayload,
        keys: some PairingKeys,
        deviceName: String,
        timeout: Double = 20,
        bonjour: Bool = true,
        install: (Grant) async throws -> Void
    ) async throws -> Grant {
        let parameters = { LinkTLS.parameters(LinkTLS.enrollClientOptions(caHash: payload.ca)) }
        var attempts: [@Sendable () async throws -> LinkStream] = payload.addrs.map { address in
            let parameters = parameters()
            return { try await LinkDialer(endpoint: .hostPort(host: .init(address), port: .init(rawValue: payload.port)!), parameters: parameters).openStream(timeout: timeout) }
        }
        if bonjour {
            let parameters = parameters()
            attempts.append {
                guard let service = await LinkBrowser.find(caHash: payload.ca, type: LinkWire.enrollBonjourType, timeout: timeout) else {
                    throw LinkPairingError.noAnswer("Bonjour service")
                }
                return try await LinkDialer(endpoint: service.endpoint, parameters: parameters).openStream(timeout: timeout)
            }
        }
        let stream = try await LinkSession.first(of: attempts, discard: { $0.cancel() })
        defer { stream.cancel() }
        let frames = Box(stream.frames.makeAsyncIterator())

        _ = try await stream.send(LinkWire.EnrollBegin(token: payload.token, deviceName: deviceName))
        let challenge = try await next(LinkWire.EnrollChallenge.self, from: frames, timeout: timeout)
        guard LinkWire.dialects.contains(challenge.version), challenge.nonce.count == 32 else {
            throw LinkPairingError.unexpected("a challenge in dialect \(challenge.version) with a \(challenge.nonce.count)-byte nonce")
        }

        let devicePub = keys.devicePublicKey
        let releasePub = keys.releasePublicKey
        let proof = try keys.signWithDeviceKey(PairingProof.message(nonce: challenge.nonce, devicePub: devicePub, releasePub: releasePub))
        _ = try await stream.send(LinkWire.EnrollCertRequest(devicePub: devicePub, releasePub: releasePub, proof: proof))
        let granted = try await next(LinkWire.EnrollGrant.self, from: frames, timeout: timeout)
        guard LinkWire.fingerprint(granted.caCertDER) == payload.ca else { throw LinkPairingError.wrongCA }
        try check(leaf: granted.deviceCertDER, ca: granted.caCertDER, devicePub: devicePub)

        let grant = Grant(leafDER: granted.deviceCertDER, caDER: granted.caCertDER)
        do {
            try await install(grant)
        } catch {
            _ = try? await stream.send(LinkWire.EnrollComplete(ok: false))
            stream.finishSending()
            throw LinkPairingError.notInstalled("\(error)")
        }
        _ = try await stream.send(LinkWire.EnrollComplete(ok: true))
        stream.finishSending()
        _ = try await next(LinkWire.EnrollConfirmed.self, from: frames, timeout: 10)
        return grant
    }

    /// The granted leaf carries `devicePub` and chains to `ca` for client authentication.
    static func check(leaf der: Data, ca caDER: Data, devicePub: Data) throws {
        guard let leaf = SecCertificateCreateWithData(nil, der as CFData), let ca = SecCertificateCreateWithData(nil, caDER as CFData) else {
            throw LinkPairingError.wrongLeaf("it isn't a certificate")
        }
        guard let key = SecCertificateCopyKey(leaf), SecKeyCopyExternalRepresentation(key, nil) as Data? == devicePub else {
            throw LinkPairingError.wrongLeaf("it doesn't carry this phone's device key")
        }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(leaf, SecPolicyCreateBasicX509(), &trust) == errSecSuccess, let trust,
              LinkTLS.verify(trust, anchors: [ca], verifyingClient: true)
        else { throw LinkPairingError.wrongLeaf("it doesn't chain to the Mac's CA for a client") }
    }

    /// The next frame, if it's an `F`. An `ErrorFrame` is the Mac's refusal.
    private static func next<F: WireFrame<LinkWire.FrameType>>(
        _ type: F.Type,
        from frames: Box<AsyncThrowingStream<RawFrame<LinkWire.FrameType>, Error>.AsyncIterator>,
        timeout: Double
    ) async throws -> F {
        try await within(timeout, or: LinkPairingError.noAnswer("\(F.frameType)")) {
            switch await FrameEnding.next(from: &frames.value) {
            case .frame(let raw) where raw.type == F.frameType:
                return try raw.decode(F.self)
            case .frame(let raw) where raw.type == .errorFrame:
                let error = try raw.decode(LinkWire.ErrorFrame.self)
                throw LinkPairingError.refused(code: error.code, message: error.message)
            case .frame(let raw):
                throw LinkPairingError.unexpected("\(raw.type)")
            case .closed:
                throw LinkPairingError.noAnswer("\(F.frameType): the Mac closed the stream")
            case .broke(let error):
                throw error
            }
        }
    }
}
