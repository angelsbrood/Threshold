import CryptoKit
import Foundation
@testable import Link
@testable import LinkCA
import Testing

/// The Mac's pushes start in turn with its other URL requests (`TaskStarts`), so a Live
/// Activity's update and an ask's alert sent at once can't lose one to the system's URL filter
/// check (milestone 8, before B5's sitting), and still run at once.
@Suite("Pushes start in turn")
struct PushStartsTests {
    static let expires = Date().addingTimeInterval(3600)
    static let payload = Data(#"{"aps":{"alert":"x"}}"#.utf8)

    /// A client whose pushes go to a loopback server in place of APNs.
    static func client(port: Int) -> APNsClient {
        APNsClient(key: P256.Signing.PrivateKey(), keyID: "ABC123DEFG", teamID: "TEAM123456", topic: "moon.Threshold",
                   origin: "http://127.0.0.1:\(port)", session: URLSession(configuration: .ephemeral))
    }

    @Test("An activity's update and an ask's alert sent at once both reach APNs while the first is still held")
    func twoPushesAtOnce() async throws {
        let server = try await TaskStartsTests.HoldingServer.start(needed: 2, failSafe: 10)
        defer { server.stop() }
        let push = Self.client(port: server.port)
        async let update: Void = push.send(Self.payload, to: Data([0xcd]), as: .liveActivity(urgent: true), expires: Self.expires)
        async let alert: Void = push.send(Self.payload, to: Data([0xab]), collapse: "one", expires: Self.expires)
        _ = try await (update, alert)
        // Both arrived before either was answered: the first's turn ended as its body went.
        #expect(server.seen.arrived == ["POST", "POST"] && !server.seen.failSafeUsed)
    }

    /// The control: a push sent while the test holds the process's turn doesn't reach the server
    /// until the turn is left. A push that bypassed the turns would arrive at once and fail it.
    @Test("A push waits for its turn to start")
    func aPushWaitsItsTurn() async throws {
        let server = try await TaskStartsTests.HoldingServer.start(needed: 1, failSafe: 10)
        defer { server.stop() }
        let push = Self.client(port: server.port)
        await TaskStarts.turns.enter()
        let sent = Task { try await push.send(Self.payload, to: Data([0xab]), expires: Self.expires) }
        try? await Task.sleep(for: .milliseconds(300))
        let whileHeld = server.seen.arrived
        TaskStarts.turns.leave()
        try await sent.value
        #expect(whileHeld.isEmpty, "the push reached the server while the turn was held")
        #expect(server.seen.arrived == ["POST"])
    }
}
