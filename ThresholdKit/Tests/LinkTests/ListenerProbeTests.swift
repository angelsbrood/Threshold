import Foundation
@testable import Link
import LinkCA
import Network
@preconcurrency import Security
import Testing

/// Every run's listener control (work item 8): a dial with no certificate is refused at TLS
/// by the link's listener, and the probe tells that apart from an answer, from nothing
/// listening, and from silence.
struct ListenerProbeTests {
    @Test("The link's listener refuses a dial with no certificate at TLS, and logs no session")
    func theListenerRefusesADialWithoutACertificate() async throws {
        let fixture = try await LinkFixture()
        let answer = await ListenerProbe.dialWithoutCertificate(host: "127.0.0.1", port: fixture.port)
        #expect(answer.refused, "\(answer)")
        #expect(fixture.entries(.opened).isEmpty)
    }

    @Test("Once the handshake is done the receive decides: a drop that reaches the state handler first is still a refusal (item 9's order), and bytes before a drop still an answer")
    func theReceiveDecidesAfterTheHandshake() {
        let dropped = NWConnection.State.failed(.posix(.ENOTCONN))
        var ending = ListenerProbe.DialEnding()
        #expect(ending.state(.preparing) == nil && ending.state(.ready) == nil)
        #expect(ending.state(dropped) == nil && ending.state(.waiting(.posix(.ENOTCONN))) == nil)
        #expect(ListenerProbe.DialEnding.received(nil) == .refusedAfterHandshake)
        #expect(ListenerProbe.DialEnding.received(Data()) == .refusedAfterHandshake)
        #expect(ListenerProbe.DialEnding.received(Data([1, 2, 3])) == .answered(bytes: 3))

        // Before the handshake, the state settles it.
        var early = ListenerProbe.DialEnding()
        #expect(early.state(.failed(.posix(.ECONNREFUSED))) == .notListening)
        #expect(early.state(dropped) == .failed("\(NWError.posix(.ENOTCONN))"))
        #expect(early.state(.waiting(.posix(.ENETUNREACH))) == .failed("\(NWError.posix(.ENETUNREACH))"))
        guard case .refusedInHandshake? = early.state(.failed(.tls(errSSLBadCert))) else {
            Issue.record("a TLS failure before the handshake is done is a refusal in the handshake")
            return
        }
    }

    @Test("A listener that sends bytes and then drops the connection answered, on every one of 10 dials")
    func bytesThenADropIsAnAnswer() async throws {
        let test = try TestCA()
        let options = NWProtocolQUIC.Options(alpn: [LinkWire.alpn])
        sec_protocol_options_set_local_identity(options.securityProtocolOptions, sec_identity_create(try test.identity(.server))!)
        let listener = try LinkListener(port: 0, parameters: NWParameters(quic: options))
        try await listener.waitUntilReady()
        let port = try #require(listener.port)
        let server = Task {
            for try await tunnel in listener.tunnels {
                for await stream in tunnel.streams {
                    _ = try? await stream.send(LinkWire.ErrorFrame(code: LinkWire.Code.tripwire, message: "refused"))
                    // Long enough for the bytes to leave: a drop at once can discard them, and
                    // then no client could see them (`DialEnding`).
                    try? await Task.sleep(for: .milliseconds(50))
                    tunnel.cancel()
                }
            }
        }
        defer {
            server.cancel()
            listener.cancel()
        }
        var answers: [ListenerProbe.Answer] = []
        for _ in 1...10 { answers.append(await ListenerProbe.dialWithoutCertificate(host: "127.0.0.1", port: port)) }
        #expect(answers.allSatisfy { if case .answered = $0 { true } else { false } }, "\(answers.filter { if case .answered = $0 { false } else { true } })")
    }

    @Test("A listener that takes a client with no certificate answers, and the probe says so")
    func aListenerWithoutClientAuthenticationAnswers() async throws {
        let test = try TestCA()
        let options = NWProtocolQUIC.Options(alpn: [LinkWire.alpn])
        sec_protocol_options_set_local_identity(options.securityProtocolOptions, sec_identity_create(try test.identity(.server))!)
        let listener = try LinkListener(port: 0, parameters: NWParameters(quic: options))
        try await listener.waitUntilReady()
        let port = try #require(listener.port)
        let server = Task {
            for try await tunnel in listener.tunnels {
                for await stream in tunnel.streams {
                    _ = try? await stream.send(LinkWire.HelloAck(version: LinkWire.dialects[0], cluster: "test", roads: []))
                }
            }
        }
        defer {
            server.cancel()
            listener.cancel()
        }
        let answer = await ListenerProbe.dialWithoutCertificate(host: "127.0.0.1", port: port)
        guard case .answered(let bytes) = answer else {
            Issue.record("expected an answer, got \(answer)")
            return
        }
        #expect(bytes > 0)
        #expect(!answer.refused)
    }

    @Test("A port with nothing listening isn't taken for a refusal")
    func nothingListeningIsNotARefusal() async throws {
        let fixture = try await LinkFixture()
        let port = fixture.port
        fixture.host.stop()
        try await Task.sleep(for: .milliseconds(200))
        let answer = await ListenerProbe.dialWithoutCertificate(host: "127.0.0.1", port: port, timeout: 3)
        #expect(!answer.refused, "\(answer)")
        #expect(answer == .notListening || answer == .silent, "\(answer)")
    }
}

/// The link log read back as a run's report reads it (work item 8).
struct LinkLogReadTests {
    @Test("What the log wrote reads back, times to the millisecond, and a cut-off last line is counted, not thrown")
    func theLogReadsBack() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "link-log-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let log = LinkLog(url: url)
        log.event(1, .opened, peer: "abcd")
        log.frame(1, .out, .authorizationAsk, size: 321)
        log.event(1, .withheld, code: LinkWire.Code.tripwire)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"event\":\"fra".utf8))
        try handle.close()
        let read = try LinkLog.read(url)
        #expect(read.unreadable == 1)
        #expect(read.entries.count == 3)
        for (written, back) in zip(log.entries, read.entries) {
            #expect(abs(written.time.timeIntervalSince(back.time)) < 0.001)
            var aligned = back
            aligned.time = written.time
            #expect(aligned == written)
        }
    }
}
