import CryptoKit
import Envelope
import Foundation
@testable import Link
import LinkCA
import Network
@preconcurrency import Security
import Synchronization
import Testing
import X509

/// A phone's two keys in software, as the tests' stand-in for the Secure Enclave.
struct SoftwareKeys: PairingKeys {
    let device = SoftwareKey.mint()
    let release = SoftwareKey.mint()
    /// Signs with the release key instead: a proof that mustn't verify.
    var signsWithTheWrongKey = false
    /// Offers these bytes as the release key instead.
    var releaseOverride: Data?

    var devicePublicKey: Data { device.publicKey.x963Representation }
    var releasePublicKey: Data { releaseOverride ?? release.publicKey.x963Representation }

    func signWithDeviceKey(_ message: Data) throws -> Data {
        try (signsWithTheWrongKey ? release : device).signature(for: message).derRepresentation
    }

    /// The identity a phone would store for `grant`, through PKCS#12 since the tests have no
    /// Keychain.
    func identity(_ grant: LinkPairing.Grant) throws -> SecIdentity {
        let certificate = try Certificate(derEncoded: Array(grant.leafDER))
        return try LinkIdentity.identity(pkcs12: PKCS12.export(certificate: certificate, key: device, passphrase: TestCA.passphrase), passphrase: TestCA.passphrase)
    }
}

final class Clock: Sendable {
    private let now = Mutex(Date())
    var date: Date { now.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { now.withLock { $0 += seconds } }
}

/// The Mac's two listeners on loopback with a test CA: the ceremony's, and the session
/// listener it admits phones to.
final class PairingFixture: Sendable {
    let test: TestCA
    let anchor: SecCertificate
    let hash: String
    let clock: Clock
    let tokens: PairingTokens
    let sessions: LinkHost
    let ceremony: LinkPairingHost
    let sessionPort: UInt16
    let enrollPort: UInt16
    let record: Holder<PairedDevice?>
    let events: Collected<LinkPairingHost.Event>

    /// `issue` stands in for the CA's grant, for a Mac that grants the wrong leaf;
    /// `commitFails` makes the Mac unable to keep the record.
    init(logURL: URL? = nil, issue: (@Sendable (TestCA, LinkPairingHost.Request) throws -> Data)? = nil, commitFails: Bool = false) async throws {
        let test = try TestCA()
        let anchor = try test.ca.secCertificate()
        let hash = try test.ca.hash
        let server = try test.identity(.server)
        let clock = Clock()
        let tokens = PairingTokens(clock: { clock.date })
        let sessions = LinkHost(identity: server, clientAnchors: [anchor], caHash: hash, admitted: [], log: LinkLog(url: nil), grace: .milliseconds(300), roads: { _ in [] })
        let record = Holder<PairedDevice?>(nil)
        let events = Collected<LinkPairingHost.Event>()
        let ca = test.ca
        struct CantKeep: Error {}
        let ceremony = LinkPairingHost(
            identity: server, ca: anchor, tokens: tokens, log: LinkLog(url: logURL), grace: .milliseconds(300), clock: { clock.date },
            issue: { request in try issue.map { try $0(test, request) } ?? ca.grant(device: request.id, publicKeyX963: request.devicePub) },
            commit: { device in
                if commitFails { throw CantKeep() }
                record.set(device)
                sessions.admit(only: [device.leaf])
            },
            events: { events.add($0) })
        self.test = test
        self.anchor = anchor
        self.hash = hash
        self.clock = clock
        self.tokens = tokens
        self.sessions = sessions
        self.ceremony = ceremony
        self.record = record
        self.events = events
        sessionPort = try await sessions.start(port: 0, advertise: nil)
        enrollPort = try await ceremony.start(port: 0, advertise: nil)
    }

    deinit {
        ceremony.stop()
        sessions.stop()
    }

    var paired: PairedDevice? { record.value }

    func payload(token: String, ca: String? = nil) -> PairingPayload {
        PairingPayload(name: LinkWire.serviceName(caHash: hash, prefix: "Threshold test"), addrs: ["127.0.0.1"], port: enrollPort, sport: sessionPort, ca: ca ?? hash, token: token)
    }

    func pair(_ payload: PairingPayload, keys: SoftwareKeys = SoftwareKeys(), install: (LinkPairing.Grant) async throws -> Void = { _ in }) async throws -> LinkPairing.Grant {
        try await LinkPairing.pair(payload, keys: keys, deviceName: "iPhone", timeout: 5, bonjour: false, install: install)
    }

    /// A session on the granted certificate.
    func session(_ identity: SecIdentity) async throws -> LinkSession {
        try await LinkSession.open(.hostPort(host: "127.0.0.1", port: .init(rawValue: sessionPort)!),
                                   parameters: LinkTLS.parameters(LinkTLS.clientOptions(identity: identity, serverAnchors: [anchor])), client: "tests", timeout: 5)
    }

    /// True if a session on `identity` is refused at TLS: it fails with an error that isn't
    /// the session's (not the second lock's `ErrorFrame`, nor a missing `HelloAck`).
    func refusedAtTLS(_ identity: SecIdentity) async -> Bool {
        switch await outcome({ try await session(identity) }) {
        case .success(let session):
            session.close()
            return false
        case .failure(let error):
            return !(error is LinkSessionError)
        }
    }

    /// A raw stream to the ceremony, past its TLS, with nothing sent.
    func rawStream() async throws -> LinkStream {
        try await LinkDialer(endpoint: .hostPort(host: "127.0.0.1", port: .init(rawValue: enrollPort)!),
                             parameters: LinkTLS.parameters(LinkTLS.enrollClientOptions(caHash: hash))).openStream(timeout: 5)
    }

    func eventually(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }
}

final class Holder<T: Sendable>: Sendable {
    private let mutex: Mutex<T>
    init(_ value: T) { mutex = Mutex(value) }
    var value: T { mutex.withLock { $0 } }
    func set(_ value: T) { mutex.withLock { $0 = value } }
}

func outcome<T>(_ body: () async throws -> T) async -> Result<T, Error> {
    do { return .success(try await body()) } catch { return .failure(error) }
}

@Suite(.serialized) struct LinkPairingTests {
    // MARK: - The ceremony

    @Test func aCeremonyPairsAndItsCertificateOpensASession() async throws {
        let fixture = try await PairingFixture()
        let keys = SoftwareKeys()
        let token = fixture.tokens.mint().token
        let grant = try await fixture.pair(fixture.payload(token: token), keys: keys) { grant in
            // While the phone stores its identity, the Mac admits nothing yet.
            #expect(fixture.paired == nil)
            let identity = try keys.identity(grant)
            #expect(await fixture.refusedAtTLS(identity), "admitted before EnrollComplete")
        }

        let paired = try #require(fixture.paired)
        #expect(paired.name == "iPhone")
        #expect(paired.devicePub == keys.devicePublicKey)
        #expect(paired.releasePub == keys.releasePublicKey)
        #expect(paired.leaf == LinkWire.fingerprint(grant.leafDER))
        #expect(LinkWire.fingerprint(grant.caDER) == fixture.hash)
        let leaf = try Certificate(derEncoded: Array(grant.leafDER))
        #expect(leaf.subject.description.contains("Threshold for iPhone"))
        #expect(try leaf.extensions.subjectAlternativeNames?.contains(.uniformResourceIdentifier("threshold://device/\(paired.id.uuidString.lowercased())")) == true)
        #expect(fixture.events.all == [.presented, .paired])
        #expect(fixture.tokens.deadline == nil, "the token is spent")

        let session = try await fixture.session(keys.identity(grant))
        defer { session.close() }
        try await session.ping()
    }

    @Test func aSpentTokenIsRefused() async throws {
        let fixture = try await PairingFixture()
        let payload = fixture.payload(token: fixture.tokens.mint().token)
        _ = try await fixture.pair(payload)
        let first = fixture.paired
        await #expect(throws: LinkPairingError.refused(code: "enroll-token", message: "this QR is spent or expired: open Threshold on the Mac for a new one")) {
            try await fixture.pair(payload)
        }
        #expect(fixture.paired == first)
    }

    @Test func anExpiredTokenIsRefused() async throws {
        let fixture = try await PairingFixture()
        let payload = fixture.payload(token: fixture.tokens.mint().token)
        fixture.clock.advance(PairingTokens.lifetime + 1)
        await #expect(throws: LinkPairingError.self) { try await fixture.pair(payload) }
        #expect(fixture.events.all == [.refused(code: "enroll-token")])
        #expect(fixture.paired == nil)
    }

    @Test func aTokenNotMintedHereIsRefused() async throws {
        let fixture = try await PairingFixture()
        _ = fixture.tokens.mint()
        let other = PairingTokens().mint().token
        await #expect(throws: LinkPairingError.self) { try await fixture.pair(fixture.payload(token: other)) }
        #expect(fixture.tokens.deadline != nil, "a wrong token leaves the live one live")
        #expect(fixture.paired == nil)
    }

    /// A QR naming another CA: the phone refuses the Mac at TLS, before it sends the token.
    @Test func aWrongCAHashIsRefusedAtTLS() async throws {
        let fixture = try await PairingFixture()
        let payload = fixture.payload(token: fixture.tokens.mint().token, ca: try TestCA().ca.hash)
        do {
            _ = try await fixture.pair(payload)
            Issue.record("paired against another CA's hash")
        } catch let error as LinkPairingError {
            Issue.record("got past TLS: \(error)")
        } catch {}
        #expect(fixture.tokens.deadline != nil, "the token never left the phone")
        #expect(fixture.ceremony.log.entries.isEmpty)
        #expect(fixture.paired == nil)
    }

    @Test func aBadProofIsRefused() async throws {
        let fixture = try await PairingFixture()
        var keys = SoftwareKeys()
        keys.signsWithTheWrongKey = true
        await #expect(throws: LinkPairingError.refused(code: "enroll-pop", message: "the proof of possession didn't verify")) {
            try await fixture.pair(fixture.payload(token: fixture.tokens.mint().token), keys: keys)
        }
        #expect(fixture.paired == nil)
    }

    /// The phone couldn't store its identity: it says so, and the Mac admits nothing.
    @Test func aPhoneThatCantStoreItsIdentityIsntAdmitted() async throws {
        let fixture = try await PairingFixture()
        let keys = SoftwareKeys()
        let kept = Collected<LinkPairing.Grant>()
        struct Full: Error {}
        await #expect(throws: LinkPairingError.notInstalled("Full()")) {
            try await fixture.pair(fixture.payload(token: fixture.tokens.mint().token), keys: keys) { kept.add($0); throw Full() }
        }
        #expect(await fixture.eventually { fixture.events.all.last == .abandoned })
        #expect(fixture.paired == nil)
        let grant = try #require(kept.all.first)
        #expect(try await fixture.refusedAtTLS(keys.identity(grant)))
    }

    /// A phone that leaves after the grant: the certificate it got is refused at TLS.
    @Test func aCeremonyThatDiesAfterTheGrantAdmitsNothing() async throws {
        let fixture = try await PairingFixture()
        let keys = SoftwareKeys()
        let token = fixture.tokens.mint().token
        let stream = try await fixture.rawStream()
        var frames = stream.frames.makeAsyncIterator()
        _ = try await stream.send(LinkWire.EnrollBegin(token: token, deviceName: "iPhone"))
        guard case .frame(let raw)? = await next(&frames) else { Issue.record("no challenge"); return }
        let challenge = try raw.decode(LinkWire.EnrollChallenge.self)
        let proof = try keys.signWithDeviceKey(PairingProof.message(nonce: challenge.nonce, devicePub: keys.devicePublicKey, releasePub: keys.releasePublicKey))
        _ = try await stream.send(LinkWire.EnrollCertRequest(devicePub: keys.devicePublicKey, releasePub: keys.releasePublicKey, proof: proof))
        guard case .frame(let granted)? = await next(&frames) else { Issue.record("no grant"); return }
        let grant = try granted.decode(LinkWire.EnrollGrant.self)
        stream.cancel()

        #expect(await fixture.eventually { fixture.events.all.last == .abandoned })
        #expect(fixture.paired == nil)
        #expect(try await fixture.refusedAtTLS(keys.identity(LinkPairing.Grant(leafDER: grant.deviceCertDER, caDER: grant.caCertDER))))
    }

    /// Pairing again replaces the phone: the old certificate's session ends, and it's refused
    /// at TLS from then on.
    @Test func aRePairRefusesTheOldCertificate() async throws {
        let fixture = try await PairingFixture()
        let oldKeys = SoftwareKeys()
        let oldGrant = try await fixture.pair(fixture.payload(token: fixture.tokens.mint().token), keys: oldKeys)
        let oldIdentity = try oldKeys.identity(oldGrant)
        let oldSession = try await fixture.session(oldIdentity)
        defer { oldSession.close() }
        try await oldSession.ping()

        let newKeys = SoftwareKeys()
        let newGrant = try await fixture.pair(fixture.payload(token: fixture.tokens.mint().token), keys: newKeys)
        #expect(fixture.paired?.leaf == LinkWire.fingerprint(newGrant.leafDER))
        #expect(await fixture.eventually { oldSession.endedNow != nil }, "the old phone's session went on")
        #expect(await fixture.refusedAtTLS(oldIdentity))
        let newSession = try await fixture.session(newKeys.identity(newGrant))
        defer { newSession.close() }
        try await newSession.ping()
    }

    @Test func twoPhonesRacingForOneQRPairOnce() async throws {
        let fixture = try await PairingFixture()
        let payload = fixture.payload(token: fixture.tokens.mint().token)
        async let first = outcome { try await fixture.pair(payload) }
        async let second = outcome { try await fixture.pair(payload) }
        let results = await [first, second]
        #expect(results.filter { if case .success = $0 { true } else { false } }.count == 1)
        #expect(results.contains {
            if case .failure(let error) = $0, case .refused(code: "enroll-token", _)? = error as? LinkPairingError { true } else { false }
        })
    }

    /// The release key must be a P-256 point too, though only the device key signs.
    @Test func aReleaseKeyThatIsntAPointIsRefused() async throws {
        let fixture = try await PairingFixture()
        let (token, _) = fixture.tokens.mint()
        var keys = SoftwareKeys()
        keys.releaseOverride = Data([4] + [UInt8](repeating: 1, count: 64))
        let result = await outcome { try await fixture.pair(fixture.payload(token: token), keys: keys) }
        guard case .failure(let error) = result, case .refused(let code, _)? = error as? LinkPairingError else {
            Issue.record("expected a refusal, got \(result)")
            return
        }
        #expect(code == LinkWire.Code.enrollProof)
        #expect(fixture.paired == nil)
    }

    /// A Mac that grants a leaf for another key: the phone refuses it, stores nothing, and
    /// nothing is admitted.
    @Test func aLeafForAnotherKeyIsRefusedByThePhone() async throws {
        let other = SoftwareKey.mint().publicKey.x963Representation
        let fixture = try await PairingFixture(issue: { test, request in try test.ca.grant(device: request.id, publicKeyX963: other) })
        let (token, _) = fixture.tokens.mint()
        let installed = Holder(false)
        let result = await outcome { try await fixture.pair(fixture.payload(token: token)) { _ in installed.set(true) } }
        guard case .failure(let error) = result, case .wrongLeaf? = error as? LinkPairingError else {
            Issue.record("expected wrongLeaf, got \(result)")
            return
        }
        #expect(!installed.value)
        #expect(await fixture.eventually { fixture.events.all.contains(.abandoned) })
        #expect(fixture.paired == nil)
    }

    /// A Mac that grants a leaf from another CA: the phone refuses it.
    @Test func aLeafFromAnotherCAIsRefusedByThePhone() async throws {
        let foreign = try TestCA()
        let fixture = try await PairingFixture(issue: { _, request in try foreign.ca.grant(device: request.id, publicKeyX963: request.devicePub) })
        let (token, _) = fixture.tokens.mint()
        let result = await outcome { try await fixture.pair(fixture.payload(token: token)) }
        guard case .failure(let error) = result, case .wrongLeaf? = error as? LinkPairingError else {
            Issue.record("expected wrongLeaf, got \(result)")
            return
        }
        #expect(fixture.paired == nil)
    }

    /// The Mac couldn't keep the record: the phone hears so, and the certificate it stored
    /// opens nothing.
    @Test func aMacThatCantKeepThePairingTellsThePhone() async throws {
        let fixture = try await PairingFixture(commitFails: true)
        let (token, _) = fixture.tokens.mint()
        let keys = SoftwareKeys()
        let granted = Holder<LinkPairing.Grant?>(nil)
        let result = await outcome { try await fixture.pair(fixture.payload(token: token), keys: keys) { granted.set($0) } }
        guard case .failure(let error) = result, case .refused(let code, _)? = error as? LinkPairingError else {
            Issue.record("expected a refusal, got \(result)")
            return
        }
        #expect(code == LinkWire.Code.enrollInternal)
        let grant = try #require(granted.value)
        #expect(try await fixture.refusedAtTLS(keys.identity(grant)))
    }

    // MARK: - The sequence

    @Test func theCeremonyOpensWithEnrollBegin() async throws {
        let fixture = try await PairingFixture()
        _ = fixture.tokens.mint()
        let stream = try await fixture.rawStream()
        defer { stream.cancel() }
        _ = try await stream.send(LinkWire.Hello(client: "tests"))
        var frames = stream.frames.makeAsyncIterator()
        guard case .frame(let raw)? = await next(&frames) else { Issue.record("no answer"); return }
        #expect(try raw.decode(LinkWire.ErrorFrame.self).code == "enroll-sequence")
        #expect(fixture.tokens.deadline != nil, "nothing was spent")
    }

    @Test func afterTheChallengeComesTheCertRequest() async throws {
        let fixture = try await PairingFixture()
        let stream = try await fixture.rawStream()
        defer { stream.cancel() }
        _ = try await stream.send(LinkWire.EnrollBegin(token: fixture.tokens.mint().token, deviceName: "iPhone"))
        var frames = stream.frames.makeAsyncIterator()
        guard case .frame(let challenge)? = await next(&frames), challenge.type == .enrollChallenge else { Issue.record("no challenge"); return }
        _ = try await stream.send(LinkWire.Ping(nonce: 1))
        guard case .frame(let raw)? = await next(&frames) else { Issue.record("no answer"); return }
        #expect(try raw.decode(LinkWire.ErrorFrame.self).code == "enroll-sequence")
        #expect(fixture.paired == nil)
    }

    /// Refused before the token: a phone that speaks no dialect here keeps its QR.
    @Test func anUnspokenDialectSpendsNothing() async throws {
        let fixture = try await PairingFixture()
        let stream = try await fixture.rawStream()
        defer { stream.cancel() }
        _ = try await stream.send(LinkWire.EnrollBegin(token: fixture.tokens.mint().token, deviceName: "iPhone", versions: [0, 2]))
        var frames = stream.frames.makeAsyncIterator()
        guard case .frame(let raw)? = await next(&frames) else { Issue.record("no answer"); return }
        #expect(try raw.decode(LinkWire.ErrorFrame.self).code == "wire-version")
        #expect(fixture.tokens.deadline != nil)
    }

    /// A ceremony frame on a session stream is refused there.
    @Test func aSessionRefusesTheCeremonysFrames() async throws {
        let fixture = try await PairingFixture()
        let keys = SoftwareKeys()
        let grant = try await fixture.pair(fixture.payload(token: fixture.tokens.mint().token), keys: keys)
        let stream = try await LinkDialer(endpoint: .hostPort(host: "127.0.0.1", port: .init(rawValue: fixture.sessionPort)!),
                                          parameters: LinkTLS.parameters(LinkTLS.clientOptions(identity: keys.identity(grant), serverAnchors: [fixture.anchor]))).openStream(timeout: 5)
        defer { stream.cancel() }
        _ = try await stream.send(LinkWire.EnrollBegin(token: "x", deviceName: "iPhone"))
        var frames = stream.frames.makeAsyncIterator()
        guard case .frame(let raw)? = await next(&frames) else { Issue.record("no answer"); return }
        #expect(try raw.decode(LinkWire.ErrorFrame.self).code == "unexpected-frame")
    }

    // MARK: - The token, the QR and the proof

    @Test func aTokenSpendsOnceEvenWhenRaced() async {
        for _ in 0..<24 {
            let tokens = PairingTokens()
            let token = tokens.mint().token
            let wins = await withTaskGroup(of: Bool.self) { group in
                for _ in 0..<8 { group.addTask { tokens.spend(token) } }
                return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
            }
            #expect(wins == 1)
        }
    }

    @Test func aNewTokenReplacesTheLiveOne() {
        let tokens = PairingTokens()
        let first = tokens.mint().token
        let second = tokens.mint().token
        #expect(first.count == 43 && LinkWire.data(base64url: first)?.count == 32)
        #expect(!tokens.spend(first))
        #expect(tokens.spend(second))
    }

    @Test func thePayloadsBytes() throws {
        let ca = LinkWire.base64url(Data(repeating: 0xFB, count: 32))
        let token = LinkWire.base64url(Data(repeating: 0xFF, count: 32))
        let payload = PairingPayload(name: "Threshold abcdef", addrs: ["192.0.2.7"], ca: ca, token: token)
        let json = String(decoding: payload.encoded(), as: UTF8.self)
        #expect(json == #"{"addrs":["192.0.2.7"],"ca":"\#(ca)","name":"Threshold abcdef","port":47391,"sport":47390,"token":"\#(token)","v":1}"#)
        #expect(try PairingPayload.parse(json) == payload)
    }

    @Test(arguments: [
        ("not JSON", "a Threshold pairing code"),
        (#"{"addrs":["192.0.2.7"],"ca":"CA","name":"Threshold","port":1,"sport":2,"token":"TOKEN","v":2}"#, "version 2"),
        (#"{"addrs":["192.0.2.7"],"ca":"AAAA","name":"Threshold","port":1,"sport":2,"token":"TOKEN","v":1}"#, "CA hash"),
        (#"{"addrs":["192.0.2.7"],"ca":"CA","name":"Threshold","port":1,"sport":2,"token":"AAAA","v":1}"#, "token"),
        (#"{"addrs":[],"ca":"CA","name":"Threshold","port":1,"sport":2,"token":"TOKEN","v":1}"#, "no address"),
        (#"{"addrs":["mac.local"],"ca":"CA","name":"Threshold","port":1,"sport":2,"token":"TOKEN","v":1}"#, "no address"),
        (#"{"addrs":["192.0.2.7"],"ca":"CA","name":"Threshold","port":0,"sport":2,"token":"TOKEN","v":1}"#, "ports"),
        (#"{"addrs":["192.0.2.7"],"ca":"CA","name":"\u200B","port":1,"sport":2,"token":"TOKEN","v":1}"#, "name"),
    ])
    func aBadPayloadSaysWhatsWrongAndNeverAValue(text: String, reason: String) {
        let ca = LinkWire.base64url(Data(repeating: 0xFB, count: 32))
        let token = LinkWire.base64url(Data(repeating: 0xFF, count: 32))
        let text = text.replacingOccurrences(of: "\"CA\"", with: "\"\(ca)\"").replacingOccurrences(of: "\"TOKEN\"", with: "\"\(token)\"")
        do {
            _ = try PairingPayload.parse(text)
            Issue.record("parsed")
        } catch {
            #expect("\(error)".contains(reason), "\(error)")
            #expect(!"\(error)".contains(token) && !"\(error)".contains(ca))
        }
    }

    @Test func theProofsBytes() throws {
        let keys = SoftwareKeys()
        let nonce = Data(repeating: 7, count: 32)
        let message = PairingProof.message(nonce: nonce, devicePub: keys.devicePublicKey, releasePub: keys.releasePublicKey)
        #expect(message == Data("threshold-enroll/0 proof".utf8) + nonce + keys.devicePublicKey + keys.releasePublicKey)
        #expect(message.count == 24 + 32 + 65 + 65)
        let request = LinkWire.EnrollCertRequest(devicePub: keys.devicePublicKey, releasePub: keys.releasePublicKey, proof: try keys.signWithDeviceKey(message))
        #expect(PairingProof.verify(request, nonce: nonce))
        #expect(!PairingProof.verify(request, nonce: Data(repeating: 8, count: 32)), "another ceremony's nonce")
        var swapped = request
        swapped.releasePub = SoftwareKey.mint().publicKey.x963Representation
        #expect(!PairingProof.verify(swapped, nonce: nonce), "another release key")
        var unprefixed = request
        unprefixed.proof = try keys.device.signature(for: nonce + keys.devicePublicKey + keys.releasePublicKey).derRepresentation
        #expect(!PairingProof.verify(unprefixed, nonce: nonce), "Reach's message, with no context")
    }

    // MARK: - The log

    @Test func theCeremonysLogNamesEachFrameAndNeverTheToken() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "pairing-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "link.jsonl")
        let fixture = try await PairingFixture(logURL: url)
        let token = fixture.tokens.mint().token
        _ = try await fixture.pair(fixture.payload(token: token))
        #expect(await fixture.eventually { fixture.ceremony.log.entries.contains { $0.type == "enrollConfirmed" } })

        let lines = fixture.ceremony.log.entries.map { [$0.event.rawValue, $0.direction?.rawValue, $0.type].compactMap { $0 }.joined(separator: " ") }
        #expect(lines == ["frame in enrollBegin", "frame out enrollChallenge", "frame in enrollCertRequest", "frame out enrollGrant",
                          "frame in enrollComplete", "paired", "frame out enrollConfirmed"])
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains(token))
        #expect(!text.contains(LinkWire.base64url(Data(SHA256.hash(data: Data(token.utf8))))))
    }
}
