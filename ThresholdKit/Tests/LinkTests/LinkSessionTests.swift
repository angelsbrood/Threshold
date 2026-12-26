import CryptoKit
import Envelope
import Fields
import Foundation
import Grants
@testable import Link
import Synchronization
import LinkCA
import Network
@preconcurrency import Security
import Testing
import X509

/// A listener on loopback with a test CA, and what a client can do to it.
final class LinkFixture: Sendable {
    let test: TestCA
    let anchor: SecCertificate
    let hash: String
    let server: SecIdentity
    let client: SecIdentity
    /// The client's leaf's fingerprint: the host admits it.
    let admitted: String
    let log: LinkLog
    let host: LinkHost
    let port: UInt16
    static let roads = [LinkWire.Road(host: "192.0.2.7", port: 47390), LinkWire.Road(host: "127.0.0.1", port: 47390)]

    init(logURL: URL? = nil, port: UInt16 = 0, desk: LinkDesk? = nil, tripwire: LinkTripwire = .profile) async throws {
        test = try TestCA()
        anchor = try test.ca.secCertificate()
        hash = try test.ca.hash
        server = try test.identity(.server)
        client = try test.identity(.client(device: UUID()))
        log = LinkLog(url: logURL)
        admitted = LinkWire.fingerprint(try #require(LinkIdentity.leafDER(of: client)))
        host = LinkHost(identity: server, clientAnchors: [anchor], caHash: hash, admitted: [admitted], log: log, grace: .milliseconds(300),
                        desk: desk, tripwire: tripwire, roads: { _ in Self.roads })
        self.port = try await host.start(port: port, advertise: nil)
    }

    deinit {
        host.stop()
    }

    var endpoint: NWEndpoint {
        .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
    }

    func parameters(identity: SecIdentity?, anchors: [SecCertificate]? = nil) -> NWParameters {
        LinkTLS.parameters(LinkTLS.clientOptions(identity: identity, serverAnchors: anchors ?? [anchor]))
    }

    func open(identity: SecIdentity? = nil, client: String = "tests", fields: [AutofillField] = [], sources: [GrantSource] = [],
              tripwire: LinkTripwire = .profile, timeout: Double = 5) async throws -> LinkSession {
        try await LinkSession.open(endpoint, parameters: parameters(identity: identity ?? self.client), client: client, fields: fields,
                                   sources: sources, tripwire: tripwire, timeout: timeout)
    }

    /// A raw stream, past TLS, with nothing sent.
    func rawStream() async throws -> LinkStream {
        try await LinkDialer(endpoint: endpoint, parameters: parameters(identity: client)).openStream(timeout: 5)
    }

    func entries(_ event: LinkLog.Event) -> [LinkLog.Entry] {
        log.entries.filter { $0.event == event }
    }

    /// Waits up to `seconds` for `condition`.
    func eventually(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }
}

/// `body`'s value, or nil after `seconds`.
func bounded<T: Sendable>(_ seconds: Double = 8, _ body: @escaping @Sendable () async -> T) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { await body() }
        group.addTask { try? await Task.sleep(for: .seconds(seconds)); return nil }
        defer { group.cancelAll() }
        return await group.next()!
    }
}

/// `task`'s value, or nil after `seconds`, when `task` is cancelled. Awaiting a task's value
/// doesn't answer cancellation, so `bounded { await task.value }` alone would wait it out.
func bounded<T: Sendable>(_ task: Task<T, Never>, within seconds: Double = 8) async -> T? {
    await bounded(seconds) { await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() } }
}

final class Collected<T: Sendable>: Sendable {
    private let values = Mutex<[T]>([])
    func add(_ value: T) { values.withLock { $0.append(value) } }
    var all: [T] { values.withLock { $0 } }
}

final class EventsBox: @unchecked Sendable {
    var iterator: AsyncStream<LinkConnection.Event>.AsyncIterator
    init(_ stream: AsyncStream<LinkConnection.Event>) { iterator = stream.makeAsyncIterator() }
    /// The next event, or nil after `seconds`.
    func next(_ seconds: Double = 8) async -> LinkConnection.Event? {
        await bounded(seconds) { await self.iterator.next() } ?? nil
    }
}

/// The next frame, or how the stream ended, within `seconds`.
func next(_ frames: inout AsyncThrowingStream<RawFrame<LinkWire.FrameType>, Error>.AsyncIterator, within seconds: Double = 5) async -> FrameEnding? {
    let box = IteratorBox(frames)
    let ending = await withTaskGroup(of: FrameEnding?.self) { group in
        group.addTask { await FrameEnding.next(from: &box.iterator) }
        group.addTask { try? await Task.sleep(for: .seconds(seconds)); return nil }
        defer { group.cancelAll() }
        return await group.next()!
    }
    frames = box.iterator
    return ending
}

final class IteratorBox: @unchecked Sendable {
    var iterator: AsyncThrowingStream<RawFrame<LinkWire.FrameType>, Error>.AsyncIterator
    init(_ iterator: AsyncThrowingStream<RawFrame<LinkWire.FrameType>, Error>.AsyncIterator) { self.iterator = iterator }
}

@Suite(.serialized) struct LinkSessionTests {
    // MARK: - A session

    @Test func aSessionOpensWithTheCAsCertificates() async throws {
        let fixture = try await LinkFixture()
        let session = try await fixture.open()
        defer { session.close() }
        #expect(session.ack == LinkWire.HelloAck(version: 5, cluster: fixture.hash, roads: LinkFixture.roads))
        try await session.ping()
        try await session.ping()

        // The Mac's leaf, as the phone received it, chains to the CA.
        let serverLeaf = try Certificate(derEncoded: Array(try #require(session.peerCertificateDER)))
        #expect(serverLeaf.issuer == fixture.test.ca.certificate.subject)
        #expect(fixture.test.ca.certificate.publicKey.isValidSignature(serverLeaf.signature, for: serverLeaf))

        // The phone's leaf, as the Mac received it, is the one it presented.
        let clientLeaf = try #require(LinkIdentity.leafDER(of: fixture.client))
        let expected = Data(SHA256.hash(data: clientLeaf)).prefix(6).map { String(format: "%02x", $0) }.joined()
        #expect(await fixture.eventually { fixture.entries(.frame).count == 6 })
        #expect(fixture.entries(.opened).map(\.peer) == [expected])
        let frames = fixture.entries(.frame).map { "\($0.direction!.rawValue) \($0.type!)" }
        #expect(frames == ["in hello", "out helloAck", "in ping", "out pong", "in ping", "out pong"])
    }

    @Test func aClientWithNoCertificateIsRefusedAtTLS() async throws {
        let fixture = try await LinkFixture()
        await #expect(throws: (any Error).self) {
            try await LinkSession.open(fixture.endpoint, parameters: fixture.parameters(identity: nil), client: "tests", timeout: 3)
        }
        // Nothing reached the host: no stream, no frame.
        try await Task.sleep(for: .milliseconds(300))
        #expect(fixture.log.entries.isEmpty, "\(fixture.log.entries)")
    }

    @Test func aClientFromAnotherCAIsRefusedAtTLS() async throws {
        let fixture = try await LinkFixture()
        let other = try TestCA(commonName: "Threshold test")
        let stranger = try other.identity(.client(device: UUID()))
        await #expect(throws: (any Error).self) {
            try await LinkSession.open(fixture.endpoint, parameters: fixture.parameters(identity: stranger), client: "tests", timeout: 3)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(fixture.log.entries.isEmpty, "\(fixture.log.entries)")
    }

    @Test func aListenerFromAnotherCAIsRefusedByThePhone() async throws {
        let fixture = try await LinkFixture()
        // Another CA's listener that would accept the phone's certificate.
        let other = try TestCA()
        let impostorLog = LinkLog(url: nil)
        let impostor = LinkHost(identity: try other.identity(.server), clientAnchors: [fixture.anchor], caHash: fixture.hash, admitted: [fixture.admitted], log: impostorLog, roads: { _ in [] })
        let port = try await impostor.start(port: 0, advertise: nil)
        defer { impostor.stop() }
        await #expect(throws: (any Error).self) {
            try await LinkSession.open(.hostPort(host: "127.0.0.1", port: .init(rawValue: port)!), parameters: fixture.parameters(identity: fixture.client), client: "tests", timeout: 3)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(impostorLog.entries.isEmpty, "\(impostorLog.entries)")
    }

    // MARK: - Refusals in the session

    @Test func aSessionMustOpenWithHello() async throws {
        let fixture = try await LinkFixture()
        let stream = try await fixture.rawStream()
        defer { stream.cancel() }
        try await stream.send(LinkWire.Ping(nonce: 7))
        var frames = stream.frames.makeAsyncIterator()
        guard case .frame(let raw)? = await next(&frames) else { Issue.record("no answer"); return }
        #expect(try raw.decode(LinkWire.ErrorFrame.self).code == "unexpected-frame")
        guard case .closed? = await next(&frames) else { Issue.record("the stream didn't end"); return }
        #expect(fixture.entries(.refused).map(\.code) == ["unexpected-frame"])
        #expect(fixture.entries(.opened).isEmpty)
    }

    @Test func onlyPingIsAnsweredInASession() async throws {
        let fixture = try await LinkFixture()
        let stream = try await fixture.rawStream()
        defer { stream.cancel() }
        try await stream.send(LinkWire.Hello(client: "tests"))
        var frames = stream.frames.makeAsyncIterator()
        guard case .frame(let ack)? = await next(&frames), ack.type == .helloAck else { Issue.record("no HelloAck"); return }
        try await stream.send(LinkWire.Hello(client: "again"))
        guard case .frame(let raw)? = await next(&frames) else { Issue.record("no answer"); return }
        #expect(try raw.decode(LinkWire.ErrorFrame.self).code == "unexpected-frame")
        #expect(await fixture.eventually { fixture.entries(.refused).map(\.code) == ["unexpected-frame"] })
    }

    @Test func anUnspokenDialectIsRefused() async throws {
        let fixture = try await LinkFixture()
        let stream = try await fixture.rawStream()
        defer { stream.cancel() }
        // Dialect 2's phone, which signs `threshold-release/5`, is refused at `Hello` (B4).
        try await stream.send(LinkWire.Hello(versions: [0, 2], client: "tests"))
        var frames = stream.frames.makeAsyncIterator()
        guard case .frame(let raw)? = await next(&frames) else { Issue.record("no answer"); return }
        #expect(try raw.decode(LinkWire.ErrorFrame.self).code == "wire-version")
        #expect(fixture.entries(.opened).isEmpty)
    }

    /// Mid-session, a type outside the vocabulary ends the connection at its header (its
    /// other sessions too), and the listener goes on serving.
    @Test(arguments: [
        ("unknown-frame-type", Data([0, 0, 0, 3, 99])),
        ("frame-too-large", Data([0x01, 0x00, 0x00, 0x01, 10])),
    ])
    func aBrokenHeaderEndsTheConnection(code: String, header: Data) async throws {
        let fixture = try await LinkFixture()
        // On one NWParameters, a session and the raw stream share one QUIC connection.
        let parameters = fixture.parameters(identity: fixture.client)
        let sibling = try await LinkSession.open(fixture.endpoint, parameters: parameters, client: "tests")
        defer { sibling.close() }
        let stream = try await LinkDialer(endpoint: fixture.endpoint, parameters: parameters).openStream(timeout: 5)
        defer { stream.cancel() }
        try await stream.send(LinkWire.Hello(client: "tests"))
        var frames = stream.frames.makeAsyncIterator()
        guard case .frame(let ack)? = await next(&frames), ack.type == .helloAck else { Issue.record("no HelloAck"); return }
        try #require(fixture.host.tunnelCount == 1, "the session and the stream didn't share a connection")
        let sent = ContinuousClock.now
        try await stream.send(header)
        switch await next(&frames, within: 5) {
        case .closed?, .broke?: #expect(ContinuousClock.now - sent < .seconds(3))
        case .frame(let raw)?: Issue.record("the stream answered \(raw.type)")
        case nil: Issue.record("the stream stayed open")
        }
        #expect(await fixture.eventually { fixture.entries(.ended).first?.code == code })
        #expect(await fixture.eventually { fixture.host.tunnelCount == 0 })
        #expect(await fixture.eventually { sibling.endedNow != nil }, "the connection's other session went on")

        let next = try await fixture.open()
        defer { next.close() }
        try await next.ping()
    }

    @Test func aSilentStreamDoesntHoldTheListener() async throws {
        let fixture = try await LinkFixture()
        let silent = try await fixture.rawStream()
        defer { silent.cancel() }
        let session = try await fixture.open()
        defer { session.close() }
        try await session.ping()
        #expect(fixture.entries(.opened).count == 1)
    }

    // MARK: - The phone's side

    @Test func theRaceTakesTheFirstToAnswer() async throws {
        let fixture = try await LinkFixture()
        let dead = try deadPort()
        let started = ContinuousClock.now
        let session = try await LinkSession.race(
            [.hostPort(host: "127.0.0.1", port: .init(rawValue: dead)!), fixture.endpoint],
            parameters: { fixture.parameters(identity: fixture.client) }, client: "tests", timeout: 8)
        defer { session.close() }
        #expect(session.endpoint == fixture.endpoint)
        #expect(ContinuousClock.now - started < .seconds(4), "a loser held the race")
        try await session.ping()
    }

    @Test func aLateWinnerIsClosed() async throws {
        let fixture = try await LinkFixture()
        // The same listener twice: both may answer, and only one session may stay.
        let session = try await LinkSession.race([fixture.endpoint, fixture.endpoint],
                                                 parameters: { fixture.parameters(identity: fixture.client) }, client: "tests")
        defer { session.close() }
        #expect(await fixture.eventually { fixture.entries(.opened).count - fixture.entries(.ended).count == 1 })
        try await session.ping()
    }

    /// A late winner answered before the cancel reached it: the race hands it back to be closed.
    @Test func theRaceDiscardsALateWinner() async throws {
        let discarded = Collected<Int>()
        // Each answers after its delay whether or not it's cancelled.
        func answer(_ value: Int, after milliseconds: Int) -> @Sendable () async throws -> Int {
            { await Task { try? await Task.sleep(for: .milliseconds(milliseconds)); return value }.value }
        }
        let failing: @Sendable () async throws -> Int = { throw LinkTransportError.streamClosed }
        let winner = try await LinkSession.first(of: [answer(2, after: 150), failing, answer(1, after: 20)], discard: discarded.add)
        #expect(winner == 1)
        #expect(discarded.all == [2])
    }

    @Test func aRaceWithNothingToAnswerFailsInItsBudget() async throws {
        let fixture = try await LinkFixture()
        let started = ContinuousClock.now
        await #expect(throws: (any Error).self) {
            try await LinkSession.race([.hostPort(host: "127.0.0.1", port: .init(rawValue: try deadPort())!)],
                                       parameters: { fixture.parameters(identity: fixture.client) }, client: "tests", timeout: 1)
        }
        #expect(ContinuousClock.now - started < .seconds(3))
        await #expect(throws: LinkSessionError.noCandidates) {
            try await LinkSession.race([], parameters: { fixture.parameters(identity: fixture.client) }, client: "tests")
        }
    }

    @Test func theKeeperNoticesTheMacGoing() async throws {
        let fixture = try await LinkFixture()
        let session = try await fixture.open()
        let keeper = Task { await session.keep(every: 0.2, pongTimeout: 0.5) }
        try await Task.sleep(for: .milliseconds(700))
        #expect(fixture.entries(.frame).filter { $0.type == "pong" }.count >= 2, "the keeper pinged")
        let stopped = ContinuousClock.now
        fixture.host.stop()
        let ending = await bounded(keeper)
        session.close()
        #expect(ContinuousClock.now - stopped < .seconds(3))
        #expect(ending != nil && ending != .closedHere, "\(String(describing: ending))")
    }

    /// The Mac's side stays up but stops answering: the keeper ends the session on the first
    /// late `Pong`.
    @Test func theKeeperEndsASessionWhosePongsStop() async throws {
        let fixture = try await LinkFixture()
        let listener = try LinkListener(port: 0, parameters: LinkTLS.parameters(LinkTLS.serverOptions(identity: fixture.server, clientAnchors: [fixture.anchor], admits: { _ in true })))
        defer { listener.cancel() }
        try await listener.waitUntilReady()
        // Answers Hello, then reads every Ping and answers none.
        let mute = Task {
            for try await tunnel in listener.tunnels {
                for await stream in tunnel.streams {
                    var frames = stream.frames.makeAsyncIterator()
                    guard case .frame(let hello)? = await next(&frames), hello.type == .hello else { continue }
                    _ = try await stream.send(LinkWire.HelloAck(version: LinkWire.dialects[0], cluster: fixture.hash, roads: []))
                    while case .frame? = await next(&frames, within: 30) {}
                }
            }
        }
        defer { mute.cancel() }
        let port = try #require(listener.port)
        let session = try await LinkSession.open(.hostPort(host: "127.0.0.1", port: .init(rawValue: port)!),
                                                 parameters: fixture.parameters(identity: fixture.client), client: "tests")
        defer { session.close() }
        let started = ContinuousClock.now
        let ending = await bounded(Task { await session.keep(every: 0.2, pongTimeout: 0.5) })
        #expect(ending == .noPong, "\(String(describing: ending))")
        #expect(ContinuousClock.now - started < .seconds(3))
    }

    @Test func theConnectionRacesAgainWhenItsSessionIsLost() async throws {
        let first = try await LinkFixture()
        let port = first.port
        let connection = LinkConnection(candidates: { [first.endpoint] }, parameters: { first.parameters(identity: first.client) },
                                        client: "tests", keepEvery: 0.2, pongTimeout: 0.5, retry: 0.2, dialTimeout: 1, watchPath: false)
        let events = EventsBox(connection.events)
        connection.start()
        defer { connection.stop() }
        guard case .connected? = await events.next() else { Issue.record("no first session"); return }

        // As a path change does.
        connection.reconnect()
        guard case .lost(.closedHere)? = await events.next() else { Issue.record("the session wasn't closed"); return }
        guard case .connected? = await events.next() else { Issue.record("no second session"); return }

        // The Mac goes away and comes back on the same port.
        first.host.stop()
        guard case .lost? = await events.next() else { Issue.record("the loss wasn't noticed"); return }
        let second = LinkHost(identity: first.server, clientAnchors: [first.anchor], caHash: first.hash, admitted: [first.admitted], log: first.log, roads: { _ in [] })
        defer { second.stop() }
        var bound = false
        for _ in 0..<20 where !bound {
            bound = (try? await second.start(port: port, advertise: nil)) != nil
            if !bound { try await Task.sleep(for: .milliseconds(200)) }
        }
        try #require(bound)
        var reconnected = false
        while !reconnected, let event = await events.next() {
            if case .connected = event { reconnected = true }
        }
        #expect(reconnected)
        #expect(first.entries(.opened).count == 3)
    }

    @Test func stoppingTheHostEndsEveryTunnel() async throws {
        let fixture = try await LinkFixture()
        let session = try await fixture.open()
        #expect(fixture.host.tunnelCount == 1)
        fixture.host.stop()
        #expect(fixture.host.tunnelCount == 0)
        await #expect(throws: (any Error).self) { try await session.ping(timeout: 2) }
    }

    // MARK: - The log

    @Test func theLinkLogHoldsNoBody() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "link-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "link.jsonl")
        let fixture = try await LinkFixture(logURL: url)
        let canary = "Ottoline Quaxby \(UUID().uuidString)"
        let session = try await fixture.open(client: canary)
        try await session.ping()
        session.close()
        #expect(await fixture.eventually { fixture.entries(.ended).count == 1 })

        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("Ottoline"))
        #expect(!text.contains(fixture.hash), "the CA's hash is in HelloAck's body, not the log")
        let lines = text.split(separator: "\n")
        #expect(lines.count == fixture.log.entries.count)
        let allowed: Set<String> = ["time", "session", "event", "direction", "type", "size", "code", "peer"]
        for line in lines {
            let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            #expect(Set(object.keys).isSubset(of: allowed), "\(object.keys)")
        }
        let hello = try FrameCodec.encode(LinkWire.Hello(client: canary, boxes: true))
        #expect(fixture.entries(.frame).first.map { $0.type == "hello" && $0.size == hello.count } == true)
    }
}

/// A loopback UDP port nothing listens on.
func deadPort() throws -> UInt16 {
    let socket = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
    defer { close(socket) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = 0
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, length) == 0 && getsockname(socket, $0, &length) == 0 }
    }
    try #require(bound)
    return UInt16(bigEndian: address.sin_port)
}
